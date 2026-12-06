defmodule Argus.Rules.Clientlib.TimerFlush do
  @moduledoc """
  Timer-flush recognition.
  `flush_receive`: an unbounded receive reached only after cancel_timer returns false,
  accepting the timer's message. An unchecked cancellation cannot establish this.
  `flush_poll`: a bounded matching receive after cancellation; it cannot hang
  regardless of the cancellation result.
  Match a known timer literal, start_timer's timeout tuple, or a catch-all. If the
  module's timer/message is unknown, allow a possible match; known incompatible
  literals do not qualify.
  `armed_literal` resolves literal messages at the arm site or from the literals the
  arming function's parameter may hold (the values stage, through any chain of
  callers), and records the destination. Runtime-built messages have no row. Used by
  flush and stale-timer checks.
  """

  use Herbrand.Rules

  relation armed_literal(site: instr_id, func: func_id, target: timer_target, message: symbol)

  rule armed_literal(site: id, func: a, target: t, message: lit) do
    timer_arm(id: id, func: a, target: t, message: {:literal, lit})
  end

  rule armed_literal(site: id, func: a, target: t, message: lit) do
    timer_arm(id: id, func: a, target: t, message: {:param, _})
    arms_from_param(id, a, p)
    param_value(a, p, lit)
  end

  @doc """
  A self-timer's literal message and the tag a callback's clause takes it by: the
  atom itself or a tuple's first element, read at the site (`timer_tag`), and for a
  message a caller supplies, the atom it is. A tuple a caller supplies has no row:
  its text names no tag.
  """
  relation self_arm_tag(site: instr_id, func: func_id, literal: symbol, tag: symbol)

  rule self_arm_tag(site: a, func: f, literal: lit, tag: tag) do
    armed_literal(site: a, func: f, target: "self", message: lit)
    timer_tag(id: a, tag: tag)
  end

  rule self_arm_tag(site: a, func: f, literal: lit, tag: lit) do
    armed_literal(site: a, func: f, target: "self", message: lit)
    not timer_tag(id: a)
    not spells_tuple(lit)
  end

  @doc """
  The timer at `id` in `func` sends the message its parameter `pos` holds.
  """
  relation arms_from_param(id: instr_id, func: func_id, pos: number)

  rule arms_from_param(id, a, n) do
    timer_arm(id: id, func: a, message: {:param, n})
  end

  @doc """
  The cancel_timer call at `cancel` (Process.cancel_timer/1,2 inline to
  it).
  """
  relation cancels_timer(cancel: instr_id), private: true, inline: true

  rule cancels_timer(cancel), do: remote_call(id: cancel, mod: ":erlang", func: "cancel_timer")

  relation timer_message(mod: module_name, message: symbol), private: true

  rule timer_message(mod, lit) do
    armed_literal(func: a, message: lit)
    function_def(func: a, mod: mod)
  end

  relation timer_message_unknown(mod: module_name), private: true

  rule timer_message_unknown(mod) do
    timer_arm(func: a, message: {:dynamic})
    function_def(func: a, mod: mod)
  end

  # A message from a parameter whose literals are not all known: some caller
  # hands it a computed one, or a caller the program does not show may arm it.
  rule timer_message_unknown(mod) do
    arms_from_param(func: a, pos: p)
    not param_complete(a, p)
    function_def(func: a, mod: mod)
  end

  relation takes_timer_message(receive: instr_id), private: true

  rule takes_timer_message(id), do: receive_pattern(id: id, message: {:any})
  rule takes_timer_message(id), do: receive_pattern(id: id, message: {:atom, ":timeout"})

  rule takes_timer_message(id) do
    receive_pattern(id, f, {:atom, lit})
    function_def(func: f, mod: mod)
    timer_message(mod, lit)
  end

  relation waits_for_other(receive: instr_id), private: true

  rule waits_for_other(id) do
    receive_pattern(id: id, func: f)
    function_def(func: f, mod: mod)
    timer_message(mod: mod)
    not timer_message_unknown(mod)
    not takes_timer_message(id)
  end

  relation flush_receive(receive: instr_id)

  rule flush_receive(id) do
    receive_start(id: id, blocking: 1)
    receive_flush(id: id)
    not waits_for_other(id)
  end

  relation flush_poll(receive: instr_id)

  rule flush_poll(id) do
    receive_start(id: id, blocking: 0)
    after_cancel_timer.runs_after(after: id)
    not waits_for_other(id)
  end

  instance after_cancel_timer = RunsAfter, asked: cancels_timer

  # Prerequisites: Argus.Rules.Clientlib.Imports (for the staged values),
  # Argus.Rules.Clientlib.Otp and Argus.Rules.Clientlib.Order (RunsAfter).

  @doc """
  helper_cancels_field(caller, site, cancel, key): a same-module helper called on
  caller's stack reads field key and cancels its timer at cancel. Shared by mailbox
  flush-scope and timer-loop rules.
  """
  relation helper_cancels_field(caller: func_id, site: instr_id, cancel: instr_id, key: symbol)

  rule helper_cancels_field(caller: g, site: s, cancel: cancel, key: key) do
    timer_cancel(id: cancel, func: c, ref: {:field, key})
    call_instr(g, c, s)
    function_def(func: c, mod: mod)
    function_def(func: g, mod: mod)
  end
end
