defmodule Argus.Rules.Analyses.Mailbox.UnreceivedMessages do
  @moduledoc """
  Messages sent to a spawned process whose receives cannot take them.
  """

  use Herbrand.Rules

  @doc """
  Messages never received by a spawned process

  Follow sends to process targets and check every receive on their same-process call
  paths. Report literal atoms or tagged tuples only when the process has a receive and
  no clause can accept the message. Exclude processes reaching opaque calls, behaviour
  enter_loop, or hibernate, whose later receives cannot be inspected. Unconsumed
  messages remain queued and are rescanned.
  """
  relation unreceived_message(
             mod: module_name,
             func: func_id,
             site: instr_id,
             message: message,
             runs: symbol,
             starter: func_id,
             spawn: instr_id,
             receive: instr_id
           )

  output unreceived_message

  @doc """
  A send targets a spawned function with receives, none accepting the message. Check
  each possible root separately when a spawn has multiple targets.
  """
  relation message_never_received(send: instr_id, spawn: instr_id, runs: runs, message: message),
    private: true

  rule message_never_received(send: send, spawn: spawn, runs: runs, message: message) do
    sends_to_spawned(send: send, spawn: spawn, runs: runs, message: message)
    runs_a_receive(runs)
    not receive_takes(runs, message)
    not receive_takes_anything(runs)
    not receives_out_of_sight(runs)
  end

  rule unreceived_message(
         mod: mod,
         func: func,
         site: send,
         message: message,
         runs: spelled,
         starter: starter,
         spawn: spawn,
         receive: recv
       ) do
    message_never_received(send: send, spawn: spawn, runs: runs, message: message)
    send_target(id: send, func: func, message: message)
    function_def(func: func, mod: mod)
    process_start(id: spawn, func: starter, kind: "spawn", runs: runs)
    process_receive(runs, recv)
    runs_text(runs, spelled)
  end

  @doc """
  The send at `send` sends a literal `message` that points-to
  (`Argus.Rules.Clientlib.Sends`) follows to the process started at `spawn`, running `runs`.
  """
  relation sends_to_spawned(send: instr_id, spawn: instr_id, runs: runs, message: message),
    private: true

  rule sends_to_spawned(send: send, spawn: spawn, runs: runs, message: message) do
    send_target(id: send, message: message, process: p)
    message != {:dynamic}
    not approximated_process(p)
    instance(p, b)
    process_start(id: spawn, process: b, kind: "spawn", runs: runs)
  end

  # A target only the field-insensitive pass resolves is a process the send may reach,
  # not one it does: the send counts only when every target is an instance of that one
  # spawn.
  rule sends_to_spawned(send: send, spawn: spawn, runs: runs, message: message) do
    send_target(id: send, message: message, process: p)
    message != {:dynamic}
    approximated_process(p)
    instance(p, b)
    process_start(id: spawn, process: b, kind: "spawn", runs: runs)
    not sends_beyond(send, b)
  end

  @doc """
  The send at `send`, one of whose approximated targets is an instance of `base`, may
  reach a process that is not one.
  """
  relation sends_beyond(send: instr_id, base: object), private: true

  rule sends_beyond(send, b) do
    send_target(id: send, process: p)
    approximated_process(p)
    instance(p, b)
    send_target(id: send, process: q)
    not instance(q, b)
  end

  # What the process runs: the spawned function and what it calls in its
  # own process.
  instance spawned_reach = Forward[root: runs]

  rule spawned_reach.edge(f, g) do
    own_stack_edge(f, g)
    not side_call(f, g)
  end

  rule spawned_reach.root(r, g) do
    sends_to_spawned(runs: r)
    r = {:function, g}
  end

  @doc "A receive the process runs."
  relation process_receive(runs: runs, receive: instr_id), private: true

  rule process_receive(r, id) do
    spawned_reach.reaches(r, g)
    receive_pattern(id: id, func: g)
  end

  relation runs_a_receive(runs: runs), inline: true, private: true

  rule runs_a_receive(r), do: process_receive(runs: r)

  @doc "A clause of a receive the process runs takes the message by name."
  relation receive_takes(runs: runs, message: message), private: true

  rule receive_takes(r, {:atom, name}) do
    spawned_reach.reaches(r, g)
    receive_pattern(func: g, message: name)
    name != "any"
  end

  @doc """
  A clause of a receive the process runs matches anything receive_pattern
  reads as "any" (a variable, a tuple pattern, a guard).
  """
  relation receive_takes_anything(runs: runs), private: true

  rule receive_takes_anything(r) do
    spawned_reach.reaches(r, g)
    receive_pattern(func: g, message: "any")
  end

  @doc """
  The process runs code whose receives are not the program's to read
  (hides_receives, `Argus.Rules.Clientlib.Receive`).
  """
  relation receives_out_of_sight(runs: runs), private: true

  rule receives_out_of_sight(r) do
    spawned_reach.reaches(r, g)
    hides_receives(g)
  end
end
