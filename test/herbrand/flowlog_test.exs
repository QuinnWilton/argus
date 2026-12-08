defmodule Herbrand.FlowLogTest.Pairs do
  @moduledoc false
  use Herbrand.Rules

  type names :: list(symbol)
  type shape :: circle(r: number) | square(side: number)

  input n(x: number)
  input s(x: symbol)
  relation made(x: number, shape: shape)
  relation one(x: symbol, names: names)

  rule made(x, {:circle, x}), do: n(x)
  rule made(x, {:square, x}), do: n(x)
  rule one(x, [x]), do: s(x)

  output made
  output one
end

defmodule Herbrand.FlowLogTest.Wears do
  @moduledoc false
  use Herbrand.Rules

  type shape :: circle(r: number) | square(side: number)

  input wears(who: symbol, shape: shape)
  relation round(who: symbol)
  output round

  rule round(who), do: wears(who, {:circle, _})

  relation wide(who: symbol)
  output wide

  rule wide(who) do
    wears(who, {:circle, r})
    r > 1
  end
end

defmodule Herbrand.FlowLogTest.Typed do
  @moduledoc false
  use Herbrand.Rules

  type shape :: circle(r: uint8) | square()
  type sizes :: list(int16)

  input edge(from: symbol, to: symbol)
  input weight(node: symbol, weight: f32, many: uint8)
  input shaped(node: symbol, shape: shape, sizes: sizes)
  relation out(node: symbol, many: uint8)
  output out

  rule out(a, n) do
    edge(a, _)
    weight(node: a, many: n)
    shaped(node: a, shape: {:circle, n})
  end
end

defmodule Herbrand.FlowLogTest.Constant do
  @moduledoc false
  use Herbrand.Rules

  relation known(node: symbol)
  fact known("a")
  relation out(node: symbol)
  output out
  rule out(n), do: known(n)
end

defmodule Herbrand.FlowLogTest.Hosted do
  @moduledoc false
  use Herbrand.Program, entry: Herbrand.FlowLogTest.Constant
end

defmodule Herbrand.FlowLogTest.Unhosted do
  @moduledoc false
  use Herbrand.Program, entry: Herbrand.FlowLogTest.Constant, interface: false
end

defmodule Herbrand.FlowLogTest.Unlinked do
  @moduledoc false
  use Herbrand.Rules

  include Herbrand.FlowLogTest.Nowhere

  relation out(node: symbol)
  output out
end

