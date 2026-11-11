defmodule Argus.Rules.Core do
  @moduledoc """
  The core program: the one program that reads a module's primitive
  facts (`Argus.Rules.Edb`), and what it derives from them for every
  other program to read.

  Nothing in it joins across modules: a module's rows here are a
  function of that module's instructions alone, which is the grain
  extraction is cached at, so it is solved for the modules being
  extracted and never for a whole program (`Argus.Core`). A rule that
  needs another module's rows belongs to a stage, and reads what this
  program publishes.

  What it publishes are fact relations of `Argus.Schema`, under their
  names and in their files, with the rows the emitter writes for them: a
  reader cannot tell which wrote them, and which does is a switch
  (`Argus.Core`, "The switch"). They are declared here and not
  included from the generated modules, where they are inputs; a test
  holds each declaration to the schema's columns.

  ## What it derives

  The views of one instruction: a call and what it calls
  (`remote_call`, `local_call`, `bif_call`), whether it is a tail call,
  a send, a `try` or `catch` with its handler, and a closure made of a
  function. And `receive_start`, which follows a receive's
  empty-mailbox label to what the receive does when no message matches.

  Several of those carry a label's number, as their rows always have.
  The primitive facts name a label by its instruction, so the number is
  read off that instruction (`label_number`).

  ## Budget

  Each published relation is held to a row limit for one module, set
  many times above the most rows any module holds of one in the
  projects argus is measured on. A module that passes one is not solved
  here: its rows stay the emitter's and the module is reported
  (`Argus.Core`).
  """

  use Herbrand.Rules

  include Argus.Rules.Edb

  # ---------------------------------------------------------------------------
  # Calls
  # ---------------------------------------------------------------------------

  @doc "The opcodes that call a function of another module."
  relation remote_op(op: symbol)
  facts remote_op: [{"call_ext"}, {"call_ext_only"}, {"call_ext_last"}]

  @doc "The opcodes that call a function of the same module."
  relation local_op(op: symbol)
  facts local_op: [{"call"}, {"call_only"}, {"call_last"}]

  @doc "The opcodes that leave the function with their call."
  relation tail_op(op: symbol)

  facts tail_op: [
          {"call_only"},
          {"call_last"},
          {"call_ext_only"},
          {"call_ext_last"},
          {"apply_last"}
        ]

  @doc "Call to an external (remote) function."
  relation remote_call(id: instr_id, caller: func_id, mod: symbol, func: symbol, arity: number)

  rule remote_call(id: id, caller: caller, mod: mod, func: func, arity: arity) do
    instr(id, caller, op)
    remote_op(op)
    operand_mfa(id: id, pos: 1, mod: mod, name: func, arity: arity)
  end

  @doc "Call to a local (same-module) function by label or MFA."
  relation local_call(id: instr_id, caller: func_id, target: symbol, arity: number)

  rule local_call(
         id: id,
         caller: caller,
         target: mod <> ":" <> name <> "/" <> to_string(target_arity),
         arity: arity
       ) do
    instr(id, caller, op)
    local_op(op)
    operand_count(id: id, pos: 0, sub: 0, n: arity)
    operand_mfa(id: id, pos: 1, mod: mod, name: name, arity: target_arity)
  end

  @doc "Marks an instruction as a tail call."
  relation tail_call(id: instr_id)

  rule tail_call(id) do
    instr(id, _, op)
    tail_op(op)
  end

  # ---------------------------------------------------------------------------
  # Labels by number
  # ---------------------------------------------------------------------------

  @doc "The opcodes whose rows carry the number of the label at an operand position."
  relation labelled(op: symbol, pos: number)

  facts labelled: [{"bif", 1}, {"gc_bif", 1}, {"try", 1}, {"catch", 1}, {"loop_rec", 0}]

  @doc """
  The label an instruction names at the position its opcode is asked
  about (`labelled`): the label's instruction, and its number.
  """
  relation label_number(id: instr_id, at: instr_id, number: label)

  rule label_number(id, at, as(number, label)) do
    instr(id, _, op)
    labelled(op, pos)
    operand_label(id: id, pos: pos, sub: 0, target: at)
    operand_count(id: at, pos: 0, sub: 0, n: number)
  end

  relation has_label(id: instr_id)
  rule has_label(id), do: label_number(id: id)

  # ---------------------------------------------------------------------------
  # BIFs
  # ---------------------------------------------------------------------------

  @doc "A BIF, by its name and the number of its arguments."
  relation bif(id: instr_id, caller: func_id, name: symbol, arity: number)

  rule bif(id: id, caller: caller, name: name, arity: arity) do
    instr(id, caller, "bif")
    operand_name(id: id, pos: 0, sub: 0, name: name)
    operand_list(id, 3, arity)
  end

  rule bif(id: id, caller: caller, name: name, arity: arity) do
    instr(id, caller, "gc_bif")
    operand_name(id: id, pos: 0, sub: 0, name: name)
    operand_list(id, 3, arity)
  end

  @doc "Built-in function call. `fail` is 0 for a BIF with no fail label."
  relation bif_call(
             id: instr_id,
             caller: func_id,
             mod: symbol,
             func: symbol,
             arity: number,
             fail: label
           )

  rule bif_call(id: id, caller: caller, mod: ":erlang", func: name, arity: arity, fail: fail) do
    bif(id: id, caller: caller, name: name, arity: arity)
    label_number(id: id, number: fail)
  end

  rule bif_call(
         id: id,
         caller: caller,
         mod: ":erlang",
         func: name,
         arity: arity,
         fail: as(0, label)
       ) do
    bif(id: id, caller: caller, name: name, arity: arity)
    not has_label(id)
  end

  # ---------------------------------------------------------------------------
  # Sends, exception regions, closures
  # ---------------------------------------------------------------------------

  @doc "Send instruction (the `!` operator)."
  relation send_message(id: instr_id, caller: func_id)
  rule send_message(id, caller), do: instr(id, caller, "send")

  @doc "Start of a try block: `kind` is `try` or `catch`, `handler` its handler's label."
  relation try_start(id: instr_id, caller: func_id, kind: symbol, handler: label)

  rule try_start(id: id, caller: caller, kind: "try", handler: handler) do
    instr(id, caller, "try")
    label_number(id: id, number: handler)
  end

  rule try_start(id: id, caller: caller, kind: "catch", handler: handler) do
    instr(id, caller, "catch")
    label_number(id: id, number: handler)
  end

  @doc "A closure constructed by `parent_func` with target `closure_func`."
  relation closure_def(parent_func: func_id, closure_func: func_id)

  rule closure_def(parent, as(mod <> ":" <> name <> "/" <> to_string(arity), func_id)) do
    instr(id, parent, "make_fun3")
    operand_mfa(id: id, pos: 0, mod: mod, name: name, arity: arity)
  end

  # ---------------------------------------------------------------------------
  # Receives
  # ---------------------------------------------------------------------------

  @doc """
  The instructions a receive's empty-mailbox block comes to: `wait`
  sleeps until a message arrives, `wait_timeout` until one arrives or
  the timeout passes, and a bare `timeout` is `after 0`.
  """
  relation wait_op(op: symbol)
  facts wait_op: [{"wait"}, {"wait_timeout"}, {"timeout"}]

  @doc "A waiting instruction of a function, by its place in the function's layout."
  relation waits(func: func_id, index: number, op: symbol)

  rule waits(func, index, op) do
    instr(id, func, op)
    wait_op(op)
    instr_index(id, index)
  end

  @doc """
  The place of the first waiting instruction laid out at or after a
  receive's empty-mailbox label. A later receive's `wait` is not this
  one's, so only the first counts.
  """
  relation first_wait(id: instr_id, index: number)

  rule first_wait(id, first) do
    instr(id, func, "loop_rec")
    label_number(id: id, at: at)
    instr_index(at, from)
    first = min(index, over: waits(func: func, index: index) and index >= from)
  end

  @doc "A receive that sleeps with no timeout when no message matches."
  relation blocks(id: instr_id)

  rule blocks(id) do
    first_wait(id, first)
    instr(id: id, func: func)
    waits(func, first, "wait")
  end

  @doc """
  Start of a receive loop (`loop_rec`). `blocking` is 1 when its
  empty-mailbox block comes to a `wait`, and so can sleep for ever, and
  0 when it comes to a `wait_timeout` or to `after 0`.
  """
  relation receive_start(id: instr_id, caller: func_id, blocking: number, fail: label)

  rule receive_start(id: id, caller: caller, blocking: 1, fail: fail) do
    instr(id, caller, "loop_rec")
    label_number(id: id, number: fail)
    blocks(id)
  end

  rule receive_start(id: id, caller: caller, blocking: 0, fail: fail) do
    instr(id, caller, "loop_rec")
    label_number(id: id, number: fail)
    not blocks(id)
  end

  # ---------------------------------------------------------------------------
  # What is published, and its budget
  # ---------------------------------------------------------------------------

  output remote_call, file: "remote_call.facts"
  output local_call, file: "local_call.facts"
  output bif_call, file: "bif_call.facts"
  output tail_call, file: "tail_call.facts"
  output send_message, file: "send_message.facts"
  output try_start, file: "try_start.facts"
  output closure_def, file: "closure_def.facts"
  output receive_start, file: "receive_start.facts"

  limit remote_call, 250_000
  limit local_call, 250_000
  limit bif_call, 250_000
  limit tail_call, 250_000
  limit send_message, 250_000
  limit try_start, 250_000
  limit closure_def, 250_000
  limit receive_start, 250_000
end
