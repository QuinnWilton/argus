defmodule Argus.Rules.Values do
  @moduledoc """
  The values stage — which literals a parameter can hold, derived once.

  Interprocedural constant propagation over sets of constants (Callahan,
  Cooper, Kennedy and Torczon, PLDI 1986) on term-flow's variables
  (Argus.Extractors.TermFlow): what a call hands each parameter of the
  program's functions is a `call_arg_var` row, and its jump function is
  the row's variable kind. A `literal` is a literal jump function; a
  caller's own `param`, a pass-through one; a callee's `result`, what
  that callee returns at that call. A parameter's values are every
  literal that reaches it through any chain of such calls, so a helper
  wrapped any number of times still resolves. Process starts, spawns and
  closures hand their entry function arguments the same way.

  A value set is complete only when every way into the parameter is
  seen, and `param_complete` says which are. The rest may also hold a
  value no literal names: a call hands a variable of another kind (a
  term, a load, a pid) or none term-flow follows, a caller the program
  does not show may call the function (an export, a fun, an apply), a
  forwarded parameter is itself incomplete, or a callee's result is
  handed on (term-flow does not say that a function returns nothing
  but the literals it names). A consumer that claims a set is complete
  reads `param_complete`; one that only names what a parameter may hold
  reads `param_value` alone.

  Only the program's own functions have parameters here: a library
  function's callers are mostly outside the program, and what a call to
  one is handed is `call_arg`'s already.

  Three views of one closure. `param_value` merges every caller's
  values. `arg_value` keeps what one caller hands its callee (its literal,
  or what its own forwarded parameter holds), for a consumer that
  attributes a value to the function supplying it. `param_origin` keeps
  where each value was first handed on, through any chain of callers
  passing it on unchanged: a rule that credits a value to the caller
  that spells it, as a call's target to that caller, reads it rather
  than following the forwards itself.

  Outputs are written as `.facts`, the format the analyses read
  (clientlib/staged_values.dl). It runs after stage 0, whose call graph it
  reads, within a budget (below); a program that outgrows it runs
  values_unknown.dl instead, which knows no value and says every parameter
  is unknown, so no consumer takes a truncated set as complete.
  """

  use Herbrand.Rules

  include Argus.Rules.Base
  include Argus.Rules.Layer2

  relation call_edge(caller: func_id, callee: symbol), mode: :mutable
  input call_edge

  relation call_site(
             id: instr_id,
             caller: func_id,
             callee_mod: symbol,
             callee_func: symbol,
             arity: number
           ),
           mode: :mutable

  input call_site

  @doc """
  Which program runs: "full" for the stage as it runs by default;
  values_unknown.dl adds "unknown".
  """
  relation values_program(mode: symbol)

  fact values_program("full")

  # ── Calls into the program ──────────────────────────────────────────

  @doc """
  The call at `site` in `caller` hands the program's function `callee`
  the variable (var_kind, var) at `pos`: a call, or an entry a start,
  spawn or closure runs.
  """
  relation hands(
             site: instr_id,
             caller: func_id,
             callee: func_id,
             pos: symbol,
             var_kind: symbol,
             var: symbol
           )

  rule hands(site: c, caller: f, callee: g, pos: k, var_kind: sk, var: s) do
    call_arg_var(id: c, caller: f, callee: g, arg_pos: k, var_kind: sk, var: s)
    function_def(func: g)
  end

  @doc """
  `caller` calls `callee` at `site` handing on its own parameter
  `forward_pos` at `pos`: in its own process, as a call is, not as a
  start or a spawn runs its entry.
  """
  relation forwards(
             site: instr_id,
             caller: func_id,
             callee: func_id,
             pos: symbol,
             forward_pos: symbol
           )

  rule forwards(site: c, caller: f, callee: g, pos: k, forward_pos: m) do
    call_arg_var(id: c, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "param", var: m)
    function_def(func: g)
  end

  # What a callee hands back of the parameter `caller` handed it is that
  # parameter, handed on: `call(resolve(server), :ping)` forwards `server`.
  rule forwards(site: c, caller: f, callee: g, pos: k, forward_pos: m) do
    call_arg_var(id: c, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "result", var: r)
    function_def(func: g)
    call_result_var(r, f, h)
    passes(h, i)
    hands(site: r, caller: f, callee: h, pos: i, var_kind: "param", var: m)
  end

  @doc "The call at `site` in `caller` to the program's function `callee`."
  relation call_into(site: instr_id, caller: func_id, callee: func_id)

  rule call_into(c, f, g) do
    call_site(id: c, caller: f, callee_mod: mod, callee_func: name, arity: arity)
    g = mod <> ":" <> name <> "/" <> to_string(arity)
    function_def(func: g)
  end

  @doc "The parameter positions of the program's function `func`."
  relation param_of(func: func_id, pos: symbol)

  rule param_of(g, to_string(n)) do
    function_def(func: g, arity: arity)
    position_of(arity, n)
  end

  relation position_of(arity: number, pos: number)

  rule position_of(a, 0) do
    function_def(arity: a)
    a > 0
  end

  rule position_of(a, n) do
    position_of(a, m)
    n = m + 1
    n < a
  end

  # ── Callers the program does not show ───────────────────────────────

  @doc """
  A function a caller the program does not show may call: an export, a
  function captured as a fun (whoever holds the fun calls it), or one the
  call graph reaches by an edge no call names (an apply, a function
  handed to another).
  """
  relation unseen_callers(func: func_id)

  rule unseen_callers(g), do: function_def(func: g, exported: 1)
  rule unseen_callers(g), do: closure_def(closure_func: g)
  rule unseen_callers(g), do: fun_ref(callee: g)

  rule unseen_callers(g) do
    call_edge(f, g)
    function_def(func: g, arity: arity)
    arity > 0
    not call_into(caller: f, callee: g)
    not hands(caller: f, callee: g)
  end

  # ── Values ──────────────────────────────────────────────────────────

  @doc "The literals variable (var_kind, var) of `func` may hold."
  relation var_value(func: func_id, var_kind: symbol, var: symbol, value: symbol)

  rule var_value(func: f, var_kind: "literal", var: v, value: v) do
    hands(caller: f, var_kind: "literal", var: v)
    not values_program("unknown")
  end

  rule var_value(func: f, var_kind: "param", var: k, value: v), do: param_value(f, k, v)
  rule var_value(func: f, var_kind: "result", var: c, value: v), do: result_value(c, f, v)

  @doc "The literals parameter `pos` of `func` may hold."
  relation param_value(func: func_id, pos: symbol, value: symbol)

  rule param_value(g, k, v) do
    hands(caller: f, callee: g, pos: k, var_kind: sk, var: s)
    var_value(func: f, var_kind: sk, var: s, value: v)
  end

  @doc """
  What `func`'s call at `site` may answer: what its callee returns, a
  parameter it hands back being what this call handed it there.
  """
  relation result_value(site: instr_id, func: func_id, value: symbol)

  rule result_value(c, f, v) do
    call_result_var(c, f, g)
    returns_value(g, v)
  end

  rule result_value(c, f, v) do
    call_result_var(c, f, g)
    passes(g, k)
    hands(site: c, caller: f, callee: g, pos: k, var_kind: sk, var: s)
    var_value(func: f, var_kind: sk, var: s, value: v)
  end

  @doc "A literal `func` returns, or a result it returns of a call it makes."
  relation returns_value(func: func_id, value: symbol)

  rule returns_value(g, v) do
    return_var(g, "literal", v)
    not values_program("unknown")
  end

  rule returns_value(g, v) do
    return_var(g, "result", c)
    result_value(c, g, v)
  end

  @doc """
  A literal `func` returns that is its own, not one of its parameters'
  handed back: one it spells, one a callee returns of its own, or one it
  hands a callee that passes it back.
  """
  relation returns_own(func: func_id, value: symbol)

  rule returns_own(g, v) do
    return_var(g, "literal", v)
    not values_program("unknown")
  end

  rule returns_own(g, v) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    returns_own(h, v)
  end

  rule returns_own(g, v) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    passes(h, i)
    hands(site: c, caller: g, callee: h, pos: i, var_kind: sk, var: s)
    sk != "param"
    var_value(func: g, var_kind: sk, var: s, value: v)
  end

  @doc """
  `func` may return its parameter `pos` as it was handed: directly, or as
  a callee's result that hands back what `func` handed it there.
  """
  relation passes(func: func_id, pos: symbol)

  rule passes(g, k), do: return_var(g, "param", k)

  rule passes(g, k) do
    return_var(g, "result", c)
    call_result_var(c, g, h)
    passes(h, i)
    hands(site: c, caller: g, callee: h, pos: i, var_kind: "param", var: k)
  end

  @doc """
  What `caller` hands `callee` at `pos`: its literal, the value its own
  forwarded parameter or a result may hold. Not by call site: a site is
  renumbered by any edit of its function, and the rows would change with
  it.
  """
  relation arg_value(caller: func_id, callee: func_id, pos: symbol, value: symbol)

  rule arg_value(caller: f, callee: g, pos: k, value: v) do
    hands(caller: f, callee: g, pos: k, var_kind: sk, var: s)
    var_value(func: f, var_kind: sk, var: s, value: v)
  end

  @doc """
  Literal `value` reaches parameter `pos` of `func` from the call at
  `site` in `caller`, which hands it on from no parameter of its own:
  spelled there, or what a callee it calls there returns of its own.
  Followed through every call passing its parameter on unchanged, or
  through a callee handing it back, in the caller's own process: a start
  or a spawn runs its entry where no caller waits on it.
  """
  relation param_origin(
             func: func_id,
             pos: symbol,
             caller: func_id,
             site: instr_id,
             value: symbol
           )

  rule param_origin(func: g, pos: k, caller: f, site: c, value: v) do
    call_arg_var(id: c, caller: f, callee: g, arg_pos: k, via: "call", var_kind: sk, var: s)
    sk != "param"
    sk != "result"
    function_def(func: g)
    var_value(func: f, var_kind: sk, var: s, value: v)
  end

  # A result is spelled where its callee spells it: the literals it
  # returns of its own, not those it hands back of `caller`'s parameter,
  # which are `caller`'s callers' (a forward, above).
  rule param_origin(func: g, pos: k, caller: f, site: c, value: v) do
    call_arg_var(id: c, caller: f, callee: g, arg_pos: k, via: "call", var_kind: "result", var: r)
    function_def(func: g)
    call_result_var(r, f, h)
    returns_own(h, v)
  end

  rule param_origin(func: h, pos: j, caller: f, site: c, value: v) do
    param_origin(func: g, pos: k, caller: f, site: c, value: v)
    forwards(caller: g, callee: h, pos: j, forward_pos: k)
  end

  # ── Unknown values ──────────────────────────────────────────────────

  @doc """
  Some call in `caller` may hand `callee` at `pos` a value no literal
  names.
  """
  relation arg_unknown(caller: func_id, callee: func_id, pos: symbol)

  # No variable term-flow follows: a computed value, a fun.
  rule arg_unknown(f, g, k) do
    call_into(c, f, g)
    param_of(g, k)
    not hands(site: c, caller: f, callee: g, pos: k)
  end

  # A variable it follows, and beside it a value it does not: `x || :lit`
  # where x is a call term-flow does not model.
  rule arg_unknown(f, g, k), do: call_arg_untracked(caller: f, callee: g, arg_pos: k)

  rule arg_unknown(f, g, k) do
    hands(caller: f, callee: g, pos: k, var_kind: sk)
    not traced_kind(sk)
  end

  rule arg_unknown(f, g, k), do: hands(caller: f, callee: g, pos: k, var_kind: "result")

  rule arg_unknown(f, g, k) do
    hands(caller: f, callee: g, pos: k, var_kind: "param", var: m)
    param_unknown(f, m)
  end

  rule arg_unknown(f, g, k) do
    hands(caller: f, callee: g, pos: k)
    values_program("unknown")
  end

  @doc "The variable kinds whose literals the stage follows."
  relation traced_kind(var_kind: symbol)

  facts traced_kind: [{"literal"}, {"param"}, {"result"}]

  @doc "Parameter `pos` of `func` may hold a value no literal names."
  relation param_unknown(func: func_id, pos: symbol)

  rule param_unknown(g, k), do: arg_unknown(callee: g, pos: k)

  rule param_unknown(g, k) do
    unseen_callers(g)
    param_of(g, k)
  end

  @doc "Every value parameter `pos` of `func` may hold is a param_value."
  relation param_complete(func: func_id, pos: symbol)

  rule param_complete(g, k) do
    param_value(func: g, pos: k)
    not param_unknown(g, k)
  end

  @doc "Every value `caller` hands `callee` at `pos` is an arg_value."
  relation arg_complete(caller: func_id, callee: func_id, pos: symbol)

  rule arg_complete(f, g, k) do
    arg_value(caller: f, callee: g, pos: k)
    not arg_unknown(f, g, k)
  end

  @doc """
  ── The budget ──────────────────────────────────────────────────────

  The closure grows with the literals a chain of helpers hands on: a
  logging wrapper every module calls with its own message holds them
  all, and each of its callees below again in param_origin. Held to
  500,000 rows of param_value, arg_value and param_origin, as
  points-to's relations are; a program that reaches it runs
  values_unknown.dl.
  """
  relation values_budget(rows: number)

  fact values_budget(500_000)

  limit param_value, 500_000
  limit arg_value, 500_000
  limit param_origin, 500_000

  relation values_overflow(relation: symbol, rows: number, budget: number)

  rule values_overflow("param_value", n, b) do
    values_budget(b)
    n = count(param_value(f, k, v))
    n >= b
  end

  rule values_overflow("arg_value", n, b) do
    values_budget(b)
    n = count(arg_value(caller: f, callee: g, pos: k, value: v))
    n >= b
  end

  rule values_overflow("param_origin", n, b) do
    values_budget(b)
    n = count(param_origin(func: g, pos: k, caller: f, site: c, value: v))
    n >= b
  end

  output values_overflow, file: "values_overflow.csv"

  relation values_mode(mode: symbol)

  rule values_mode("full") do
    values_program("full")
    not values_program("unknown")
  end

  rule values_mode("unknown"), do: values_program("unknown")

  output values_mode, file: "values_mode.facts"
  output param_value, file: "param_value.facts"
  output param_complete, file: "param_complete.facts"
  output arg_value, file: "arg_value.facts"
  output arg_complete, file: "arg_complete.facts"
  output param_origin, file: "param_origin.facts"
end
