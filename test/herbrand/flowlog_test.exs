defmodule Herbrand.FlowLogTest.Pairs do
  @moduledoc false
  use Herbrand.Rules

  type names :: list(symbol)
  type shape :: circle(r: number) | square(side: number)

  relation n(x: number), mode: :mutable
  input n
  relation s(x: symbol), mode: :mutable
  input s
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

  relation wears(who: symbol, shape: shape), mode: :mutable
  input wears
  relation round(who: symbol)
  output round

  rule round(who), do: wears(who, {:circle, _})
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

  alias Herbrand.Conformance.Bounds
  alias Herbrand.FlowLog
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.FlowLogTest.Pairs
  alias Herbrand.FlowLogTest.Wears
  alias Herbrand.Link
  alias Herbrand.Reference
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

  defp prepared(program, opts \\ []) do
    assert {:ok, %Prepared{} = prepared} =
             FlowLog.prepare(Herbrand.Test.Answers.check!(program), opts)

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

      # An engine that stops at a limit writes what it holds, each output
      # with its standing.
      solved =
        case Reference.solve(Herbrand.Test.Answers.check!(prepared.lowered.program), given,
               stopped: :published
             ) do
          {:ok, rows} ->
            {:ok, files.(rows)}

          {:stopped, exceeded, %{standing: standing, rows: rows}} ->
            by_file = Map.new(manifest.outputs, &{&1.file, standing[&1.name]})
            {:stopped, exceeded, %{standing: by_file, files: files.(rows)}}
        end

      FlowLog.answer(prepared, solved)
    end
  end

  # The least salt at which some two of `values` share an id, or none do.
  defp salt(program, type, values, bits, collide?) do
    Enum.find(0..10_000, fn salt ->
      ids = Enum.map(values, &Values.id(&1, Values.type(program, type, salt: salt, bits: bits)))
      (length(Enum.uniq(ids)) < length(ids) or 0 in ids) == collide?
    end)
  end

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
      {:ok, traced} = FlowLog.prepare(Herbrand.Test.Answers.check!(linked))
      {:ok, bare} = FlowLog.prepare(Herbrand.Test.Answers.check!(linked.program))

      # A linked program keeps where each statement was written, and is
      # the same program otherwise.
      assert traced.lowered.origins != nil and bare.lowered.origins == nil
      assert Enum.sort(traced.manifest.inputs) == Enum.sort(bare.manifest.inputs)
      assert Enum.sort(traced.manifest.outputs) == Enum.sort(bare.manifest.outputs)
      assert traced.boundary == bare.boundary

      assert Enum.sort(traced.lowered.program.statements) ==
               Enum.sort(bare.lowered.program.statements)
    end

    test "lowers values with the options it is given, and keeps them" do
      program = Link.link!(Pairs)
      prepared = prepared(program, values: [salt: 7, bits: 12])

      assert %Values.Boundary{salt: 7, bits: 12} = prepared.boundary
      assert prepared.text != prepared(program).text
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

    test "gives a value as its id, with its constructor's rows beside it" do
      program = Link.link!(Wears)
      prepared = prepared(program)
      id = Values.id({:circle, 2}, Values.type(program, "shape"))

      assert {:ok, files} = FlowLog.inputs(prepared, %{"wears" => [["ada", {:circle, 2}]]})
      assert [["ada", Integer.to_string(id)]] in Map.values(files)
      assert [[Integer.to_string(id), "2"]] in Map.values(files)

      assert hosted(prepared, %{"wears" => [["ada", {:circle, 2}], ["bo", {:square, 2}]]}) ==
               {:ok, %{"round" => [["ada"]]}}
    end

    test "answers the bound for a given list past its type's length" do
      prepared = prepared(Link.link!(Bounds.GivenWalk))
      inputs = %{"n" => [], "edge" => [], "from" => [["n9", ~w(a b c d)]]}

      assert Reference.solve(Herbrand.Test.Answers.check!(prepared.program), inputs) ==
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
               Reference.solve(Herbrand.Test.Answers.check!(program), inputs)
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

      assert answer == Reference.solve(Herbrand.Test.Answers.check!(program), inputs)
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

      assert answer == Reference.solve(Herbrand.Test.Answers.check!(program), inputs)
    end

    test "names an instance's limit as the program does, where lowering flattens it" do
      program = instanced(1)
      prepared = prepared(program)
      inputs = %{"walk.edge" => [[1, 2], [2, 3]]}

      assert {:limit, %{relation: named}} =
               Reference.solve(Herbrand.Test.Answers.check!(program), inputs)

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
        # The program holds no value, so nothing of the stop is read.
        assert FlowLog.stop_files(prepared) == []
        stop = {:stopped, %{relation: counted, limit: 1, rows: 2}, %{standing: %{}, files: %{}}}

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
      assert answer == Reference.solve(Herbrand.Test.Answers.check!(program), inputs)
    end

    test "answers a collision, and rows once another salt parts the values" do
      program = Link.link!(Pairs)
      inputs = %{"n" => [[1], [2], [3]], "s" => []}
      circles = for [x] <- inputs["n"], do: {:circle, x}
      squares = for [x] <- inputs["n"], do: {:square, x}

      # Ids of four bits: a salt at which two circles share one, and one
      # at which no two shapes do.
      colliding = salt(program, "shape", circles, 4, true)
      clean = salt(program, "shape", circles ++ squares, 4, false)

      assert hosted(prepared(program, values: [bits: 4, salt: colliding]), inputs) ==
               {:collision, "shape"}

      assert hosted(prepared(program, values: [bits: 4, salt: clean]), inputs) ==
               Reference.solve(Herbrand.Test.Answers.check!(program), inputs)
    end

    test "answers a collision of a list's cell with the empty list" do
      program = Link.link!(Pairs)

      empty =
        Enum.find(0..10_000, fn salt ->
          Values.id(["a"], Values.type(program, "names", salt: salt, bits: 3)) == 0
        end)

      assert hosted(prepared(program, values: [bits: 3, salt: empty]), %{
               "n" => [],
               "s" => [["a"]]
             }) ==
               {:collision, "names"}
    end

    test "answers the bound of a list a rule would build past its type's length" do
      program = Link.link!(Bounds.Walk)
      prepared = prepared(program)

      short = %{"n" => [], "edge" => chain(3)}
      assert {:ok, %{"path" => [_ | _]}} = answer = hosted(prepared, short)
      assert answer == Reference.solve(Herbrand.Test.Answers.check!(program), short)

      long = %{"n" => [], "edge" => chain(4)}
      assert Reference.solve(Herbrand.Test.Answers.check!(program), long) == {:bound, "names"}
      assert hosted(prepared, long) == {:bound, "names"}
    end

    test "answers the bound of a type whose values outgrow its limit" do
      program = Link.link!(Bounds.Trail)
      prepared = prepared(program)
      inputs = %{"n" => [], "edge" => chain(4)}

      # The engine stops at the limit of a relation the lowering made,
      # which is read back as the type.
      assert {:limit, %{relation: "trail__" <> _ = counted, limit: 4}} =
               Reference.solve(Herbrand.Test.Answers.check!(prepared.lowered.program), inputs)

      # The program holds values as ids, so the stop alone does not say
      # the definition passed the bound: the collisions the engine wrote
      # as it stopped do, and here there are none.
      assert Reference.solve(Herbrand.Test.Answers.check!(program), inputs) == {:bound, "trail"}
      assert hosted(prepared, inputs) == {:bound, "trail"}

      [collisions] = FlowLog.stop_files(prepared)
      exceeded = %{relation: counted, limit: 4, rows: 9}
      stop = &{:stopped, exceeded, %{standing: %{collisions => &1}, files: %{collisions => &2}}}

      assert FlowLog.answer(prepared, stop.(:prefix, [])) == {:bound, "trail"}
      assert FlowLog.answer(prepared, stop.(:prefix, [["trail"]])) == {:collision, "trail"}
      assert FlowLog.answer(prepared, stop.(:withheld, [])) == {:provisional, {:bound, "trail"}}
    end

    test "answers a limit as the reference engine does, of the relation the program limits" do
      program = Link.link!(Bounds.Kept)
      inputs = %{"n" => [[1]], "edge" => []}

      assert {:limit, %{relation: "sized", limit: 1, rows: rows}} =
               Reference.solve(Herbrand.Test.Answers.check!(program), inputs)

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