defmodule Herbrand.FlowLogTest do
  @moduledoc """
  `Herbrand.FlowLog`: a program prepared for FlowLog, its inputs as the
  files an engine reads, and an engine's files as the program's answer.

  No engine is run here. The reference engine stands in for one
  (`hosted/2`): it solves the lowered program over the rows the input
  files spell, and its rows are written as an engine would write them.
  The answer read back is then held to the reference engine's answer
  for the program as written, which is what a FlowLog engine is held to
  where there is one.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Conformance.Bounds
  alias Herbrand.FlowLog
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.FlowLogTest.Pairs
  alias Herbrand.FlowLogTest.Wears
  alias Herbrand.Link
  alias Herbrand.Reference
  alias Herbrand.Test.Generate
  alias Herbrand.Test.Mutate
  alias Herbrand.Values

  @reach """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl weight(x: symbol, w: f64) mutable
  .input weight
  .decl unread(x: number) mutable
  .input unread
  .decl reach(x: symbol, y: symbol)
  .output reach
  .decl heavy(x: symbol, w: f64)
  .output heavy(filename="heavy.facts")
  reach(x, y) :- edge(x, y).
  reach(x, z) :- reach(x, y), edge(y, z).
  heavy(x, w) :- weight(x, w), reach(x, _).
  """

  defp parse(text), do: Herbrand.Dl.Parser.parse_string!(text).program

  defp prepared(program) do
    assert {:ok, %Prepared{} = prepared} = FlowLog.prepare(Herbrand.TestCheck.check!(program))
    prepared
  end

  # The reference engine as the engine's host: what `solved` would be
  # had an engine read the input files and written the output files.
  defp hosted(%Prepared{manifest: manifest} = prepared, inputs) do
    with {:ok, files} <- FlowLog.inputs(prepared, inputs) do
      given =
        Map.new(manifest.inputs, fn %{name: name, file: file, columns: columns} ->
          {name, files |> Map.fetch!(file) |> Enum.map(&FlowLog.typed(&1, columns))}
        end)

      # Unsorted, as nothing promises an engine's order.
      files = fn rows ->
        for %{name: name, file: file} <- manifest.outputs, is_map_key(rows, name), into: %{} do
          {file, rows[name] |> Enum.map(&FlowLog.text/1) |> Enum.reverse()}
        end
      end

      solved =
        case Reference.solve(Herbrand.TestCheck.check!(prepared.lowered.program), given) do
          {:ok, rows} -> {:ok, files.(rows)}
          {:limit, exceeded} -> {:stopped, exceeded}
        end

      FlowLog.answer(prepared, solved)
    end
  end

  # The program with each input a relation nothing gives rows to.
  defp without_inputs(%Herbrand.IR.Program{statements: statements} = program) do
    statements =
      for statement <- statements, not is_struct(statement, Herbrand.IR.Input) do
        case statement do
          %Herbrand.IR.Relation{mode: :mutable} = relation -> %{relation | mode: nil}
          other -> other
        end
      end

    %{program | statements: statements}
  end

  defp square(program), do: Values.id({:square, 2}, Values.type(program, "shape"))

  defp chain(count), do: for(i <- 1..count//1, do: ["n#{i}", "n#{i + 1}"])

  describe "prepare/2" do
    test "writes the lowered program's text and manifest" do
      prepared = prepared(parse(@reach))

      assert prepared.text == Herbrand.FlowLog.Emit.emit(prepared.lowered.program)
      assert prepared.text =~ "reach(x, z) :-"
      assert prepared.boundary == nil
      assert prepared.outputs == ["reach", "heavy"]

      assert prepared.manifest.inputs == [
               %{name: "edge", file: "edge.facts", columns: ["symbol", "symbol"]},
               %{name: "weight", file: "weight.facts", columns: ["symbol", "f64"]}
             ]

      assert Enum.map(prepared.manifest.outputs, & &1.file) == ["reach.csv", "heavy.facts"]
    end

    test "takes a linked program as it takes its IR" do
      linked = Link.trace!(Pairs)
      assert %Link.Linked{} = linked
      {:ok, traced} = FlowLog.prepare(Herbrand.TestCheck.check!(linked))
      {:ok, bare} = FlowLog.prepare(Herbrand.TestCheck.check!(linked.program))

      # A linked program keeps where each statement was written, and is
      # the same program otherwise.
      assert traced.lowered.origins != nil and bare.lowered.origins == nil
      assert Enum.sort(traced.manifest.inputs) == Enum.sort(bare.manifest.inputs)
      assert Enum.sort(traced.manifest.outputs) == Enum.sort(bare.manifest.outputs)
      assert traced.boundary == bare.boundary

      assert Enum.sort(traced.lowered.program.statements) ==
               Enum.sort(bare.lowered.program.statements)
    end

    # The preparation of a program is the preparation of its check:
    # whatever is given, and whatever the check is asked. A mutant is a
    # program the checker may refuse, and is answered as the check
    # answers it; one with no input left is a program the reference
    # engine solves and no engine hosts, which the check here refuses
    # unless it is asked not to.
    property "is the check and then the preparation of what it answers" do
      check all(
              %{program: program} <- Generate.program(),
              kind <- member_of([:none, :no_input | Mutate.kinds()]),
              pick <- integer(0..255),
              opts <- member_of([[], [interface: false], [interface: false, of: :all]]),
              max_runs: Herbrand.Test.Property.runs(60)
            ) do
        program =
          with true <- kind not in [:none, :no_input],
               {:ok, _what, mutant} <- Mutate.mutate(program, kind, pick) do
            mutant
          else
            _unchanged when kind == :no_input -> without_inputs(program)
            _unchanged -> program
          end

        for given <- [program, Link.Linked.new(program)] do
          expected =
            with {:ok, elaborated} <- Herbrand.check(given, opts),
                 do: FlowLog.prepare(elaborated)

          assert FlowLog.prepare(given, opts) == expected
          assert match?({:ok, %Prepared{}}, expected) or match?({:error, [_ | _]}, expected)

          if kind == :no_input and opts == [],
            do: assert({:error, _hosts_none} = expected)
        end
      end
    end

    test "takes a rule module and a program module, each checked as `check/2` checks it" do
      {:ok, prepared} = FlowLog.prepare(Herbrand.FlowLogTest.Typed)
      assert {:ok, prepared} == FlowLog.prepare(Herbrand.check!(Herbrand.FlowLogTest.Typed))
      assert {:ok, prepared} == FlowLog.prepare(Link.trace!(Herbrand.FlowLogTest.Typed))

      # A program module's check is what the module declares.
      assert {:ok, %Prepared{inputs: []}} = FlowLog.prepare(Herbrand.FlowLogTest.Unhosted)
    end

    # The reference engine solves a program with no input, and an
    # engine does not host one: the check here is the one that says so.
    test "holds a program to what an engine hosts, where `solve/3` does not" do
      assert {:ok, %{"out" => [["a"]]}} = Herbrand.solve(Herbrand.FlowLogTest.Constant, %{})

      for given <- [
            Herbrand.FlowLogTest.Constant,
            Herbrand.FlowLogTest.Hosted,
            Link.trace!(Herbrand.FlowLogTest.Constant),
            Link.link!(Herbrand.FlowLogTest.Constant)
          ] do
        assert {:error, diagnostics} = FlowLog.prepare(given)
        assert diagnostics == elem(Herbrand.check(given), 1)
        assert Enum.any?(diagnostics, &Herbrand.Diagnostic.error?/1)
        assert {:ok, %Prepared{}} = FlowLog.prepare(given, interface: false)
      end
    end

    test "answers rule modules that do not link as the check does" do
      assert {:error, [%Herbrand.Diagnostic{}] = diagnostics} =
               FlowLog.prepare(Herbrand.FlowLogTest.Unlinked)

      assert {:error, diagnostics} == Herbrand.check(Herbrand.FlowLogTest.Unlinked)
    end

    test "raises for what is no program, and for options beside a checked one" do
      checked = Herbrand.check!(Herbrand.FlowLogTest.Typed)

      assert_raise ArgumentError, ~r/an elaborated program is\s+checked already/, fn ->
        FlowLog.prepare(checked, interface: false)
      end

      assert_raise ArgumentError, ~r/takes a program: a rule module/, fn ->
        FlowLog.prepare("edge(a, b).")
      end

      assert_raise ArgumentError, ~r/neither a rule module/, fn -> FlowLog.prepare(String) end

      assert_raise ArgumentError, ~r/a check takes no option `:complet`/, fn ->
        FlowLog.prepare(Herbrand.FlowLogTest.Typed, complet: true)
      end
    end
  end

  describe "inputs/2" do
    test "spells each file the engine reads, and none it does not" do
      prepared = prepared(parse(@reach))

      rows = %{
        "EDGE" => [["a", "b"]],
        "weight" => [["a", 1.5], ["b", -0.0], ["c", 0.0], ["d", :nan], ["e", :neg_infinity]],
        "unread" => [[1]]
      }

      assert FlowLog.inputs(prepared, rows) ==
               {:ok,
                %{
                  "edge.facts" => [["a", "b"]],
                  "weight.facts" => [
                    ["a", "1.5"],
                    ["b", "-0.0"],
                    ["c", "0"],
                    ["d", "NaN"],
                    ["e", "-inf"]
                  ]
                }}
    end

    # What a FlowLog engine is given is what the reference engine would
    # take: rows the one refuses as no rows of an input, the other
    # refuses on the way to an engine, in a plain column and inside a
    # value alike. Without it the two cannot be held to each other on a
    # program whose inputs were wrong.
    property "rows the reference engine refuses are refused on the way to an engine" do
      text = one_of([constant("a"), constant("b"), constant("ünï")])
      narrow = one_of([integer(0..255), constant(300), constant(-1)])

      shape =
        one_of([
          map(narrow, &{:circle, &1}),
          constant({:square}),
          constant({:circle}),
          constant({:oval, 1}),
          constant("circle")
        ])

      sizes =
        one_of([list_of(integer(-5..5), max_length: 3), constant([40_000]), constant(:none)])

      # A value of the column, or what is none: a term of another type.
      stray = one_of([constant(1), constant("x"), constant(1.5), constant(<<0xFF>>)])
      maybe = fn value -> frequency([{6, value}, {1, stray}]) end

      row = fn columns ->
        gen all(
              values <- fixed_list(Enum.map(columns, maybe)),
              dropped <- frequency([{8, constant(0)}, {1, constant(1)}])
            ) do
          Enum.drop(values, dropped)
        end
      end

      float = one_of([float(min: -10.0, max: 10.0), constant(:nan)])

      check all(
              edges <- list_of(row.([text, text]), max_length: 3),
              weights <- list_of(row.([text, float, narrow]), max_length: 3),
              shapes <- list_of(row.([text, shape, sizes]), max_length: 3)
            ) do
        inputs = %{"edge" => edges, "weight" => weights, "shaped" => shapes}
        checked = Herbrand.check!(Herbrand.FlowLogTest.Typed)
        {:ok, prepared} = FlowLog.prepare(checked)

        case {Reference.solve(checked, inputs), FlowLog.inputs(prepared, inputs)} do
          {{:error, %Reference.Error{kind: :bad_input, message: said}}, given} ->
            assert {:error, {:bad_input, message}} = given
            assert message == said

          {{:ok, _rows}, given} ->
            assert {:ok, _files} = given
        end
      end
    end

    test "an integer outside its column's width is no row, in a column or in a value" do
      {:ok, prepared} = FlowLog.prepare(Herbrand.FlowLogTest.Typed)

      for {inputs, said} <- [
            {%{"weight" => [["a", 1.0, 300]]},
             "300 is given in column 3, `many`, of the input `weight`"},
            {%{"weight" => [["a", 1.0]]}, ~s|["a", 1.0] is given as row 1 of the input `weight`|},
            {%{"edge" => [["a", 7]]}, "7 is given in column 2, `to`, of the input `edge`"},
            {%{"shaped" => [["a", {:circle, 300}, []]]},
             "300 is given in column 2, `shape`, of the input `shaped`, as the `r` of a `circle`"},
            {%{"shaped" => [["a", {:square}, [40_000]]]},
             "40000 is given in column 3, `sizes`, of the input `shaped`, as an element"}
          ] do
        assert {:error, {:bad_input, message}} = FlowLog.inputs(prepared, inputs)
        assert message =~ said
      end
    end

    test "a boolean in a row is answered by its column: no file of an engine holds one" do
      [{module, _beam}] =
        Code.compile_string("""
        defmodule Herbrand.FlowLogTest.Flags#{System.unique_integer([:positive])} do
          use Herbrand.Rules

          type mark :: seen(on: bool, by: symbol) | unseen()

          input flag(name: symbol, on: bool)
          input marked(name: symbol, mark: mark)

          relation out(name: symbol)
          output out
          rule out(n), do: flag(n, true)
          rule out(n), do: marked(n, {:seen, true, _})
        end
        """)

      # The check refuses the inputs for an engine, and the reference
      # engine solves the program all the same.
      assert {:error, [_ | _]} = Herbrand.check(module)
      {:ok, elaborated} = Herbrand.check(module, interface: false)

      rows = %{"flag" => [["a", true]], "marked" => [["b", {:seen, true, "x"}], ["c", {:unseen}]]}
      assert Herbrand.solve(elaborated, rows) == {:ok, %{"out" => [["a"], ["b"]]}}

      {:ok, prepared} = FlowLog.prepare(elaborated)

      assert {:error, {:bad_input, message}} = FlowLog.inputs(prepared, Map.take(rows, ["flag"]))

      assert message ==
               "the input `flag` is given a boolean in column 2, `on`: " <>
                 "an engine exchanges rows of strings and numbers, and reads no boolean " <>
                 "from an input (`Herbrand.check/2` says so of the program with " <>
                 "`interface: true`). Make the boolean a number or a string, and convert " <>
                 "in a rule"

      assert {:error, {:bad_input, message}} =
               FlowLog.inputs(prepared, Map.take(rows, ["marked"]))

      assert message =~
               "the input `marked` is given a boolean in column 2, `mark`, which holds " <>
                 "values of `mark`, whose constructor `seen` has a boolean field, `on`"

      # Rows that hold none are an engine's to read.
      assert {:ok, files} = FlowLog.inputs(prepared, %{"marked" => [["c", {:unseen}]]})
      assert [[_name, _id]] = files["marked.facts"]
      assert {:ok, _files} = FlowLog.inputs(prepared, %{"flag" => []})
    end

    test "refuses rows for a name that is no input of the program" do
      prepared = prepared(parse(@reach))

      error =
        assert_raise ArgumentError, fn ->
          FlowLog.inputs(prepared, %{"edgee" => [["a", "b"]], "weight" => []})
        end

      assert error.message =~ "`edgee`"
      assert error.message =~ "`edge`"

      # An input no output depends on is one of the program's, and its
      # rows are left out as before.
      assert {:ok, _files} = FlowLog.inputs(prepared, %{"unread" => [[1]], "EDGE" => []})
    end

    test "answers a file with no rows for an input given none" do
      assert FlowLog.inputs(prepared(parse(@reach)), %{}) ==
               {:ok, %{"edge.facts" => [], "weight.facts" => []}}
    end

    test "gives a value as its id, with the rows of a constructor a rule takes apart beside it" do
      program = Link.link!(Wears)
      prepared = prepared(program)
      id = Values.id({:circle, 2}, Values.type(program, "shape"))

      assert {:ok, files} = FlowLog.inputs(prepared, %{"wears" => [["ada", {:circle, 2}]]})
      assert [["ada", Integer.to_string(id)]] in Map.values(files)
      assert [[Integer.to_string(id), "2"]] in Map.values(files)

      # A square is only told from a circle, which its id says: no row of it is given.
      assert {:ok, squares} = FlowLog.inputs(prepared, %{"wears" => [["bo", {:square, 2}]]})
      assert Enum.sort(Map.values(squares)) == [[], [["bo", Integer.to_string(square(program))]]]

      assert hosted(prepared, %{"wears" => [["ada", {:circle, 2}], ["bo", {:square, 2}]]}) ==
               {:ok, %{"round" => [["ada"]], "wide" => [["ada"]]}}
    end

    test "answers the bound for a given list past its type's length" do
      prepared = prepared(Link.link!(Bounds.GivenWalk))
      inputs = %{"n" => [], "edge" => [], "from" => [["n9", ~w(a b c d)]]}

      assert Reference.solve(Herbrand.TestCheck.check!(prepared.program), inputs) ==
               {:bound, "names"}

      assert FlowLog.inputs(prepared, inputs) == {:bound, "names"}
    end
  end

  describe "answer/2" do
    test "types and sorts each output's rows by the name its relation is declared with" do
      prepared = prepared(parse(@reach))

      solved =
        {:ok,
         %{
           "reach.csv" => [["b", "c"], ["a", "c"], ["a", "b"]],
           "heavy.facts" => [["b", "inf"], ["a", "2.5"], ["a", "-0.0"]]
         }}

      assert FlowLog.answer(prepared, solved) ==
               {:ok,
                %{
                  "reach" => [["a", "b"], ["a", "c"], ["b", "c"]],
                  "heavy" => [["a", -0.0], ["a", 2.5], ["b", :infinity]]
                }}
    end

    test "is the reference engine's answer when the reference engine is the host" do
      program = parse(@reach)

      inputs = %{
        "edge" => [["a", "b"], ["b", "c"]],
        "weight" => [["a", 0.1], ["b", 1.0e22], ["z", 3.0]]
      }

      assert hosted(prepared(program), inputs) ==
               Reference.solve(Herbrand.TestCheck.check!(program), inputs)
    end

    test "answers an output the engine writes no file for with no rows" do
      program =
        parse("""
        .decl n(x: number) mutable
        .input n
        .decl kept(x: number)
        .output kept
        .decl never(x: number)
        .output never
        kept(x) :- n(x).
        never(x) :- n(x), 1 = 2.
        """)

      prepared = prepared(program)
      assert "never" in prepared.outputs

      assert FlowLog.answer(prepared, {:ok, %{"kept.csv" => [["1"]]}}) ==
               {:ok, %{"kept" => [[1]], "never" => []}}

      assert FlowLog.answer(prepared, {:ok, %{}}) == {:ok, %{"kept" => [], "never" => []}}
    end

    test "names an instance's output as the program does, where lowering flattens it" do
      # A range is lowered with the components instantiated, and the
      # instance's relation written out as `walk__reach`.
      program =
        parse("""
        .decl edge(x: number, y: number) mutable
        .input edge
        .comp Closure {
          .decl reach(x: number, y: number)
          .output reach
          reach(x, y) :- edge(x, y).
          reach(x, z) :- reach(x, y), edge(y, z).
        }
        .init walk = Closure
        .decl upto(x: number, k: number)
        .output upto
        upto(x, k) :- walk.reach(x, y), k = range(0, y).
        """)

      prepared = prepared(program)
      inputs = %{"edge" => [[1, 2], [2, 3]]}

      assert prepared.outputs == ["walk.reach", "upto"]
      assert "walk__reach" in Enum.map(prepared.manifest.outputs, & &1.name)

      assert {:ok, %{"walk.reach" => [[1, 2], [1, 3], [2, 3]]}} =
               answer = hosted(prepared, inputs)

      assert answer == Reference.solve(Herbrand.TestCheck.check!(program), inputs)
    end

    # A component that declares its own input and limits its own
    # relations, in a program a range makes lowering flatten.
    @instanced """
    .comp Closure {
      .decl edge(x: number, y: number) mutable
      .input edge
      .decl reach(x: number, y: number)
      .output reach
      .limitsize reach(n=LIMIT)
      reach(x, y) :- edge(x, y).
      reach(x, z) :- reach(x, y), edge(y, z).
      .decl near(x: number, d: min<number>, via: number)
      .output near
      .limitsize near(n=LIMIT)
      near(x, 1, y) :- edge(x, y).
    }
    .init walk = Closure
    .decl upto(x: number, k: number)
    .output upto
    upto(x, k) :- walk.reach(x, y), k = range(0, y).
    """

    defp instanced(limit) do
      program = parse(String.replace(@instanced, "LIMIT", Integer.to_string(limit)))

      # The parser reads no witness column: `via` is marked one here.
      statements =
        Enum.map(program.statements, fn
          %Herbrand.IR.Component{body: body} = component ->
            %{component | body: Enum.map(body, &witnessed/1)}

          other ->
            other
        end)

      %{program | statements: statements}
    end

    defp witnessed(%Herbrand.IR.Relation{name: "near", fields: fields} = relation) do
      fields =
        Enum.map(fields, fn
          %{name: "via", type: type} = field -> %{field | type: {:witness, type}}
          field -> field
        end)

      %{relation | fields: fields}
    end

    defp witnessed(other), do: other

    test "takes an instance's input by the name the program gives it, where lowering flattens it" do
      program = instanced(100)
      prepared = prepared(program)
      inputs = %{"walk.edge" => [[1, 2], [2, 3]]}

      assert prepared.inputs == ["walk.edge"]
      assert {:ok, files} = FlowLog.inputs(prepared, inputs)
      assert Enum.sort(Enum.concat(Map.values(files))) == [["1", "2"], ["2", "3"]]

      assert {:ok, %{"walk.reach" => [[1, 2], [1, 3], [2, 3]]}} =
               answer = hosted(prepared, inputs)

      assert answer == Reference.solve(Herbrand.TestCheck.check!(program), inputs)
    end

    test "names an instance's limit as the program does, where lowering flattens it" do
      program = instanced(1)
      prepared = prepared(program)
      inputs = %{"walk.edge" => [[1, 2], [2, 3]]}

      assert {:limit, %{relation: named}} =
               Reference.solve(Herbrand.TestCheck.check!(program), inputs)

      assert named in ["walk.reach", "walk.near"]
      assert {:limit, %{relation: ^named}} = hosted(prepared, inputs)

      # Whichever relation an engine counted, flat or of a witness
      # relation's values, is read back as the relation the program limits.
      for {counted, written} <- [
            {"walk__reach", "walk.reach"},
            {"walk.reach", "walk.reach"},
            {"walk__near__value", "walk.near"},
            {"upto", "upto"}
          ] do
        stop = {:stopped, %{relation: counted, limit: 1, rows: 2}}

        assert FlowLog.answer(prepared, stop) ==
                 {:limit, %{relation: written, limit: 1, rows: 2}}
      end
    end

    test "reads ids back as the values they stand for" do
      program = Link.link!(Pairs)
      inputs = %{"n" => [[1], [2]], "s" => [["a"]]}

      assert {:ok, %{"made" => made, "one" => [["a", ["a"]]]}} =
               answer = hosted(prepared(program), inputs)

      assert [1, {:circle, 1}] in made
      assert [2, {:square, 2}] in made
      assert answer == Reference.solve(Herbrand.TestCheck.check!(program), inputs)
    end

    test "answers the bound of a list a rule would build past its type's length" do
      program = Link.link!(Bounds.Walk)
      prepared = prepared(program)

      short = %{"n" => [], "edge" => chain(3)}
      assert {:ok, %{"path" => [_ | _]}} = answer = hosted(prepared, short)
      assert answer == Reference.solve(Herbrand.TestCheck.check!(program), short)

      long = %{"n" => [], "edge" => chain(4)}
      assert Reference.solve(Herbrand.TestCheck.check!(program), long) == {:bound, "names"}
      assert hosted(prepared, long) == {:bound, "names"}
    end

    test "answers the bound of a type whose values outgrow its limit" do
      program = Link.link!(Bounds.Trail)
      prepared = prepared(program)
      inputs = %{"n" => [], "edge" => chain(4)}

      # The engine stops at the limit of a relation the lowering made,
      # which is read back as the type.
      assert {:limit, %{relation: "trail__" <> _ = counted, limit: 4}} =
               Reference.solve(Herbrand.TestCheck.check!(prepared.lowered.program), inputs)

      assert Reference.solve(Herbrand.TestCheck.check!(program), inputs) == {:bound, "trail"}
      assert hosted(prepared, inputs) == {:bound, "trail"}

      exceeded = %{relation: counted, limit: 4, rows: 9}
      assert FlowLog.answer(prepared, {:stopped, exceeded}) == {:bound, "trail"}
    end

    test "answers a limit as the reference engine does, of the relation the program limits" do
      program = Link.link!(Bounds.Kept)
      inputs = %{"n" => [[1]], "edge" => []}

      assert {:limit, %{relation: "sized", limit: 1, rows: rows}} =
               Reference.solve(Herbrand.TestCheck.check!(program), inputs)

      assert hosted(prepared(program), inputs) ==
               {:limit, %{relation: "sized", limit: 1, rows: rows}}
    end

    test "hands the host's own error back" do
      assert FlowLog.answer(prepared(parse(@reach)), {:error, :flowlog_timeout}) ==
               {:error, :flowlog_timeout}
    end
  end

  describe "text/1 and typed/2" do
    test "a row and its text are each other's" do
      row = [1, "a b", 0.5, :nan, :infinity]
      assert FlowLog.typed(FlowLog.text(row), ~w[int32 symbol f64 f32 f64]) == row
    end

    test "a term no file holds is refused, with the row it stands in" do
      for row <- [[true], ["a", {:circle, 1}], [[1, 2]], [nil]] do
        error = assert_raise ArgumentError, fn -> FlowLog.text(row) end
        assert error.message =~ inspect(row)
      end
    end

    # The reference engine refuses such a row of an input (`:bad_input`),
    # and a file of it would hold what the host's writer made of the byte.
    test "a string that is not UTF-8 is refused, with the row it stands in" do
      for row <- [[<<0xFF>>], [1, "a" <> <<0xC3>>]] do
        error = assert_raise ArgumentError, fn -> FlowLog.text(row) end
        assert error.message =~ "UTF-8"
        assert error.message =~ inspect(row)
      end

      assert FlowLog.text(["ünï", <<0x10FFFF::utf8>>]) == ["ünï", <<0x10FFFF::utf8>>]
    end

    test "a row an engine did not write for the columns is refused" do
      for {row, columns} <- [
            {["a"], ~w[symbol int32]},
            {["a", "1", "2"], ~w[symbol int32]},
            {["true"], ~w[bool]},
            {["1.5"], ~w[int32]},
            {["one"], ~w[f32]}
          ] do
        error = assert_raise ArgumentError, fn -> FlowLog.typed(row, columns) end
        assert error.message =~ inspect(row)
      end
    end
  end
end
