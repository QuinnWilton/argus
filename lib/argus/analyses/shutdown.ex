defmodule Argus.Analyses.Shutdown do
  @moduledoc false

  # Cleanup that cannot run, or teardown that hurts a peer.
  #
  # OTP's rule for `terminate/2` is narrower than it reads: it runs when a
  # callback returns `{:stop, ...}` or raises, and on a supervisor shutdown
  # only if the process traps exits. Tests miss it because
  # `GenServer.stop/1` exercises the path that does run terminate.
  #
  # - `cleanup_defect(mod, behaviour, kind, category, api, via)` — what
  #   goes wrong with terminate/2's cleanup: `never_runs` (durable cleanup,
  #   and the process does not trap exits), `unclear` (work the effect
  #   model cannot classify, skipped the same way) or `truncated` (the
  #   module traps, but the cleanup has no bound of its own inside the
  #   shutdown timeout).
  # - `unhandled_exit_signal(mod, kind, witness)` — the process traps exits
  #   and nothing takes the `{:EXIT, ...}` message that trapping turns
  #   them into: `no_handler` (a gen_server with no handle_info),
  #   `no_exit_clause` in the handle_info it has, or `no_receive_clause`
  #   (a hand-rolled loop whose receives have no clause for it).
  # - `teardown_touches_sibling(mod, sibling, phase, kind, via, supervisor,
  #   handler, site, supervisor_site)` —
  #   terminate/2 waits on a sibling that may already be gone (`terminate`,
  #   `call`), or a handler stops a sibling the supervisor owns (`handler`,
  #   `stop`).
  # - `foreign_dynamic_children(mod, supervisor, via, site, supervisor_site)` — children started under a
  #   supervisor in another tree outlive this one. One finding per start, with
  #   every process that makes it (`foreign_children_starter`). A LiveView's or a
  #   channel's start under the supervisors of an application of the program's
  #   own, an umbrella's other children included, is a hand-off; one under a
  #   fetched dependency's application (`dependency_module`) is not.
  # - `kills_monitored_child(mod, site, kill_site)` — a server terminates a
  #   process it still monitors, so the `:DOWN` reads as a crash.
  # - `permanent_child_stops_normally(supervisor, child, reason, site, supervisor_site)`
  #   — a permanent child returns `{:stop, :normal, ...}` and is started
  #   straight back.
  # - `orphaned_os_process(owner, kill, how, start, program, api, via)` — a
  #   task that runs an external program is killed (`Task.shutdown`, an exit
  #   signal): its port closes and the program runs on.
  # - `drain_keeps_fetching(mod, drain, gate, key)` — a Broadway producer's
  #   `prepare_for_draining/1` sets `key` to nil and no flag the fetch
  #   reads, while a fetch handle_demand/2 reaches runs when `key` is nil:
  #   demand during the drain fetches messages nothing processes.

  @behaviour Argus.Analysis

  alias Argus.Findings

  @impl true
  def name, do: :shutdown

  @impl true
  def description,
    do:
      "cleanup a supervisor shutdown will skip, teardown that hurts a peer, and programs " <>
        "a killed task leaves running"

  @impl true
  def rules, do: Argus.Rules.Analyses.Shutdown

  @impl true
  def extractors,
    do: [
      Argus.Extractors.OTP,
      Argus.Extractors.Arguments,
      Argus.Extractors.CallVerdicts,
      Argus.Extractors.ErrorHandling,
      Argus.Extractors.Supervision,
      Argus.Extractors.CallbackTag,
      Argus.Extractors.GenStatem,
      Argus.Extractors.Monitor,
      Argus.Extractors.Reply,
      # The clause a call is reached under: a monitor's release beside the
      # stop counts in the stop's clause, not in another message's.
      Argus.Extractors.ClauseCall,
      # What a function runs, and hands on, when a parameter holds the
      # :shutdown a supervisor's stop passes terminate/2.
      Argus.Extractors.ShutdownReason,
      # A call whose target is a pid resolves through points-to
      # (Argus.Rules.Clientlib.Processes, in the points-to stage): where the pid was
      # started, and names.
      Argus.Extractors.TermFlow,
      Argus.Extractors.ProcessRegistry,
      # The tables a process makes itself: a write to one goes with it.
      Argus.Extractors.ETS,
      Argus.Extractors.Tooling
    ]

  @impl true
  def output_relations do
    [
      %{
        name: :cleanup_defect,
        fields: [
          {:mod, :symbol, "the module"},
          {:behaviour, :symbol, "the behaviour providing terminate/2"},
          {:kind, :symbol, "never_runs | unclear | truncated"},
          {:category, :symbol, "the kind of cleanup (empty for unclear)"},
          {:api, :symbol, "the function called that performs it"},
          {:via, :symbol, "the function performing it"}
        ],
        # A row is one cleanup call; the finding is that the module's
        # terminate/2 does such work at all, and cleanup_site frames every
        # call of it.
        key: [:mod, :kind],
        doc: "terminate/2 cleanup a supervisor shutdown skips, cannot classify, or truncates."
      },
      %{
        name: :cleanup_site,
        fields: [
          {:mod, :symbol, "the module"},
          {:kind, :symbol, "never_runs | unclear | truncated, as its cleanup_defect"},
          {:api, :symbol, "the function called that performs the cleanup"},
          {:via, :symbol, "the function making it"},
          {:site, :symbol, "the call"}
        ],
        key: [:mod, :kind, :site],
        evidence: %{of: :cleanup_defect, on: [:mod, :kind]},
        doc: "Every call a module's cleanup_defect finding is about, where it is."
      },
      %{
        name: :teardown_touches_sibling,
        fields: [
          {:mod, :symbol, "the process whose teardown touches the sibling"},
          {:sibling, :symbol,
           "the sibling: a child of sup (a handler's stop), or a module in another of its branches (terminate)"},
          {:phase, :symbol, "terminate | handler"},
          {:kind, :symbol,
           "call | call_restart | call_unordered (order or strategy unknown) | stop"},
          {:via, :symbol, "function performing the call or stop"},
          {:supervisor, :symbol, "the supervisor both sit under, where their branches meet"},
          {:handler, :symbol, "the callback of mod the row belongs to"},
          {:site, {:value, :where},
           "the call that makes the dependency, when direct; else `nowhere()`"},
          {:supervisor_site, {:value, :where},
           "where the supervisor places both, else `nowhere()`"}
        ],
        key: [:mod, :sibling, :phase],
        doc:
          "terminate/2 waits on a sibling that may be gone, or a handler stops one the supervisor owns."
      },
      %{
        name: :terminate_path,
        fields: [
          {:handler, :symbol, "the terminate/2 that reaches the helper"},
          {:via, :symbol, "the helper that calls the sibling"},
          {:call, {:value, :where},
           "the call in terminate/2 that starts its path there, else `nowhere()`"}
        ],
        key: [:handler, :via],
        earliest: :call,
        evidence: %{of: :teardown_touches_sibling, on: [:handler, :via]},
        doc: "Where terminate/2's path to a helper that calls a sibling begins."
      },
      %{
        name: :foreign_dynamic_children,
        fields: [
          {:mod, :symbol, "module that starts the children"},
          {:supervisor, :symbol,
           "the supervisor they are started under (a DynamicSupervisor or a Task.Supervisor)"},
          {:via, :symbol, "function that calls start_child"},
          {:site, {:value, :where}, "the start_child call, else `nowhere()`"},
          {:supervisor_site, {:value, :where},
           "where the other tree defines the supervisor, else `nowhere()`"}
        ],
        key: [:supervisor, :via, :site],
        doc:
          "A process starts children under a supervisor in another tree " <>
            "and its terminate/2 does not stop them."
      },
      %{
        name: :foreign_children_starter,
        fields: [
          {:via, :symbol, "the function that starts the children"},
          {:site, {:value, :where}, "the start_child call, else `nowhere()`"},
          {:mod, :symbol, "a process that makes the start"},
          {:entry, :symbol, "the callback of mod that reaches it"}
        ],
        key: [:via, :site, :mod, :entry],
        evidence: %{of: :foreign_dynamic_children, on: [:via, :site], limit: 6},
        doc: "Each process whose callbacks reach a foreign_dynamic_children start."
      },
      %{
        name: :unhandled_exit_signal,
        fields: [
          {:mod, :symbol, "module"},
          {:kind, :symbol, "no_handler | no_exit_clause | no_receive_clause"},
          {:witness, :symbol, "function that sets trap_exit"}
        ],
        key: [:mod, :kind],
        doc: "Module traps exits and nothing takes the {:EXIT, ...} message that makes."
      },
      %{
        name: :kills_monitored_child,
        fields: [
          {:mod, :symbol, "the server module"},
          {:site, :symbol, "a monitor call site in its callbacks"},
          {:kill_site, :symbol, "the terminate_child or GenServer.stop call"}
        ],
        key: [:mod, :kill_site],
        doc: "A server terminates a process it monitors without demonitoring first."
      },
      %{
        name: :permanent_child_stops_normally,
        fields: [
          {:supervisor, :symbol, "supervisor module"},
          {:child, :symbol, "the permanent child"},
          {:reason, :symbol, "the literal stop reason: ':normal' or ':shutdown'"},
          {:site, :symbol, "the {:stop, ...} return site in the child"},
          {:supervisor_site, {:value, :where}, "the instruction that defines the tree"}
        ],
        key: [:supervisor, :child],
        doc:
          "A permanent child returns {:stop, :normal | :shutdown, ...}; the supervisor restarts it."
      },
      %{
        name: :orphaned_os_process,
        fields: [
          {:owner, :symbol, "the function that kills the task"},
          {:kill, :symbol, "the Task.shutdown call or the exit signal"},
          {:how, :symbol, "Task.shutdown | Process.exit"},
          {:start, :symbol, "where the task starts"},
          {:program, :symbol, "the call that runs the external program"},
          {:api, :symbol,
           "the function called: System.cmd, System.shell or :os.cmd at the call's arity, " <>
             "or :erlang.open_port/2"},
          {:via, :symbol, "the function of the task's body making that call"}
        ],
        key: [:start, :program],
        doc: "A task that runs an external program is killed, and the program outlives it."
      },
      %{
        name: :drain_keeps_fetching,
        fields: [
          {:mod, :symbol, "the Broadway producer"},
          {:drain, :symbol, "its prepare_for_draining/1"},
          {:gate, :symbol, "the function handle_demand/2 reaches that fetches when key is nil"},
          {:key, :symbol, "the state field the drain sets to nil"}
        ],
        key: [:mod],
        doc:
          "A Broadway producer whose drain clears the field the fetch asks to be nil " <>
            "and sets no flag it reads: demand during the drain fetches again."
      },
      Argus.Findings.Tooling.relation()
    ]
  end

  @impl true
  def kind(:cleanup_defect, [_, _, how | _]), do: how
  def kind(:teardown_touches_sibling, [_, _, where | _]), do: where
  def kind(:unhandled_exit_signal, [_, "no_exit_clause", _]), do: "no_exit_clause"
  def kind(:unhandled_exit_signal, _row), do: "no_handler"
  def kind(_relation, _row), do: nil

  @impl true
  def finding(:cleanup_defect, [mod, behaviour, "never_runs", category, api, via]) do
    Findings.new(
      :error,
      "Cleanup in terminate/2 of a process that never traps exits",
      "#{via} calls #{Findings.api_name(api)} — #{phrase(category)} — from " <>
        "#{mod}'s terminate/2. " <>
        "A #{behaviour} only runs terminate/2 when a callback returns {:stop, ...} " <>
        "or raises. On a supervisor shutdown the parent sends an exit signal, and " <>
        "a process that is not trapping exits dies immediately: terminate/2 is " <>
        "never called and this cleanup is silently skipped. " <>
        "That is the normal way processes stop, so it is the case the cleanup was " <>
        "presumably written for. Tests miss it because GenServer.stop/1 exercises " <>
        "the path that does run terminate.",
      at: Findings.at_func("#{mod}:terminate/2"),
      at_label: "runs only on {:stop, _} or a crash",
      help: [
        "add `Process.flag(:trap_exit, true)` in init/1, and keep the work inside " <>
          "the child's shutdown timeout"
      ]
    )
  end

  def finding(:cleanup_defect, [mod, behaviour, "unclear", _, api, via]) do
    Findings.new(
      :warning,
      "terminate/2 does work a supervisor shutdown will skip",
      "#{mod} does not trap exits, so a #{behaviour} shutdown from its supervisor " <>
        "kills it outright and terminate/2 never runs. #{via} calls " <>
        "#{Findings.api_name(api)}, which " <>
        "the effect model cannot classify — so this cannot say WHAT is skipped, only " <>
        "that terminate/2 does more than log and none of it will happen on the normal " <>
        "stop path. If that call releases a lease, closes a session or flushes a " <>
        "buffer, it is silently not happening in production.",
      at: Findings.at_func("#{mod}:terminate/2"),
      at_label: "a supervisor shutdown skips this",
      help: [
        "add `Process.flag(:trap_exit, true)` in init/1, or move the cleanup " <>
          "somewhere it will run"
      ]
    )
  end

  def finding(:teardown_touches_sibling, [
        mod,
        sibling,
        "handler",
        "stop",
        via,
        sup,
        handler,
        site,
        sup_site
      ]) do
    Findings.new(
      :warning,
      "A callback stops a sibling the supervisor owns",
      "#{handler} stops #{sibling}#{through(via, mod)}, and both #{mod} and " <>
        "#{sibling} are children of #{sup}. The supervisor owns that child: a " <>
        "permanent one comes straight back, and during shutdown it may already " <>
        "be gone, so the stop exits with :noproc in #{mod}.",
      at: Findings.at_site_in_func(site, handler, mod),
      at_label: "stops the sibling from this callback",
      related:
        [Findings.related("the sibling's stop API", Findings.at_func(via))] ++
          placed_by(sup, sup_site),
      help: [
        "ask the supervisor: `Supervisor.terminate_child/2` (and `delete_child/2`)",
        "or send the sibling a message and let it stop itself"
      ]
    )
  end

  # Two of the supervisor's own sequences stop the sibling before they
  # terminate mod: its shutdown, in reverse start order ("call", a sibling
  # started after mod), and its rest_for_one or one_for_all restart
  # ("call_restart", a sibling started before mod whose crash is why mod
  # is terminated). When the listing or strategy does not settle which
  # applies ("call_unordered"), the finding is reported a step less
  # surely, saying so.
  def finding(:teardown_touches_sibling, [
        mod,
        sibling,
        "terminate",
        kind,
        via,
        sup,
        _handler,
        site,
        sup_site
      ])
      when kind in ["call", "call_restart", "call_unordered"] do
    {severity, why, label, fix} = sibling_order(kind, mod, sibling, sup)

    Findings.new(
      severity,
      "terminate/2 calls a sibling that may already be down",
      "#{mod}'s terminate/2 waits on #{sibling}#{through(via, mod)}, and both run " <>
        "under #{sup}. #{why}: the call exits with :noproc, so what it was for " <>
        "never happens, and terminate/2 crashes, skipping anything after it.",
      at: Findings.at_site_in_func(site, via, mod),
      at_label: label,
      related: placed_by(sup, sup_site, "both run under #{sup}, placed here"),
      help: ["wrap the call in `try ... catch :exit, _ -> :ok`, or make it a cast", fix]
    )
  end

  def finding(:foreign_dynamic_children, [mod, sup, via, site, sup_site]) do
    Findings.new(
      :warning,
      "Children started under another tree outlive their owner",
      "#{via} starts children under #{sup}, a supervisor #{mod} does not sit " <>
        "under. Their lifetime follows #{sup}'s tree, not #{mod}'s: when #{mod}'s tree " <>
        "shuts down they keep running — reconnecting, logging, calling into " <>
        "applications that have already stopped — and #{mod}'s terminate/2 does " <>
        "not stop them.",
      at: Findings.at_site_in_func(site, via, mod),
      at_label: "start_child onto a supervisor in another tree",
      related: placed_by(sup, sup_site, "#{sup} is placed here, in another tree"),
      help: [
        "give #{mod} a terminate/2 (trapping exits) that terminates the children it started",
        "or start them under a DynamicSupervisor in #{mod}'s own tree"
      ]
    )
  end

  def finding(:cleanup_defect, [mod, behaviour, "truncated", category, api, via]) do
    Findings.new(
      :warning,
      "terminate/2 does unbounded work inside the shutdown timeout",
      "#{via} calls #{Findings.api_name(api)} — #{phrase(category)} — from " <>
        "#{mod}'s terminate/2. " <>
        "The module traps exits, so the callback is reached, but a #{behaviour} " <>
        "child gets only its shutdown timeout (5000ms unless the child spec says " <>
        "otherwise) before the supervisor brutal-kills it. A call with no bound of " <>
        "its own can exceed that, and the cleanup is truncated at whatever point it " <>
        "had reached — often worse than not starting.",
      at: Findings.at_func("#{mod}:terminate/2"),
      at_label: "unbounded work inside the shutdown timeout",
      help: ["bound the call, or raise the child's `shutdown` timeout to cover it"]
    )
  end

  def finding(:unhandled_exit_signal, [mod, "no_handler", witness]) do
    Findings.new(
      :warning,
      "trap_exit without an :EXIT handler",
      "#{mod} sets trap_exit but defines no handle_info({:EXIT, ...}, _) " <>
        "clause. Exit signals from linked processes arrive as plain mailbox " <>
        "messages and fall through to the default handle_info — a crash or a " <>
        "noisy log, exactly what trapping was meant to prevent.",
      at: Findings.at_func(witness),
      at_label: "traps exits here",
      help: ["add a `handle_info({:EXIT, pid, reason}, state)` clause"]
    )
  end

  def finding(:unhandled_exit_signal, [mod, "no_receive_clause", witness]) do
    Findings.new(
      :warning,
      "trap_exit without an :EXIT handler",
      "#{mod} sets trap_exit in a process it runs itself, and none of the " <>
        "receives that process runs has a clause for {:EXIT, pid, reason} or " <>
        "one that takes any message. A linked process's exit arrives as a " <>
        "message nothing takes: it stays in the mailbox, every receive scans " <>
        "past it, and the exit trapping was meant to answer — the parent's " <>
        "shutdown among them — goes unanswered.",
      at: Findings.at_func(witness),
      at_label: "traps exits here",
      help: [
        "add an `{:EXIT, pid, reason}` clause to the loop's receive that " <>
          "decides what a linked exit means (exit with the parent's reason)"
      ]
    )
  end

  def finding(:unhandled_exit_signal, [mod, "no_exit_clause", witness]) do
    Findings.new(
      :warning,
      "trap_exit without an {:EXIT, ...} clause",
      "#{mod} sets trap_exit and defines handle_info/2, but no clause " <>
        "matches {:EXIT, pid, reason} and none is a catch-all. A trapped " <>
        "exit arrives as an ordinary message, and once handle_info/2 is " <>
        "defined an unmatched message is a FunctionClauseError — the " <>
        "process dies on the very signal trapping was meant to absorb, " <>
        "the first time anything it linked to exits.",
      at: Findings.at_func(witness),
      at_label: "exits are trapped here",
      help: [
        "add a `handle_info({:EXIT, pid, reason}, state)` clause that " <>
          "decides what a linked exit means for this process, or a " <>
          "catch-all `handle_info(_msg, state)` if none are expected"
      ],
      related: [Findings.related("handle_info/2", Findings.at_mfa(mod, :handle_info, 2))]
    )
  end

  def finding(:kills_monitored_child, [mod, site, kill_site]) do
    Findings.new(
      :info,
      "Server terminates a process it still monitors",
      "#{mod} monitors processes from its callbacks and also terminates " <>
        "them on purpose, without demonitoring first. The {:DOWN, ...} for a " <>
        "death this server caused is delivered like any other — into the " <>
        "clause written for crashes, which may restart, reconnect or log " <>
        "what was a deliberate stop.",
      at: Findings.at_site(kill_site, mod),
      at_label: "the monitored process is terminated here",
      help: [
        "call `Process.demonitor(ref, [:flush])` before terminating, and drop " <>
          "the entry from the bookkeeping in the same step"
      ],
      related: [Findings.related("monitor established", Findings.at_site(site, mod))]
    )
  end

  def finding(:drain_keeps_fetching, [mod, drain, gate, key]) do
    Findings.new(
      :warning,
      "Broadway producer keeps fetching while it drains",
      "#{mod}'s prepare_for_draining/1 sets #{key} to nil — the field its poll timer's " <>
        "ref is kept in — and sets no flag its fetch reads. Since Broadway 1.1 a " <>
        "draining producer still " <>
        "gets demand, and #{Findings.call_name(gate)}, which handle_demand/2 reaches, " <>
        "fetches when #{key} is nil: the drain's own write lets the next demand fetch " <>
        "again. Messages fetched now are never processed before the pipeline stops " <>
        "(redelivered late, or lost for a source that pops them).",
      at: Findings.at_func(drain),
      at_label: "cancels the poll and leaves the fetch open",
      related: [Findings.related("fetches when #{key} is nil", Findings.at_func(gate))],
      help: [
        "set a `draining: true` field here and give the fetch a first clause that " <>
          "takes it and returns `{:noreply, [], state}`"
      ]
    )
  end

  def finding(:orphaned_os_process, [owner, kill, how, start, program, api, via]) do
    Findings.new(
      :warning,
      "A killed task leaves its external program running",
      "#{Findings.call_name(owner)} ends a task with #{how}, and the task runs an " <>
        "external program (#{Findings.api_name(api, arity: false)}" <>
        "#{Findings.elsewhere(program, owner)}). Killing the task " <>
        "closes its port, and closing a port does not stop the program the port " <>
        "spawned: it runs on, an orphan still working and holding what it holds, unless " <>
        "it exits when its stdin closes.",
      at: Findings.at_site_in_func(program, via),
      at_label: "this program outlives the task when the task is killed",
      related: [
        Findings.related("the task is killed here", Findings.at_site_in_func(kill, owner)),
        Findings.related("the task starts here", Findings.at_instr(start))
      ],
      help: [
        "run the program through a wrapper that kills it when its stdin closes, or keep " <>
          "its OS pid (`Port.info(port, :os_pid)`) and kill it when the task is killed",
        "or start it with a library that ties the program to its owner (MuonTrap, erlexec)"
      ]
    )
  end

  def finding(:permanent_child_stops_normally, [sup, child, reason, site, sup_site]) do
    Findings.new(
      :warning,
      "Permanent child stops itself and is restarted",
      "#{child} returns {:stop, #{reason}, ...} from a callback, but " <>
        "#{sup} runs it as a :permanent child, and a supervisor restarts a " <>
        "permanent child whatever the exit reason. The process asks to go " <>
        "away and is started straight back; whatever the stop was meant to " <>
        "achieve — a graceful permdown, a drain-and-quit — is undone at " <>
        "once, and the restart counts toward the supervisor's intensity.",
      at: Findings.at_site(site, child),
      at_label: "this stop is followed by a restart",
      help: [
        "if the child is meant to stop on its own, give its spec " <>
          "`restart: :transient` (restarted only on abnormal exit) or " <>
          "`:temporary`; if it must always run, do not stop it from a callback"
      ],
      related: [
        Findings.related("child spec", Findings.at_site(sup_site, sup))
      ]
    )
  end

  # When the call to the sibling is in a helper, the path starts at a call
  # in terminate/2: the line a reader follows from the callback.
  @impl true
  def evidence(:cleanup_site, [_mod, _kind, api, via, site]) do
    Findings.related("calls #{Findings.api_name(api)}", Findings.at_site_in_func(site, via))
  end

  def evidence(:foreign_children_starter, [_via, _site, mod, entry]) do
    Findings.related("#{mod}'s process starts them from here", Findings.at_func(entry))
  end

  def evidence(:terminate_path, [handler, _via, {:nowhere}]) do
    Findings.related("terminate/2 reaches it from here", Findings.at_func(handler))
  end

  def evidence(:terminate_path, [handler, _via, call]) do
    Findings.related("terminate/2 reaches it from here", Findings.at_site_in_func(call, handler))
  end

  defp phrase("io"), do: "file I/O"
  defp phrase("network"), do: "network I/O"
  defp phrase("ets"), do: "a shared-table write"
  defp phrase("process"), do: "a process operation"
  defp phrase("port"), do: "a port or OS operation"
  defp phrase("node"), do: "a distribution operation"
  defp phrase(other), do: other

  # The witness is worth naming when it is not the callback itself: a
  # helper terminate/2 reaches, or an anonymous function inside it.
  defp through(via, mod) when via == mod <> ":terminate/2", do: ""
  defp through(via, _mod), do: " (through #{via})"

  defp sibling_order("call", mod, sibling, sup) do
    {:warning,
     "#{sibling} is started after #{mod}, and a supervisor stops its children in " <>
       "reverse start order, so when #{sup} shuts down #{sibling} has already exited " <>
       "by the time #{mod}'s terminate/2 runs", "synchronous call to a sibling that stops first",
     "or start #{sibling} before #{mod}, so a shutdown stops #{mod} first"}
  end

  defp sibling_order("call_restart", mod, sibling, sup) do
    {:warning,
     "#{sibling} is started before #{mod}, and #{sup} restarts the children started " <>
       "after one that crashes (rest_for_one or one_for_all), so when #{sibling} " <>
       "crashes #{sup} terminates #{mod} too, and its terminate/2 calls the sibling " <>
       "that just exited", "synchronous call to the sibling whose crash stops this process",
     "or let terminate/2 finish without #{sibling}: it runs here because #{sibling} died"}
  end

  defp sibling_order("call_unordered", mod, sibling, sup) do
    {:info,
     "#{sup}'s child list or restart strategy does not settle whether #{sibling} is " <>
       "still up: a supervisor stops a sibling started after #{mod} before #{mod}, and " <>
       "under rest_for_one or one_for_all an earlier sibling's crash is what terminates " <>
       "#{mod}",
     "synchronous call to a sibling during shutdown (start order or strategy unknown)",
     "or order the children so #{sibling} outlives #{mod}'s terminate/2"}
  end

  defp placed_by(sup, sup_site),
    do: placed_by(sup, sup_site, "both are children of #{sup}, placed here")

  # A terminate/2 row's two may sit in branches under sup rather than be
  # its children: sup is where their branches meet.
  defp placed_by(_sup, {:nowhere}, _label), do: []

  defp placed_by(sup, sup_site, label),
    do: [Findings.related(label, Findings.at_site(sup_site, sup))]
end
