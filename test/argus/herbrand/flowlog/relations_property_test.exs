defmodule Herbrand.FlowLog.RelationsPropertyTest do
  @moduledoc """
  Relations asked for beside a program's outputs (`relations:`), on
  FlowLog's generic engine: the engine answers every relation it is
  asked for as the reference engine does, on the conformance cases and
  on generated programs, and says which it cannot write.

  What needs no engine of this is in `Herbrand.RelationsTest`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Conformance
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Asked
  alias Herbrand.Test.Engines
  alias Herbrand.Test.Generate
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.Property

  @moduletag :flowlog
  @moduletag :tmp_dir

  # Each run starts an engine of its own (`Herbrand.FlowLog.ReferencePropertyTest`).
  @flowlog_timeout 600_000 +
                     500 * String.to_integer(System.get_env("HERBRAND_PROPERTY_RUNS", "0"))

  # The relations `:all` asks the program for that an engine's file
  # holds, or `nil` for a program the checker refuses.
  defp asked(program) do
    with {:ok, elaborated} <- Check.elaborate(program, interface: false) do
      Enum.filter(Asked.beside_outputs(elaborated), &Asked.held?(elaborated, &1))
    else
      {:error, _diagnostics} -> nil
    end
  end

  # Both engines asked for the same relations, by name.
  defp agree!(program, inputs, shown) do
    if asked = asked(program) do
      reference = Answers.reference(program, inputs, relations: asked)
      flowlog = Engines.flowlog(program, inputs, relations: asked, timeout: 30_000)

      assert reference == flowlog,
             """
             #{shown}
             asked: #{inspect(asked)}
             inputs: #{inspect(inputs, limit: :infinity)}
             reference: #{inspect(reference, limit: :infinity)}
             flowlog: #{inspect(flowlog, limit: :infinity)}
             """

      with {:ok, rows} <- flowlog,
           do: for(relation <- asked, do: assert(is_map_key(rows, relation)))

      length(asked)
    else
      0
    end
  end

  @tag timeout: @flowlog_timeout
  test "the engines agree on every relation asked for, case by case" do
    pinned = Herbrand.Test.FlowLogPins.generic()

    asked =
      for kase <- Conformance.cases(),
          not match?({:rejected, _code}, kase.expect),
          # A case the engine is pinned on is one it answers otherwise.
          not is_map_key(pinned, kase.name),
          # A refusal of the inputs is worded by each engine.
          not match?({:refused, _kind}, kase.expect) do
        agree!(Conformance.program(kase), kase.inputs, kase.name)
      end

    assert Enum.sum(asked) > length(asked)
  end

  for {name, generator} <- [
        plain: quote(do: Generate.program()),
        featured: quote(do: Generate.featured()),
        values: quote(do: GenerateValues.program())
      ] do
    @tag timeout: @flowlog_timeout
    property "the engines agree on every relation asked for (#{name})" do
      check all(
              %{program: program, inputs: inputs} <- unquote(generator),
              max_runs: Property.runs(30),
              max_shrinking_steps: Property.shrinks()
            ) do
        agree!(program, inputs, Property.show(program, unquote(name)))
      end
    end
  end

  describe "what an engine is given" do
    @program """
    .decl edge(x: symbol, y: symbol) mutable
    .input edge
    .decl step(x: symbol, y: symbol)
    .decl flagged(x: symbol, far: bool)
    .decl reach(x: symbol, y: symbol)
    .output reach
    step(x, y) :- edge(x, y).
    flagged(x, True) :- step(x, _), x > "a".
    flagged(x, False) :- step(x, _), x <= "a".
    reach(x, y) :- step(x, y), flagged(x, _).
    reach(x, z) :- reach(x, y), step(y, z).
    """

    @inputs %{"edge" => [["a", "b"], ["b", "c"]]}

    setup do
      %{program: Answers.parse(@program)}
    end

    test "the relations asked for are outputs of another text", %{program: program} do
      {:ok, written} = Herbrand.FlowLog.prepare(program)
      {:ok, asking} = Herbrand.FlowLog.prepare(program, relations: [:step])

      assert written.outputs == ["reach"]
      assert asking.outputs == ["reach", "step"]
      assert asking.text == written.text <> ".output step\n"
      assert Enum.map(asking.manifest.outputs, & &1.file) == ["step.csv", "reach.csv"]

      assert Argus.FlowLog.solve(asking, @inputs, engine: :generic, progress: false) ==
               Herbrand.solve(program, @inputs, relations: [:step])

      # Asked for nothing new, the program is the one written.
      assert Herbrand.FlowLog.prepare(program, relations: [:reach]) == {:ok, written}
      assert Herbrand.FlowLog.prepare(program, relations: :outputs) == {:ok, written}
    end

    test "a relation no file holds is refused where the program is prepared", ctx do
      for relations <- [[:flagged], :all] do
        assert {:error, diagnostics} = Herbrand.FlowLog.prepare(ctx.program, relations: relations)
        assert [%{code: "H1208", message: message, notes: notes}] = diagnostics
        assert message == "output relation `flagged` has a column of type `bool`, `far`"
        assert List.last(notes) =~ "the relation is asked for (`relations:`)"
      end

      # The reference engine holds any column.
      assert {:ok, %{"flagged" => [["a", false], ["b", true]]}} =
               Herbrand.solve(ctx.program, @inputs, relations: [:flagged])

      # argus checks a program for itself, and its engine says so.
      assert {:error, {:flowlog_program, _path, refusal}} =
               Argus.FlowLog.solve(ctx.program, @inputs,
                 relations: [:flagged],
                 engine: :generic,
                 progress: false
               )

      assert refusal =~ "output relation `flagged` column `far` has type `bool`"
    end

    test "argus passes the option through, and takes none beside a prepared program", ctx do
      expected = Herbrand.solve(ctx.program, @inputs, relations: [:step])
      {:ok, elaborated} = Herbrand.check(ctx.program)

      for program <- [ctx.program, elaborated] do
        assert Argus.FlowLog.solve(program, @inputs,
                 relations: [:step],
                 engine: :generic,
                 progress: false
               ) == expected
      end

      {:ok, prepared} = Herbrand.FlowLog.prepare(ctx.program)

      assert_raise ArgumentError, ~r/`relations:` asks a program for more outputs before/, fn ->
        Argus.FlowLog.solve(prepared, @inputs, relations: [:step])
      end

      assert_raise ArgumentError, ~r/is given an elaborated program and the options/, fn ->
        Herbrand.FlowLog.prepare(elaborated, relations: [:step])
      end
    end

    test "a program asked for more runs with no engine built for it", ctx do
      # A text no other test writes, so that no engine was ever built
      # for it: asked for a relation, a program is another program.
      unique = "step#{System.unique_integer([:positive])}"
      program = Answers.parse(String.replace(@program, "step", unique))
      {:ok, asking} = Herbrand.FlowLog.prepare(program, relations: [unique], interface: false)

      path = Path.join(ctx.tmp_dir, "asking.dl")
      File.write!(path, asking.text)

      assert {:ok, %{kind: :generic}} = Argus.FlowLog.engine(path, engine: :auto, progress: false)
    end
  end
end
