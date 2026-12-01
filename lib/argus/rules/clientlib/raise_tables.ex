defmodule Argus.Rules.Clientlib.RaiseTables do
  @moduledoc """
  The calls that raise instead of returning, as facts, and which of them
  each walk of the host counts.

  A call that raises hands its caller no value: a path that ends in one
  returns nothing, and control does not fall into what the compiler laid
  after it. Many walks ask that of a call, and each held a list of its
  own. `raising_call` is the one list. Each walk is a reader with a
  name, and the relations beside the list say what it counts: the
  classes of raise it asks about (`raising_call_reader`), and the calls
  of those classes it leaves out (`raising_call_uncounted`). Every
  reader compares the arity: `erlang:exit/2` sends a signal and
  returns, and is a raise to none.

  A package that knows another call that never returns states it as a
  fact of `raising_call`. The host's predicate (`Argus.Raises`) is
  generated from the facts here when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that raises instead of returning, and the class of what it
  raises: `error`, `exit`, `throw`; `raise` for `erlang:raise/3`, whose
  class is its first argument; `nif_error` for the stub a NIF's Erlang
  body calls.
  """
  relation raising_call(mod: symbol, name: symbol, arity: number, class: symbol)

  facts raising_call: [
          {":erlang", "error", 1, "error"},
          {":erlang", "error", 2, "error"},
          {":erlang", "error", 3, "error"},
          {":erlang", "exit", 1, "exit"},
          {":erlang", "throw", 1, "throw"},
          {":erlang", "raise", 3, "raise"},
          {":erlang", "nif_error", 1, "nif_error"},
          {":erlang", "nif_error", 2, "nif_error"}
        ]

  @doc """
  A walk of the host that asks whether a call raises, and a class of
  raise it counts. A walk asks about a class for what the raise ends:
  a path through a function (every class), or the process running a
  callback (`state_gate_crash` and `gen_statem` leave `throw` out,
  which a behaviour takes for the callback's result, and `raise`, whose
  class the call does not spell).

  Three readers ask for what a raise ends in their own walk:
  `term_flow_library` models a term raised as an error as the end of
  the flow it was in, and leaves `throw` out, which is control flow
  whose value is caught and used; `term_validation` asks whether a
  call a validator makes only fails; `catch_clauses` whether a handler
  raises again what it caught, which the call alone does not say: the
  walk also asks that the raise is handed the caught value, under the
  class it was caught as (`Argus.Extractors.ErrorHandling.CatchClauses`).
  """
  relation raising_call_reader(reader: symbol, class: symbol)

  facts raising_call_reader: [
          {"never_returns", "error"},
          {"never_returns", "exit"},
          {"never_returns", "throw"},
          {"never_returns", "raise"},
          {"never_returns", "nif_error"},
          {"state_gate_step", "error"},
          {"state_gate_step", "exit"},
          {"state_gate_step", "throw"},
          {"state_gate_step", "raise"},
          {"state_gate_step", "nif_error"},
          {"state_gate_crash", "error"},
          {"state_gate_crash", "exit"},
          {"state_gate_crash", "nif_error"},
          {"gen_statem", "error"},
          {"gen_statem", "exit"},
          {"gen_statem", "nif_error"},
          {"bounded", "error"},
          {"bounded", "exit"},
          {"bounded", "throw"},
          {"bounded", "raise"},
          {"bounded", "nif_error"},
          {"argv", "error"},
          {"argv", "exit"},
          {"argv", "throw"},
          {"argv", "raise"},
          {"argv", "nif_error"},
          {"instr", "error"},
          {"instr", "exit"},
          {"instr", "throw"},
          {"instr", "raise"},
          {"instr", "nif_error"},
          {"clause_call", "error"},
          {"clause_call", "exit"},
          {"clause_call", "throw"},
          {"clause_call", "raise"},
          {"clause_call", "nif_error"},
          {"monitor", "error"},
          {"monitor", "exit"},
          {"monitor", "throw"},
          {"monitor", "raise"},
          {"monitor", "nif_error"},
          {"error_handling", "error"},
          {"error_handling", "exit"},
          {"error_handling", "throw"},
          {"error_handling", "raise"},
          {"error_handling", "nif_error"},
          {"raising_tail_blocks", "error"},
          {"raising_tail_blocks", "exit"},
          {"raising_tail_blocks", "throw"},
          {"raising_tail_blocks", "raise"},
          {"raising_tail_blocks", "nif_error"},
          {"term_flow_library", "error"},
          {"term_flow_library", "exit"},
          {"term_flow_library", "raise"},
          {"term_validation", "error"},
          {"term_validation", "exit"},
          {"term_validation", "throw"},
          {"catch_clauses", "error"},
          {"catch_clauses", "exit"},
          {"catch_clauses", "throw"},
          {"catch_clauses", "raise"}
        ]

  @doc """
  A call of a class a reader counts that the reader does not count.
  `term_validation` asks about the raises whose one argument is the
  reason, so `error/2,3` are not its calls.
  """
  relation raising_call_uncounted(reader: symbol, mod: symbol, name: symbol, arity: number)

  facts raising_call_uncounted: [
          {"term_validation", ":erlang", "error", 2},
          {"term_validation", ":erlang", "error", 3}
        ]

  @doc """
  A call a reader counts as raising: a row of `raising_call` of one of
  the reader's classes that `raising_call_uncounted` does not take out.
  The join is stated here, once, and the host reads its rows
  (`Argus.Raises`, by `Argus.Tables.derived/1`).
  """
  relation raising_call_counted(reader: symbol, mod: symbol, name: symbol, arity: number)

  rule raising_call_counted(reader: reader, mod: mod, name: name, arity: arity) do
    raising_call(mod: mod, name: name, arity: arity, class: class)
    raising_call_reader(reader, class)
    not raising_call_uncounted(reader: reader, mod: mod, name: name, arity: arity)
  end
end
