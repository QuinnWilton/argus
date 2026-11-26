defmodule Argus.Rules.Clientlib.Supervision do
  @moduledoc """
  Supervision helpers: child subtrees, start and boot order, restart policies,
  child-start reachability and linked lifetimes. Included by `Argus.Rules.Clientlib.Otp`; requires
  `Argus.Rules.Clientlib.Imports`.
  """

  use Herbrand.Rules

  # ── Child subtree ─────────────────────────────────────────────────────

  # Maps every module in a supervisor's subtree to the direct child
  # branch it belongs to. A direct child is its own branch root.

  relation child_subtree(supervisor: module, branch: module_name, mod: module_name)

  rule child_subtree({:mod, sup}, child, child),
    do: supervisor_child(supervisor: sup, child_mod: child)

  rule child_subtree(sup, branch, descendant) do
    child_subtree(sup, branch, intermediate)
    supervisor_child(supervisor: intermediate, child_mod: descendant)
  end

  # Dynamic children belong to the supervisor's subtree and form their own branch roots,
  # just like static children.
  rule child_subtree(sup, child, child), do: dynamic_child(supervisor: sup, child_mod: child)

  rule child_subtree(sup, branch, descendant) do
    child_subtree(sup, branch, intermediate)
    dynamic_child(supervisor: {:mod, intermediate}, child_mod: descendant)
  end

  # So are the children a start_child adds to a supervisor with a spec of
  # its own (supervisor:start_child(kernel_safe_sup, Spec)).
  rule child_subtree(sup, child, child), do: added_child(supervisor: sup, child_mod: child)

  rule child_subtree(sup, branch, descendant) do
    child_subtree(sup, branch, intermediate)
    added_child(supervisor: {:mod, intermediate}, child_mod: descendant)
  end

  @doc """
  Resolved restart policy for static, dynamic, and added children. Explicit specs
  supply the policy; known maps without a restart key use permanent. Shorthand specs
  use the module's child_spec and supplied options.
  Unknown specs, missing child_spec code, and unresolved arguments yield no policy.
  Task.Supervisor task restart options are not modeled. Consumers must use this
  relation rather than assuming defaults for unknown values.
  """
  relation restart_policy(supervisor: module, child: module_name, restart: symbol)

  rule restart_policy({:mod, sup}, child, restart) do
    child_restart(supervisor: sup, child: child, restart: restart)
    known_restart(restart)
  end

  rule restart_policy(sup, child, restart) do
    dynamic_restart(supervisor: sup, child: child, restart: restart)
    known_restart(restart)
  end

  rule restart_policy(sup, child, restart) do
    added_restart(supervisor: sup, child: child, restart: restart)
    known_restart(restart)
  end

  relation known_restart(restart: symbol)

  facts known_restart: [{"permanent"}, {"transient"}, {"temporary"}]

  @doc """
  A child's restart policy at position pos, from its explicit spec or shorthand
  child_spec. Map specs default to permanent unless overridden.
  """
  relation child_restart(
             supervisor: module_name,
             pos: number,
             child: module_name,
             restart: symbol
           ),
           private: true

  rule child_restart(supervisor: sup, pos: pos, child: child, restart: restart) do
    supervisor_child(supervisor: sup, position: pos, child_mod: child, restart: restart)
    restart != "own"
  end

  rule child_restart(supervisor: sup, pos: pos, child: child, restart: restart) do
    supervisor_child(supervisor: sup, position: pos, child_mod: child, restart: "own")
    own_restart(supervisor: {:mod, sup}, child: child, at: pos_text, restart: restart)
    pos_text = to_string(pos)
  end

  @doc """
  A dynamic child's restart comes from its explicit spec or override, otherwise its
  shorthand module's child_spec. A known map lacking restart uses permanent.
  Task.Supervisor task starts use API options instead and have no row here.
  """
  relation dynamic_restart(
             supervisor: module,
             child: module_name,
             caller: func_id,
             restart: symbol
           ),
           prefer: [by: [:supervisor, :child, :caller]]

  rule dynamic_restart(supervisor: sup, child: child, caller: f, restart: restart) do
    dynamic_child_restart(supervisor: sup, child_mod: child, caller_func: f, restart: restart)
  end

  rule dynamic_restart(supervisor: sup, child: child, caller: f, restart: restart), tier: 1 do
    dynamic_child(sup, child, f)
    child != "Task"
    own_restart(supervisor: sup, child: child, at: at, restart: restart)
    func_text(f, at)
  end

  @doc """
  A Supervisor.start_child's child runs under the restart its spec
  states; a shorthand's (`own`) is its module's own.
  """
  relation added_restart(
             supervisor: module,
             child: module_name,
             caller: func_id,
             restart: symbol
           ),
           private: true

  rule added_restart(supervisor: sup, child: child, caller: f, restart: restart) do
    added_child(supervisor: sup, child_mod: child, restart: restart, caller_func: f)
    restart != "own"
  end

  rule added_restart(supervisor: sup, child: child, caller: f, restart: restart) do
    added_child(supervisor: sup, child_mod: child, restart: "own", caller_func: f)
    own_restart(supervisor: sup, child: child, at: at, restart: restart)
    func_text(f, at)
  end

  @doc """
  The restart the shorthand start `at` (a position in sup's child list,
  or the function that calls start_child) gets from child's own
  child_spec/1 (own_field).
  """
  relation own_restart(supervisor: module, child: module_name, at: symbol, restart: symbol),
    private: true,
    inline: true

  rule own_restart(supervisor: sup, child: child, at: at, restart: restart) do
    own_field(supervisor: sup, child: child, at: at, field: "restart", value: restart)
  end

  @doc """
  Resolve a shorthand child-spec field from the module's declared value or an argument
  option. Use the option default only for a fully known options argument lacking the
  key. Unreadable values or arguments remain unknown.
  """
  relation own_field(
             supervisor: module,
             child: module_name,
             at: symbol,
             field: symbol,
             value: symbol
           )

  rule own_field(supervisor: sup, child: child, at: at, field: "restart", value: restart) do
    shorthand_arg(supervisor: sup, child_mod: child, at: at)
    child_spec_restart(child, restart)
  end

  rule own_field(supervisor: sup, child: child, at: at, field: "type", value: type) do
    shorthand_arg(supervisor: sup, child_mod: child, at: at)
    child_spec_type(child, type)
  end

  rule own_field(supervisor: sup, child: child, at: at, field: field, value: value) do
    shorthand_arg(supervisor: sup, child_mod: child, at: at, shape: "options")
    child_spec_option(mod: child, field: field, key: key)
    shorthand_option(supervisor: sup, child_mod: child, at: at, key: key, value: value)
  end

  rule own_field(supervisor: sup, child: child, at: at, field: field, value: default) do
    shorthand_arg(supervisor: sup, child_mod: child, at: at, shape: "options")
    child_spec_option(mod: child, field: field, key: key, default: default)
    not shorthand_option(supervisor: sup, child_mod: child, at: at, key: key)
  end

  @doc """
  Start order between different branches of one supervisor. The earlier branch is
  running when the later branch initializes; under rest_for_one, its crash also
  restarts the later branch.
  """
  relation starts_before(
             supervisor: module_name,
             earlier: module_name,
             later: module_name,
             earlier_pos: number,
             later_pos: number
           )

  rule starts_before(
         supervisor: sup,
         earlier: earlier,
         later: later,
         earlier_pos: epos,
         later_pos: lpos
       ) do
    supervisor(mod: sup)
    supervisor_child(supervisor: sup, position: epos, child_mod: earlier_branch)
    child_subtree({:mod, sup}, earlier_branch, earlier)
    supervisor_child(supervisor: sup, position: lpos, child_mod: later_branch)
    child_subtree({:mod, sup}, later_branch, later)
    epos < lpos
    earlier_branch != later_branch
  end

  @doc """
  Boot order versus lifetime order

  `starts_before` orders whole branches, including later-added children, for shutdown.
  `boot_subtree` includes only static children and dynamic children started by init
  during boot; `boots_before` orders those startup operations. Ordinary on-demand
  children start after their supervisor is already running.
  """
  relation template_supervisor(supervisor: module_name), private: true

  rule template_supervisor(sup), do: supervisor(sup, "simple_one_for_one")

  relation boot_subtree(supervisor: module_name, branch: module_name, mod: module_name)

  rule boot_subtree(sup, child, child) do
    supervisor_child(supervisor: sup, child_mod: child)
    not template_supervisor(sup)
  end

  rule boot_subtree(sup, branch, descendant) do
    boot_subtree(sup, branch, intermediate)
    supervisor_child(supervisor: intermediate, child_mod: descendant)
    not template_supervisor(intermediate)
  end

  # A dynamic or template child started during boot belongs to the starter's branch.
  # Follow start_child directly from init/1 or through one helper; deeper calls are
  # missed.
  rule boot_subtree(sup, branch, child) do
    boot_subtree(sup, branch, starter)
    init_function(starter, f)
    boot_start(f, pool)
    on_demand_child(pool, child)
  end

  relation on_demand_child(pool: module, child: module_name), private: true

  rule on_demand_child({:mod, pool}, child) do
    template_supervisor(pool)
    supervisor_child(supervisor: pool, child_mod: child)
  end

  rule on_demand_child(pool, child) do
    dynamic_child(supervisor: pool, child_mod: child)
  end

  rule on_demand_child(pool, child) do
    added_child(supervisor: pool, child_mod: child)
  end

  relation boot_start(func: func_id, pool: module), private: true

  rule boot_start(f, pool) do
    supervisor_management_call(func: f, operation: "start_child", target: pool)
  end

  rule boot_start(f, pool) do
    call_edge(f, g)
    supervisor_management_call(func: g, operation: "start_child", target: pool)
  end

  # Erlang's own `supervisor:start_child(Pool, Args)`, which supervisor_call (the
  # Elixir APIs) does not name.
  rule boot_start(f, {:mod, pool}), do: erlang_start_child(f, pool)

  rule boot_start(f, {:mod, pool}) do
    call_edge(f, g)
    erlang_start_child(g, pool)
  end

  relation erlang_start_child(func: func_id, pool: module_name), private: true

  rule erlang_start_child(f, pool) do
    remote_call(caller: f, mod: ":supervisor", func: "start_child", arity: 2)

    call_arg(
      caller: f,
      callee: {:mfa, ":supervisor", "start_child", 2},
      arg_pos: 0,
      value: spelled
    )

    module_named(spelled, pool)
  end

  relation boots_before(
             supervisor: module_name,
             earlier: module_name,
             later: module_name,
             earlier_pos: number,
             later_pos: number
           )

  rule boots_before(
         supervisor: sup,
         earlier: earlier,
         later: later,
         earlier_pos: epos,
         later_pos: lpos
       ) do
    supervisor(mod: sup)
    supervisor_child(supervisor: sup, position: epos, child_mod: earlier_branch)
    boot_subtree(sup, earlier_branch, earlier)
    supervisor_child(supervisor: sup, position: lpos, child_mod: later_branch)
    boot_subtree(sup, later_branch, later)
    epos < lpos
    earlier_branch != later_branch
  end

  @doc """
  An application root supervisor is started by Application.start/2 and by no other
  visible supervisor. Its death ends the application; it has no independent restart.
  Exclude supervisors also started elsewhere.
  """
  relation application_root(supervisor: module_name)

  rule application_root(sup) do
    behaves_as(app, "Application")
    function_def(func: start, mod: app, name: "start", arity: 2)
    call_edge(start, g)
    function_def(func: g, mod: sup, name: "start_link")
    supervisor(mod: sup)
    sup != app
    not supervisor_child(child_mod: sup)
    not dynamic_child(child_mod: sup)
    not added_child(child_mod: sup)
  end

  @doc """
  `ends_with(dying, other)` follows supervisor subtree teardown and
  one_for_all/rest_for_one sibling restarts. A failure contained by a nested supervisor
  does not end outer siblings. Restart-intensity escalation is not modeled;
  application-wide lifetime uses application_root. See
  docs/analyses/ets.md#reads-during-an-owners-restart.
  """
  relation ends_with(dying: module_name, other: module_name)

  rule ends_with(d, o) do
    supervisor(mod: d)
    child_subtree(supervisor: {:mod, d}, mod: o)
    o != d
  end

  rule ends_with(d, o) do
    supervisor(s, "one_for_all")
    supervisor_child(supervisor: s, child_mod: d)
    child_subtree({:mod, s}, b, o)
    b != d
  end

  rule ends_with(d, o) do
    supervisor(s, "rest_for_one")
    supervisor_child(supervisor: s, position: dp, child_mod: d)
    supervisor_child(supervisor: s, position: bp, child_mod: b)
    bp > dp
    child_subtree({:mod, s}, b, o)
  end

  @doc """
  ── Siblings ─────────────────────────────────────────────────────────

  Two direct children of one supervisor: the modules whose lifetimes it
  sequences together.
  """
  relation sibling(supervisor: module_name, a: module_name, b: module_name)

  rule sibling(sup, a, b) do
    supervisor_child(supervisor: sup, child_mod: a)
    supervisor_child(supervisor: sup, child_mod: b)
    a != b
  end

  @doc """
  Supervisor management APIs. Project supervisor_call to exclude GenServer.stop, which is also
  recorded there under "GenServer".
  """
  relation supervisor_management_call(
             id: instr_id,
             func: func_id,
             api: module_name,
             operation: symbol,
             target: module
           )

  rule supervisor_management_call(id: id, func: func, api: api, operation: op, target: target) do
    supervisor_call(id: id, func: func, api: api, operation: op, target: target)
    api != "GenServer"
  end

  @doc "Operations that create a child in the target supervisor."
  relation child_creating_operation(operation: symbol)

  facts child_creating_operation: [{"start_child"}, {"async"}, {"async_nolink"}]

  @doc """
  Walk backward from dynamic child-start functions to all callers, restricting
  traversal to code that can reach those starts.
  """
  relation reaches_child_start(func: func_id, start: func_id), inline: true

  rule reaches_child_start(f, start), do: child_start_reach.reaches(f, start)

  instance child_start_reach = Backward[target: func_id], edge: call_edge

  rule child_start_reach.seed(start, start), do: dynamic_child(caller_func: start)

  @doc """
  Supervisor stop and termination operations wait for complete shutdown. Child starts
  depend on initialization; explicit call timeouts bound the caller's wait.
  """
  relation unbounded_supervisor_operation(operation: symbol)

  facts unbounded_supervisor_operation: [
          {"terminate_child"},
          {"restart_child"},
          {"delete_child"},
          {"stop"}
        ]

  @doc "Operations that stop children."
  relation stopping_supervisor_operation(operation: symbol)

  facts stopping_supervisor_operation: [{"terminate_child"}, {"stop"}]
end
