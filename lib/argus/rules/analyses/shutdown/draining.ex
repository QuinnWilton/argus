defmodule Argus.Rules.Analyses.Shutdown.Draining do
  @moduledoc """
  Broadway draining that re-enables fetching

  Since Broadway 1.1, demand continues during draining. Clearing the poll-reference
  field can satisfy the fetcher's nil guard and restart fetching before shutdown.
  Report when prepare_for_draining/1 resets a field tested by handle_demand's
  same-module reach, with no other updated literal field acting as a drain guard. Timer
  cancellation is not required: clearing the field alone can enable fetching.
  """

  use Herbrand.Rules

  relation drain_keeps_fetching(mod: module_name, drain: func_id, gate: func_id, key: symbol)
  output drain_keeps_fetching

  @doc """
  Broadway drain clears the field used by fetch, but fetch checks no drain flag.
  Subsequent demand can restart fetching.
  """
  relation fetch_during_drain(mod: module_name, drain: func_id, gate: func_id, key: symbol),
    private: true

  rule fetch_during_drain(mod: mod, drain: drain, gate: gate, key: key) do
    prepares_for_draining(mod, drain)
    clears_field(drain, key)
    fetches_while_nil(mod, gate, key)
    not fetch_takes_drain_flag(mod, drain)
  end

  @doc "`drain` is the Broadway producer's prepare_for_draining/1."
  relation prepares_for_draining(mod: module_name, drain: func_id), private: true

  rule prepares_for_draining(mod, drain) do
    behaves_as(mod, "Broadway.Producer")
    function_def(func: drain, mod: mod, name: "prepare_for_draining", arity: 1)
  end

  @doc """
  The drain returns a state with `key` reset to nil (field_reset,
  `Argus.Rules.Clientlib.Vocabulary`): the value the fetch's clause asks for.
  """
  relation clears_field(drain: func_id, key: symbol), private: true, inline: true

  rule clears_field(drain, key), do: field_reset(func: drain, key: key, value: "nil")

  @doc """
  `gate`, which handle_demand/2 reaches in the module, tests `key`
  against nil (field_nil_test): the fetch runs while the field is nil.
  """
  relation fetches_while_nil(mod: module_name, gate: func_id, key: symbol), private: true

  rule fetches_while_nil(mod, gate, key) do
    demand_reaches(mod, gate)
    field_nil_test(gate, key)
  end

  @doc """
  A function reached by handle_demand/2 checks a literal-valued field set by drain,
  such as draining: true.
  """
  relation fetch_takes_drain_flag(mod: module_name, drain: func_id), private: true

  rule fetch_takes_drain_flag(mod, drain) do
    prepares_for_draining(mod, drain)
    sets_to_literal(drain, key)
    demand_reaches(mod, g)
    field_value_test(func: g, key: key)
  end

  @doc "The drain returns a state with `key` set to a literal other than nil."
  relation sets_to_literal(drain: func_id, key: symbol), private: true

  rule sets_to_literal(drain, key) do
    returned_update(func: drain, key: key, value: v)
    v != "nil"
    v != "dynamic"
  end

  @doc """
  handle_demand/2 of the producer `mod` reaches `func` in the module, in
  its process.
  """
  relation demand_reaches(mod: module_name, func: func_id), private: true

  rule demand_reaches(mod, func) do
    callback_function(mod, "handle_demand", h)
    demand_reach.reaches(h, func)
  end

  instance demand_reach = Forward[root: func_id], edge: same_module_own_stack_edge

  rule demand_reach.root(f, f) do
    behaves_as(m, "Broadway.Producer")
    callback_function(m, "handle_demand", f)
  end

  rule drain_keeps_fetching(mod: mod, drain: drain, gate: gate, key: key) do
    fetch_during_drain(mod: mod, drain: drain, gate: gate, key: key)
  end
end
