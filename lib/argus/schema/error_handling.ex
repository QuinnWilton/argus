defmodule Argus.Schema.ErrorHandling do
  @moduledoc """
  Layer-2 facts for exception handlers, result checks, timers, receives, and exit \
  signals. Exposed through `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :bare_rescue,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of try_start"},
          {:func, :func_id, "containing function ID"},
          {:guard_end, {:value, :span_end},
           "the handler's own last line marker, else `unended()`"}
        ],
        doc: "Try/catch handler that catches all exceptions without filtering or reraising."
      },
      %{
        name: :catch_class,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"},
          {:class, {:one_of, :catch_class},
           "a class the handler takes: 'error' | 'exit' | 'throw' | '*'"},
          {:span_end, {:value, :span_end},
           "the handler's own last line marker; `unended()` for a catch or none"}
        ],
        doc: """
        An exception class handled by the try at `id`: some path accepts the class and \
        returns without re-raising. Reason restrictions are allowed. `*` means no class \
        test, including Erlang `catch Expr`, which has no separate span. Re-raise-only \
        handlers have no row.
        """
      },
      %{
        name: :catch_total,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"},
          {:class, {:one_of, :catch_class}, "the class caught without a pattern on the reason"}
        ],
        doc: """
        An exception class caught without restricting its reason. No reason of that \
        class escapes the matching clause.
        """
      },
      %{
        name: :catch_tag,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"},
          {:class, {:one_of, :exception_class},
           "a class the clause catches: 'error' | 'exit' | 'throw'"},
          {:tag, :symbol, "an atom the clause compares against; the struct name for `rescue X`"}
        ],
        doc: """
        An atom compared in a handler clause, attributed to its exception class: a \
        clause that tests no class has a row for each. \
        Includes body comparisons, so it over-approximates handled reason tags. \
        Consumers check for missing tags; extra tags suppress findings.
        """
      },
      %{
        name: :catch_tuple_tag,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"},
          {:class, {:one_of, :exception_class},
           "a class the clause catches: 'error' | 'exit' | 'throw'"},
          {:tag, {:value, :clause_tag},
           "an atom the clause compares as a tuple's first element; `any()` for any tuple"}
        ],
        doc: """
        A tag matched at the head of an exception-reason tuple. Distinguishes `{:noproc, \
        _}` from bare `:noproc` and nested `{{:shutdown, _}, _}`. `any()` is a clause \
        accepting tuple reasons without testing their elements.
        """
      },
      %{
        name: :catch_inner_tag,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"},
          {:class, {:one_of, :exception_class},
           "a class the clause catches: 'error' | 'exit' | 'throw'"},
          {:tag, :symbol,
           "an atom the clause compares as the first element of the reason's first element"}
        ],
        doc: """
        A tag matched at the head of the reason's first tuple element, such as \
        `:shutdown` in `{{:shutdown, _}, _}`. Distinguishes a GenServer call's wrapped \
        shutdown reason from a plain `{:shutdown, _}` reason.
        """
      },
      %{
        name: :catch_falls_through,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"},
          {:tag, :symbol, "an atom compared on the path to the case"}
        ],
        doc: """
        A non-exhaustive `case` in a handler after comparison with `tag`. An unexpected \
        reason raises `CaseClauseError`. The tag distinguishes this case from \
        compiler-generated field-access checks.
        """
      },
      %{
        name: :try_call,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"},
          {:callee, :func_id, "the guarded call (Mod:fun/arity)"},
          {:call, :instr_id, "the guarded call's own instruction"},
          {:guard_end, {:value, :span_end},
           "the handler's last instruction: where a span over the catch ends"}
        ],
        doc: """
        A peer call protected by the try, whose failure the handler classifies. The \
        finding anchors at `call` because the try instruction may carry an earlier \
        source line.
        """
      },
      %{
        name: :try_wrapper_call,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"},
          {:call, :instr_id, "a call the try protects that is no boundary operation itself"}
        ],
        doc: """
        A try containing only boundary operations, non-raising instructions, and named \
        calls, including `call`. If every named callee is a `boundary_function`, the try \
        also qualifies as a boundary handler.
        """
      },
      %{
        name: :boundary_function,
        layer: 2,
        fields: [{:func, :func_id, "the function"}],
        doc: """
        A function containing only process-boundary operations and non-raising \
        instructions. Boundary operations include calls, casts, stops, sends, and \
        registrations (`Argus.Extractors.ErrorHandling.Boundary`).
        """
      },
      %{
        name: :try_boundary,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"}
        ],
        doc: """
        A try protecting only external-state operations and non-raising instructions, or \
        only log construction and emission. A catch-all here handles peer, port, \
        registration, or logging failures rather than errors in arbitrary application \
        code (`Argus.Extractors.ErrorHandling.Boundary`).
        """
      },
      %{
        name: :try_releases,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"}
        ],
        doc: """
        A try protecting nothing but the runtime's releases of a resource (a close, a \
        delete, a cancelled timer), boundary operations and non-raising instructions \
        (`Argus.Extractors.ErrorHandling.Release`).
        """
      },
      %{
        name: :try_release_call,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"},
          {:call, :instr_id, "a call it protects to a function named for a release"}
        ],
        doc: """
        A try protecting only releases, boundary operations and non-raising \
        instructions, where `call` calls a function of the program or a dependency \
        named for a release (`close`, `stop`, `delete`, ...): a release when its callee \
        is a `release_function`.
        """
      },
      %{
        name: :release_function,
        layer: 2,
        fields: [{:func, :func_id, "the function"}],
        doc: """
        A function named for a release (`close`, `stop`, `delete`, ...) whose clause \
        heads cannot fail to match: no FunctionClauseError for its caller's bug.
        """
      },
      %{
        name: :try_pure_runtime,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"}
        ],
        doc: """
        Every call a try protects is a pure runtime function (`Argus.EffectModel`): \
        what it raises is a runtime function's verdict on its input.
        """
      },
      %{
        name: :rescue_returns_error,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try instruction"},
          {:func, :func_id, "the function"}
        ],
        doc: """
        A bare rescue whose handler returns `error` or an `{:error, _}` tuple: the \
        caller learns that the guarded code failed, though not why \
        (`Argus.Extractors.ErrorHandling.Release`).
        """
      },
      %{
        name: :try_covers,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"},
          {:call, :instr_id, "a call inside its protected region"},
          {:kind, {:one_of, :try_kind},
           "'try' | 'catch' (Erlang's `catch Expr`, which takes every class)"}
        ],
        doc: """
        A call reachable from the try at `id` before its `try_end`. Nested protected \
        calls belong to both tries; calls in a nested handler belong only to the outer \
        try. `catch_total` and `catch_tag` describe the handler at the same `id`.
        """
      },
      %{
        name: :try_covers_closure,
        layer: 2,
        fields: [
          {:id, :instr_id, "the try (or catch) instruction"},
          {:func, :func_id, "the function"},
          {:closure, :func_id, "a closure whose value only calls inside the region read"}
        ],
        doc: """
        Every use of a closure value invokes or passes it to a call within the try's \
        protected region. The closure may be constructed outside the try, but cannot \
        escape through a return, store, or send. Rules separately check whether \
        execution moves to another process; `fun_handed` alone cannot prove exclusive \
        use here.
        """
      },
      %{
        name: :raise_source,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:via, {:value, :acts_through},
           "`own_code()`, `dynamic()`, or a callee (`callee(Mod:fun/arity)`)"}
        ],
        doc: """
        A way `func` can raise that no try taking every class covers: an instruction of \
        its own, a failing clause head included (`own_code()`), a call through a fun or an \
        apply (`dynamic()`), or a call to `via`, which raises out of `func` when it raises. \
        A function with no row raises nothing; whether its callees do is the rules' \
        question (`Argus.Extractors.ErrorHandling.RaiseSources`).
        """
      },
      %{
        name: :rpc_result,
        layer: 2,
        fields: [
          {:id, :instr_id, "the rpc call site"},
          {:func, :func_id, "the function"},
          {:handling, {:one_of, :rpc_handling},
           "'badrpc' | 'boolean' | 'case' | 'matched' | 'returned' | 'other'"}
        ],
        doc: """
        How an RPC result is used: compared with `:badrpc`, tested as a boolean, matched \
        by shape, matched by wildcard, returned, or passed on unchecked. Shape matching \
        in a function with a clause-less exit may raise on `{:badrpc, _}`; boolean tests \
        treat that tuple as truthy.
        """
      },
      %{
        name: :result_tested,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call"},
          {:func, :func_id, "the function making it"},
          {:callee, :func_id, "what it calls (Mod:fun/arity)"},
          {:how, {:one_of, :result_test}, "'case' | 'boolean' | 'returned'"}
        ],
        doc: """
        How a non-runtime call's result is used when the function never compares with \
        `:badrpc`: shape-matched with a possible clause-less exit, boolean-tested, or \
        returned. Extends `rpc_result` to wrappers. Excludes compiler-generated callees \
        and predicates ending in `?`, whose RPC sites are reported directly.
        """
      },
      %{
        name: :timer_arm,
        layer: 2,
        fields: [
          {:id, :instr_id, "the send_after / send_interval site"},
          {:func, :func_id, "the function"},
          {:target, {:one_of, :timer_target}, "'self' | 'other'"},
          {:message, {:value, :timer_message},
           "the message: a literal, the function's parameter, or a computed term"}
        ],
        doc: """
        An armed timer, its destination, and message source: a fixed literal (`literal`), \
        caller parameter (`param`, resolved via the values stage's `param_value`), or computed value \
        (`dynamic`). Refines `mailbox_writer` timer kinds.
        """
      },
      %{
        name: :receive_shape,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive (its loop_rec)"},
          {:func, :func_id, "the function it is in"},
          {:shape, {:value, :message},
           "what a clause takes: an atom, a tagged tuple, a pinned tuple, a map, any tuple, or anything"}
        ],
        doc: """
        A waiting receive clause's complete message shape: atom, tagged tuple, tuple \
        with a pinned first element, map, arbitrary tuple, or `any`. Unlike \
        `receive_pattern`, reads the whole head. Excludes `after 0` polls \
        (`Argus.Extractors.CallbackTag.MessageClauses.receive_shapes/2`).
        """
      },
      %{
        name: :start_timer_arm,
        layer: 2,
        fields: [
          {:id, :instr_id, "the :erlang.start_timer/3,4 site"},
          {:func, :func_id, "the function arming it"},
          {:target, {:one_of, :timer_target},
           "'self' when it arms the calling process, else 'other'"}
        ],
        doc: """
        An `:erlang.start_timer/3,4` and its destination. `self` requires `self()` on \
        every path. Its `{:timeout, ref, msg}` message carries a reference, so it is \
        excluded from `timer_arm` flush checks.
        """
      },
      %{
        name: :timer_tag,
        layer: 2,
        fields: [
          {:id, :instr_id, "the send_after / send_interval / start_timer site"},
          {:tag, :symbol, "the inspected atom"},
          {:arity, :number, "0 when the message is the atom, else the tuple's size"}
        ],
        doc: """
        A timer message's atom tag and arity: 0 for an atom, tuple size otherwise. \
        `:erlang.start_timer/3,4` uses tag `:timeout` and arity 3. Unresolved or other \
        message shapes have no row. Unlike `timer_arm.literal`, this identifies the tag \
        rather than the whole term.
        """
      },
      %{
        name: :timer_ref,
        layer: 2,
        fields: [
          {:id, :instr_id, "the send_after / send_interval site"},
          {:func, :func_id, "the function"},
          {:flow, {:one_of, :timer_ref_flow}, "'returned' | 'stored' | 'discarded' | 'dynamic'"},
          {:key, :symbol, "the inspected map key the ref is stored under, else ''"}
        ],
        doc: """
        Where a timer reference goes: returned, stored under a literal map key, \
        discarded before any read, or unknown. Discarded references cannot be used to \
        cancel the timer.
        """
      },
      %{
        name: :timer_cancel,
        layer: 2,
        fields: [
          {:id, :instr_id, "the cancel_timer site"},
          {:func, :func_id, "the function"},
          {:ref, {:value, :ident},
           "what names the reference: `field` (the map key it was read from), `param`, " <>
             "`local` (the arming site) or `dynamic()`"}
        ],
        doc: """
        The source of a cancelled timer reference: a map field, a parameter resolved \
        through `call_arg_field`, a local `send_after` site, or unknown.
        """
      },
      %{
        name: :timer_store,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:key, :symbol, "the inspected map key"},
          {:callee, :func_id, "the function whose result is stored"}
        ],
        doc: """
        A map update storing a call result under `key`. Combined with `returns_call`, \
        identifies the state field holding a timer reference.
        """
      },
      %{
        name: :timer_dropped,
        layer: 2,
        fields: [
          {:site, :instr_id, "the call"},
          {:func, :func_id, "the function making it"},
          {:callee, :func_id, "the arming helper of the module it calls"}
        ],
        doc: """
        A call to a same-module timer helper whose result is discarded before any read. \
        Follows `returns_call` wrappers to helpers with `timer_ref` value `returned`. \
        The discarded reference cannot be used to cancel the timer.
        """
      },
      %{
        name: :compares_exit,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"}
        ],
        doc: """
        A function comparing a term, or a tuple's first element, with the atom `:exit`: \
        a `{:exit, reason}` clause (what `Task.yield/2` reports of a crashed task) or a \
        `catch :exit, _`. Function-level: the compared value is not identified.
        """
      },
      %{
        name: :field_nil_test,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:key, :symbol, "the inspected map key"}
        ],
        doc: """
        A test comparing map field `key` with `nil` or `undefined`, or testing it for a \
        reference (`is_reference`), whose side with the field holding something calls \
        nothing. Supports checks for timers armed only when no reference is stored.
        """
      },
      %{
        name: :error_branch_call,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call (a tail call too)"},
          {:func, :func_id, "the function making it"}
        ],
        doc: """
        A call the function makes only once a value matched an error: on the branch a \
        test of `:error` or `{:error, _}` takes, and what that branch dominates \
        (`Argus.Extractors.ErrorHandling.ErrorBranch`). A timer armed there is a retry.
        """
      },
      %{
        name: :field_value_test,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:key, :symbol, "the inspected map key"},
          {:value, :symbol, "the literal atom or integer it is compared with, inspected"}
        ],
        doc: """
        A test comparing map field `key` with a literal. `field_nil_test` is the subset \
        for `nil` or `undefined`.
        """
      },
      %{
        name: :returned_update,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:key, :symbol,
           "the inspected map key, an Erlang record's field as its 0-based tuple position ({2}), " <>
             "or * for a whole state the fields do not spell"},
          {:value, :symbol, "the literal it is set to, inspected, or 'dynamic'"},
          {:tag, {:value, :clause_tag},
           "the tag of the clause the return is in, as clause_call spells it, or `any()` for a return every clause shares"}
        ],
        doc: """
        A field set in returned state, including maps or records inside callback return \
        tuples. Init sets every field it constructs; an unrecognized replacement state \
        uses key `*`. One row per first-argument clause tag. Used by field-gate and \
        restart-state rules.
        """
      },
      %{
        name: :returned_field_from,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:key, :symbol, "a field a return sets, as returned_update spells it"},
          {:site, :instr_id, "a call whose answer the field's value is made of"},
          {:how, :symbol,
           "'whole': the answer, or a term that holds it; '{i}': its element i; " <>
             "'part': another piece of it; 'argument': only through another call's arguments"}
        ],
        doc: """
        A returned state field derived from the result of call `site`. Records the whole \
        result, tuple element `{i}`, a deeper `part`, or dependence through another \
        call's `argument`. Local calls follow `returns_from`. Used to locate stored \
        monitor records and removal results (`Argus.Extractor.StateFields`).
        """
      },
      %{
        name: :returns_from,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:site, :instr_id, "a call in it whose answer what it returns is made of"}
        ],
        doc: """
        A return containing all or part of call `site`'s result. Includes tail calls \
        and, for remote tail calls, their arguments. Traces results through helpers; \
        `returned_field_from` identifies the caller's storage field.
        """
      },
      %{
        name: :returns_call,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:callee, :func_id, "the function whose result it returns"}
        ],
        doc: """
        A function returning a callee's result: by tail call, by a return that follows \
        the call, or by a return of the result kept across other work. Supports chains \
        of result-forwarding wrappers.
        """
      },
      %{
        name: :answers_call,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:site, :instr_id, "a call in it whose answer a return hands back"},
          {:depth, :number,
           "0: the answer itself, or its payload re-wrapped under a literal tag; " <>
             "1: the answer's payload (the pid of an `{:ok, pid}`)"}
        ],
        doc: """
        Every non-raising return forwards a listed call's result, its immediate payload, \
        or that payload rewrapped. Any unrelated return or deeper extraction removes all \
        rows for the function. This is the must-return counterpart of `returns_call`; \
        `Argus.Rules.Clientlib.Answers` chains it through wrappers (`Argus.Extractor.Answers`).
        """
      },
      %{
        name: :receive_pattern,
        layer: 2,
        fields: [
          {:id, :instr_id, "the receive's loop_rec"},
          {:func, :func_id, "the function"},
          {:message, {:value, :message},
           "the atom a clause matches, `atom(name)`, or `any()` for a pattern that is none"}
        ],
        doc: """
        A receive clause's literal atom pattern, or `any()` for other patterns. Used to \
        check whether a flush after `cancel_timer/1` accepts the timer message.
        """
      },
      %{
        name: :cancel_clause,
        layer: 2,
        fields: [
          {:id, :instr_id, "the cancel_timer site"},
          {:func, :func_id, "the handle_info/2 holding it"},
          {:message, :symbol, "the inspected atom the clause's head matches"}
        ],
        doc: """
        A cancellation inside a `handle_info/2` clause for a literal atom, with the head \
        test dominating the call and the message argument unchanged. A timer for this \
        message has already fired.
        """
      },
      %{
        name: :callback_ref_head,
        layer: 2,
        fields: [
          {:func, :func_id, "the callback"},
          {:callback, {:one_of, :server_handler}, "'handle_call' | 'handle_cast' | 'handle_info'"}
        ],
        doc: """
        A callback clause accepting a tuple headed by a reference, such as the `{ref, \
        result}` reply from an `async_nolink` task: its first element is tested with \
        `is_reference`, or compared with a value the callback holds.
        """
      },
      %{
        name: :mailbox_writer,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call site"},
          {:func, :func_id, "the function"},
          {:kind, :symbol,
           "'task' | 'task_nolink' | 'timer' | 'timer_bare' | 'cancel' | 'pubsub' | 'self'"}
        ],
        doc: """
        A call that can introduce non-request messages into the caller's mailbox, \
        including task replies, `:DOWN`, timers, subscription broadcasts, and \
        self-sends.
        """
      },
      %{
        name: :ignored_error_result,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID"},
          {:func, :func_id, "containing function ID"},
          {:callee, :func_id, "called function returning {:ok,_}|{:error,_}"}
        ],
        doc: "Call to function returning tagged tuple where result is not pattern matched."
      },
      %{
        name: :result_lost,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID"},
          {:func, :func_id, "containing function ID"},
          {:callee, :func_id, "called function returning {:ok,_}|{:error,_}"}
        ],
        doc: """
        Call to a function returning a tagged tuple, or to Task.Supervisor.start_child, \
        whose result is lost (`Argus.Extractor.ResultFate`): read on no path here, whole \
        or in a term built of it, or handed back to callers in the module of which one \
        loses it, whatever the others keep — a closure Enum.each runs, a comprehension \
        whose list is dropped, a helper one of whose callers drops it.
        """
      }
    ])
  end
end
