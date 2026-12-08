defmodule Herbrand.RelationsTest do
  @moduledoc """
  Relations asked for beside a program's outputs (`relations:`,
  `Herbrand.Elaborated.answering/2`), on the reference engine.

  Asking for a relation is held to the edit it stands in for: the
  written program with `output relation` added, checked and solved as
  any program. That is asked of every conformance case and of generated
  programs, so of every kind of relation the language has: a
  component's instance's, a demanded one, one with a lattice or a
  witness column or a preference, one a binding fills.

  The same relations on FlowLog are in
  `Herbrand.FlowLog.RelationsPropertyTest`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Conformance
  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Link.Origins
  alias Herbrand.Reference
  alias Herbrand.Test.Asked
  alias Herbrand.Test.Generate
  alias Herbrand.Test.GenerateDialect
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Property

  defmodule Edges do
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    input stop(node: symbol)
  end

  defmodule Reach do
    use Herbrand.Rules

    include Herbrand.RelationsTest.Edges

    relation small(node: symbol), inline: true
    relation open(from: symbol, to: symbol)
    relation hidden(from: symbol), private: true
    relation idle(node: symbol)
    relation reaches(from: symbol, to: symbol)
    output reaches

    rule small(n), do: n < "c"

    rule open(f, t) do
      edge(f, t)
      not stop(t)
    end

    rule hidden(f) do
      open(f, _)
      small(f)
    end

    rule idle(n), do: stop(n)
    rule reaches(f, t), do: open(f, t)

    rule reaches(f, t) do
      reaches(f, m)
      open(m, t)
    end

    rule reaches(f, f), do: hidden(f)
  end

  defmodule Walk do
    use Herbrand.Rules

    include Herbrand.RelationsTest.Edges

    component Paths do
      relation step(from: symbol, to: symbol)
      relation path(from: symbol, to: symbol)

      rule path(f, t), do: step(f, t)

      rule path(f, t) do
        path(f, m)
        step(m, t)
      end
    end

    instance walk = Paths, step: edge
    relation ends(node: symbol)
    output ends

    rule ends(t) do
      walk.path(_, t)
      stop(t)
    end
  end

  defmodule Program do
    use Herbrand.Program, entry: Herbrand.RelationsTest.Reach
  end

  @inputs %{edge: [["a", "b"], ["b", "c"], ["c", "d"]], stop: [["d"]]}
  @hidden Herbrand.Link.private_name(Reach, "hidden")

  # What asking is held to: the written program with `relation` declared
  # an output, checked and solved with nothing asked.
  defp declared(program, inputs, relation),
    do: program |> Asked.declared_output(relation) |> solve(inputs)

  # The answer of a solve, or of a check that refuses, as two are
  # compared.
  defp solve(program, inputs, opts \\ []) do
    case Herbrand.solve(program, inputs, opts) do
      {:error, [%Herbrand.Diagnostic{} | _]} -> :refused
      answer -> answer
    end
  end

  # Every outcome of asking a program for all it derives, and for each
  # relation alone, against the program that declares each an output.
  defp held!(program, inputs, shown) do
    with {:ok, elaborated} <- Check.elaborate(program, interface: false),
         {:ok, outputs} <- Herbrand.solve(elaborated, inputs) do
      assert {:ok, all} = Herbrand.solve(program, inputs, relations: :all), shown
      beside = Asked.beside_outputs(elaborated)

      # Asking adds relations to the answer, and moves no output's rows.
      assert Map.take(all, Map.keys(outputs)) == outputs, shown
      assert Enum.sort(Map.keys(all)) == Enum.sort(Map.keys(outputs) ++ beside), shown

      # An elaborated program is asked the same, with no check between.
      assert Herbrand.solve(elaborated, inputs, relations: :all) == {:ok, all}, shown

      for relation <- beside do
        alone = {:ok, Map.take(all, [relation | Map.keys(outputs)])}
        assert declared(program, inputs, relation) == alone, "#{relation}\n#{shown}"
        assert solve(program, inputs, relations: [relation]) == alone, "#{relation}\n#{shown}"
      end

      length(beside)
    else
      # A program with no rows to compare: one the checker refuses, or
      # a solve a limit or a bound stops. Asking for everything an
      # output depends on computes nothing more, and stops there too.
      {:error, diagnostics} when is_list(diagnostics) ->
        0

      stopped ->
        assert Herbrand.solve(program, inputs, relations: :all) == stopped, shown
        0
    end
  end

  describe "every relation an output depends on" do
    test "is answered as the program that declares it an output answers it, case by case" do
      asked =
        for kase <- Conformance.cases(), not match?({:rejected, _code}, kase.expect) do
          held!(Conformance.program(kase), kase.inputs, kase.name)
        end

      # The cases ask for relations: the comparison is of something.
      assert Enum.sum(asked) > length(asked)
    end

    for {name, generator} <- [
          plain: quote(do: Generate.program()),
          featured: quote(do: Generate.featured()),
          values: quote(do: GenerateValues.program()),
          dialect: quote(do: GenerateDialect.program())
        ] do
      property "is answered so in generated programs (#{name})" do
        check all(
                %{program: program, inputs: inputs} <- unquote(generator),
                max_runs: Property.runs(40),
                max_shrinking_steps: Property.shrinks()
              ) do
          held!(program, inputs, Property.show(program, unquote(name)))
        end
      end
    end

    property "an elaborated program, asked for all or not, is one the checker accepts" do
      check all(
              %{program: program} <- one_of([Generate.featured(), GenerateValues.program()]),
              max_runs: Property.runs(40),
              max_shrinking_steps: Property.shrinks()
            ) do
        with {:ok, elaborated} <- Check.elaborate(program, interface: false) do
          for asked <- [elaborated, Elaborated.answering(elaborated, :all)] do
            assert {:ok, _again} = Check.elaborate(Elaborated.linked(asked), interface: false)
          end
        end
      end
    end
  end

  describe "what is asked for" do
    test "`:all` is every relation an output depends on, the inputs it reads among them" do
      assert {:ok, rows} = Herbrand.solve(Reach, @inputs, relations: :all)

      assert rows == %{
               "edge" => [["a", "b"], ["b", "c"], ["c", "d"]],
               "stop" => [["d"]],
               "open" => [["a", "b"], ["b", "c"]],
               @hidden => [["a"], ["b"]],
               "reaches" => [["a", "a"], ["a", "b"], ["a", "c"], ["b", "b"], ["b", "c"]]
             }

      # `idle` is read by no output, and `small` has no rows.
      refute is_map_key(rows, "idle")
      refute is_map_key(rows, "small")
    end

    test "a name is an atom or a string, whatever its case, and the outputs come with it" do
      expected = {:ok, %{"open" => [["a", "b"], ["b", "c"]], "reaches" => reaches()}}

      for names <- [[:open], ["open"], ["OPEN"], [:open, "open", :reaches]] do
        assert Herbrand.solve(Reach, @inputs, relations: names) == expected
      end

      assert Herbrand.solve(Reach, @inputs, relations: []) == {:ok, %{"reaches" => reaches()}}
      assert Herbrand.solve(Reach, @inputs, relations: :outputs) == Herbrand.solve(Reach, @inputs)
    end

    test "a program module, a linked program and an elaborated one are asked alike" do
      {:ok, linked} = Herbrand.Link.trace(Reach)
      {:ok, elaborated} = Herbrand.check(Reach)
      expected = Herbrand.solve(Reach, @inputs, relations: [:open])

      for program <- [Program, linked, linked.program, elaborated] do
        assert Herbrand.solve(program, @inputs, relations: [:open]) == expected
      end

      assert Reference.solve(elaborated, stringly(@inputs), relations: [:open]) == expected

      # The check answers the program a solve is then given.
      assert {:ok, asking} = Herbrand.check(Reach, relations: [:open])
      assert asking == Elaborated.answering(elaborated, [:open])
      assert Herbrand.solve(asking, @inputs) == expected
    end

    test "a relation no output depends on is solved as an output is" do
      assert {:ok, %{"idle" => [["d"]]}} = Herbrand.solve(Reach, @inputs, relations: [:idle])

      # Its inputs are then read: the one it needs must be given.
      assert {:error, %Reference.Error{kind: :missing_input}} =
               Herbrand.solve(Reach, Map.delete(@inputs, :stop), relations: [:idle])
    end

    test "a relation of an instance and a private one are named as the program names them" do
      assert {:ok, rows} = Herbrand.solve(Walk, @inputs, relations: ["walk.path", "walk.step"])
      assert rows["walk.step"] == @inputs.edge
      assert ["a", "d"] in rows["walk.path"]
      assert rows["ends"] == [["d"]]

      assert {:ok, %{@hidden => [["a"], ["b"]]}} =
               Herbrand.solve(Reach, @inputs, relations: [@hidden])
    end

    test "an added output is written where its relation is declared" do
      {:ok, elaborated} = Herbrand.check(Reach)
      asking = Elaborated.answering(elaborated, [:open])

      assert %IR.Output{relation: "open"} = List.last(asking.program.statements)
      at = length(asking.program.statements) - 1

      declared =
        Enum.find_index(asking.program.statements, &match?(%IR.Relation{name: "open"}, &1))

      assert %{module: Reach} = place = Origins.place(asking.origins, [at])
      assert place == Origins.place(asking.origins, [declared])

      # Asked for nothing new, the program is the one it was.
      assert Elaborated.answering(elaborated, [:reaches]) == elaborated
      assert Elaborated.answering(elaborated, :outputs) == elaborated
    end
  end

  describe "what cannot be asked for" do
    test "a name the program does not have, with the nearest it has" do
      assert_raise ArgumentError,
                   "`relations:` names `opne`, which is no relation of the program: " <>
                     "did you mean `open`?",
                   fn -> Herbrand.solve(Reach, @inputs, relations: [:opne]) end

      assert_raise ArgumentError, ~r/names `hidden`.*it is named in full: `#{@hidden}`/, fn ->
        Herbrand.solve(Reach, @inputs, relations: [:hidden])
      end

      assert_raise ArgumentError, ~r/names `path`.*it is named in full: `walk.path`/, fn ->
        Herbrand.solve(Walk, @inputs, relations: ["path"])
      end

      assert_raise ArgumentError,
                   ~r/names `zzzzzzzz`.*its relations are `edge`, `ends`, `stop`, `walk.path`/,
                   fn -> Herbrand.solve(Walk, @inputs, relations: ["zzzzzzzz"]) end
    end

    test "an inline relation, which has no rows" do
      for ask <- [
            fn -> Herbrand.solve(Reach, @inputs, relations: [:small]) end,
            fn -> Herbrand.check(Reach, relations: [:small]) end,
            fn -> Herbrand.FlowLog.prepare(Reach, relations: [:small]) end
          ] do
        assert_raise ArgumentError, ~r/`small` is an inline relation, and has no rows/, ask
      end
    end

    test "what is no name, and no list of them" do
      assert_raise ArgumentError,
                   ~r/names each relation by an atom or a string, and holds 3/,
                   fn ->
                     Herbrand.solve(Reach, @inputs, relations: [3])
                   end

      assert_raise ArgumentError, ~r/takes `:outputs`, `:all` or a list/, fn ->
        Herbrand.check(Reach, relations: :every)
      end

      {:ok, elaborated} = Herbrand.check(Reach)

      assert_raise ArgumentError, ~r/`:relations` takes `:outputs`, `:all` or a list/, fn ->
        Reference.solve(elaborated, stringly(@inputs), relations: :every)
      end
    end

    test "a relation asked for is checked as an output: a rule no output reached is held" do
      program =
        parse("""
        .decl n(x: number) mutable
        .input n
        .decl odd(x: number)
        .decl out(x: number)
        .output out
        out(x) :- n(x).
        odd(x) :- n(x), !odd(x).
        """)

      # No output depends on `odd`, so no solve runs its rule, and the
      # program checks with its negation inside its own recursion.
      assert {:ok, %Elaborated{} = elaborated} = Herbrand.check(program, interface: false)

      # Asked of the elaborated program, which nothing checks again, the
      # rule is the reference engine's to refuse.
      assert {:error, %Reference.Error{kind: :unstratified}} =
               Herbrand.solve(elaborated, %{n: [[1]]}, relations: [:odd])

      assert {:error, diagnostics} = Herbrand.solve(program, %{n: [[1]]}, relations: [:odd])
      assert [%{code: "H0701", notes: notes}] = Enum.filter(diagnostics, &(&1.severity == :error))
      assert List.last(notes) =~ "the relation is asked for (`relations:`)"

      # The same program with the output written is refused the same.
      assert {:error, written} =
               Herbrand.solve(Asked.declared_output(program, "odd"), %{n: [[1]]})

      assert Enum.any?(written, &(&1.code == "H0701" and &1.severity == :error))
    end
  end

  describe "a program prepared for FlowLog" do
    test "declares each relation asked for an output, in its text and its manifest" do
      {:ok, written} = Herbrand.FlowLog.prepare(Walk)
      {:ok, asking} = Herbrand.FlowLog.prepare(Walk, relations: ["walk.path"])

      assert written.outputs == ["ends"]
      assert asking.outputs == ["ends", "walk.path"]
      assert asking.text =~ ".output walk__path"
      refute written.text =~ ".output walk__path"

      assert %{file: "walk.path.csv", columns: ["symbol", "symbol"]} =
               Enum.find(asking.manifest.outputs, &(&1.name == "walk__path"))

      # What an engine writes for it is read back under the name the
      # program declares it with.
      files = %{"walk.path.csv" => [["a", "b"]], "ends.csv" => []}

      assert Herbrand.FlowLog.answer(asking, {:ok, files}) ==
               {:ok, %{"ends" => [], "walk.path" => [["a", "b"]]}}

      # Asked for nothing new, the program is the one written.
      assert Herbrand.FlowLog.prepare(Walk, relations: [:ends]) == {:ok, written}
      assert Herbrand.FlowLog.prepare(Walk, relations: :outputs) == {:ok, written}
    end

    test "is refused for a relation no file of an engine holds" do
      program =
        parse("""
        .decl n(x: number) mutable
        .input n
        .decl big(x: number, t: bool)
        .decl out(x: number)
        .output out
        big(x, True) :- n(x), x > 2.
        big(x, False) :- n(x), x <= 2.
        out(x) :- big(x, True).
        """)

      assert {:ok, _prepared} = Herbrand.FlowLog.prepare(program)

      for relations <- [[:big], :all] do
        assert {:error, [diagnostic]} = Herbrand.FlowLog.prepare(program, relations: relations)
        assert %{code: "H1208", severity: :error, notes: notes} = diagnostic
        assert diagnostic.message == "output relation `big` has a column of type `bool`, `t`"
        assert List.last(notes) =~ "the relation is asked for (`relations:`)"
      end

      # The reference engine holds any column.
      assert {:ok, %{"big" => [[1, false], [3, true]]}} =
               Herbrand.solve(program, %{n: [[1], [3]]}, relations: [:big])
    end

    test "takes no option beside an elaborated program, which is asked as it stands" do
      {:ok, elaborated} = Herbrand.check(Walk)

      assert_raise ArgumentError,
                   ~r/asked for more relations by `Herbrand.Elaborated.answering/,
                   fn ->
                     Herbrand.FlowLog.prepare(elaborated, relations: ["walk.path"])
                   end

      assert elaborated |> Elaborated.answering(["walk.path"]) |> Herbrand.FlowLog.prepare() ==
               Herbrand.FlowLog.prepare(Walk, relations: ["walk.path"])
    end
  end

  defp reaches, do: [["a", "a"], ["a", "b"], ["a", "c"], ["b", "b"], ["b", "c"]]
  defp stringly(inputs), do: Map.new(inputs, fn {name, rows} -> {to_string(name), rows} end)
  defp parse(text), do: Herbrand.Dl.Parser.parse_string!(text).program
end
