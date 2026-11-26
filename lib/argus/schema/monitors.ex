defmodule Argus.Schema.Monitors do
  @moduledoc """
  Layer-2 monitor facts: monitored targets, reference storage, `:DOWN` handlers, and \
  demonitoring. Exposed through `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :monitor_option,
        layer: 2,
        fields: [
          {:id, :instr_id, "the monitor call site"},
          {:func, :func_id, "the monitoring function"},
          {:option, {:one_of, :monitor_option_kind}, "'tag' | 'alias' | 'unknown'"},
          {:value, :symbol,
           "the tag as `inspect/1` spells it; how the alias ends: 'reply_demonitor', " <>
             "'demonitor' or 'explicit_unalias'; '' for unknown"}
        ],
        doc: """
        What the options a monitor was taken with change of it. A `tag` replaces \
        `:DOWN` in the message of the monitor's end; an `alias` of `reply_demonitor` \
        ends the monitor when a reply sent to the alias is received. `unknown` marks \
        options that are not one literal list: the monitor may answer to another tag \
        or end at a reply. A monitor taken with no options has no row.
        """
      },
      %{
        name: :monitor_ref_dropped,
        layer: 2,
        fields: [
          {:id, :instr_id, "the monitor call site"},
          {:func, :func_id, "the monitoring function"}
        ],
        doc: """
        A monitor reference overwritten before its first read, at the monitor or in a caller \
        the monitoring function hands it back to: one caller that drops it is enough, whatever \
        the others keep. On that path the program cannot demonitor using the reference.
        """
      },
      %{
        name: :monitor_answer,
        layer: 2,
        fields: [
          {:id, :instr_id, "the monitor call site"},
          {:func, :func_id, "the monitoring function"},
          {:call, :instr_id, "a call whose answer the pid may be"},
          {:depth, :number, "0: the pid is the answer itself; 1: the pid of its `{:ok, pid}`"}
        ],
        doc: """
        Every possible call result supplying the monitored pid, at payload `depth` \
        (`Argus.Extractor.Answers`). Rows are all-or-nothing across paths. \
        `Argus.Rules.Clientlib.Answers` determines whether the calls start processes. Deeper \
        nested pids, such as `{:error, {:already_started, pid}}`, leave the site without \
        rows.
        """
      },
      %{
        name: :monitor_kept,
        layer: 2,
        fields: [
          {:id, :instr_id, "the monitor call site"},
          {:func, :func_id, "the monitoring function"},
          {:kind, {:one_of, :monitor_kept_kind}, "'field' | 'table' | 'returned'"},
          {:where, :symbol,
           "the field's key, the table write's site, or for returned the element " <>
             "of the returned tuple that holds it ({i}), '' for anywhere"},
          {:holds, {:one_of, :monitor_holds},
           "'ref' when made of the ref, 'pid' when made whole of the pid alone"}
        ],
        doc: """
        Where a monitor reference or monitored pid is stored: a returned state `field`, \
        an ETS operation (`table`), or a returned value (`returned`, optionally a tuple \
        element). `holds` distinguishes a stored reference from a pid-only record. Pid \
        storage requires the whole pid, not another part of its source message. \
        `returns_from` and `returned_field_from` trace storage through helpers.
        """
      },
      %{
        name: :awaits_child_exit,
        layer: 2,
        fields: [{:func, :func_id, "the function"}],
        doc: """
        Every start or spawn is followed on every returning path by a receive clause \
        accepting its monitor's `:DOWN`, or any monitor's `:DOWN`. Other receive clauses \
        and timeout arms do not qualify; raising paths are excluded. Establishes that \
        started children cannot outlive the call.
        """
      },
      %{
        name: :receive_marker,
        layer: 2,
        fields: [
          {:call, :instr_id, "the call whose answer is the reference"},
          {:func, :func_id, "the function holding the call"},
          {:how, {:one_of, :marker_how}, "'bound' | 'used'"}
        ],
        doc: """
        The compiler's receive marker for the reference a call answers \
        (`recv_marker_bind`, `recv_marker_use`): `bound` where the function binds the \
        answer to a marker, `used` where a receive of the function starts from the mark \
        of it. The compiler marks only a reference a receive matches, in the function \
        or in a caller it is handed back to: bound and not used, the wait for it is a \
        caller's.
        """
      },
      %{
        name: :matches_down,
        layer: 2,
        fields: [{:func, :func_id, "a function whose clause heads compare an argument to :DOWN"}],
        doc: """
        A function matching `:DOWN` in an argument or projected value, or the tag a monitor \
        taken in the function's own module names. Includes private helpers as well as \
        callbacks. A tag a monitor of another module names is not known here: a rule that \
        asks for its handler joins `monitor_option`'s tag with the clause's.
        """
      },
      %{
        name: :receive_down,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"},
          {:monitor, :instr_id, "the monitor call whose :DOWN a clause takes"}
        ],
        doc: """
        A receive clause accepting every reason for `:DOWN` from a monitor created in \
        the same function. The pinned reference must come from that monitor on every \
        path, with no intervening demonitor. Other restrictions on the message \
        disqualify it. The receive cannot outlast the monitored process.
        """
      },
      %{
        name: :receive_signal,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"},
          {:signal, {:one_of, :receive_signal_kind}, "'down' | 'exit'"}
        ],
        doc: """
        A receive clause accepting every exit reason for a pinned monitor reference \
        (`down`, including custom tags) or sender (`exit`). The pinned value may come \
        from outside the function. A possible preceding demonitor excludes `down` rows. \
        The receive is bounded by the target's lifetime while the monitor or link \
        remains active.
        """
      },
      %{
        name: :receive_takes_exit,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"}
        ],
        doc: """
        A receive clause that may accept a trapped exit: its head fixes tag `:EXIT` or \
        leaves the tag unrestricted. Atom patterns and other fixed tags are excluded. \
        Tuple arity is not checked.
        """
      },
      %{
        name: :receive_flush,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"},
          {:cancel, :instr_id, "the cancel_timer call whose false result it runs under"}
        ],
        doc: """
        A receive reached only after the earlier `cancel_timer` at `cancel` returns \
        `false`. Every path must take that result's false branch. An unchecked \
        cancellation does not qualify because a successful cancellation prevents message \
        delivery.
        """
      },
      %{
        name: :demonitor_call,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call site"},
          {:func, :func_id, "the cancelling function"},
          {:flush, {:one_of, :demonitor_flush}, "'flush' | 'no_flush'"}
        ],
        doc: """
        A demonitor call and whether `[:flush]` is present. Flushing removes an already \
        queued `:DOWN`; cancellation alone does not. Unresolved options use `no_flush` \
        so they cannot suppress a finding.
        """
      },
      %{
        name: :monitor_released_after,
        layer: 2,
        fields: [
          {:func, :func_id, "the calling function"},
          {:call, :instr_id, "a call in it that returns"}
        ],
        doc: """
        Every returning path after `call` releases its monitor by consuming the matching \
        `:DOWN`, demonitoring its reference, or calling a same-module helper recognized \
        as collecting on every return. Other receive clauses and timeout arms leave the \
        monitor live. Demonitoring need not flush; queued messages are checked \
        separately. Raising paths, closures, and cross-module waits are excluded.
        """
      },
      %{
        name: :receive_takes_down,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"}
        ],
        doc: """
        A receive clause with fixed tag `:DOWN`, regardless of restrictions on \
        reference, object, or reason. Catch-alls do not qualify.
        """
      },
      %{
        name: :receive_timeout_param,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"},
          {:param, :number, "0-based position of the function's parameter the timeout is"}
        ],
        doc: """
        A receive whose `after` timeout is the function's parameter `param` on every \
        path. `receive_start` calls it timed; a caller passing `:infinity` there \
        (`infinity_arg`) makes it wait with no timeout. A literal `:infinity` compiles \
        to an untimed wait and needs no row.
        """
      }
    ])
  end
end
