defmodule Argus.Rules.Clientlib.RaiseTables do
  @moduledoc """
  The calls that raise instead of returning, as facts, and which of them
  each walk of the host counts.

  A call that raises hands its caller no value: a path that ends in one
  returns nothing, and control does not fall into what the compiler laid
  after it. Many walks ask that of a call, and each held a list of its
  own. `raising_call` is the one list. The lists differed, so each walk
  is a reader with a name, and the relations beside the list say
  exactly what it counts: the classes of raise it asks about
  (`raising_call_reader`), the calls of those classes it leaves out
  (`raising_call_uncounted`), and the names it takes for a raise at any
  arity (`raising_call_assumed`). A row of `raising_call_uncounted` or
  `raising_call_assumed` is a difference from the table that nothing
  explains: each is kept so that no walk answers differently than it
  did, and is there to be removed.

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

  The readers `gen_statem` and `bounded` leave `nif_error` out with
  nothing to say why.

  Three readers ask for what a raise ends in their own walk:
  `term_flow_library` models a term raised as an error as the end of
  the flow it was in, and leaves `throw` out, which is control flow
  whose value is caught and used; `term_validation` asks whether a
  call a validator makes only fails; `catch_clauses` whether a handler
  raises again what it caught.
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
          {"bounded", "error"},
          {"bounded", "exit"},
          {"bounded", "throw"},
          {"bounded", "raise"},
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
  A call of a class a reader counts that the reader does not count: its
  list held the other arities of the name and not this one.
  `term_validation` asks about the raises whose one argument is the
  reason, so `error/2,3` are not its calls.
  """
  relation raising_call_uncounted(reader: symbol, mod: symbol, name: symbol, arity: number)

  facts raising_call_uncounted: [
          {"argv", ":erlang", "error", 3},
          {"argv", ":erlang", "nif_error", 2},
          {"instr", ":erlang", "error", 3},
          {"instr", ":erlang", "nif_error", 2},
          {"term_validation", ":erlang", "error", 2},
          {"term_validation", ":erlang", "error", 3},
          {"catch_clauses", ":erlang", "error", 3}
        ]

  @doc """
  A name a reader takes for a raise at every arity: it compares the
  function's name and not its arity. `erlang:exit/2` is so counted, and
  it sends a signal and returns.
  """
  relation raising_call_assumed(reader: symbol, mod: symbol, name: symbol)

  facts raising_call_assumed: [
          {"clause_call", ":erlang", "error"},
          {"clause_call", ":erlang", "exit"},
          {"clause_call", ":erlang", "throw"},
          {"clause_call", ":erlang", "raise"},
          {"clause_call", ":erlang", "nif_error"},
          {"monitor", ":erlang", "error"},
          {"monitor", ":erlang", "exit"},
          {"monitor", ":erlang", "throw"},
          {"monitor", ":erlang", "raise"},
          {"monitor", ":erlang", "nif_error"},
          {"error_handling", ":erlang", "error"},
          {"error_handling", ":erlang", "exit"},
          {"error_handling", ":erlang", "throw"},
          {"error_handling", ":erlang", "raise"},
          {"error_handling", ":erlang", "nif_error"},
          {"raising_tail_blocks", ":erlang", "error"},
          {"raising_tail_blocks", ":erlang", "exit"},
          {"raising_tail_blocks", ":erlang", "throw"},
          {"raising_tail_blocks", ":erlang", "raise"},
          {"raising_tail_blocks", ":erlang", "nif_error"}
        ]
end
