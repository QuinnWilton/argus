defmodule Argus.Rules.Clientlib.SharedStoreClaim do
  @moduledoc """
  A shared-cache read decides a non-atomic mark and a verdict returned to callers.
  CheckThenAct keeps the store and key together; the concurrency model must witness
  competing callers, and a returned read value alone is not a one-use verdict.
  """

  use Herbrand.Rules

  instance shared_claim = CheckThenAct

  rule shared_claim.check(site: r, func: f, resource: s, key: k) do
    shared_store_operation(site: r, func: f, operation: "get", store: s, key: k)
  end

  rule shared_claim.act(site: w, func: f, resource: s, key: k) do
    shared_store_operation(site: w, func: f, operation: "put", store: s, key: k)
  end

  # What a caller's argument makes of a callee's identity
  #
  # A unary pure normalization has its own identity (`mapped`): normalizing a hash for
  # both the read and the write does not make their independently computed keys
  # different rows, and the identity inside stays explicit so caller substitution
  # preserves the mapping. Projecting an element from one exact caller value retains
  # that value's identity (`element_of`). Each is built around what one argument names
  # (`shared_store_argument`), never around an identity these rules lifted: nothing is
  # projected twice or mapped twice, and the growth lint (`H1116`) holds every rule here
  # to that.

  rule shared_claim.lift(caller: f, callee: g, ident: {:param, n}, lifted: v) do
    shared_claim.needs(g, {:param, n})
    shared_store_argument(caller: f, callee: g, position: n, transform: {:none}, value: v)
    v != {:dynamic}
  end

  rule shared_claim.lift(caller: f, callee: g, ident: {:param, n}, lifted: {:mapped, t, v}) do
    shared_claim.needs(g, {:param, n})
    shared_store_argument(caller: f, callee: g, position: n, transform: {:function, t}, value: v)
    v != {:dynamic}
  end

  rule shared_claim.lift(
         caller: f,
         callee: g,
         ident: {:mapped, t, {:param, n}},
         lifted: {:mapped, t, v}
       ) do
    shared_claim.needs(g, {:mapped, t, {:param, n}})
    shared_store_argument(caller: f, callee: g, position: n, transform: {:none}, value: v)
    v != {:dynamic}
  end

  rule shared_claim.lift(caller: f, callee: g, ident: s, lifted: s) do
    shared_claim.needs(g, s)
    s = {:mapped, _, {:literal, _}}
    call_edge(f, g)
  end

  # The source of a tuple element passed intact through another wrapper remains that
  # element of the wrapper's argument. This is common for {StoreModule, options}.
  rule shared_claim.lift(
         caller: f,
         callee: g,
         ident: {:mapped, t, {:element, i, n}},
         lifted: {:mapped, t, {:element, i, p}}
       ) do
    shared_claim.needs(g, {:mapped, t, {:element, i, n}})
    liftable_index(i)
    call_arg_forward(caller: f, callee: g, arg_pos: n, forward_pos: p)
  end

  rule shared_claim.lift(
         caller: f,
         callee: g,
         ident: {:element, i, n},
         lifted: {:element_of, i, v}
       ) do
    shared_claim.needs(g, {:element, i, n})
    liftable_index(i)
    shared_store_argument(caller: f, callee: g, position: n, transform: {:none}, value: v)
    whole_value(v)
  end

  rule shared_claim.lift(
         caller: f,
         callee: g,
         ident: {:mapped, t, {:element, i, n}},
         lifted: {:mapped, t, {:element_of, i, v}}
       ) do
    shared_claim.needs(g, {:mapped, t, {:element, i, n}})
    liftable_index(i)
    shared_store_argument(caller: f, callee: g, position: n, transform: {:none}, value: v)
    whole_value(v)
  end

  @doc """
  An argument an `element_of` may be taken of: one exact value the caller names. A parameter
  is renamed further up instead, and nothing is said of an argument nothing names.
  """
  relation whole_value(value: ident), private: true, inline: true

  rule whole_value(v), do: v != {:dynamic} and v != {:param, _}

  @doc """
  Track what each wrapper returns specifically when the shared-store row is
  absent. Merely testing a result or refreshing an existing cache entry is not a
  one-use claim. An equality edge must guard this write (or its actual caller).
  """
  relation shared_absence_value(
             func: func_id,
             kind: result_source,
             source: instr_id,
             read: instr_id,
             value: symbol
           ),
           private: true

  rule shared_absence_value(func: f, kind: "site", source: r, read: r, value: "nil") do
    shared_store_operation(site: r, func: f, operation: "get")
  end

  rule shared_absence_value(func: f, kind: "call", source: site, read: r, value: v) do
    shared_absence_return(g, r, v)
    shared_claim.carries(func: f, origin: {:call, g}, check: r)
    call_site(id: site, caller: f, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
  end

  relation shared_absence_return(func: func_id, read: instr_id, value: symbol), private: true

  rule shared_absence_return(f, r, returned) do
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: tested)

    shared_store_return_choice(
      func: f,
      kind: kind,
      source: src,
      tested: tested,
      returned: returned
    )
  end

  rule shared_absence_return(f, r, value) do
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: value)
    shared_store_returned_call(f, kind, src)
  end

  @doc """
  CheckThenAct's summaries are function-level. For a guard, translate the read's
  identities using the actual tested invocation, not a different call of the same
  accessor. Local value identities distinguish even computed caller arguments.
  """
  relation shared_store_site_lift(site: instr_id, s: ident, lifted: ident),
    private: true,
    demand: [:site, :s]

  # The identities a guard's check is translated for at a call site
  # (shared_checked_row): the only rows of the lift anything reads. Every rule of the
  # lift starts from one, which keeps it to the sites a check returns through: a
  # liftable or mapped source otherwise meets every parameter argument of the
  # program, a product no mid-sized project's solve finishes.
  #

  rule [shared_store_site_lift_asked(site, s), shared_store_site_lift_asked(site, k)] do
    call_site(id: site, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.returns_check(func: g, resource: s, key: k)
  end

  rule shared_store_site_lift(site, s, s) do
    call_site(id: site, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.needs(g, s)
    (s = {:literal, _}) or (s = {:mapped, _, {:literal, _}})
  end

  rule shared_store_site_lift(site, {:param, p}, v) do
    shared_store_argument(site: site, position: p, transform: {:none}, value: v)
    v != {:dynamic}
  end

  rule shared_store_site_lift(site, {:param, p}, {:mapped, t, v}) do
    shared_store_argument(site: site, position: p, transform: {:function, t}, value: v)
    v != {:dynamic}
  end

  rule shared_store_site_lift(site, {:mapped, t, {:param, p}}, {:mapped, t, v}) do
    shared_store_transform(t)
    shared_store_argument(site: site, position: p, transform: {:none}, value: v)
    v != {:dynamic}
  end

  rule shared_store_site_lift(site, {:element, i, p}, {:element, i, q}) do
    liftable_index(i)
    shared_store_argument(site: site, position: p, transform: {:none}, value: {:param, q})
  end

  rule shared_store_site_lift(
         site,
         {:mapped, t, {:element, i, p}},
         {:mapped, t, {:element, i, q}}
       ) do
    shared_store_transform(t)
    liftable_index(i)
    shared_store_argument(site: site, position: p, transform: {:none}, value: {:param, q})
  end

  rule shared_store_site_lift(site, {:element, i, p}, {:element_of, i, v}) do
    liftable_index(i)
    shared_store_argument(site: site, position: p, transform: {:none}, value: v)
    whole_value(v)
  end

  rule shared_store_site_lift(
         site,
         {:mapped, t, {:element, i, p}},
         {:mapped, t, {:element_of, i, v}}
       ) do
    shared_store_transform(t)
    liftable_index(i)
    shared_store_argument(site: site, position: p, transform: {:none}, value: v)
    whole_value(v)
  end

  relation shared_checked_row(
             func: func_id,
             kind: result_source,
             source: instr_id,
             read: instr_id,
             store: ident,
             key: ident
           ),
           private: true

  rule shared_checked_row(func: f, kind: "site", source: r, read: r, store: s, key: k) do
    shared_store_operation(site: r, func: f, operation: "get", store: s, key: k)
  end

  rule shared_checked_row(func: f, kind: "call", source: site, read: r, store: s2, key: k2) do
    call_site(id: site, caller: f, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.returns_check(func: g, check: r, resource: s, key: k)
    shared_store_site_lift(site, s, s2)
    shared_store_site_lift(site, k, k2)
  end

  relation shared_absent_mark(func: func_id, read: instr_id, write: instr_id, anchor: instr_id),
    private: true

  rule shared_absent_mark(func: f, read: r, write: w, anchor: w) do
    shared_claim.meets(func: f, check: r, act: w, resource: s, key: k)
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: value)
    shared_checked_row(func: f, kind: kind, source: src, read: r, store: s, key: k)

    shared_store_gate(site: w, func: f, kind: kind, source: src, value: value)
  end

  rule shared_absent_mark(func: f, read: r, write: w, anchor: site) do
    shared_claim.meets(func: f, check: r, act: w, resource: s, key: k)
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: value)
    shared_checked_row(func: f, kind: kind, source: src, read: r, store: s, key: k)

    shared_store_gate(site: site, func: f, kind: kind, source: src, value: value)
    call_site(id: site, caller: f, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.acts_if(func: g, act: w)
  end

  @doc """
  The lock applies to exactly this closure's store and key. Isolation of another
  key, or an unrelated closure passed beside the real callback, proves nothing.
  """
  relation shared_claim_locked(func: func_id, read: instr_id, write: instr_id), private: true

  rule shared_claim_locked(f, r, w) do
    shared_claim.meets(func: f, check: r, act: w, resource: s, key: k)
    shared_store_lock(func: f, store: s, key: k)
  end

  instance shared_claim_values = PairCarries
  # This consumer only asks whether the verdict returns the cached value; it has
  # no fresh-fill sources, so the component's `fresh` input has no rules and is empty.
  rule shared_claim_values.pair(f, r, w), do: shared_claim.meets(func: f, check: r, act: w)

  rule shared_claim_values.read_in(r, f) do
    shared_store_operation(site: r, func: f, operation: "get")
  end

  rule shared_claim_values.write_in(w, f) do
    shared_store_operation(site: w, func: f, operation: "put")
  end

  relation shared_claim_verdict(meet: func_id, func: func_id, read: instr_id), private: true

  rule shared_claim_verdict(f, f, r) do
    shared_claim.meets(func: f, check: r)
    shared_claim.carries(func: f, origin: src, check: r)
    returns_depends(f, src)
    not shared_claim_values.answers(f, r)
  end

  # A wrapper can return read-derived error details on failure while returning an
  # explicit :ok on absence. Those error paths do not turn the successful claim
  # into a cached-data return. Require that exact success status at the mark.
  rule shared_claim_verdict(f, f, r) do
    shared_absent_mark(func: f, read: r, anchor: anchor)
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: ":ok")
    shared_store_gate(site: anchor, func: f, kind: kind, source: src, value: ":ok")
    shared_claim.carries(func: f, origin: dependency_source, check: r)
    returns_depends(f, dependency_source)
  end

  rule shared_claim_verdict(f, g, r) do
    shared_claim_verdict(f, h, r)
    returns_depends(g, {:call, h})
    shared_claim.carries(func: g, origin: {:call, h}, check: r)
  end

  rule shared_claim_verdict(f, g, r) do
    shared_claim_verdict(f, h, r)
    shared_store_callback(g, h)
  end

  relation shared_claim_escapes(func: func_id, read: instr_id), private: true

  rule shared_claim_escapes(f, r) do
    shared_claim_verdict(f, g, r)
    api_export(g)
    not callee_returns(g, "constant")
  end

  rule shared_claim_escapes(f, r) do
    shared_claim_verdict(f, g, r)
    call_decided(origin: {:call, g})
  end

  rule runs.seed(f), do: shared_claim.meets(func: f)

  relation shared_claim_concurrent(func: func_id), private: true, inline: true
  rule shared_claim_concurrent(f), do: runs.outside_reaches(f)
  rule shared_claim_concurrent(f), do: runs.second_process(f)

  relation shared_store_claim(
             mod: module_name,
             func: func_id,
             store: symbol,
             key: symbol,
             read: instr_id,
             write: instr_id
           )

  output shared_store_claim

  rule [shown_key(s), shown_key(k)], do: shared_claim.meets(resource: s, key: k)

  # The store and the key as a row shows them (`key_text`).
  rule shared_store_claim(mod: m, func: f, store: store, key: key, read: r, write: anchor) do
    shared_claim.meets(func: f, check: r, act: w, resource: s, key: k)
    key_text(s, store)
    key_text(k, key)
    shared_claim_escapes(f, r)
    shared_absent_mark(func: f, read: r, write: w, anchor: anchor)
    shared_claim_concurrent(f)
    not shared_claim_locked(f, r, w)
    function_def(func: f, mod: m)
  end
end
