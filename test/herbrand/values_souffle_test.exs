defmodule Herbrand.ValuesSouffleTest do
  @moduledoc """
  Union values and lists held to Soufflé, which holds them natively.

  `fixtures/values_spike/spike.dl` is three groups of rules in the
  shapes the Nx tensor package writes them, in Soufflé's dialect, and
  `Herbrand.Test.SpikeRules` is the same rules as a rule module.
  The fixture's archive holds nine random inputs and the rows Soufflé
  2.5 answers for each (`Herbrand.Test.SouffleFixtures`). The reference
  engine on the module as written answers the same rows on every input.

  Where `souffle` is installed, Soufflé is run again over the same
  inputs and held to the saved rows (`@tag :souffle`). Where there is a
  FlowLog engine, it is held to the saved rows on the module lowered
  (`Herbrand.FlowLog.ValuesSouffleTest`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Answers
  alias Herbrand.Test.SouffleFixtures, as: Fixtures
  alias Herbrand.Test.SpikeRules, as: Rules

  setup_all do
    dir = Path.join(System.tmp_dir!(), "herbrand-spike-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(dir) end)
    Fixtures.extract_spike!(dir)

    %{fixture: dir, program: Herbrand.Link.link!(Rules)}
  end

  for n <- Fixtures.spike_inputs() do
    test "the reference engine answers Soufflé's rows as the rules are written, on input #{n}",
         %{fixture: dir, program: program} do
      n = unquote(n)
      inputs = Fixtures.inputs(program, Path.join(dir, "in#{n}"))
      assert Fixtures.spike_differences(dir, n, Answers.reference(program, inputs)) == []
    end
  end

  @tag :souffle
  @tag :tmp_dir
  test "Soufflé answers the saved rows", %{fixture: dir, tmp_dir: tmp} do
    program = Path.join(Fixtures.dir(:values_spike), "spike.dl")

    for n <- Fixtures.spike_inputs() do
      out = Path.join(tmp, "souffle#{n}")
      File.mkdir_p!(out)

      {_output, 0} =
        System.cmd("souffle", ["-F", Path.join(dir, "in#{n}"), "-D", out, program],
          stderr_to_stdout: true
        )

      assert Fixtures.saved(out) == Fixtures.saved(Path.join(dir, "souffle#{n}")),
             "Soufflé's rows differ from the saved ones on input #{n}"
    end
  end
end
