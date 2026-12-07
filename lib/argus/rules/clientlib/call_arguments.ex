defmodule Argus.Rules.Clientlib.CallArguments do
  @moduledoc """
  What each call hands its callee, by caller and callee: `call_arg` and
  its siblings, read off the argument facts (`Argus.Schema.Arguments`).

  The argument facts are keyed by the call's instruction and answer for
  every position. The relations here are what the analyses have always
  read: keyed by the pair of functions, so that an edit which renumbers
  the caller's instructions moves no row, and, but for `infinity_arg`
  and `mfa_arg`, cut at the first positions of a call
  (`tracked_position`), where a module, a table or a server sits in
  every calling convention.

  An argument is described by one of these, in order: its spelling when
  it is an atom, a number or a binary (`call_arg`); the caller's
  parameter it is (`call_arg_forward`); and otherwise `dynamic`, with
  what names it beside that (`call_arg_field`, `call_arg_element`,
  `call_arg_tuple`, `call_arg_made`).
  """

  use Herbrand.Rules

  @doc """
  The argument positions `call_arg` and its siblings answer for. A
  position past these has no row in them, whatever the argument is.
  """
  relation tracked_position(pos: number), private: true

  facts tracked_position: [{0}, {1}, {2}, {3}]

  @doc "A local or remote call, with the function it calls as a function ID."
  relation callee_site(id: instr_id, caller: func_id, callee: func_id, arity: number),
    private: true

  rule callee_site(
         id: i,
         caller: f,
         callee: {:mfa, mod, name, arity},
         arity: arity
       ) do
    remote_call(id: i, caller: f, mod: mod, func: name, arity: arity)
  end

  rule callee_site(id: i, caller: f, callee: target, arity: arity) do
    local_call(id: i, caller: f, target: target, arity: arity)
  end

  @doc """
  An argument whose spelling says all of it: an atom, an integer or a
  binary, or the key matched out of a row a read found when the read was
  asked for one.
  """
  relation spelled_arg(id: instr_id, pos: number, value: symbol)

  rule spelled_arg(i, p, v), do: arg_term(id: i, pos: p, kind: "atom", value: v)
  rule spelled_arg(i, p, v), do: arg_term(id: i, pos: p, kind: "int", value: v)
  rule spelled_arg(i, p, v), do: arg_term(id: i, pos: p, kind: "bigint", value: v)
  rule spelled_arg(i, p, v), do: arg_term(id: i, pos: p, kind: "binary", value: v)
  rule spelled_arg(i, p, v), do: arg_row_key(id: i, pos: p, value: v)

  rule call_arg(caller: f, callee: g, arg_pos: p, value: v) do
    callee_site(id: i, caller: f, callee: g)
    spelled_arg(i, p, v)
    tracked_position(p)
  end

  # Neither spelled nor a parameter: nothing the caller's code says.
  rule call_arg(caller: f, callee: g, arg_pos: p, value: "dynamic") do
    callee_site(id: i, caller: f, callee: g, arity: arity)
    tracked_position(p)
    p < arity
    not spelled_arg(id: i, pos: p)
    not arg_param(id: i, pos: p)
  end

  rule call_arg_forward(caller: f, callee: g, arg_pos: p, forward_pos: k) do
    callee_site(id: i, caller: f, callee: g)
    arg_param(i, p, k)
    tracked_position(p)
  end

  rule call_arg_field(caller: f, callee: g, arg_pos: p, key: key) do
    callee_site(id: i, caller: f, callee: g)
    arg_field(i, p, key)
    tracked_position(p)
  end

  rule call_arg_element(caller: f, callee: g, arg_pos: p, param_pos: k, index: n) do
    callee_site(id: i, caller: f, callee: g)
    arg_element(id: i, pos: p, param: k, index: n)
    tracked_position(p)
  end

  # A row's key that is a literal is spelled, and no tuple.
  rule call_arg_tuple(caller: f, callee: g, arg_pos: p, index: n, value: v) do
    callee_site(id: i, caller: f, callee: g)
    arg_tuple(id: i, pos: p, index: n, value: v)
    tracked_position(p)
    not arg_row_key(id: i, pos: p)
  end

  rule call_arg_made(caller: f, callee: g, arg_pos: p, value: v) do
    callee_site(id: i, caller: f, callee: g)
    arg_made(id: i, pos: p, value: v)
    tracked_position(p)
  end

  rule infinity_arg(caller: f, callee: g, arg_pos: p) do
    callee_site(id: i, caller: f, callee: g)
    arg_term(id: i, pos: p, kind: "atom", value: ":infinity")
  end

  @doc """
  A call of a function that is not the runtime's: one whose module the
  program, or a library it uses, defines.
  """
  relation outside_runtime_site(id: instr_id, caller: func_id, callee: func_id), private: true

  rule outside_runtime_site(i, f, g) do
    remote_call(id: i, caller: f, mod: mod)
    not runtime_module(mod)
    callee_site(id: i, callee: g)
  end

  rule outside_runtime_site(i, f, g) do
    local_call(id: i, caller: f)
    function_def(func: f, mod: mod)
    not runtime_module(mod)
    callee_site(id: i, callee: g)
  end

  # A module, a function name and an argument list, literal and in a
  # row, at any position: an rpc wrapper's node and options come first
  # and last.
  rule mfa_arg(
         id: i,
         caller: f,
         callee: g,
         pos: p,
         mod: mod,
         target: {:mfa, mod, name, cells}
       ) do
    outside_runtime_site(i, f, g)
    arg_term(id: i, pos: p, kind: "atom", value: spelled)
    spelled != "nil"
    module_named(spelled, mod)
    arg_term(id: i, pos: q, kind: "atom", value: fun)
    q = p + 1
    fun != "nil"
    atom_name(fun, name)
    arg_cells(i, r, cells)
    r = p + 2
  end
end
