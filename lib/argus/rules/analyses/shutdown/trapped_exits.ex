defmodule Argus.Rules.Analyses.Shutdown.TrappedExits do
  @moduledoc """
  Unhandled trapped exits

  `kind` distinguishes no handle_info, no :EXIT clause, and no matching receive in a
  manual loop. `witness` sets trap_exit; builders deduplicate by module and kind.
  """

  use Herbrand.Rules

  relation unhandled_exit_signal(mod: module_name, kind: symbol, witness: func_id)
  output unhandled_exit_signal

  @doc """
  A trapping server defines no handle_info for EXIT messages. This heuristic counts any
  handle_info arity as a handler.
  """
  relation exit_without_handler(mod: module_name, trap: func_id), private: true

  rule exit_without_handler(mod, trap) do
    module_traps(trap, mod)
    hands_exits_to_handle_info(mod)
    not has_handle_info(mod)
    not links_only_to_parent(mod)
  end

  @doc """
  Behaviours delivering trapped exits to handle_info/2, as classified by
  `gen_server_like`. Other frameworks use their own callbacks or hidden receives;
  gen_statem uses state functions or handle_event/4 and must not be checked for
  handle_info.
  """
  relation hands_exits_to_handle_info(mod: module_name), private: true, inline: true

  rule hands_exits_to_handle_info(mod), do: gen_server_like(mod)

  rule unhandled_exit_signal(mod, "no_handler", trap), do: exit_without_handler(mod, trap)

  # Partial handle_info without an exit clause
  #
  # A trapping server with neither an :EXIT match nor catch-all crashes on trapped exits.
  # `callback_tag` counts any atom comparison, so unrelated :EXIT mentions can suppress
  # the finding. `trap_exit_without_exit_clause` excludes gen_statem.
  rule unhandled_exit_signal(mod, "no_exit_clause", trap) do
    trap_exit_without_exit_clause(mod, trap)
    not links_only_to_parent(mod)
  end

  @doc """
  Links besides the parent's

  A trapped exit reaches handle_info/2 only from a link. gen_server takes its parent's
  {:EXIT, ...} itself and terminates, so a GenServer whose own stack links to nothing
  else (fluffy's test scope traps only so that terminate/2 runs, and monitors what it
  watches) has no {:EXIT, ...} for handle_info/2 to miss. A wrapper behaviour's loop
  may not take its parent's exit and is still asked.
  """
  relation links_only_to_parent(mod: module_name), private: true

  rule links_only_to_parent(mod) do
    module_traps(mod: mod)
    behaves_as(mod, "GenServer")
    not links_beyond_parent(mod)
  end

  @doc """
  A callback other than terminate/2 runs, on the server's own stack in any module, a
  call that may link the server to a process or port. terminate/2's links come as the
  server exits, and no callback takes their exits.
  """
  relation links_beyond_parent(mod: module_name), private: true

  rule links_beyond_parent(mod) do
    process_entry(mod, e)
    not terminate_callback(func: e, mod: mod)
    link_below.reaches(e)
  end

  # Functions whose own stack may make a link.
  instance link_below = BackwardSet, edge: own_stack_edge, seed: may_link

  @doc """
  `func` makes a call that may link its caller: a link, a start or spawn with `link` in
  its name, a linked task, a port or socket (owned ports and sockets are linked), a
  file opened through an io server, a call into code the program does not hold, or a
  call through a fun or a computed MFA (not a field access, which is a `dispatch_call`).
  """
  relation may_link(func: func_id), private: true

  rule may_link(f) do
    remote_call(caller: f, func: name)
    matches?(name, ".*link.*")
    not matches?(name, "unlink.*")
  end

  rule may_link(f) do
    remote_call(caller: f, mod: "Task", func: name)
    (name = "async") or (name = "async_stream")
  end

  rule may_link(f) do
    remote_call(caller: f, mod: "Task.Supervisor", func: name)
    (name = "async") or (name = "async_stream")
  end

  rule may_link(f) do
    impure_call(caller: f, category: c)
    (c = "port") or (c = "network")
  end

  rule may_link(f) do
    impure_call(caller: f, api: {:mfa, m, n, _}, category: "io")
    (m = "File") or (m = ":file")
    matches?(n, "open.*")
  end

  rule may_link(f) do
    unknown_call(caller: f, api: api)
    not function_def(func: api)
    not structural_call(api)
  end

  rule may_link(f) do
    dynamic_call(caller: f, kind: k)
    (k = "call_fun") or (k = "apply")
  end

  # Manual loops ignoring trapped exits
  #
  # For processes outside behaviours, check all reachable receives for :EXIT or an
  # unrestricted tag. Unmatched exits remain queued, repeatedly scanned, and may leave
  # parent shutdown unanswered.

  @doc """
  A process no behaviour runs traps exits, and none of the receives its
  loop runs can take the {:EXIT, ...}.
  """
  relation exit_without_receive(mod: module_name, trap: func_id), private: true

  rule exit_without_receive(mod, trap) do
    traps_in_own_loop(mod, trap)
    trap_loop_receives(trap)
    not trap_loop_takes_exit(trap)
    not trap_loop_hides_receives(trap)
  end

  @doc """
  The trap at `trap`, a function of `mod`'s, is one no behaviour's loop
  answers (trap_loop_candidate).
  """
  relation traps_in_own_loop(mod: module_name, trap: func_id), private: true

  rule traps_in_own_loop(mod, trap) do
    trap_loop_candidate(trap)
    function_def(func: trap, mod: mod)
  end

  @doc """
  A trap outside behaviour-managed process stacks, including manual spawn/proc_lib
  loops. Exclude gen_statem; its mailbox is handled through state callbacks.
  """
  relation trap_loop_candidate(func: func_id), private: true

  rule trap_loop_candidate(func) do
    trap_exit(func: func, mod: mod)
    not trap_on_process_stack(func)
    not statem_process(mod)
  end

  # Find loops reached on the same stack after trapping setup, including loops in spawned
  # entry functions.
  instance trap_loop_caller = Backward[target: func_id], edge: own_stack_edge

  rule trap_loop_caller.seed(f, f), do: trap_loop_candidate(f)

  instance trap_loop = Forward[root: func_id]

  rule trap_loop.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule trap_loop.root(f, f), do: trap_loop_candidate(f)

  rule trap_loop.root(f, r) do
    trap_loop_candidate(f)
    trap_loop_caller.reaches(r, f)
    process_start(kind: "spawn", runs: runs)
    runs = {:function, r}
  end

  @doc """
  The loop runs a receive. One that runs none (grpc's Mint adapter traps
  for its caller) is not asked.
  """
  relation trap_loop_receives(trap: func_id), private: true

  rule trap_loop_receives(f) do
    trap_loop.reaches(f, g)
    receive_start(caller: g)
  end

  @doc "Some receive the loop runs can take an {:EXIT, ...} (receive_takes_exit)."
  relation trap_loop_takes_exit(trap: func_id), private: true

  rule trap_loop_takes_exit(f) do
    trap_loop.reaches(f, g)
    receive_takes_exit(func: g)
  end

  @doc """
  The loop runs code whose receives are not the program's to read
  (hides_receives, `Argus.Rules.Clientlib.Receive`).
  """
  relation trap_loop_hides_receives(trap: func_id), private: true

  rule trap_loop_hides_receives(f) do
    trap_loop.reaches(f, g)
    hides_receives(g)
  end

  rule unhandled_exit_signal(mod, "no_receive_clause", trap), do: exit_without_receive(mod, trap)
end
