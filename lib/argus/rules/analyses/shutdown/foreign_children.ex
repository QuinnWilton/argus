defmodule Argus.Rules.Analyses.Shutdown.ForeignChildren do
  @moduledoc """
  Children placed in another supervision tree

  Dynamic children outside the starter's subtree can survive its shutdown and keep
  using stopped services. Check whether terminate explicitly stops them.
  """

  use Herbrand.Rules

  relation foreign_dynamic_children(
             mod: module_name,
             supervisor: module_name,
             via: func_id,
             site: where,
             supervisor_site: where
           )

  output foreign_dynamic_children

  @doc """
  A process starts children onto a supervisor in another tree, and its
  terminate/2 does not stop them: they outlive the process's own tree.
  """
  relation children_left_behind(mod: module_name, supervisor: module, start: func_id),
    private: true

  rule children_left_behind(mod, sup, start) do
    starts_children_under(mod, sup, start)
    started_from_outside(start, sup)
    in_another_tree(mod, sup)
    not handed_off(mod, sup)
    not terminate_stops_children(mod)
    leaves_child(mod, sup, start)
  end

  @doc """
  A process a connection makes and ends (a LiveView, its components, a channel) hands
  what it starts under the program's own supervisors off on purpose: a passage goes on
  being written after its tab closes. Those supervisors stop with an application of the
  program, so the work outlives the connection, not the program. That holds for an
  umbrella's other child (the web child handing work to the core child's pool): the
  core stops after the web child that depends on it, with the services the work uses.
  A supervisor in a tree no application of the program roots (a library's pool), or in
  a fetched dependency's own application (analyzed with the dependencies), outlives the
  program's services: the work goes on running the program's code once they stopped.
  """
  relation handed_off(mod: module_name, supervisor: module)

  rule handed_off(mod, sup) do
    starts_children_under(mod: mod, supervisor: sup)
    sup = {:mod, name}
    behaves_as(mod, b)
    connection_behaviour(b)
    own_application_tree(root)
    tree_member({:mod, root}, name)
  end

  relation own_application_tree(root: module_name), private: true

  rule own_application_tree(root) do
    application_tree(root)
    not dependency_module(root)
  end

  @doc """
  The tree an application roots: its root supervisor's, or, where start/2 lists the
  children itself (`Supervisor.start_link(children, opts)`), the application's own.
  """
  relation application_tree(root: module_name), private: true

  rule application_tree(root), do: application_root(root)

  rule application_tree(app) do
    behaves_as(app, "Application")
    supervisor_child(supervisor: app)
  end

  relation connection_behaviour(behaviour: symbol), private: true

  facts connection_behaviour: [
          {"Phoenix.LiveView"},
          {"Phoenix.LiveComponent"},
          {"Phoenix.Channel"}
        ]

  @doc """
  Of the children `start` puts under `sup`, one terminate/2 does not stop through its
  own stop API (terminate_stops_child): stopping one kind of child excuses no other.
  """
  relation leaves_child(mod: module_name, supervisor: module, start: func_id), private: true

  rule leaves_child(mod, sup, start) do
    starts_children_under(mod, sup, start)
    outlives_starter(sup, child, start)
    not terminate_stops_child(mod, {:mod, child})
  end

  @doc """
  Attribute child starts to the process whose callbacks reach them, including shared
  helpers. Dynamic supervisor pids have no known tree because these arguments are not
  resolved by points-to.
  """
  relation starts_children_under(mod: module_name, supervisor: module, start: func_id),
    private: true

  rule starts_children_under(mod, sup, start) do
    outlives_starter(supervisor: sup, start: start)
    sup != {:dynamic_module}
    starter_process(mod, start)
  end

  @doc """
  A child `start` puts under `sup` that lives on when its starter dies. A task from
  Task.Supervisor.async is linked to its caller, and async_stream's and
  async_stream_nolink's tasks are killed by the stream's monitor when the caller dies:
  only start_child and async_nolink start a task with a lifetime of its own. A
  function making both kinds counts as making the second.
  """
  relation outlives_starter(supervisor: module, child: module_name, start: func_id), private: true

  rule outlives_starter(sup, child, start) do
    dynamic_child(sup, child, start)
    child != "Task"
  end

  rule outlives_starter(sup, child, start) do
    dynamic_child(sup, child, start)
    child = "Task"
    task_supervisor_start(func: start, operation: op)
    (op = "start_child") or (op = "async_nolink")
  end

  @doc """
  An entry of `mod`'s process (process_entry) reaches `start`
  (reaches_child_start, `Argus.Rules.Clientlib.Supervision`).
  """
  relation starter_process(mod: module_name, start: func_id), private: true

  rule starter_process(mod, s) do
    process_entry(mod, c)
    reaches_child_start(c, s)
  end

  @doc """
  Require a start function outside the supervisor's module. Its own start API may
  intentionally offer shared child ownership to callers.
  """
  relation started_from_outside(start: func_id, supervisor: module), private: true

  rule started_from_outside(start, sup) do
    dynamic_child(supervisor: sup, caller_func: start)
    function_def(func: start, mod: m)
    sup != {:mod, m}
  end

  @doc """
  `sup` sits in a tree `mod` is no member of. A supervisor named through
  a registry (`Oban.Registry.via(Foreman)`) is no tree member.
  """
  relation in_another_tree(mod: module_name, supervisor: module), private: true

  rule in_another_tree(mod, sup) do
    starts_children_under(mod: mod, supervisor: sup)
    sup = {:mod, name}
    mod != name
    tree_member(root, name)
    not tree_member(root, mod)
  end

  @doc """
  A tree's members by module, and by the registered name a child spec
  gave them (`{DynamicSupervisor, name: Pool}` is a child named Pool).
  A dynamic child of a member is a member too, at any depth (volt's
  Tailwind worker, started under the library's pool, starting its
  runtime under the same pool).
  """
  relation tree_member(root: module, member: symbol), private: true

  rule tree_member(root, mod), do: child_subtree(supervisor: root, mod: mod)

  rule tree_member({:mod, root}, name),
    do: supervisor_child_name(supervisor: root, name: name)

  rule tree_member(root, name) do
    child_subtree(supervisor: root, mod: mid)
    supervisor_child_name(supervisor: mid, name: name)
  end

  rule tree_member(root, mod) do
    dynamic_child(supervisor: {:mod, sup}, child_mod: mod)
    tree_member(root, sup)
  end

  @doc """
  Any reachable supervisor stop or child termination suppresses the finding, even if
  its target is unknown.
  """
  relation terminate_stops_children(mod: module_name), private: true

  rule terminate_stops_children(mod) do
    terminate_callback(func: func, mod: mod)
    (via = func) or teardown_reach.reaches(func, via)
    supervisor_management_call(func: via, operation: op)
    stopping_supervisor_operation(op)
  end

  @doc """
  terminate/2 stops `child`'s processes itself (fluffy's test scope closes each
  session it started with the session's own GenServer.stop): a stop whose target is a
  server of `child`, or an unresolved stop inside `child`'s module, its stop API.
  """
  relation terminate_stops_child(mod: module_name, child: module), private: true

  rule terminate_stops_child(mod, child) do
    terminate_callback(func: func, mod: mod)
    (via = func) or teardown_reach.reaches(func, via)
    process_signal_var(id: id, func: via, signal: "stop")
    stop_lands_on(id, via, child)
  end

  @doc "The stop at `id` in `func` may end a process running `child`."
  relation stop_lands_on(id: instr_id, func: func_id, child: module), private: true

  rule stop_lands_on(id, f, child) do
    signal_target(id: id, func: f, signal: "stop", process: p)
    server_process(p, child)
  end

  rule stop_lands_on(id, f, {:mod, child}) do
    process_signal_var(id: id, func: f, signal: "stop")
    not signal_target(id: id, func: f, signal: "stop")
    function_def(func: f, mod: child)
  end

  # What terminate/2 reaches within three calls, whatever its reason.
  instance teardown_reach = Bounded[root: func_id], edge: call_edge

  rule teardown_reach.root(func, func), do: terminate_callback(func: func)
  fact teardown_reach.limit(3)

  rule foreign_dynamic_children(
         mod: mod,
         supervisor: sup,
         via: start,
         site: site,
         supervisor_site: sup_site
       ) do
    children_left_behind(mod, {:mod, sup}, start)
    dynamic_start_site_or_empty(start, site)
    supervisor_site_or_empty(sup, sup_site)
  end

  @doc """
  Each process whose callback `entry` reaches a reported start: one finding per start,
  every process that makes it named beside it.
  """
  relation foreign_children_starter(via: func_id, site: where, mod: module_name, entry: func_id)
  output foreign_children_starter

  rule foreign_children_starter(via: start, site: site, mod: mod, entry: c) do
    foreign_dynamic_children(mod: mod, via: start, site: site)
    process_entry(mod, c)
    reaches_child_start(c, start)
  end

  @doc "The DynamicSupervisor.start_child call in `func`."
  relation dynamic_start_site(func: func_id, id: instr_id), private: true, inline: true

  rule dynamic_start_site(f, id) do
    call_site(id: id, caller: f, callee_mod: "DynamicSupervisor", callee_func: "start_child")
  end

  @doc """
  A start with no DynamicSupervisor.start_child instruction (a
  Task.Supervisor start) anchors at its function, the site empty.
  """
  relation dynamic_start_site_or_empty(func: func_id, site: where),
    private: true,
    prefer: [by: [:func]]

  rule dynamic_start_site_or_empty(f, {:at, id}), do: dynamic_start_site(f, id)
  rule dynamic_start_site_or_empty(f, {:nowhere}), tier: 1, do: dynamic_child(caller_func: f)
end
