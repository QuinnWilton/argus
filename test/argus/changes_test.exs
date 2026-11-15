defmodule Argus.ChangesTest do
  @moduledoc """
  The changes report (`Argus.Changes`, `mix argus.changes`): what a
  plan's digest is of, and what a difference between two states says.
  The report itself asserts nothing about argus's programs.
  """

  use ExUnit.Case, async: true

  alias Argus.Changes

  describe "a plan's digest" do
    test "is of its value, not of the order of its keys" do
      one = :json.decode(~s({"a": [1, {"x": "s", "y": null}], "b": 2.5}))
      same = :json.decode(~s({"b": 2.5, "a": [1, {"y": null, "x": "s"}]}))
      other = :json.decode(~s({"b": 2.5, "a": [1, {"y": null, "x": "t"}]}))

      assert Changes.digest(one) == Changes.digest(same)
      assert Changes.digest(one) != Changes.digest(other)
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

    test "is not of the order its inputs and outputs are declared in" do
      # `a` is collection 11, `b` 22; 33 is a relation of facts; `x` is 44, `y` 55.
      one = prepared(["a", "b"], [11, 33, 22], [0, 2], ["x", "y"], [44, 55], [0, 1])
      moved = prepared(["b", "a"], [22, 11, 33], [0, 1], ["y", "x"], [55, 44], [0, 1])
      assert Changes.digest(one) == Changes.digest(moved)

      # The host's order alone, and the plan's alone.
      assert Changes.digest(one) ==
               Changes.digest(
                 prepared(["b", "a"], [11, 33, 22], [2, 0], ["x", "y"], [44, 55], [0, 1])
               )

      assert Changes.digest(one) ==
               Changes.digest(
                 prepared(["a", "b"], [33, 22, 11], [2, 1], ["x", "y"], [55, 44], [1, 0])
               )
    end

    test "is of which collection each input and output is" do
      one = prepared(["a", "b"], [11, 33, 22], [0, 2], ["x", "y"], [44, 55], [0, 1])

      # `a` and `b` given each other's collection, and `x` and `y` likewise.
      crossed_in = prepared(["a", "b"], [11, 33, 22], [2, 0], ["x", "y"], [44, 55], [0, 1])
      crossed_out = prepared(["a", "b"], [11, 33, 22], [0, 2], ["x", "y"], [44, 55], [1, 0])
      # An input read into the relation of facts.
      astray = prepared(["a", "b"], [11, 33, 22], [0, 1], ["x", "y"], [44, 55], [0, 1])
      # Another relation altogether.
      other = prepared(["a", "b"], [11, 33, 23], [0, 2], ["x", "y"], [44, 55], [0, 1])

      for different <- [crossed_in, crossed_out, astray, other] do
        assert Changes.digest(one) != Changes.digest(different)
      end
    end

    test "refuses a plan whose positions do not fit its lists" do
      assert_raise KeyError, fn ->
        Changes.digest(prepared(["a"], [11], [1], ["x"], [44], [0]))
      end
    end
  end

  describe "a difference" do
    defp program(plan, inputs, outputs),
      do: %{plan: plan, inputs: Map.new(inputs), outputs: Map.new(outputs)}

    test "of a state with itself is empty, and says so" do
      state = %{"analyses/a.dl" => program("p", [{"r", ["symbol"]}], [{"out", ["number"]}])}

      assert Changes.diff(state, state) == []
      assert Changes.render([]) == "no program moved\n"
    end

    test "names a program only one side holds" do
      program = program("p", [], [])

      assert Changes.diff(%{"gone.dl" => program}, %{"new.dl" => program}) ==
               [{:removed, "gone.dl"}, {:added, "new.dl"}]
    end

    test "says which of a program's plan, inputs and outputs moved" do
      base = %{
        "a.dl" =>
          program("p", [{"kept", ["symbol"]}, {"lost", ["symbol"]}], [{"out", ["symbol"]}]),
        "same.dl" => program("q", [], [])
      }

      current = %{
        "a.dl" =>
          program("p2", [{"kept", ["symbol"]}, {"gained", ["number"]}], [
            {"out", ["symbol", "number"]}
          ]),
        "same.dl" => program("q", [], [])
      }

      assert [{:moved, "a.dl", moved}] = Changes.diff(base, current)
      assert moved.plan

      assert moved.inputs == [
               {:added, "gained", ["number"]},
               {:removed, "lost", ["symbol"]}
             ]

      assert moved.outputs == [{:reshaped, "out", ["symbol"], ["symbol", "number"]}]

      text = Changes.render(Changes.diff(base, current))
      assert text =~ "a.dl: plan, inputs, outputs moved"
      assert text =~ "+ reads gained"
      assert text =~ "- reads lost"
      assert text =~ "out: (symbol) -> (symbol, number)"
      refute text =~ "same.dl"
    end

    test "leaves the plan out of what moved when only a relation did" do
      base = %{"a.dl" => program("p", [], [])}
      current = %{"a.dl" => program("p", [{"r", ["symbol"]}], [])}

      assert [{:moved, "a.dl", %{plan: false}}] = Changes.diff(base, current)
      assert Changes.render(Changes.diff(base, current)) =~ "a.dl: inputs moved"
    end
  end
end
