# Mailbox and callback protocols

[Bug-class catalog](../bug-classes.md)

Mailbox findings need evidence of a message, reply or repeated acquisition. A
missing catch-all alone is not a finding: a handler can deliberately accept only
the messages its protocol permits.

## Messages without handlers

`unhandled_info` describes a known message and what happens when it reaches the server.

| Fallback | Meaning | Usual severity |
|---|---|---|
| `crash` | No compatible handle_info clause or receive. | error for direct sends/timers; warning for runtime events |
| `state_crash` | No matching gen_statem info handler, and a state can reject it. | error for direct sends/timers; warning for runtime events |
| `catch_all` | Only a logging or ignoring catch-all accepts it. | info; warning for monitor and socket events |
| `default` | Only GenServer's injected default handler accepts it. | warning |

Message sources include sends, self-timers, monitors, node events, port output,
linked-process exits, tasks, sockets and replies arriving after a timed receive.
Tags and tuple shapes both matter. `start_timer` delivers `{:timeout, ref, message}`,
not the bare message. DOWN and EXIT handlers must accept every relevant reason;
a clause restricted to normal exits does not cover crashes.

The analysis may accept a compatible receive anywhere on the server's own stack
without proving that it consumes this message in time. Dynamic messages, unresolved
targets and state-dependent protocols limit coverage. For gen_statem, handling in
one state can suppress a finding even when another reachable state rejects it.
A send whose targets only the selective points-to stage's field-insensitive pass resolves is
reported only when every process it may reach is one of that module's servers.

### Task results

`source=task` · **warning**

An uncollected `Task.Supervisor.async_nolink` sends both `{ref, result}` and DOWN.
Handling the two-element reply alone does not handle the monitor message. Await,
yield or shut down the task, or handle its protocol explicitly. The analysis checks
shapes rather than all possible task return values.

### Late replies

`source=late` · **warning**

A timed receive on a server's stack can expire before a spawned reply or subscribed
event arrives. The eventual message then reaches the server's ordinary handler.
Handle or correlate late messages; unsubscribing does not remove ones already queued.
Recognition is limited to the modeled spawn/subscription and receive shapes.

### Socket closure

`source=socket` · **warning** for every fallback

An active TCP/TLS socket sends `tcp_closed` or `ssl_closed`. A server that crashes on
or ignores that event can retain a dead connection. Active modes and socket kind are
inferred from supported connect/setopts calls and forwarded literal options. Unknown
transport or ownership flow can weaken the match.

## Unhandled gen_statem timeouts

`unhandled_timeout` · **error**

The machine arms an event timeout, named generic timeout or state timeout without a
handler for the resulting event type. These arrive as `:timeout`, `{:timeout, name}`
and `:state_timeout`, respectively; they are not ordinary `:info` messages.
The check is module-wide and does not prove state-specific timing or cancellation.

## Messages a spawned process never receives

`unreceived_message` · **warning**

A literal tagged message reaches a spawned process whose visible receives cannot
accept it. It remains queued and may be scanned repeatedly. The process must have
at least one receive; unresolved apply, function-value calls, enter_loop and
hibernate paths prevent a claim that all its receives are known.

## Cancelling without flushing

`timer_cancel_without_flush` · **warning**

A timer is cancelled and re-armed, but a previously delivered message remains.
Without a timer-specific identity, that message can trigger the next cycle early
or twice. The analysis follows stored references and local arm/cancel pairs.
Termination-only cancellation, cancellation in the timer's own handler and a
recognized later flush are excluded.

An initialization watchdog can still matter when handle_info acts on its stale
message. Flush recognition is conservative and does not prove every runtime path.
Using references or generations to reject stale messages can make the protocol
clearer than relying on cancellation alone.

## Starting a second periodic loop

`timer_loop_rearmed` · **warning**

A handler re-arms its timer on every continuing path, and another repeated callback
arms the same message again. If the existing reference is discarded, or neither
cancelled nor guarded when retained, multiple timer chains accumulate.

The model uses literal self-messages and recognized state fields. Once-only sites,
known cancellation and nil guards can suppress it. It does not infer every keyed
or application-specific timer protocol.

## Repeated live monitors

`monitor_leak` · **warning** for `wait` and `ended`; **info** for `dropped`

