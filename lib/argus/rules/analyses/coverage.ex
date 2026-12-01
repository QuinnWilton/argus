defmodule Argus.Rules.Analyses.Coverage do
  @moduledoc """
  Extraction coverage and precision gaps. Active `imprecision` rows record fallbacks
  and skipped facts; this analysis enables tracing automatically. Passive queries
  detect unresolved details in existing Layer-2 facts. Outputs contain raw events and
  shape counts; consumers build category histograms.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.ProcessStatem

  # Raw imprecision events
  #
  # Pass events through without aggregation so consumers can group by category, function,
  # or relation.

  relation imprecision_event(
             category: symbol,
             func: func_id,
             relation: symbol,
             reason: imprecision_reason
           )

  output imprecision_event

  rule imprecision_event(category: c, func: f, relation: r, reason: why) do
    imprecision(category: c, func: f, relation: r, reason: why)
  end

  # The relations stage 0 derives record theirs beside them.
  rule imprecision_event(category: c, func: f, relation: r, reason: why) do
    call_imprecision(category: c, func: f, relation: r, reason: why)
  end

  # Coverage gaps. Each detection rule identifies a recognized shape the extractor could
  # not resolve; its coverage_ relation exposes the report.

  # ── A supervisor with no known children ─────────────────────────────

  relation coverage_supervisor_no_children(supervisor: module_name)
  output coverage_supervisor_no_children

  @doc """
  A recognized supervisor has no extracted children, typically because it builds its
  child list dynamically or uses an unsupported spec shape.
  """
  relation supervisor_without_known_children(supervisor: module_name)

  rule supervisor_without_known_children(sup) do
    recognised_supervisor(sup)
    not has_known_child({:mod, sup})
  end

  rule coverage_supervisor_no_children(sup), do: supervisor_without_known_children(sup)

  @doc "The supervision extractor recorded a strategy for `sup`."
  relation recognised_supervisor(supervisor: module_name), inline: true

  rule recognised_supervisor(sup), do: supervisor(mod: sup)

  @doc """
  An extracted child of sup: static (supervisor_child), dynamic (dynamic_child), or
  added through start_child (added_child).
  """
  relation has_known_child(supervisor: module)

  rule has_known_child({:mod, sup}), do: supervisor_child(supervisor: sup)
  rule has_known_child(sup), do: dynamic_child(supervisor: sup)
  rule has_known_child(sup), do: added_child(supervisor: sup)

  # ── A GenServer with no known traffic ───────────────────────────────

  relation coverage_genserver_isolated(mod: module_name)
  output coverage_genserver_isolated

  @doc """
  A GenServer module no call or cast Argus resolved reaches, and no
  supervisor starts: nothing talks to it, or call-site resolution missed
  how.
  """
  relation genserver_without_known_traffic(mod: module_name)

  rule genserver_without_known_traffic(mod) do
    behaves_as(mod, "GenServer")
    not receives_known_traffic({:mod, mod})
    not started_by_supervisor(mod)
  end

  rule coverage_genserver_isolated(mod), do: genserver_without_known_traffic(mod)

  @doc """
  A sync_call or async_cast names the module as its target, or a call
  points-to follows reaches a process of the module's.
  """
  relation receives_known_traffic(mod: module)

  rule receives_known_traffic(mod), do: sync_call(callee_mod: mod)
  rule receives_known_traffic(mod), do: async_cast(callee_mod: mod)
  rule receives_known_traffic(mod), do: reached_by_pid(mod)

  @doc """
  Traffic with a dynamic extractor target that points-to analysis resolves through a
  started or looked-up PID.
  """
  relation reached_by_pid(mod: module)

  rule reached_by_pid(m) do
    call_target(process: p)
    server_process(p, m)
  end

  @doc """
  A statically, dynamically, or explicitly added supervised child is reachable even
  without visible callers.
  """
  relation started_by_supervisor(mod: module_name)

  rule started_by_supervisor(mod), do: supervisor_child(child_mod: mod)
  rule started_by_supervisor(mod), do: dynamic_child(child_mod: mod)
  rule started_by_supervisor(mod), do: added_child(child_mod: mod)

  # ── A named table with no known use ─────────────────────────────────

  relation coverage_ets_unused(name: symbol)
  output coverage_ets_unused

  @doc """
  A table has a literal creation name but no identified accesses by name or reference.
  This can indicate unresolved reference-based access.
  """
  relation named_table_without_known_use(name: symbol)

  rule named_table_without_known_use(name) do
    makes_named_table(name)
    not used_by_name(name)
    not maker_uses_ets(name)
  end

  rule coverage_ets_unused(name), do: named_table_without_known_use(name)

  @doc """
  Table creation with a literal name. Exclude "dynamic", which denotes an unknown name
  and must not join unrelated tables.
  """
  relation makes_named_table(name: symbol)

  rule makes_named_table(name) do
    ets_new(name: name)
    name != "dynamic"
  end

  @doc "An ETS operation names the table."
  relation used_by_name(name: symbol)

  rule used_by_name(name), do: ets_operation(table_ref: name)

  @doc """
  A module creating the named table also performs ETS operations, possibly through
  unresolved references. Treat these as evidence that a name-only join may be missing
  accesses.
  """
  relation maker_uses_ets(name: symbol)

  rule maker_uses_ets(name) do
    ets_new(func: create_func, name: name)
    name != "dynamic"
    function_def(func: create_func, mod: mod)
    ets_operation(func: op_func)
    function_def(func: op_func, mod: mod)
  end

  # ── A registered name with no known traffic ─────────────────────────

  relation coverage_named_process_unreachable(name: symbol, mod: module_name)
  output coverage_named_process_unreachable

  @doc "A literally named process has no resolved calls or casts, either by name or PID."
  relation named_process_without_known_traffic(name: symbol, mod: module_name)

  rule named_process_without_known_traffic(name, mod) do
    registers_literal_name(mod, name)
    not name_receives_known_traffic({:mod, name})
  end

  rule coverage_named_process_unreachable(name, mod) do
    named_process_without_known_traffic(name, mod)
  end

  @doc """
  A process of `mod` is registered under `name`. "dynamic" names can't
  be meaningfully joined with callers, so reporting them unreached would
  be vacuous.
  """
  relation registers_literal_name(mod: module_name, name: symbol)

  rule registers_literal_name(mod, name) do
    named_process(mod, name)
    name != "dynamic"
  end

  @doc """
  Traffic reaches the registered name directly or through a PID resolved by points-to
  analysis.
  """
  relation name_receives_known_traffic(name: module)

  rule name_receives_known_traffic(name), do: sync_call(callee_mod: name)
  rule name_receives_known_traffic(name), do: async_cast(callee_mod: name)

  rule name_receives_known_traffic({:mod, name}) do
    name_reached_by_pid(spelled)
    module_named(spelled, name)
  end

  @doc """
  Traffic to the process registered under the name, through a pid rather
  than the name itself.
  """
  relation name_reached_by_pid(name: symbol)

  rule name_reached_by_pid(n) do
    call_target(process: p)
    named_pid(n, p)
  end
end
