defmodule Herbrand.ReferencePropertyTest do
  @moduledoc """
  The reference engine on generated programs (`Herbrand.Test.Generate`):
  every one passes `Herbrand.Check`, the engine's two modes agree on it,
  and the engine agrees with FlowLog's generic engine, which terminates
  on it. The programs read lattice values in their own recursion in the
  ways the checker allows, so this is also the check's soundness held
  by experiment: no program it accepts sets the engines apart.

  FlowLog is held to the same programs where there is an engine
  (`Herbrand.FlowLog.ReferencePropertyTest`, in the engine's host).

  Programs over floats and over union values and lists that hold them
  (`Herbrand.Test.GenerateFloats`) are held to the definition alone: a
  float has one term at its width wherever it stands, an answer does
  not depend on how a host spelled an input's floats or a rule its
  constructors, and the two modes agree.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Reference
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Generate
  alias Herbrand.Test.GenerateFloats
  alias Herbrand.Test.Property

  defp runs(default), do: Property.runs(default)

  test "generated programs read lattice values in their own recursion, by tests too" do
    # The same programs on every run: the choices come from a fixed seed.
    :rand.seed(:exsss, {1, 2, 3})

    programs =
      for _ <- 1..300, do: Generate.build(for(_ <- 1..400, do: :rand.uniform(256) - 1))

    # A variable read from a lattice column of a rule's own group is
    # named `l<n>`.
    lattice? = &match?(%Herbrand.IR.Var{name: "l" <> _}, &1)

    reads = fn pick ->
      Enum.count(programs, fn %{program: program} ->
        Enum.any?(program.statements, fn statement ->
          statement |> rules() |> Enum.any?(pick)
        end)
      end)
    end

    flows =
      reads.(fn rule ->
        Enum.any?(rule.heads, fn head ->
          Enum.any?(head.args, fn
            %Herbrand.IR.BinOp{left: left} -> lattice?.(left)
            arg -> lattice?.(arg)
          end)
        end)
      end)

    tests =
      reads.(fn rule ->
        Enum.any?(rule.body, fn
          %Herbrand.IR.Compare{left: left, right: right} -> lattice?.(left) or lattice?.(right)
          _other -> false
        end)
      end)

    assert flows > 10
    assert tests > 10
  end

  defp rules(%Herbrand.IR.Rule{} = rule), do: [rule]
  defp rules(%Herbrand.IR.Component{body: body}), do: Enum.flat_map(body, &rules/1)
  defp rules(_other), do: []

  property "semi-naive evaluation equals naive evaluation" do
    check all(%{program: program, inputs: inputs} <- Generate.program(), max_runs: runs(100)) do
      semi_naive = Answers.reference(program, inputs, check: false)
      naive = Answers.reference(program, inputs, check: false, mode: :naive)

      assert not match?({:error, _}, semi_naive), Emit.emit(program)
      assert semi_naive == naive, Emit.emit(program)
    end
  end

  describe "floats, and the values that hold them" do
    # An answer's floats are compared as terms: `==` holds the two zeros
    # equal, and one of them is no value the engine may answer.
    defp shown(%{program: program, inputs: inputs}),
      do: inspect({program.statements |> Enum.filter(&is_struct(&1, Herbrand.IR.Rule)), inputs})

    test "each output of the menu checks and solves alone" do
      inputs = %{
        "a" => [[0.0], [-0.0], [0.1], [3.0e38], [-1.0e-30], [:nan]],
        "w" => [[0.1], [-0.0], [:infinity]],
        "given" => [[{:at, -0.0}], [{:at, 0.1}], [{:wide, 0.1}], [{:none}]],
        "listed" => [[[-0.0, 0.1]], [[]]]
      }

      for name <- GenerateFloats.outputs() do
        %{program: program} = GenerateFloats.build([name], inputs)
        assert Enum.filter(Check.diagnostics(program), &Herbrand.Diagnostic.error?/1) == [], name

        assert {:ok, %{^name => _rows}} =
                 Reference.solve(Herbrand.Test.Answers.check!(program), inputs),
               name
      end
    end

    property "a generated program checks, and its two modes agree" do
      check all(%{program: program, inputs: inputs} = made <- GenerateFloats.program()) do
        errors = program |> Check.diagnostics() |> Enum.filter(&Herbrand.Diagnostic.error?/1)
        assert errors == [], shown(made)

        assert {:ok, semi_naive} = Reference.solve(Herbrand.Test.Answers.check!(program), inputs),
               shown(made)

        assert {:ok, naive} =
                 Reference.solve(Herbrand.Test.Answers.check!(program), inputs, mode: :naive)

        assert semi_naive === naive, shown(made)
      end
    end

    property "every float of an answer is the one term of its value at its width" do
      check all(
              %{program: program, inputs: inputs, types: types} = made <- GenerateFloats.program()
            ) do
        assert {:ok, answer} = Reference.solve(Herbrand.Test.Answers.check!(program), inputs)

        for {name, rows} <- answer, row <- rows, {value, type} <- Enum.zip(row, types[name]) do
          assert GenerateFloats.held?(value, type), "#{name}: #{inspect(row)} of #{shown(made)}"
        end
      end
    end

    property "an answer does not depend on how an input's floats are spelled" do
      check all(%{program: program, inputs: inputs} = made <- GenerateFloats.program()) do
        assert Reference.solve(Herbrand.Test.Answers.check!(program), inputs) ===
                 Reference.solve(
                   Herbrand.Test.Answers.check!(program),
                   GenerateFloats.normal(inputs)
                 ),
               shown(made)
      end
    end

    property "an answer does not depend on the case a term spells its constructor in" do
      check all(%{program: program, inputs: inputs} = made <- GenerateFloats.program()) do
        assert Reference.solve(Herbrand.Test.Answers.check!(program), inputs) ===
                 Reference.solve(
                   Herbrand.Test.Answers.check!(GenerateFloats.respelled(program)),
                   inputs
                 ),
               shown(made)
      end
    end
  end
end
