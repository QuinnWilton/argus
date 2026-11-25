defmodule Argus.Rules.Analyses.Shutdown.PermanentChildren do
  @moduledoc "══ A permanent child that stops itself ═════════════════════════════"

  use Herbrand.Rules

  @doc """
  Permanent children stopping normally

  A permanent child restarts even after :normal or :shutdown, potentially undoing
  intentional drain-and-stop behavior. Check literal stop reasons only; emit per stop
  site and deduplicate by supervisor and child.
  """
  relation permanent_child_stops_normally(
             supervisor: module_name,
             child: module_name,
             reason: symbol,
             site: instr_id,
             supervisor_site: where
           )

  output permanent_child_stops_normally

  @doc """
  A permanent child stops itself with :normal or :shutdown, and its
  supervisor starts it straight back.
  """
  relation normal_stop_of_permanent_child(
             supervisor: module_name,
             child: module_name,
             reason: symbol,
             stop: instr_id
           ),
           private: true

  rule normal_stop_of_permanent_child(supervisor: sup, child: child, reason: reason, stop: stop) do
    restarts_always(sup, child)
    stops_itself(child, stop, reason)
    normal_reason(reason)
  end

  @doc """
  sup restarts `child` whatever its exit reason: it runs under :permanent
  (restart_policy: its spec's, or a shorthand's own child_spec/1's).
  """
  relation restarts_always(supervisor: module_name, child: module_name), private: true

  rule restarts_always(sup, child) do
    supervisor(mod: sup)
    restart_policy({:mod, sup}, child, "permanent")
  end

  @doc """
  A runtime callback returns a literal stop reason. Exclude terminate returns and init
  failures: the latter never create a child for supervision to restart.
  """
  relation stops_itself(child: module_name, stop: instr_id, reason: symbol), private: true

  rule stops_itself(child, stop, reason) do
    function_def(func: func, mod: child, name: name)
    name != "terminate"
    not init_function(child, func)
    callback_stop_reason(stop, func, reason)
  end

  @doc "A reason a process stops with to go away for good."
  relation normal_reason(reason: symbol), private: true

  facts normal_reason: [{":normal"}, {":shutdown"}]

  # A supervisor with no site of its own is not reported.
  rule permanent_child_stops_normally(
         supervisor: sup,
         child: child,
         reason: reason,
         site: site,
         supervisor_site: sup_site
       ) do
    normal_stop_of_permanent_child(supervisor: sup, child: child, reason: reason, stop: site)
    supervisor_site(sup, sup_site)
  end
end
