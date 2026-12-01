defmodule Argus.Rules.Analyses.Structure do
  @moduledoc """
  Structural defects independent of process dependencies: incorrect supervisor child
  types, restarting ConsumerSupervisor templates, duplicate registered names, and
  global registration without a resolver.
  """

  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Otp
  include Argus.Rules.Clientlib.Tooling

  # A finding in code only developers' tools or tests run steps down a
  # level (Argus.Rules.Clientlib.Tooling, Argus.Findings.Tooling).
  output tooling

  # Supervisors registered as workers
  #
  # Supervisor children need supervisor type and an infinite shutdown allowance. A finite
  # worker shutdown can interrupt their child cleanup and leave grandchildren running.

  relation supervisor_registered_as_worker(
             supervisor: module_name,
             child: module_name,
             position: number
           )

  output supervisor_registered_as_worker

  # A supervisor's child spec says in so many words that its child is a
  # worker, and the child is itself a supervisor.
  rule supervisor_registered_as_worker(sup, child, position) do
    spec_says_worker(sup, position, child)
    is_supervisor(child)
  end

  # For shorthand children, inspect the module's child_spec type. A supervisor module can
  # override child_spec with a map lacking type and thereby default to worker.

  @doc """
  A supervisor's own child_spec/1 leaves its type to the worker default,
  and a supervisor starts it by that spec.
  """
  relation own_spec_registered_as_worker(
             child: module_name,
             supervisor: module,
             via: func_or_none
           )

  output own_spec_registered_as_worker

  rule own_spec_registered_as_worker(child, sup, via) do
    is_supervisor(child)
    started_by_own_spec(child: child, supervisor: sup, via: via, at: at)
    own_spec_says_worker(child, sup, at)
  end

  @doc """
  The module declares the Supervisor behaviour (behaves_as, so Erlang's
  -behaviour(supervisor) counts), or DynamicSupervisor's, which is a
  behaviour of its own.
  """
  relation is_supervisor(mod: module_name), inline: true

  rule is_supervisor(mod), do: behaves_as(mod, "Supervisor")
  rule is_supervisor(mod), do: behaves_as(mod, "DynamicSupervisor")

  @doc """
  Require an explicit worker spec, including a map's default worker type. Shorthand
  forms defer to Module.child_spec/1, so the extractor's provisional worker value is
  insufficient. Also exclude custom starts in the supervisor's own module: its
  behaviour does not establish what those functions start.
  """
  relation spec_says_worker(supervisor: module_name, position: number, child: module_name)

  rule spec_says_worker(sup, position, child) do
    supervisor_child(supervisor: sup, position: position, child_mod: child, type: "worker")
    supervisor_child_form(sup, position, "explicit")
    child != sup
  end

  @doc """
  Require every resolved child_spec type for the supplied arguments to be worker.
  Conflicting supervisor values or unreadable types suppress the finding.
  """
  relation own_spec_says_worker(child: module_name, supervisor: module, at: start_place)

  rule own_spec_says_worker(child, sup, at) do
    own_field(supervisor: sup, child: child, at: at, field: "type", value: "worker")
    not own_field(supervisor: sup, child: child, at: at, field: "type", value: "supervisor")
    not own_field(supervisor: sup, child: child, at: at, field: "type", value: "dynamic")
  end

  @doc """
  A shorthand static or dynamic start using the child's child_spec. `at` is the
  start; `via` is the function that makes a dynamic start, and none for one a child
  list names. Exclude the parent's own module spec.
  """
  relation started_by_own_spec(
             child: module_name,
             supervisor: module,
             via: func_or_none,
             at: start_place
           )

  rule started_by_own_spec(
         child: child,
         supervisor: {:mod, sup},
         via: {:none},
         at: {:listed, position}
       ) do
    supervisor_child(supervisor: sup, position: position, child_mod: child)
    supervisor_child_form(sup, position, "shorthand")
    child != sup
  end

  rule started_by_own_spec(
         child: child,
         supervisor: sup,
         via: {:function, via},
         at: {:started_by, via}
       ) do
    dynamic_child(sup, child, via)
  end

  @doc """
  ConsumerSupervisor templates

  Permanent templates restart children after successful normal completion, consuming
  demand and restart intensity. Event workers should use temporary or transient restart
  policy.
  """
  relation consumer_supervisor_permanent_child(
             supervisor: module_name,
             child: module_name,
             supervisor_site: where
           )

  output consumer_supervisor_permanent_child

  @doc """
  A ConsumerSupervisor uses a permanent child template, causing completed event workers
  to restart immediately.
  """
  relation permanent_consumer_template(supervisor: module_name, child: module_name)

  rule permanent_consumer_template(sup, child) do
    is_consumer_supervisor(sup)
    restart_policy({:mod, sup}, child, "permanent")
  end

  @doc "The module declares the ConsumerSupervisor behaviour."
  relation is_consumer_supervisor(mod: module_name), inline: true

  rule is_consumer_supervisor(mod), do: behaves_as(mod, "ConsumerSupervisor")

  rule consumer_supervisor_permanent_child(sup, child, sup_site) do
    permanent_consumer_template(sup, child)
    supervisor_site(sup, sup_site)
  end

  # ══ Names ═══════════════════════════════════════════════════════════

  # ── Duplicate process names ──────────────────────────────────────

  @doc """
  Same name registered by two different modules. One row per pair of
  registration sites — finding builders dedupe on (name, mod1, mod2).
  """
  relation duplicate_process_name(
             name: symbol,
             mod1: module_name,
             mod2: module_name,
             site1: instr_id,
             site2: instr_id
           )

  output duplicate_process_name

  # Two modules register the same name, so the second registration fails. Order mod1
  # before mod2 to report each pair once.
  rule duplicate_process_name(name: name, mod1: mod1, mod2: mod2, site1: site1, site2: site2) do
    registers_name(mod1, name, site1)
    registers_name(mod2, name, site2)
    mod1 < mod2
  end

  @doc """
  A literal registration name with instruction-level evidence at site. Exclude dynamic
  and :dynamic placeholders.
  """
  relation registers_name(mod: module_name, name: symbol, site: instr_id)

  rule registers_name(mod, name, site) do
    process_register(id: site, func: func, name: name)
    name != "dynamic"
    name != ":dynamic"
    function_def(func: func, mod: mod)
  end

  # ── Global register without conflict resolution ──────────────────

  relation global_register_risk(func: func_id, name: symbol, site: instr_id)
  output global_register_risk

  @doc """
  A :global registration names no conflict resolver, so after a
  partition heals :global kills one of the name's two holders at random.
  """
  relation global_name_without_resolver(func: func_id, name: symbol, register: instr_id)

  rule global_name_without_resolver(func, name, register) do
    registers_globally(register, func, name)
    not names_resolver(register)
  end

  @doc """
  :global.register_name/2 or /3 at `register`, the registration
  instruction, in `func`.
  """
  relation registers_globally(register: instr_id, func: func_id, name: symbol), inline: true

  rule registers_globally(register, func, name) do
    global_register(id: register, func: func, name: name)
  end

  @doc """
  The registration is register_name/3, which supplies an explicit
  conflict-resolution function: the fixed form, taken as deliberate even
  when it passes :global's own random_exit_name/3.
  """
  relation names_resolver(register: instr_id)

  rule names_resolver(register), do: global_register(id: register, arity: 3)

  rule global_register_risk(func, name, site), do: global_name_without_resolver(func, name, site)
end
