defmodule Argus.Extractor.ParamFlowTest do
  use ExUnit.Case, async: true

  alias Argus.Test.Facts, as: TestFacts

  alias Argus.Extractors.ParamFlow

  alias Argus.Test.Fixtures.ParamFlow.Shapes
  alias Argus.Test.Fixtures.Taint

  setup_all do
    {:ok, facts} = Argus.Pipeline.extract([Shapes], extractors: [ParamFlow])
    facts = TestFacts.decode(facts)

    {:ok, taint} =
      Argus.Pipeline.extract(
        [
          Taint.GuardAllowlist,
          Taint.BodyAllowlist,
          Taint.Allow,
          Taint.ParamAllowlist,
          Taint.SameLine,
          Taint.SameLineMixed,
          Taint.HofElement,
          Taint.FlowLiveView
        ],
        extractors: [ParamFlow]
      )

    taint = TestFacts.decode(taint)

    %{facts: facts, taint: taint}
  end

  defp derived(facts, func_fragment) do
    for [caller, callee, pos, param] <- Map.get(facts, :call_arg_derived, []),
        String.contains?(caller, func_fragment),
        do: {short(callee), String.to_integer(pos), String.to_integer(param)}
  end

  defp sinks(facts, func_fragment) do
    for [_id, func, pos, param] <- Map.get(facts, :sink_arg_derived, []),
        String.contains?(func, func_fragment),
        do: {String.to_integer(pos), String.to_integer(param)}
  end

  defp short(callee), do: callee |> String.split(":") |> List.last()

  test "a trim renumbers the frame slot by slot, without mixing the slots", %{facts: facts} do
    assert {"atom_to_list/1", 0, 1} in derived(facts, "trimmed/3")
    assert {"binary_to_list/1", 0, 2} in derived(facts, "trimmed/3")
    refute {"atom_to_list/1", 0, 2} in derived(facts, "trimmed/3")
    refute {"binary_to_list/1", 0, 1} in derived(facts, "trimmed/3")
  end

  test "a binary built from the parameter reaches the sink", %{facts: facts} do
    assert sinks(facts, "concat/1") == [{0, 0}]
  end

  test "a parameter carried around a receive loop reaches the sink after it", %{facts: facts} do
    assert sinks(facts, "looped/1") == [{0, 0}]
  end

  test "a binary pattern in the head reaches the sink", %{facts: facts} do
    assert sinks(facts, "bin/1") == [{0, 0}]
  end

  test "head destructuring of a map reaches the sink", %{facts: facts} do
    assert sinks(facts, "head/2") == [{0, 0}]
  end

  test "a later clause is not blind to its own parameters", %{facts: facts} do
    assert sinks(facts, "second/3") == [{0, 1}]
  end

  test "a decoder hands the request through; Map.get keeps it", %{facts: facts} do
    assert sinks(facts, "decoded/1") == [{0, 0}]
  end

  # :maps.get(Key, Map): the result is the map's data, not the key's.
  test "a direct :maps.get hands its map through, not its key", %{facts: facts} do
    assert sinks(facts, "direct_get/1") == [{0, 0}]
    assert sinks(facts, "keyed/2") == []
  end

  test "a value loaded by an unknown callee is fresh", %{facts: facts} do
    assert sinks(facts, "loaded/1") == []
    assert {"load/1", 0, 0} in derived(facts, "loaded/1")
  end

  test "forwarding records which parameter feeds which position", %{facts: facts} do
    assert Enum.sort(derived(facts, "forwarded/2")) == [{"helper/2", 0, 1}, {"helper/2", 1, 0}]
  end

  test "a captured variable is a parameter of the closure", %{facts: facts} do
    rows = derived(facts, "captured/2")

    assert Enum.any?(rows, fn {callee, pos, param} ->
             callee =~ "captured" and pos == 1 and param == 0
           end)
  end

  test "a literal argument derives from nothing", %{facts: facts} do
    assert sinks(facts, "literal/1") == []
  end

  describe "bounded sinks, allowlists and copies" do
    defp bounded(facts, fragment) do
      for [_id, func, pos, bound] <- Map.get(facts, :sink_arg_bounded, []),
          String.contains?(func, fragment),
          do: {String.to_integer(pos), bound}
    end

    test "a value a guard or a literal list holds is bounded at the sink", %{taint: facts} do
      assert {0, {:by_values}} in bounded(facts, "GuardAllowlist:handle_event/3")

      assert [_, _ | _] =
               Enum.filter(
                 bounded(facts, "BodyAllowlist:handle_event/3"),
                 &(&1 == {0, {:by_values}})
               )
    end

    # Elixir 1.20 compiles `x in list` to Enum.__in__/2, the element
    # first; 1.19 to Enum.member?/2, the list first.
    test "a value Enum.__in__/2 finds in a list parameter is bounded by it" do
      {:ok, facts} = Argus.Pipeline.extract([:param_flow_enum_in], extractors: [ParamFlow])
      facts = TestFacts.decode(facts)

      assert bounded(facts, "param_flow_enum_in:safe_to_atom/2") == [{0, {:by_list_param, 1}}]

      assert [
               ":param_flow_enum_in:handle_event/3",
               ":param_flow_enum_in:safe_to_atom/2",
               "1"
             ] in facts.call_arg_allowlist
    end

    test "a value found in a list parameter is bounded by that parameter", %{taint: facts} do
      assert bounded(facts, "Allow:safe_to_atom/2") == [{0, {:by_list_param, 1}}]

      assert [
               "Argus.Test.Fixtures.Taint.ParamAllowlist:handle_event/3",
               "Argus.Test.Fixtures.Taint.Allow:safe_to_atom/2",
               "1"
             ] in facts.call_arg_allowlist
    end

    test "a value made of the request is not bounded", %{taint: facts} do
      assert bounded(facts, "FlowLiveView") == []
    end

    test "a second sink call of the same API on the same line is a copy", %{taint: facts} do
      # SameLineMixed's two calls come from different places: no copy.
      assert [[second, func, first]] = facts.sink_copy
      assert func =~ "SameLine:handle_event/3"
      assert second != first
    end

    test "a closure a higher-order call runs takes the element as its first parameter", %{
      taint: facts
    } do
      assert Enum.any?(facts.call_arg_derived, fn
               [caller, closure, "0", "1"] ->
                 caller =~ "HofElement:handle_event/3" and closure =~ "-handle_event/3-fun-0-"

               _ ->
                 false
             end)
    end
  end

  describe "the application's configuration" do
    setup do
      {:ok, facts} =
        Argus.Pipeline.extract(
          [Argus.Test.Fixtures.ContractConfigOps, Argus.Test.Fixtures.ContractConfigMixed],
          extractors: [ParamFlow]
        )

      facts = TestFacts.decode(facts)

      %{facts: facts}
    end

    test "an environment read is a config origin, carried through calls and returns", %{
      facts: facts
    } do
      assert [
               "Argus.Test.Fixtures.ContractConfigOps:all/0",
               "Argus.Test.Fixtures.ContractConfigOps:normalize_specs/1",
               "0"
             ] in facts.call_arg_config

      # Beside the request's own name, at the sink itself.
      assert [[_id, func, "0"]] = facts.sink_arg_config
      assert func =~ "ContractConfigMixed:operation/1"
      assert {0, 0} in sinks(facts, "ContractConfigMixed:operation/1")
    end
  end

  describe "a shell's arguments past a literal script" do
    setup do
      {:ok, facts} =
        Argus.Pipeline.extract(
          [Argus.Test.Fixtures.CommandDataArgs, Argus.Test.Fixtures.CommandCodeArgs],
          extractors: [ParamFlow]
        )

      facts = TestFacts.decode(facts)

      %{facts: facts}
    end

    # The script a private helper's every caller hands it counts too.
    test "are data where the script quotes them for programs that run none", %{facts: facts} do
      assert facts.command_data_args
             |> Enum.map(fn [_id, func] -> short(func) end)
             |> Enum.sort() == ["alive?/1", "shell/2"]
    end
  end
end
