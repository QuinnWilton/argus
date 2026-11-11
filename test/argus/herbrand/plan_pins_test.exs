defmodule Herbrand.PlanPinsTest do
  @moduledoc """
  Every program argus ships is the dataflow it was pinned as.

  FlowLog's plan of a program is what the program runs as: it does not
  move when a rule is spelled another way (a variable renamed, a body
  reordered within what the planner normalizes, a comment added, the
  text written by a different emitter), and it moves when a rule means
  something else. The order a program declares its inputs and outputs
  in is in the plan and decides no row, so a pin is taken with them in
  a fixed order (`Herbrand.Test.Plan.ordered/1`). `test/argus/herbrand/plan_pins.exs` holds one digest of it
  for each program, so a change to how the rules are written or emitted
  is held to the plans recorded before it.

  ## Recording

  A change that means to move a plan (a rule edited, a relation added)
  and an upgrade of FlowLog that plans differently both need the pins
  recorded again:

      HERBRAND_RECORD_PLANS=1 mix test test/argus/herbrand/plan_pins_test.exs

  The diff of the pins file names the programs that moved: review it as
  the list of programs whose rows may have.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Test.Plan

  # The entry points: every analysis's program and the stages'.
  defp programs, do: Enum.map(Argus.Rules.entries(), &Argus.Rules.path/1)

  @tag :flowlog
  @tag :tmp_dir
  test "FlowLog plans every program as pinned", %{tmp_dir: dir} do
    {:ok, toolchain} = Argus.FlowLog.toolchain()
    tool = Argus.FlowLog.Toolchain.tool(toolchain)
    root = Path.expand(Argus.Dl.root())
    planned = Plan.digests(tool, root, programs(), dir)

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

  # A prepared program as the engine keeps it, cut down: two inputs the
  # host gives, one relation of facts alone between them, two outputs.
  defp prepared(inputs, planned_inputs, input_index, outputs, planned_outputs, output_order) do
    io = fn name -> %{"name" => name, "file" => name <> ".facts", "columns" => ["symbol"]} end

    %{
      "inputs" => Enum.map(inputs, io),
      "outputs" => Enum.map(outputs, io),
      "input_index" => input_index,
      "output_order" => output_order,
      "plan" => %{
        "inputs" => Enum.map(planned_inputs, &%{"relation" => &1, "facts" => []}),
        "outputs" => Enum.map(planned_outputs, &%{"relation" => &1}),
        "strata" => [],
        "limits" => [],
        "labels" => %{}
      }
    }
  end

  test "a plan's digest is not of the order its inputs and outputs are declared in" do
    # `a` is collection 11, `b` 22; 33 is a relation of facts; `x` is 44, `y` 55.
    one = prepared(["a", "b"], [11, 33, 22], [0, 2], ["x", "y"], [44, 55], [0, 1])
    moved = prepared(["b", "a"], [22, 11, 33], [0, 1], ["y", "x"], [55, 44], [0, 1])
    assert Plan.digest(one) == Plan.digest(moved)

    # The host's order alone, and the plan's alone.
    assert Plan.digest(one) ==
             Plan.digest(prepared(["b", "a"], [11, 33, 22], [2, 0], ["x", "y"], [44, 55], [0, 1]))

    assert Plan.digest(one) ==
             Plan.digest(prepared(["a", "b"], [33, 22, 11], [2, 1], ["x", "y"], [55, 44], [1, 0]))
  end

  test "a plan's digest is of which collection each input and output is" do
    one = prepared(["a", "b"], [11, 33, 22], [0, 2], ["x", "y"], [44, 55], [0, 1])

    # `a` and `b` given each other's collection, and `x` and `y` likewise.
    crossed_in = prepared(["a", "b"], [11, 33, 22], [2, 0], ["x", "y"], [44, 55], [0, 1])
    crossed_out = prepared(["a", "b"], [11, 33, 22], [0, 2], ["x", "y"], [44, 55], [1, 0])
    # An input read into the relation of facts.
    astray = prepared(["a", "b"], [11, 33, 22], [0, 1], ["x", "y"], [44, 55], [0, 1])
    # Another relation altogether.
    other = prepared(["a", "b"], [11, 33, 23], [0, 2], ["x", "y"], [44, 55], [0, 1])

    for different <- [crossed_in, crossed_out, astray, other] do
      assert Plan.digest(one) != Plan.digest(different)
    end
  end

  test "a plan whose positions do not fit its lists is refused" do
    assert_raise KeyError, fn ->
      Plan.digest(prepared(["a"], [11], [1], ["x"], [44], [0]))
    end
  end
end
