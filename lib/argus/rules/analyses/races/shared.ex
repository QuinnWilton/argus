defmodule Argus.Rules.Analyses.Races.Shared do
  @moduledoc """
  What every races family asks of the program: the one `RunsConcurrently` instance that
  classifies the processes running a pair and its rivals (each family seeds it with its
  own functions), writes reached after process startup, writes of state processes
  share, and calls that mint a fresh value.
  """

  use Herbrand.Rules

  instance runs = RunsConcurrently

  # A function reached after process startup from callbacks, spawned bodies, requests, or
  # external callers. Init-only writes are assumed ordered before the pair's process
  # starts. Known limit: later-sibling initialization and isolated restarts can overlap
  # the pair but are not modeled here.
  instance writer_walk = Backward[target: func_id], edge: own_stack_edge

  relation writes_after_start(func: func_id)

  rule writes_after_start(g) do
    process_entry(func: c)
    writer_walk.reaches(c, g)
    not startup_callback(c)
  end

  rule writes_after_start(g) do
    runs.outside_caller(c)
    writer_walk.reaches(c, g)
  end

  rule writes_after_start(g) do
    request_entry(func: e)
    writer_walk.reaches(e, g)
  end

  rule writes_after_start(g) do
    runs.spawned(runs: runs)
    writer_walk.reaches(r, g)
    runs = {:function, r}
  end

  @doc """
  Fresh values come from random APIs, unique integers, references, or project wrappers
  returning them.
  """
  relation unique_api(api: func_id), private: true

  facts unique_api: [
          {{:mfa, "System", "unique_integer", 0}},
          {{:mfa, "System", "unique_integer", 1}},
          {{:mfa, ":erlang", "unique_integer", 0}},
          {{:mfa, ":erlang", "unique_integer", 1}},
          {{:mfa, ":erlang", "make_ref", 0}},
          {{:mfa, "Kernel", "make_ref", 0}}
        ]

  relation mints(callee: func_id)

  rule mints(g) do
    impure_call(id: id, category: "random")
    remote_call(id: id, mod: m, func: n, arity: a)
    g = {:mfa, m, n, a}
  end

  rule mints(g) do
    function_def(func: g)
    impure_call(caller: g, category: "random")
  end

  rule mints(g) do
    function_def(func: g)
    impure_call(caller: g, api: api)
    unique_api(api)
  end

  rule mints(g) do
    function_def(func: g)
    returns_depends(g, {:call, g2})
    mints(g2)
  end

  relation shared_write(site: instr_id), inline: true

  rule shared_write(s), do: ets_operation(id: s, kind: "write")
  rule shared_write(s), do: mnesia_operation(id: s, kind: "write")
  rule shared_write(s), do: creating_operation(id: s)
  rule shared_write(s), do: name_release(id: s)

  @doc "A call that answers a fresh reference, monitor or unique integer."
  relation minting_call(mod: module_name, func: symbol, arity: number)

  facts minting_call: [
          {":erlang", "make_ref", 0},
          {":erlang", "monitor", 2},
          {":erlang", "monitor", 3},
          {":erlang", "unique_integer", 0},
          {":erlang", "unique_integer", 1},
          {"System", "unique_integer", 0},
          {"System", "unique_integer", 1}
        ]
end
