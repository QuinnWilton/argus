defmodule Argus.Rules.Clientlib.SharedStoreClaim do
  @moduledoc """
  A shared-cache read decides a non-atomic mark and a verdict returned to callers.
  CheckThenAct keeps the store and key together; the concurrency model must witness
  competing callers, and a returned read value alone is not a one-use verdict.
  """

  use Herbrand.Rules

  instance shared_claim = CheckThenAct

  rule shared_claim.check(site: r, func: f, rs: ss, r: s, ks: ks, k: k) do
    shared_store_operation(
      site: r,
      func: f,
      operation: "get",
      store_source: ss,
      store: s,
      key_source: ks,
      key: k
    )
  end

  rule shared_claim.act(site: w, func: f, rs: ss, r: s, ks: ks, k: k) do
    shared_store_operation(
      site: w,
      func: f,
      operation: "put",
      store_source: ss,
      store: s,
      key_source: ks,
      key: k
    )
  end

  @doc """
  A unary pure normalization has its own identity: normalizing a hash for both the
  read and write does not make their independently computed keys different rows.
  Keep the underlying source explicit so caller substitution preserves the mapping.
  """
  relation store_identity_source(source: symbol)
  rule store_identity_source(s), do: shared_store_argument(source: s)
  facts store_identity_source: [{"param"}, {"literal"}]

  @doc """
  Projecting an element from one exact caller value retains that value's identity.
  The finite source vocabulary is taken from arguments, never recursively projected.
  """
  relation projected_store_source(element: symbol, base: symbol, projected: symbol)

  rule projected_store_source(e, s, e <> " of " <> s) do
    liftable(e)
    e != "param"
    shared_store_argument(transform: {:no_func}, source: s)
    s != "dynamic"
    s != "param"
  end

  rule store_identity_source(projected), do: projected_store_source(projected: projected)

  relation mapped_store_source(transform: func_id, source: symbol, mapped: symbol)

  rule mapped_store_source(t, s, "mapped " <> text <> " " <> s) do
    shared_store_transform(t)
    store_identity_source(s)
    func_text(t, text)
  end

  rule shared_claim.lift(f: f, g: g, s: "param", v: to_string(n), s2: s, v2: v) do
    shared_claim.needs(g, "param", n_text)
    n_text = to_string(n)

    shared_store_argument(
      caller: f,
      callee: g,
      position: n,
      transform: {:no_func},
      source: s,
      value: v
    )

    s != "dynamic"
  end

  rule shared_claim.lift(f: f, g: g, s: "param", v: to_string(n), s2: mapped, v2: v) do
    shared_claim.needs(g, "param", n_text)
    n_text = to_string(n)

    shared_store_argument(
      caller: f,
      callee: g,
      position: n,
      transform: {:func, t},
      source: s,
      value: v
    )

    s != "dynamic"
    mapped_store_source(t, s, mapped)
  end

  rule shared_claim.lift(f: f, g: g, s: mapped, v: to_string(n), s2: mapped2, v2: v) do
    shared_claim.needs(g, mapped, n_text)
    n_text = to_string(n)
    mapped_store_source(t, "param", mapped)

    shared_store_argument(
      caller: f,
      callee: g,
      position: n,
      transform: {:no_func},
      source: s,
      value: v
    )

    s != "dynamic"
    mapped_store_source(t, s, mapped2)
  end

  rule shared_claim.lift(f: f, g: g, s: mapped, v: v, s2: mapped, v2: v) do
    shared_claim.needs(g, mapped, v)
    mapped_store_source(source: "literal", mapped: mapped)
    call_edge(f, g)
  end

  # The source of a tuple element passed intact through another wrapper remains that
  # element of the wrapper's argument. This is common for {StoreModule, options}.
  rule shared_claim.lift(f: f, g: g, s: mapped, v: to_string(n), s2: mapped, v2: to_string(p)) do
    shared_claim.needs(g, mapped, n_text)
    n_text = to_string(n)
    mapped_store_source(source: s, mapped: mapped)
    s != "param"
    liftable(s)
    call_arg_forward(caller: f, callee: g, arg_pos: n, forward_pos: p)
  end

  rule shared_claim.lift(f: f, g: g, s: element, v: to_string(n), s2: projected, v2: v) do
    shared_claim.needs(g, element, n_text)
    n_text = to_string(n)

    shared_store_argument(
      caller: f,
      callee: g,
      position: n,
      transform: {:no_func},
      source: source,
      value: v
    )

    projected_store_source(element, source, projected)
  end

  rule shared_claim.lift(f: f, g: g, s: mapped, v: to_string(n), s2: mapped2, v2: v) do
    shared_claim.needs(g, mapped, n_text)
    n_text = to_string(n)
    mapped_store_source(t, element, mapped)

    shared_store_argument(
      caller: f,
      callee: g,
      position: n,
      transform: {:no_func},
      source: source,
      value: v
    )

    projected_store_source(element, source, projected)
    mapped_store_source(t, projected, mapped2)
  end

  @doc """
  Track what each wrapper returns specifically when the shared-store row is
  absent. Merely testing a result or refreshing an existing cache entry is not a
  one-use claim. An equality edge must guard this write (or its actual caller).
  """
  relation shared_absence_value(
             func: func_id,
             kind: symbol,
             source: instr_id,
             read: instr_id,
             value: symbol
           )

  rule shared_absence_value(func: f, kind: "site", source: r, read: r, value: "nil") do
    shared_store_operation(site: r, func: f, operation: "get")
  end

  rule shared_absence_value(func: f, kind: "call", source: site, read: r, value: v) do
    shared_absence_return(g, r, v)
    shared_claim.carries(f: f, kind: "call", source: called, c: r)
    call_site(id: site, caller: f, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    func_text(g, called)
  end

  relation shared_absence_return(func: func_id, read: instr_id, value: symbol)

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
  relation shared_store_site_lift(
             site: instr_id,
             source: symbol,
             value: symbol,
             lifted_source: symbol,
             lifted_value: symbol
           ),
           demand: shared_lift_demand(site, source, value)

  @doc """
  The identities a guard's check is translated for at a call site
  (shared_checked_row): the only rows of the lift anything reads. Every rule of the
  lift starts from one, which keeps it to the sites a check returns through: a
  liftable or mapped source otherwise meets every parameter argument of the
  program, a product of a hundred million rows on a mid-sized project.
  """
  relation shared_lift_demand(site: instr_id, source: symbol, value: symbol)

  rule [shared_lift_demand(site, ss, s), shared_lift_demand(site, ks, k)] do
    call_site(id: site, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.returns_check(g: g, rs: ss, r: s, ks: ks, k: k)
  end

  rule shared_store_site_lift(
         site: site,
         source: "literal",
         value: v,
         lifted_source: "literal",
         lifted_value: v
       ) do
    call_site(id: site, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.needs(g, "literal", v)
  end

  rule shared_store_site_lift(
         site: site,
         source: "param",
         value: pv,
         lifted_source: source,
         lifted_value: value
       ) do
    shared_store_argument(
      site: site,
      position: p,
      transform: {:no_func},
      source: source,
      value: value
    )

    source != "dynamic"
    pv = to_string(p)
  end

  rule shared_store_site_lift(
         site: site,
         source: "param",
         value: pv,
         lifted_source: mapped,
         lifted_value: value
       ) do
    shared_store_argument(
      site: site,
      position: p,
      transform: {:func, t},
      source: source,
      value: value
    )

    source != "dynamic"
    pv = to_string(p)
    mapped_store_source(t, source, mapped)
  end

  rule shared_store_site_lift(
         site: site,
         source: mapped,
         value: pv,
         lifted_source: mapped2,
         lifted_value: value
       ) do
    mapped_store_source(t, "param", mapped)

    shared_store_argument(
      site: site,
      position: p,
      transform: {:no_func},
      source: source,
      value: value
    )

    source != "dynamic"
    pv = to_string(p)
    mapped_store_source(t, source, mapped2)
  end

  rule shared_store_site_lift(
         site: site,
         source: mapped,
         value: v,
         lifted_source: mapped,
         lifted_value: v
       ) do
    call_site(id: site, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.needs(g, mapped, v)
    mapped_store_source(source: "literal", mapped: mapped)
  end

  rule shared_store_site_lift(
         site: site,
         source: source,
         value: pv,
         lifted_source: source,
         lifted_value: value
       ) do
    liftable(source)
    source != "param"

    shared_store_argument(
      site: site,
      position: p,
      transform: {:no_func},
      source: "param",
      value: value
    )

    pv = to_string(p)
  end

  rule shared_store_site_lift(
         site: site,
         source: mapped,
         value: pv,
         lifted_source: mapped,
         lifted_value: value
       ) do
    mapped_store_source(source: source, mapped: mapped)
    liftable(source)
    source != "param"

    shared_store_argument(
      site: site,
      position: p,
      transform: {:no_func},
      source: "param",
      value: value
    )

    pv = to_string(p)
  end

  rule shared_store_site_lift(
         site: site,
         source: element,
         value: pv,
         lifted_source: projected,
         lifted_value: v
       ) do
    shared_store_argument(
      site: site,
      position: p,
      transform: {:no_func},
      source: source,
      value: v
    )

    pv = to_string(p)
    projected_store_source(element, source, projected)
  end

  rule shared_store_site_lift(
         site: site,
         source: mapped,
         value: pv,
         lifted_source: mapped2,
         lifted_value: v
       ) do
    mapped_store_source(t, element, mapped)

    shared_store_argument(
      site: site,
      position: p,
      transform: {:no_func},
      source: source,
      value: v
    )

    pv = to_string(p)
    projected_store_source(element, source, projected)
    mapped_store_source(t, projected, mapped2)
  end

  relation shared_checked_row(
             func: func_id,
             kind: symbol,
             source: instr_id,
             read: instr_id,
             ss: symbol,
             store: symbol,
             ks: symbol,
             key: symbol
           )

  rule shared_checked_row(
         func: f,
         kind: "site",
         source: r,
         read: r,
         ss: ss,
         store: s,
         ks: ks,
         key: k
       ) do
    shared_store_operation(
      site: r,
      func: f,
      operation: "get",
      store_source: ss,
      store: s,
      key_source: ks,
      key: k
    )
  end

  rule shared_checked_row(
         func: f,
         kind: "call",
         source: site,
         read: r,
         ss: ss2,
         store: s2,
         ks: ks2,
         key: k2
       ) do
    call_site(id: site, caller: f, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.returns_check(g: g, c: r, rs: ss, r: s, ks: ks, k: k)
    shared_store_site_lift(site: site, source: ss, value: s, lifted_source: ss2, lifted_value: s2)
    shared_store_site_lift(site: site, source: ks, value: k, lifted_source: ks2, lifted_value: k2)
  end

  relation shared_absent_mark(func: func_id, read: instr_id, write: instr_id, anchor: instr_id)

  rule shared_absent_mark(func: f, read: r, write: w, anchor: w) do
    shared_claim.meets(f: f, c: r, a: w, rs: ss, r: s, ks: ks, k: k)
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: value)

    shared_checked_row(
      func: f,
      kind: kind,
      source: src,
      read: r,
      ss: ss,
      store: s,
      ks: ks,
      key: k
    )

    shared_store_gate(site: w, func: f, kind: kind, source: src, value: value)
  end

  rule shared_absent_mark(func: f, read: r, write: w, anchor: site) do
    shared_claim.meets(f: f, c: r, a: w, rs: ss, r: s, ks: ks, k: k)
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: value)

    shared_checked_row(
      func: f,
      kind: kind,
      source: src,
      read: r,
      ss: ss,
      store: s,
      ks: ks,
      key: k
    )

    shared_store_gate(site: site, func: f, kind: kind, source: src, value: value)
    call_site(id: site, caller: f, callee_mod: m, callee_func: n, arity: a)
    g = {:mfa, m, n, a}
    shared_claim.acts_if(h: g, a: w)
  end

  @doc """
  The lock applies to exactly this closure's store and key. Isolation of another
  key, or an unrelated closure passed beside the real callback, proves nothing.
  """
  relation shared_claim_locked(func: func_id, read: instr_id, write: instr_id)

  rule shared_claim_locked(f, r, w) do
    shared_claim.meets(f: f, c: r, a: w, rs: ss, r: s, ks: ks, k: k)
    shared_store_lock(func: f, store_source: ss, store: s, key_source: ks, key: k)
  end

  instance shared_claim_values = PairCarries
  # This consumer only asks whether the verdict returns the cached value; it has
  # no fresh-fill sources, so the component's `fresh` input has no rules and is empty.
  rule shared_claim_values.pair(f, r, w), do: shared_claim.meets(f: f, c: r, a: w)

  rule shared_claim_values.read_in(r, f) do
    shared_store_operation(site: r, func: f, operation: "get")
  end

  rule shared_claim_values.write_in(w, f) do
    shared_store_operation(site: w, func: f, operation: "put")
  end

  relation shared_claim_verdict(meet: func_id, func: func_id, read: instr_id)

  rule shared_claim_verdict(f, f, r) do
    shared_claim.meets(f: f, c: r)
    shared_claim.carries(f: f, kind: kind, source: src, c: r)
    returns_depends(f, kind, src)
    not shared_claim_values.answers(f, r)
  end

  # A wrapper can return read-derived error details on failure while returning an
  # explicit :ok on absence. Those error paths do not turn the successful claim
  # into a cached-data return. Require that exact success status at the mark.
  rule shared_claim_verdict(f, f, r) do
    shared_absent_mark(func: f, read: r, anchor: anchor)
    shared_absence_value(func: f, kind: kind, source: src, read: r, value: ":ok")
    shared_store_gate(site: anchor, func: f, kind: kind, source: src, value: ":ok")
    shared_claim.carries(f: f, kind: dependency_kind, source: dependency_source, c: r)
    returns_depends(f, dependency_kind, dependency_source)
  end

  rule shared_claim_verdict(f, g, r) do
    shared_claim_verdict(f, h, r)
    func_text(h, called)
    returns_depends(g, "call", called)
    shared_claim.carries(f: g, kind: "call", source: called, c: r)
  end

  rule shared_claim_verdict(f, g, r) do
    shared_claim_verdict(f, h, r)
    shared_store_callback(g, h)
  end

  relation shared_claim_escapes(func: func_id, read: instr_id)

  rule shared_claim_escapes(f, r) do
    shared_claim_verdict(f, g, r)
    api_export(g)
    not callee_returns(g, "constant")
  end

  rule shared_claim_escapes(f, r) do
    shared_claim_verdict(f, g, r)
    func_text(g, called)
    call_decided(kind: "call", source: called)
  end

  rule runs.seed(f), do: shared_claim.meets(f: f)

  relation shared_claim_concurrent(func: func_id), inline: true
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

  rule shared_store_claim(mod: m, func: f, store: s, key: k, read: r, write: anchor) do
    shared_claim.meets(f: f, c: r, a: w, r: s, k: k)
    shared_claim_escapes(f, r)
    shared_absent_mark(func: f, read: r, write: w, anchor: anchor)
    shared_claim_concurrent(f)
    not shared_claim_locked(f, r, w)
    function_def(func: f, mod: m)
  end
end