A process can monitor the same target again while an earlier monitor remains live.
The site must be reachable in [repeated execution](../design/analysis-model.md#startup-and-repeated-execution),
the target must not be proven freshly started, and some returning path must leave
the monitor live. A discarded reference alone does not establish repetition.

| Kind | How another monitor can accumulate |
|---|---|
| `wait` | A timeout, reply or other return ends a wait without releasing the monitor. A caller that catches a timeout exception can also keep the monitor alive. |
| `ended` | A callback removes stored bookkeeping while the target may still live, allowing another registration. |
| `dropped` | Repeated work discards the reference without a recognized state guard. Repetition of the same target remains a protocol assumption. |

A release consumes the matching DOWN or demonitors the reference. Helper releases
must cover every path; releases by callers count only when every caller releases it.
Demonitor without flush releases the live monitor but can leave a queued DOWN.
That stale message is a separate mailbox issue.

A monitor taken with options (`Process.monitor/2`, `:erlang.monitor/3`) is read with
them. With `tag: t` the monitor's end arrives as `{t, ref, …}` in place of `{:DOWN, …}`:
a receive clause or a callback clause for `t` is its DOWN clause. With
`alias: :reply_demonitor` receiving the reply ends the monitor, so a receive clause
that takes a message carrying the reference releases it; a timeout of the same wait
still leaves it live. That is followed only where the wait is in the function that
took the monitor: a wait in a helper or a closure reports nothing for such a monitor.
`alias: :demonitor` and `:explicit_unalias` do not change when the monitor ends.
Options that are not a literal list are unknown, and a monitor taken with them is not
reported.

For `ended`, the removed record must derive from the monitor reference or target PID.
If registration checks a store for that PID, only removal from that store permits
reacquisition. Clearing an unrelated index does not. A scalar reset must lose the
last usable reference, or lose the PID record after the reference was discarded.
Removing the dead target's record in a DOWN handler is normally safe; clearing other
live targets' records is not. A clause that drops the records releases their monitors
when it, a helper it calls, or a closure it hands to a call demonitors.

Freshness must hold for every return origin. A get-or-start API that can return an
existing PID is not a fresh start. Once-only sites and complete releases are excluded.

Store matching is mostly by field or table, so it can conflate different monitors.
Unsupported nested fields, updates and return shapes can hide retention or release.
A guarded caller does not establish that every caller is guarded, and the model does
not fully distinguish clearing another monitor's record in a DOWN clause. External
entry points also need judgment: a short-lived request process may safely leave
monitors active until it exits, and a protocol may prevent repeated registration.

## Task lifecycle defects

`task_result_defect` has these variants:

| Kind | Meaning | Severity |
|---|---|---|
| `never_awaited` | A linked async task is neither collected, returned on every path, nor handled through a recognized reply clause. | warning |
| `yield_linked` | The caller expects yield to report a task crash but is linked and not trapping exits at the start. | warning |
| `linked_in_library` | Library code links a task to an unknown caller and awaits it internally. | info |

The caller can die before yield reports the failure. `yield_linked` needs evidence
of that expectation: the owner, a function it hands the result to, or a caller it
may hand the result back to (or a closure of one of them) compares a term with
`:exit` (a `{:exit, reason}` clause). The comparison is function-level. `Task.yield(t, ms) || Task.shutdown(t)` taking only a reply or
`nil` crashes with the task as `Task.await` would, and is not reported.

In a trapping caller, normal
linked exits can also become unexpected mailbox messages. Collection and return
tracking are approximate; use the finding's start and handler evidence to check
the actual task protocol.

## Requests and replies that break the callback contract

`reply_defect` · **error**

| Kind | Defect |
|---|---|
| `unhandled_call`, `unhandled_cast` | A module sends its own server a tag the matching callback cannot handle. |
| `dropped_from` | A handle_call return defers the reply on a path that never reads or retains from. |
| `statem_unreplied` | A gen_statem call path returns without replying, postponing or passing from onward. |

A deferred reply needs an address retained for later use. A missing reply leaves the
caller waiting until its timeout, potentially forever for gen_statem calls. A gen_statem
call no clause expects falls to a clause that takes it by `_`: the finding is placed at
a line its body passes, or, when the clause calls nothing, at the clause's head as the
module's debug information spells it, and names that head, so it is not read as being
about a clause of the same function that answers. A module without debug information
keeps the function's place and says the clause is another. `from` captured by a fun,
kept in a record field or handed to a fun that is called counts as kept. With
state enter calls, a state whose every enter call stops the machine handles no call
and is not reported. Reading
or forwarding from is only evidence that a later reply is possible, not proof it
will happen. Dynamic request targets, targets the selective points-to stage's
field-insensitive pass resolves to more than the module's own servers, and broad tag matching can hide
defects.

## Registering during LiveView's static render

`static_render_registration` · **warning**

A mount, params, component or on-mount callback subscribes, arms a self-timer or
monitors without a recognized connected guard. During static rendering this registers
the HTTP connection process, and the connected render may register again. Keep
connection-specific work behind the appropriate connected check. Guards and hooks
outside the modeled patterns can be missed.

## Repeated subscriptions

`repeated_subscription` · **warning**

A repeated callback subscribes on each run without a recognized unsubscribe or
once-only/state guard. Multiple subscriptions can deliver duplicate broadcasts.
The rule follows same-process helpers but does not prove that every unsubscribe
matches the topic and path of the subscribe. See the [execution-phase model](../design/analysis-model.md#startup-and-repeated-execution).

## Implementation

[Rules](https://github.com/QuinnWilton/argus/blob/main/lib/argus/rules/analyses/mailbox.ex), one module per family under [`analyses/mailbox/`](https://github.com/QuinnWilton/argus/tree/main/lib/argus/rules/analyses/mailbox) · [Output schema and finding builder](https://github.com/QuinnWilton/argus/blob/main/lib/argus/analyses/mailbox.ex).
