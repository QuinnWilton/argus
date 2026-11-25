defmodule Argus.DlComponentsTest do
  @moduledoc """
  The reachability components in `Argus.Rules.Clientlib.Reach`, run over a
  hand-written call graph: each walk follows the edge its instance names,
  and each named edge is what its name says.

      a -> b -> c -> sink        (b -> c is a closure a spawn runs: call_edge
                                  holds every closure_def, as stage 0
                                  derives it)
      e -> k -> sink             (e -> k is a closure that runs in e's process)
      r -> c                     (a fun reference r hands a call: it runs in r's process)
      other -> c                 (`other` lives in module N; the rest in M)

  A walk's nodes are functions, so each node is one by its name, of no
  argument (`mfa("M", "a", 0)`), and the tests read the names.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  defmodule Rules do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Types

    input call_edge(caller: func_id, callee: func_id)
    input runs_elsewhere(func: func_id, callee: func_id)
    input function_def(func: func_id, mod: symbol)

    include Argus.Rules.Clientlib.Reach

    # The named edges as runs_elsewhere.dl writes them, over this
    # program's own relations.
    relation own_stack_edge(func: func_id, callee: func_id), inline: true

    rule own_stack_edge(f, g) do
      call_edge(f, g)
      not runs_elsewhere(f, g)
    end

    relation same_module_edge(func: func_id, callee: func_id), inline: true

    rule same_module_edge(f, g) do
      call_edge(f, g)
      function_def(func: f, mod: m)
      function_def(func: g, mod: m)
    end

    instance call = Backward[target: symbol]
    rule call.edge(f, g), do: call_edge(f, g)
    rule call.seed(f, "x"), do: call_edge(f, {:mfa, "M", "sink", 0})

    instance same = Backward[target: symbol]
    rule same.edge(f, g), do: own_stack_edge(f, g)
    rule same.seed(f, "x"), do: call_edge(f, {:mfa, "M", "sink", 0})

    instance intra = Backward[target: symbol]
    rule intra.edge(f, g), do: same_module_edge(f, g)
    fact intra.seed({:mfa, "M", "c", 0}, "c")

    instance call_set = BackwardSet
    rule call_set.edge(f, g), do: call_edge(f, g)
    rule call_set.seed(f), do: call_edge(f, {:mfa, "M", "sink", 0})

    instance forward = Forward[root: symbol]
    rule forward.edge(f, g), do: call_edge(f, g)
    fact forward.root("a", {:mfa, "M", "a", 0})

    instance forward_intra = Forward[root: symbol]
    rule forward_intra.edge(f, g), do: same_module_edge(f, g)
    fact forward_intra.root("a", {:mfa, "M", "a", 0})

    instance forward_set = ForwardSet
    rule forward_set.edge(f, g), do: call_edge(f, g)
    fact forward_set.root({:mfa, "M", "a", 0})

    instance forward_same = Forward[root: symbol]
    rule forward_same.edge(f, g), do: own_stack_edge(f, g)
    fact forward_same.root("a", {:mfa, "M", "a", 0})

    relation cut(func: func_id, callee: func_id)
    fact cut({:mfa, "M", "k", 0}, {:mfa, "M", "sink", 0})

    instance forward_cut = Forward[root: symbol]

    rule forward_cut.edge(f, g) do
      own_stack_edge(f, g)
      not cut(f, g)
    end

    fact forward_cut.root("e", {:mfa, "M", "e", 0})

    instance bounded = Bounded[root: symbol]
    rule bounded.edge(f, g), do: call_edge(f, g)
    fact bounded.root("a", {:mfa, "M", "a", 0})
    fact bounded.limit(1)

    instance bounded_back = Bounded[root: symbol]
    rule bounded_back.edge(g, f), do: call_edge(f, g)
    fact bounded_back.root("c", {:mfa, "M", "c", 0})
    fact bounded_back.limit(1)

    relation out(kind: symbol, f: func_id)
    output out
    rule out("call", f), do: call.reaches(f, "x")
    rule out("same", f), do: same.reaches(f, "x")
    rule out("intra", f), do: intra.reaches(f, "c")
    rule out("call_set", f), do: call_set.reaches(f)
    rule out("forward", f), do: forward.reaches("a", f)
    rule out("forward_intra", f), do: forward_intra.reaches("a", f)
    rule out("forward_set", f), do: forward_set.reaches(f)
    rule out("forward_same", f), do: forward_same.reaches("a", f)
    rule out("forward_cut", f), do: forward_cut.reaches("e", f)
    rule out("bounded", f), do: bounded.reaches("a", f)
    rule out("bounded_back", f), do: bounded_back.reaches("c", f)
  end

  @inputs %{
    "call_edge" => [
      ["a", "b"],
      ["b", "c"],
      ["c", "sink"],
      ["k", "sink"],
      ["e", "k"],
      ["other", "c"],
      ["r", "c"]
    ],
    "runs_elsewhere" => [["b", "c"]],
    "function_def" => Enum.map(~w(a b c sink k e r), &[&1, "M"]) ++ [["other", "N"]]
  }

  # A name's function, as a rule spells one.
  defp function("other"), do: {:mfa, "N", "other", 0}
  defp function(name), do: {:mfa, "M", name, 0}

  setup_all do
    inputs = %{
      "call_edge" => for([f, g] <- @inputs["call_edge"], do: [function(f), function(g)]),
      "runs_elsewhere" =>
        for([f, g] <- @inputs["runs_elsewhere"], do: [function(f), function(g)]),
      "function_def" => for([f, mod] <- @inputs["function_def"], do: [function(f), mod])
    }

    {:ok, %{"out" => rows}} = Argus.FlowLog.solve(Herbrand.Link.link!(Rules), inputs)

    {:ok,
     out:
       rows
       |> Enum.group_by(&hd/1, fn [_kind, {:mfa, _mod, name, 0}] -> name end)
       |> Map.new(fn {k, v} -> {k, Enum.sort(v)} end)}
  end

  test "backward walks differ only in the edge they follow", %{out: out} do
    # Callers of sink: c and k directly, b, other and r through c, a
    # through b, e through k.
    assert out["call"] == ~w(a b c e k other r)
    # The edge into what the spawn runs, b -> c, is not followed, so a and
    # b drop out; e's closure k and r's fun reference run in their own
    # process.
    assert out["same"] == ~w(c e k other r)
    # `other` reaches c but from another module.
    assert out["intra"] == ~w(a b c r)
    assert out["call_set"] == ~w(a b c e k other r)
  end

  test "forward walks follow their edge from the root", %{out: out} do
    assert out["forward"] == ~w(a b c sink)
    assert out["forward_intra"] == ~w(a b c sink)
    assert out["forward_set"] == ~w(a b c sink)
    # The edge into what the spawn runs, b -> c, is not followed.
    assert out["forward_same"] == ~w(a b)
    # e's closure k runs in e's process; the instance cuts k -> sink.
    assert out["forward_cut"] == ~w(e k)
    # One hop past the root, and one hop back from it over the edge
    # turned round.
    assert out["bounded"] == ~w(a b)
    assert out["bounded_back"] == ~w(b c other r)
  end
end
