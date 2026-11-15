defmodule Argus.Rules.Clientlib.EffectCalls do
  @moduledoc """
  What each call does to the world outside its function, by the effect
  model: `impure_call`, `unknown_call`, `protocol_dispatch` and
  `dispatch_call`, which the arguments stage publishes for the analyses
  (`Argus.Rules.Staged.Arguments`).

  The model is the tables of `Argus.Rules.Clientlib.EffectTables`. A
  call is classified by the most specific statement the tables make of
  its callee (`effect_verdict`), and a call the model knows to be pure
  has no row anywhere.

  Three kinds of site are classified: a remote call and a BIF by what
  they call; an `apply` whose module and function the argument facts
  give, by its target, since such an apply is a static call wearing a
  disguise; and a function handed by name to a higher-order call that
  runs it on each element (`element_site`), at that call, for its known
  effects only.
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Base
  include Argus.Rules.Layer2
  include Argus.Rules.Clientlib.EffectTables
  include Argus.Rules.Clientlib.ApiCalls
  include Argus.Rules.Staged.Arguments

  # ── The model's verdict ────────────────────────────────────────────

  @doc "A function some site calls: what a verdict is asked of."
  relation effect_callee(mod: symbol, name: symbol, arity: number)

  @doc """
  The model's verdict on a callee: `pure`, `impure` with its category,
  `protocol`, `dispatch` or `unknown`. The most specific statement about
  a call wins, which is the order of the tiers. An arity the model names
  as pure comes first. Then "this runs whatever you hand it", which
  dominates anything its module says: `:timer` is a process module, but
  `:timer.tc/2` is a wrapper whose effects are its argument's. Then what
  is said of the function, then what is said of its module, and a callee
  nothing is said of is `unknown`: a rule decides what that means for
  its own question.
  """
  relation effect_verdict(
             mod: symbol,
             name: symbol,
             arity: number,
             class: symbol,
             category: symbol
           ),
           prefer: [by: [:mod, :name, :arity]]

  rule effect_verdict(mod: m, name: n, arity: a, class: "pure", category: "") do
    effect_callee(m, n, a)
    pure_arity(m, n, a)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "dispatch", category: ""), tier: 1 do
    effect_callee(m, n, a)
    dispatch_function(m, n)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "protocol", category: ""), tier: 2 do
    effect_callee(m, n, a)
    protocol_function(m, n)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "pure", category: ""), tier: 3 do
    effect_callee(m, n, a)
    pure_function(m, n)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "impure", category: c), tier: 4 do
    effect_callee(m, n, a)
    impure_function(m, n, c)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "impure", category: c), tier: 5 do
    effect_callee(m, n, a)
    impure_module(m, c)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "protocol", category: ""), tier: 6 do
    effect_callee(m, n, a)
    protocol_module(m)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "pure", category: ""), tier: 7 do
    effect_callee(m, n, a)
    pure_module(m)
  end

  rule effect_verdict(mod: m, name: n, arity: a, class: "unknown", category: ""), tier: 8 do
    effect_callee(m, n, a)
  end

  @doc """
  Whether an impure callee changes anything (`write`) or only observes
  (`read`). A call nobody has classified is taken to change something:
  a false "this is irreversible" costs a look, a false "this is
  harmless" costs the bug.
  """
  relation effect_mode(mod: symbol, name: symbol, mode: symbol), prefer: [by: [:mod, :name]]

  rule effect_mode(m, n, "read") do
    effect_callee(mod: m, name: n)
    read_function(m, n)
  end

  rule effect_mode(m, n, "write"), tier: 1 do
    effect_callee(mod: m, name: n)
  end

  # ── Sites ──────────────────────────────────────────────────────────

  @doc "`erlang:apply/2,3`: a call classified by what it applies, when that is known, and not at all otherwise."
  relation apply_call(mod: symbol, name: symbol, arity: number)

  facts apply_call: [{":erlang", "apply", 2}, {":erlang", "apply", 3}]

  @doc """
  The function an apply runs, where its arguments say: the module and
  the function of an `apply` instruction, those of `erlang:apply/3` with
  an argument list of known length, and the function a fun handed to
  `erlang:apply/2` is, an external fun or a closure the module builds
  (`resolved_apply`'s target, which it defines).
  """
  relation applied(id: instr_id, caller: func_id, mod: module_name, name: symbol, arity: number)

  rule applied(id: i, caller: f, mod: m, name: n, arity: a) do
    apply_site(i, f, a)
    arg_term(id: i, pos: a, kind: "atom", value: spelled)
    module_named(spelled, m)
    arg_term(id: i, pos: q, kind: "atom", value: fun)
    q = a + 1
    atom_name(fun, n)
  end

  rule applied(id: i, caller: f, mod: m, name: n, arity: a) do
    remote_call(id: i, caller: f, mod: ":erlang", func: "apply", arity: 3)
    arg_term(id: i, pos: 0, kind: "atom", value: spelled)
    module_named(spelled, m)
    arg_term(id: i, pos: 1, kind: "atom", value: fun)
    atom_name(fun, n)
    arg_cells(i, 2, a)
  end

  rule applied(id: i, caller: f, mod: m, name: n, arity: a) do
    remote_call(id: i, caller: f, mod: ":erlang", func: "apply", arity: 2)
    arg_term(id: i, pos: 0, kind: "fun", value: t)
    term_fun(term: t, mod: m, name: n, arity: a)
  end

  rule applied(id: i, caller: f, mod: m, name: n, arity: a) do
    remote_call(id: i, caller: f, mod: ":erlang", func: "apply", arity: 2)
    resolved_apply(id: i, caller: f, target: g)
    function_def(func: g, mod: m, name: n, arity: a)
  end

  @doc "A site the model classifies, with what it calls: a remote call, a BIF, an apply of a known function."
  relation effect_site(
             id: instr_id,
             caller: func_id,
             mod: module_name,
             name: symbol,
             arity: number
           )

  rule effect_site(id: i, caller: f, mod: m, name: n, arity: a) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    not apply_call(m, n, a)
  end

  # A guard BIF compiles to a `bif` instruction, not a call: `self/0`,
  # `node/0` and `:erlang.get/1` are effects no remote call shows.
  rule effect_site(id: i, caller: f, mod: m, name: n, arity: a) do
    bif_call(id: i, caller: f, mod: m, func: n, arity: a)
  end

  rule effect_site(id: i, caller: f, mod: m, name: n, arity: a) do
    applied(id: i, caller: f, mod: m, name: n, arity: a)
  end

  rule effect_callee(m, n, a), do: effect_site(mod: m, name: n, arity: a)
  rule effect_callee(m, n, 1), do: element_site(mod: m, name: n)

  # ── The published relations ────────────────────────────────────────

  rule impure_call(
         id: i,
         caller: f,
         api: m <> "." <> n <> "/" <> to_string(a),
         category: c,
         mode: mode
       ) do
    effect_site(id: i, caller: f, mod: m, name: n, arity: a)
    effect_verdict(mod: m, name: n, arity: a, class: "impure", category: c)
    effect_mode(m, n, mode)
  end

  # An effect a higher-order call has on each element
  # (`Enum.each(urls, &:httpc.request/1)`): the captured function's, at
  # that call. Only its known effects: an unknown capture is no new
  # unknown call.
  rule impure_call(id: i, caller: f, api: m <> "." <> n <> "/1", category: c, mode: mode) do
    element_site(id: i, func: f, mod: m, name: n)
    effect_verdict(mod: m, name: n, arity: 1, class: "impure", category: c)
    effect_mode(m, n, mode)
  end

  # The callee's function ID travels alongside, so a reader can ask
  # whether it is a function of the program without taking the API's
  # text apart.
  rule unknown_call(
         id: i,
         caller: f,
         api: m <> "." <> n <> "/" <> to_string(a),
         callee: {:mfa, m, n, a}
       ) do
    effect_site(id: i, caller: f, mod: m, name: n, arity: a)
    effect_verdict(mod: m, name: n, arity: a, class: "unknown")
  end

  rule protocol_dispatch(i, f, m <> "." <> n <> "/" <> to_string(a)) do
    effect_site(id: i, caller: f, mod: m, name: n, arity: a)
    effect_verdict(mod: m, name: n, arity: a, class: "protocol")
  end

  rule dispatch_call(i, f, m <> "." <> n <> "/" <> to_string(a)) do
    effect_site(id: i, caller: f, mod: m, name: n, arity: a)
    effect_verdict(mod: m, name: n, arity: a, class: "dispatch")
  end
end
