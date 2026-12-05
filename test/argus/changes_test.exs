defmodule Argus.ChangesTest do
  @moduledoc """
  The changes report (`Argus.Changes`, `mix argus.changes`): what a
  plan's digest is of (what the program computes, and not the order its
  statements are declared in), and what a difference between two states
  says.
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

  describe "a plan's digest, of what its strata hold" do
    # A step of the engine's: a map of `input` under the fingerprint
    # `output`, keeping the rows that `pred` says.
    defp map_step(input, output, pred \\ "any"),
      do: %{"Map" => %{"input" => input, "output" => output, "preds" => [pred]}}

    defp join_step(left, right, output),
      do: %{"Join" => %{"left" => left, "right" => right, "output" => output, "preds" => []}}

    defp head(relation, parts),
      do: %{"relation" => relation, "earlier" => false, "lattice" => :null, "parts" => parts}

    defp stratum(prelude, heads, recursion \\ :null),
      do: %{"prelude" => prelude, "heads" => heads, "recursion" => recursion}

    # A prepared program of one input (collection 1) and one output
    # (collection 9), with these strata, facts and labels.
    defp planned(strata, facts, labels \\ %{}) do
      io = fn name -> %{"name" => name, "file" => name <> ".facts", "columns" => ["symbol"]} end

      %{
        "inputs" => [io.("a")],
        "outputs" => [io.("x")],
        "input_index" => [0],
        "output_order" => [0],
        "plan" => %{
          "inputs" => [%{"relation" => 1, "facts" => []}, %{"relation" => 2, "facts" => facts}],
          "outputs" => [%{"relation" => 9}],
          "strata" => strata,
          "limits" => [],
          "labels" => labels
        }
      }
    end

    # Two arrangements of the inputs (101 and 102), their join (103), and
    # the output's two parts: the join and a filter of the first input (104).
    defp two_strata(names \\ %{}) do
      n = &Map.get(names, &1, &1)

      [
        stratum(
          [map_step(1, n.(101)), map_step(2, n.(102)), join_step(n.(101), n.(102), n.(103))],
          [head(8, [n.(103)])]
        ),
        stratum([map_step(1, n.(104), "some")], [head(9, [n.(104), 8])])
      ]
    end

    test "is not of the order of a stratum's steps, a head's parts, the strata or the facts" do
      [first, second] = two_strata()
      one = Changes.digest(planned([first, second], [["a"], ["b"]]))

      steps_moved = %{first | "prelude" => Enum.reverse(first["prelude"])}
      assert Changes.digest(planned([steps_moved, second], [["a"], ["b"]])) == one

      parts_moved = %{second | "heads" => [head(9, [8, 104])]}
      assert Changes.digest(planned([first, parts_moved], [["a"], ["b"]])) == one

      assert Changes.digest(planned([second, first], [["a"], ["b"]])) == one
      assert Changes.digest(planned([first, second], [["b"], ["a"]])) == one
    end

    test "is not of the fingerprint a computed collection is known by" do
      one = Changes.digest(planned(two_strata(), [], %{"101" => "σ(a)", "1" => "a"}))
      renamed = two_strata(%{101 => 201, 103 => 203, 104 => 204})

      assert Changes.digest(planned(renamed, [], %{"201" => "σ(a)", "1" => "a"})) == one
    end

    test "is of each step, of what it reads, of each head's parts and of the facts" do
      [first, second] = two_strata()
      one = Changes.digest(planned([first, second], [["a"]]))

      # A step that keeps other rows.
      filtered = stratum([map_step(1, 104, "others")], second["heads"])
      # A step that reads the other input.
      reads_other = stratum([map_step(2, 104, "some")], second["heads"])
      # The join with its sides the other way about.
      [left, right, _join] = first["prelude"]
      crossed = %{first | "prelude" => [left, right, join_step(102, 101, 103)]}
      # A part the output no longer has, and a step written twice.
      part_lost = %{second | "heads" => [head(9, [104])]}
      twice = %{second | "prelude" => second["prelude"] ++ [map_step(1, 105, "some")]}
      # A relation bound in a loop, not once.
      looped = %{
        first
        | "recursion" => %{"enter" => [], "feedback" => [8], "leave" => [8], "body" => []}
      }

      for strata <- [
            [first, filtered],
            [first, reads_other],
            [crossed, second],
            [first, part_lost],
            [first, twice],
            [looped, second]
          ] do
        assert Changes.digest(planned(strata, [["a"]])) != one
      end

      assert Changes.digest(planned([first, second], [["b"]])) != one
      # The name of a relation, which a label holds.
      assert Changes.digest(planned([first, second], [["a"]], %{"1" => "a"})) !=
               Changes.digest(planned([first, second], [["a"]], %{"1" => "b"}))
    end
  end

  describe "a program's plan, as FlowLog plans it" do
    @describetag :flowlog
    @describetag :tmp_dir

    @declarations [
      ".decl edge(x: symbol, y: symbol) mutable\n.input edge",
      ".decl node(x: symbol) mutable\n.input node",
      ".decl blocked(x: symbol) mutable\n.input blocked",
      ".decl kind(k: symbol)",
      ".decl reach(x: symbol, y: symbol)",
      ".decl far(x: symbol, y: symbol)",
      ".decl lonely(x: symbol)\n.output lonely",
      ".decl open(x: symbol, y: symbol)\n.output open",
      ".decl hub(x: symbol)\n.output hub"
    ]

    @rules [
      ~s|kind("a").|,
      ~s|kind("b").|,
      "reach(x, y) :- edge(x, y).",
      "reach(x, z) :- reach(x, y), edge(y, z).",
      "far(x, z) :- reach(x, y), reach(y, z), x != z.",
      "lonely(x) :- node(x), !reach(x, _).",
      "lonely(x) :- node(x), blocked(x).",
      "open(x, y) :- far(x, y), !blocked(x).",
      "open(x, y) :- reach(x, y), !blocked(y), kind(x).",
      "hub(x) :- reach(x, y), reach(x, z), y != z.",
      "hub(x) :- far(x, _), kind(x)."
    ]

    setup do
      {:ok, toolchain} = Argus.FlowLog.toolchain()
      %{tool: Argus.FlowLog.Toolchain.tool(toolchain)}
    end

    defp digest(%{tool: tool, tmp_dir: dir}, statements) do
      name = "p#{System.unique_integer([:positive])}"
      path = Path.join(dir, name <> ".dl")
      File.write!(path, Enum.join(statements, "\n") <> "\n")
      assert {:ok, plan} = Changes.plan(tool, path, Path.join(dir, name <> ".plan"))
      Changes.digest(plan)
    end

    # The same lists in other orders: each list backwards, each turned by
    # some places, and the rules written the other way from the middle.
    defp turned(list, by), do: Enum.drop(list, by) ++ Enum.take(list, by)

    test "does not move when its statements are declared in another order", context do
      written = digest(context, @declarations ++ @rules)

      for {declarations, rules} <- [
            {@declarations, Enum.reverse(@rules)},
            {Enum.reverse(@declarations), @rules},
            {turned(@declarations, 4), turned(@rules, 5)},
            {turned(Enum.reverse(@declarations), 2), turned(Enum.reverse(@rules), 7)}
          ] do
        assert digest(context, declarations ++ rules) == written
      end

      # A rule beside its relation's declaration, as a module split into files has it.
      mixed = Enum.reverse(@rules) ++ Enum.reverse(@declarations)
      assert digest(context, mixed) == written
    end

    test "moves when a rule, or a fact, says something else", context do
      written = digest(context, @declarations ++ @rules)

      changed = fn from, to ->
        assert from in @rules
        Enum.map(@rules, &if(&1 == from, do: to, else: &1))
      end

      for rules <- [
            # A filter dropped, a join on the other column, a negation lost, a fact changed.
            changed.(
              "far(x, z) :- reach(x, y), reach(y, z), x != z.",
              "far(x, z) :- reach(x, y), reach(y, z)."
            ),
            changed.(
              "hub(x) :- reach(x, y), reach(x, z), y != z.",
              "hub(x) :- reach(y, x), reach(z, x), y != z."
            ),
            changed.("open(x, y) :- far(x, y), !blocked(x).", "open(x, y) :- far(x, y)."),
            changed.(~s|kind("b").|, ~s|kind("c").|),
            # A rule more, and a rule fewer.
            @rules ++ ["hub(x) :- blocked(x)."],
            @rules -- ["lonely(x) :- node(x), blocked(x)."]
          ] do
        assert digest(context, @declarations ++ rules) != written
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
