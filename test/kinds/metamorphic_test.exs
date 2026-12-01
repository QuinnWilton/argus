alias Argus.Test.Metamorphic
alias Argus.Test.Metamorphic.Relations

exceptions = Path.expand("metamorphic_exceptions.exs", __DIR__)
regressions = Path.expand("metamorphic_regressions.exs", __DIR__)

# One module a relation, so the relations run beside each other: each
# solves the whole of the kinds fixtures, rewritten, once.
for relation <- Relations.all() do
  defmodule Module.concat(Argus.Kinds.MetamorphicTest, Macro.camelize("#{relation.name}")) do
    @moduledoc """
    A metamorphic relation over the kinds fixtures
    (`Argus.Test.Metamorphic.Relations`): the fixtures' program and a
    rewriting of it are reported alike, by kind and place. It names no
    finding. The modules it is known not to hold of are listed, with
    the reason, in `test/kinds/metamorphic_exceptions.exs`, and each
    must still differ.
    """

    use ExUnit.Case, async: true
    @moduletag :flowlog
    if tag = relation[:tagged], do: @moduletag(tag)

    @external_resource exceptions
    @exceptions Metamorphic.read_exceptions(exceptions)
    @relation relation.name

    test relation.says do
      Relations.check!(@relation, @exceptions)
    end
  end
end

defmodule Argus.Kinds.MetamorphicTest.Chain do
  @moduledoc """
  The rewritings that hold alone, applied one after another to one
  fixture family: any chain of them is reported as the family is. The
  knobs of a failure (the family and the chain) are what reproduces it,
  and are kept in `test/kinds/metamorphic_regressions.exs`. A module one
  of a chain's rewritings is listed as not holding of
  (`test/kinds/metamorphic_exceptions.exs`) is left out of that chain:
  the rewriting's own test holds that it still differs.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Test.Runs

  @moduletag :flowlog

  @external_resource regressions
  @regressions_file regressions
  @regressions Metamorphic.read_regressions(regressions)

  @external_resource exceptions
  @exceptions Metamorphic.read_exceptions(exceptions)

  test "the knobs earlier runs failed on" do
    for knobs <- @regressions, do: Relations.check_knobs!(knobs, @exceptions)
  end

  property "a family under any chain of the rewritings that hold is reported as it is alone" do
    check all(
            knobs <- Relations.knobs(),
            max_runs: Runs.property_runs(),
            max_shrinking_steps: Runs.shrinking_steps()
          ) do
      try do
        Relations.check_knobs!(knobs, @exceptions)
      rescue
        error in ExUnit.AssertionError ->
          # The last failure a shrink reaches is the one reported, so
          # the last one recorded is the one to keep.
          if System.get_env("ARGUS_RECORD_REGRESSIONS") in ["1", "true"],
            do: Process.put(:failing_knobs, knobs)

          reraise error, __STACKTRACE__
      end
    end
  after
    case Process.get(:failing_knobs) do
      nil -> :ok
      knobs -> Metamorphic.record_regression(@regressions_file, knobs)
    end
  end
end
