defmodule Herbrand.PlanPinsTest do
  @moduledoc """
  Every program argus ships is the dataflow it was pinned as.

  FlowLog's plan of a program is what the program runs as: it does not
  move when a rule is spelled another way (a variable renamed, a body
  reordered within what the planner normalizes, a comment added, the
  text written by a different emitter), and it moves when a rule means
  something else. `test/herbrand/plan_pins.exs` holds one digest of it
  for each program, so a change to how the rules are written or emitted
  is held to the plans recorded before it.

  ## Recording

  A change that means to move a plan (a rule edited, a relation added)
  and an upgrade of FlowLog that plans differently both need the pins
  recorded again:

      HERBRAND_RECORD_PLANS=1 mix test test/herbrand/plan_pins_test.exs

  The diff of the pins file names the programs that moved: review it as
  the list of programs whose rows may have.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Plan

  @stages ~w[stage0 points_to points_to_selective points_to_field_insensitive values values_unknown]

  # The entry points: every analysis's program and the stages'.
  defp programs(root) do
    analyses = root |> Path.join("analyses/*.dl") |> Path.wildcard()
    stages = Enum.map(@stages, &Path.join(root, &1 <> ".dl"))
    for path <- analyses ++ stages, do: Path.relative_to(path, root)
  end

  @tag :flowlog
  @tag :tmp_dir
  test "FlowLog plans every program as pinned", %{tmp_dir: dir} do
    {:ok, toolchain} = Argus.FlowLog.toolchain()
    tool = Argus.FlowLog.Toolchain.tool(toolchain)
    root = Path.expand(Argus.Dl.root())
    planned = Plan.digests(tool, root, programs(root), dir)

    if System.get_env("HERBRAND_RECORD_PLANS") == "1" do
      File.write!(Plan.pins_file(), Plan.render(planned))
    end

    pins = Plan.pins()
    assert Enum.sort(Map.keys(planned)) == Enum.sort(Map.keys(pins))
    assert for({program, digest} <- planned, pins[program] != digest, do: program) == []
  end

  test "a plan's digest is of its value, not of the order of its keys" do
    one = :json.decode(~s({"a": [1, {"x": "s", "y": null}], "b": 2.5}))
    same = :json.decode(~s({"b": 2.5, "a": [1, {"y": null, "x": "s"}]}))
    other = :json.decode(~s({"b": 2.5, "a": [1, {"y": null, "x": "t"}]}))

    assert Plan.digest(one) == Plan.digest(same)
    assert Plan.digest(one) != Plan.digest(other)
  end
end
