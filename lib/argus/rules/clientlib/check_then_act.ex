defmodule Argus.Rules.Clientlib.CheckThenAct do
  @moduledoc """
  Check-then-act dependencies across functions. A check must control an act or supply
  its data; ordering alone is insufficient. Compose per-function dependence summaries
  through returned results, arguments, and loops.
  Consumers supply checks and acts with resource/key identities in key_identity
  vocabulary. Translate parameters and tuple elements at calls. Literal,
  allocation-site, and handed-in table identities cross unchanged; module-owned table
  fields cross within that module. Unresolved local/field identities do not cross.
  Captured closure arguments and unknown higher-order calls are not followed.
  `meets(f, check, act, rs, r, ks, k)` identifies a dependent pair sharing a known
  identity, or `any`, in f's terms. Pairs may first match in a caller that unifies
  distinct parameter identities.
  Requires imports.dl and the dependence, argument-value, forwarding, field, element,
  and tuple relations used below. See Christakis and Sagonas, PADL 2010.
  """

  use Herbrand.Rules

  @doc """
  Derive parameter-fed arguments once for all component instances, converting parameter
  positions to the symbols used by acts_if.
  """
  relation param_arg(h: func_id, g: func_id, q: symbol, p: symbol)

  rule param_arg(h: h, g: g, q: to_string(n), p: p) do
    call_arg_depends(caller: h, callee: g, arg_pos: n, kind: "param", source: p)
  end

  @doc """
  An identity a caller's arguments can rename: a parameter, or an element
  of one ("element 0" is the first).
  """
  relation liftable(source: symbol)

  fact liftable("param")

  rule liftable(s) do
    call_arg_element(index: i)
    s = "element " <> to_string(i)
  end

  rule liftable(s) do
    call_arg_tuple(index: i)
    s = "element " <> to_string(i)
  end

  @doc """
  Identities crossing calls unchanged: literals, any, unnamed allocation sites, and
  externally supplied tables. table_source maps EtsTable kinds into this vocabulary.
  """
  relation global_identity(source: symbol)

  facts global_identity: [{"literal"}, {"any"}, {"new"}, {"handed_in"}]

  @doc """
  Module-field table identities cross same-module calls only. Ordinary map-field key
  identities are function-local and do not cross.
  """
  relation module_identity(source: symbol)

  fact module_identity("module field")

  component CheckThenAct do
    relation check(site: instr_id, func: func_id, rs: symbol, r: symbol, ks: symbol, k: symbol)
    relation act(site: instr_id, func: func_id, rs: symbol, r: symbol, ks: symbol, k: symbol)

    # lift(f, g, s, v, s2, v2) translates callee identity (s, v) into caller identity
    # (s2, v2). Translate only identities used by g's summaries.

    relation needs(g: func_id, s: symbol, v: symbol)

    rule [needs(g, rs, r), needs(g, ks, k)], do: returns_check(g: g, rs: rs, r: r, ks: ks, k: k)
    rule [needs(g, rs, r), needs(g, ks, k)], do: acts_if(h: g, rs: rs, r: r, ks: ks, k: k)

    rule [needs(g, rs, r), needs(g, ks, k), needs(g, rs2, r2), needs(g, ks2, k2)] do
      deferred(f: g, rs: rs, r: r, ks: ks, k: k, rs2: rs2, r2: r2, ks2: ks2, k2: k2)
    end

    relation lift(f: func_id, g: func_id, s: symbol, v: symbol, s2: symbol, v2: symbol)

    rule lift(f: f, g: g, s: s, v: v, s2: s, v2: v) do
      needs(g, s, v)
      global_identity(s)
      call_edge(f, g)
    end

    rule lift(f: f, g: g, s: s, v: v, s2: s, v2: v) do
      needs(g, s, v)
      module_identity(s)
      call_edge(f, g)
      function_def(func: f, mod: m)
      function_def(func: g, mod: m)
    end

    rule lift(f: f, g: g, s: "param", v: q, s2: "param", v2: to_string(p)) do
      needs(g, "param", q)
      call_arg_forward(caller: f, callee: g, arg_pos: n, forward_pos: p)
      q = to_string(n)
    end

    rule lift(f: f, g: g, s: "param", v: q, s2: "literal", v2: v) do
      needs(g, "param", q)
      call_arg(caller: f, callee: g, arg_pos: n, value: v)
      v != "dynamic"
      q = to_string(n)
    end

    rule lift(f: f, g: g, s: "param", v: q, s2: "field", v2: key) do
      needs(g, "param", q)
      call_arg_field(caller: f, callee: g, arg_pos: n, key: key)
      q = to_string(n)
    end

    # An element of what the caller passes: `elem(record, 1)` handed on.
    rule lift(f: f, g: g, s: "param", v: q, s2: s, v2: to_string(p)) do
      needs(g, "param", q)
      call_arg_element(caller: f, callee: g, arg_pos: n, param_pos: p, index: i)
      q = to_string(n)
      s = "element " <> to_string(i)
    end

    # A forwarded parameter element keeps its index; a constructed tuple element resolves
    # to the value the caller placed there.
    rule lift(f: f, g: g, s: s, v: q, s2: s, v2: to_string(p)) do
      needs(g, s, q)
      s != "param"
      liftable(s)
      call_arg_forward(caller: f, callee: g, arg_pos: n, forward_pos: p)
      q = to_string(n)
    end

    rule lift(f: f, g: g, s: s, v: q, s2: s2, v2: v2) do
      needs(g, s, q)
      call_arg_tuple(caller: f, callee: g, arg_pos: n, index: i, source: s2, value: v2)
      q = to_string(n)
      s = "element " <> to_string(i)
    end

    # Check carriers
    #
    # `carries` associates a value source with a check and its local resource/key
    # identity. Parameters are not carriers here; their caller determines the check and
    # meeting point.

    relation carries(
               f: func_id,
               kind: symbol,
               source: symbol,
               c: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol
             )

    rule carries(f: f, kind: "site", source: c, c: c, rs: rs, r: r, ks: ks, k: k) do
      check(site: c, func: f, rs: rs, r: r, ks: ks, k: k)
    end

    # A helper returns the check, or something decided by or made from it.
    rule carries(f: f, kind: "call", source: called, c: c, rs: rs2, r: r2, ks: ks2, k: k2) do
      returns_check(g: g, c: c, rs: rs, r: r, ks: ks, k: k)
      lift(f: f, g: g, s: rs, v: r, s2: rs2, v2: r2)
      lift(f: f, g: g, s: ks, v: k, s2: ks2, v2: k2)
      func_text(g, called)
    end

    # A helper is handed the check and returns something made from it.
    rule carries(f: f, kind: "call", source: called, c: c, rs: rs, r: r, ks: ks, k: k) do
      carries(f: f, kind: kind, source: src, c: c, rs: rs, r: r, ks: ks, k: k)
      call_arg_depends(caller: f, callee: g, arg_pos: n, kind: kind, source: src)
      returns_depends(g, "param", n_text)
      n_text = to_string(n)
      func_text(g, called)
    end

    relation returns_check(g: func_id, c: instr_id, rs: symbol, r: symbol, ks: symbol, k: symbol)

    rule returns_check(g: g, c: c, rs: rs, r: r, ks: ks, k: k) do
      returns_depends(g, kind, src)
      carries(f: g, kind: kind, source: src, c: c, rs: rs, r: r, ks: ks, k: k)
    end

    # Reachable acts
    #
    # `acts_if` records an act in a callee's terms, optionally dependent on parameter q.
    # Derive it only below calls controlled or fed by a check carrier.

    relation reach_needed(h: func_id)

    rule reach_needed(g) do
      carries(f: f, kind: kind, source: src)
      call_decided(caller: f, callee: g, kind: kind, source: src)
    end

    rule reach_needed(g) do
      carries(f: f, kind: kind, source: src)
      call_arg_depends(caller: f, callee: g, kind: kind, source: src)
    end

    rule reach_needed(g) do
      reach_needed(h)
      call_edge(h, g)
    end

    relation acts_if(
               h: func_id,
               a: instr_id,
               cond: symbol,
               q: symbol,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol
             )

    rule acts_if(h: h, a: a, cond: "any", q: "", rs: rs, r: r, ks: ks, k: k) do
      reach_needed(h)
      act(site: a, func: h, rs: rs, r: r, ks: ks, k: k)
    end

    rule acts_if(h: h, a: a, cond: "param", q: q, rs: rs, r: r, ks: ks, k: k) do
      reach_needed(h)
      act(site: a, func: h, rs: rs, r: r, ks: ks, k: k)
      site_depends(site: a, func: h, kind: "param", source: q)
    end

    # The act depends on what a helper returns from h's parameter.
    rule acts_if(h: h, a: a, cond: "param", q: p, rs: rs, r: r, ks: ks, k: k) do
      reach_needed(h)
      act(site: a, func: h, rs: rs, r: r, ks: ks, k: k)
      site_depends(site: a, func: h, kind: "call", source: called)
      returns_depends(g, "param", n_text)
      n_text = to_string(n)
      call_arg_depends(caller: h, callee: g, arg_pos: n, kind: "param", source: p)
      func_text(g, called)
    end

    # Everything a callee reaches, h reaches.
    rule acts_if(h: h, a: a, cond: "any", q: "", rs: rs2, r: r2, ks: ks2, k: k2) do
      reach_needed(h)
      call_edge(h, g)
      acts_if(h: g, a: a, rs: rs, r: r, ks: ks, k: k)
      lift(f: h, g: g, s: rs, v: r, s2: rs2, v2: r2)
      lift(f: h, g: g, s: ks, v: k, s2: ks2, v2: k2)
    end

    # Each semi-naive version starts from its new tuples: a new act of g
    # looks up g's callers, a new lift its (h, g) edge.

    # h's parameter decides the call.
    rule acts_if(h: h, a: a, cond: "param", q: p, rs: rs2, r: r2, ks: ks2, k: k2) do
      reach_needed(h)
      call_decided(caller: h, callee: g, kind: "param", source: p)
      acts_if(h: g, a: a, rs: rs, r: r, ks: ks, k: k)
      lift(f: h, g: g, s: rs, v: r, s2: rs2, v2: r2)
      lift(f: h, g: g, s: ks, v: k, s2: ks2, v2: k2)
    end

    # Propagate parameter dependence from relevant callee acts, joining arguments by
    # callee and position. Self-calls cover loop iterations without scanning every
    # parameter flow.
    rule acts_if(h: h, a: a, cond: "param", q: p, rs: rs2, r: r2, ks: ks2, k: k2) do
      acts_if(h: g, a: a, cond: "param", q: q, rs: rs, r: r, ks: ks, k: k)
      param_arg(h: h, g: g, q: q, p: p)
      reach_needed(h)
      lift(f: h, g: g, s: rs, v: r, s2: rs2, v2: r2)
      lift(f: h, g: g, s: ks, v: k, s2: ks2, v2: k2)
    end

    # Identity-source compatibility
    #
    # Compute source compatibility once over sources present in checks, acts, and lifted
    # identities. Separate relations avoid expanding repeated disjunctions into many
    # copies of the same joins (each branch of a disjunction is a rule of its own).

    relation source(s: symbol)

    rule source(s), do: check(rs: s)
    rule source(s), do: check(ks: s)
    rule source(s), do: act(rs: s)
    rule source(s), do: act(ks: s)
    rule source(s), do: lift(s2: s)

    @doc "Either identity is `any`: they agree whatever the values."
    relation either_any(s: symbol, s2: symbol)

    rule either_any("any", s2), do: source(s2)
    rule either_any(s, "any"), do: source(s)

    @doc """
    Identities agree now or may agree after caller substitution: parameter-derived
    identities can match each other or literals.
    """
    relation may_agree(s: symbol, s2: symbol)

    rule may_agree(s, s2), do: either_any(s, s2)

    rule may_agree(s, s2) do
      liftable(s)
      liftable(s2)
    end

    rule may_agree(s, "literal"), do: liftable(s)
    rule may_agree("literal", s2), do: liftable(s2)

    # Pair meetings
    #
    # `joined` identifies a dependent check/act pair whose identities already match or
    # differ only by caller-renamable parameters.

    relation joined(
               f: func_id,
               c: instr_id,
               a: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol,
               rs2: symbol,
               r2: symbol,
               ks2: symbol,
               k2: symbol
             )

    rule joined(f: f, c: c, a: a, rs: rs, r: r, ks: ks, k: k, rs2: rs2, r2: r2, ks2: ks2, k2: k2) do
      carries(f: f, kind: kind, source: src, c: c, rs: rs, r: r, ks: ks, k: k)
      decides(f: f, kind: kind, source: src, a: a, rs: rs2, r: r2, ks: ks2, k: k2)
      ((rs = rs2) and (r = r2) and rs != "dynamic") or may_agree(rs, rs2)
      ((ks = ks2) and (k = k2) and ks != "dynamic") or may_agree(ks, ks2)
    end

    @doc """
    Compute which value sources decide each act once, then join to the checks those
    values carry. This avoids repeating the act traversal per check.
    """
    relation carrier(f: func_id, kind: symbol, source: symbol)

    rule carrier(f, kind, src), do: carries(f: f, kind: kind, source: src)

    relation decides(
               f: func_id,
               kind: symbol,
               source: symbol,
               a: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol
             )

    # The act is in f.
    rule decides(f: f, kind: kind, source: src, a: a, rs: rs, r: r, ks: ks, k: k) do
      carrier(f, kind, src)
      site_depends(site: a, func: f, kind: kind, source: src)
      act(site: a, func: f, rs: rs, r: r, ks: ks, k: k)
    end

    # The carrier decides a call that reaches the act.
    rule decides(f: f, kind: kind, source: src, a: a, rs: rs2, r: r2, ks: ks2, k: k2) do
      carrier(f, kind, src)
      call_decided(caller: f, callee: g, kind: kind, source: src)
      acts_if(h: g, a: a, rs: rs, r: r, ks: ks, k: k)
      lift(f: f, g: g, s: rs, v: r, s2: rs2, v2: r2)
      lift(f: f, g: g, s: ks, v: k, s2: ks2, v2: k2)
    end

    # The carrier is handed to a callee whose act depends on it.
    rule decides(f: f, kind: kind, source: src, a: a, rs: rs2, r: r2, ks: ks2, k: k2) do
      carrier(f, kind, src)
      call_arg_depends(caller: f, callee: g, arg_pos: n, kind: kind, source: src)
      acts_if(h: g, a: a, cond: "param", q: n_text, rs: rs, r: r, ks: ks, k: k)
      n_text = to_string(n)
      lift(f: f, g: g, s: rs, v: r, s2: rs2, v2: r2)
      lift(f: f, g: g, s: ks, v: k, s2: ks2, v2: k2)
    end

    relation met(
               f: func_id,
               c: instr_id,
               a: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol
             )

    rule met(f: f, c: c, a: a, rs: rs, r: r, ks: ks, k: k) do
      joined(f: f, c: c, a: a, rs: rs, r: r, ks: ks, k: k, rs2: rs2, r2: r2, ks2: ks2, k2: k2)
      # Identities agree when both are known and equal, or either is any. Use
      # positive comparisons so recursive rules need no negation.
      ((rs2 = rs) and (r2 = r) and rs != "dynamic") or either_any(rs, rs2)
      ((ks2 = ks) and (k2 = k) and ks != "dynamic") or either_any(ks, ks2)
    end

    @doc """
    Lift both identities together through callers until they agree or can no longer be
    substituted from parameters.
    """
    relation deferred(
               f: func_id,
               c: instr_id,
               a: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol,
               rs2: symbol,
               r2: symbol,
               ks2: symbol,
               k2: symbol
             )

    rule deferred(
           f: f,
           c: c,
           a: a,
           rs: rs,
           r: r,
           ks: ks,
           k: k,
           rs2: rs2,
           r2: r2,
           ks2: ks2,
           k2: k2
         ) do
      joined(f: f, c: c, a: a, rs: rs, r: r, ks: ks, k: k, rs2: rs2, r2: r2, ks2: ks2, k2: k2)

      (rs != rs2 and rs != "any" and rs2 != "any") or (r != r2 and rs != "any" and rs2 != "any") or
        (ks != ks2 and ks != "any" and ks2 != "any") or (k != k2 and ks != "any" and ks2 != "any")
    end

    relation lifted(
               f: func_id,
               c: instr_id,
               a: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol,
               rs2: symbol,
               r2: symbol,
               ks2: symbol,
               k2: symbol
             )

    rule lifted(f: h, c: c, a: a, rs: xs, r: x, ks: ys, k: y, rs2: xs2, r2: x2, ks2: ys2, k2: y2) do
      deferred(f: g, c: c, a: a, rs: rs, r: r, ks: ks, k: k, rs2: rs2, r2: r2, ks2: ks2, k2: k2)
      lift(f: h, g: g, s: rs, v: r, s2: xs, v2: x)
      lift(f: h, g: g, s: ks, v: k, s2: ys, v2: y)
      lift(f: h, g: g, s: rs2, v: r2, s2: xs2, v2: x2)
      lift(f: h, g: g, s: ks2, v: k2, s2: ys2, v2: y2)
    end

    rule met(f: h, c: c, a: a, rs: xs, r: x, ks: ys, k: y) do
      lifted(f: h, c: c, a: a, rs: xs, r: x, ks: ys, k: y, rs2: xs2, r2: x2, ks2: ys2, k2: y2)
      ((xs2 = xs) and (x2 = x) and xs != "dynamic") or either_any(xs, xs2)
      ((ys2 = ys) and (y2 = y) and ys != "dynamic") or either_any(ys, ys2)
    end

    rule deferred(
           f: h,
           c: c,
           a: a,
           rs: xs,
           r: x,
           ks: ys,
           k: y,
           rs2: xs2,
           r2: x2,
           ks2: ys2,
           k2: y2
         ) do
      lifted(f: h, c: c, a: a, rs: xs, r: x, ks: ys, k: y, rs2: xs2, r2: x2, ks2: ys2, k2: y2)
      ((xs = xs2) and (x = x2) and xs != "dynamic") or may_agree(xs, xs2)
      ((ys = ys2) and (y = y2) and ys != "dynamic") or may_agree(ys, ys2)

      (xs != xs2 and xs != "any" and xs2 != "any") or (x != x2 and xs != "any" and xs2 != "any") or
        (ys != ys2 and ys != "any" and ys2 != "any") or (y != y2 and ys != "any" and ys2 != "any")
    end

    @doc """
    A pair may meet again in callers receiving the check result and deciding the act.
    Prefer the meeting closest to the check. Walk one returned-call edge at a time from
    actual meetings; self-recursion remains a local meeting.
    """
    relation carried_through(f: func_id, c: instr_id, g: symbol)

    rule carried_through(f, c, called) do
      met(f: f, c: c)
      carries(f: f, kind: "call", source: called, c: c)
    end

    rule carried_through(f, c, called) do
      carried_through(f, c, through)
      carries(f: g, kind: "call", source: called, c: c)
      func_text(g, through)
    end

    relation met_below(f: func_id, c: instr_id, a: instr_id)

    rule met_below(f, c, a) do
      met(f: f, c: c, a: a)
      carried_through(f, c, through)
      g != f
      met(f: g, c: c, a: a)
      func_text(g, through)
    end

    relation meets(
               f: func_id,
               c: instr_id,
               a: instr_id,
               rs: symbol,
               r: symbol,
               ks: symbol,
               k: symbol
             )

    rule meets(f: f, c: c, a: a, rs: rs, r: r, ks: ks, k: k) do
      met(f: f, c: c, a: a, rs: rs, r: r, ks: ks, k: k)
      not met_below(f, c, a)
    end
  end

  # Select one finding per write: lowest rank, then least read and meeting function.
  # Later writes decided the same way by the same read in one function become related
  # branches. `write_in` supplies functions; within a function, the write of the
  # lesser index (`instr_at`) is the earlier. ETS and Mnesia instantiate this component.
  component OnePerWrite do
    @doc """
    In `func`, `read` decides or feeds `write`, a race of `kind` ranked
    `rank` (0 is the strongest).
    """
    relation race(func: func_id, read: instr_id, write: instr_id, kind: symbol, rank: number)

    @doc "The function holding the write site."
    relation write_in(write: instr_id, func: func_id)

    @doc """
    A write's lowest rank, and of the races that have it the least read, and of
    those the least meeting function. A read is least by its function's module,
    name and arity and then its index in the function (`instr_at`), and a
    function by its module, name and arity: an ID's text says nothing of either.
    """
    relation strongest(
               write: instr_id,
               rank: min(number),
               read_mod: witness(symbol),
               read_name: witness(symbol),
               read_arity: witness(number),
               read_index: witness(number),
               func_mod: witness(symbol),
               func_name: witness(symbol),
               func_arity: witness(number)
             )

    rule strongest(
           write: w,
           rank: n,
           read_mod: rm,
           read_name: rn,
           read_arity: ra,
           read_index: i,
           func_mod: fm,
           func_name: fname,
           func_arity: fa
         ) do
      race(func: f, read: r, write: w, rank: n)
      instr_at(id: r, func: g, index: i)
      function_def(func: g, mod: rm, name: rn, arity: ra)
      function_def(func: f, mod: fm, name: fname, arity: fa)
    end

    @doc "The pair a write is reported at, with each kind it has at that rank."
    relation chosen(func: func_id, read: instr_id, write: instr_id, kind: symbol)

    rule chosen(func: f, read: r, write: w, kind: k) do
      strongest(
        write: w,
        rank: n,
        read_mod: rm,
        read_name: rn,
        read_arity: ra,
        read_index: i,
        func_mod: fm,
        func_name: fname,
        func_arity: fa
      )

      race(func: f, read: r, write: w, kind: k, rank: n)
      instr_at(id: r, func: g, index: i)
      function_def(func: g, mod: rm, name: rn, arity: ra)
      function_def(func: f, mod: fm, name: fname, arity: fa)
    end

    @doc "`write` is a later branch of the race `first` is reported for."
    relation later_branch(write: instr_id, first: instr_id)

    rule later_branch(w2, w1) do
      chosen(func: f, read: r, write: w1, kind: k)
      chosen(func: f, read: r, write: w2, kind: k)
      w1 != w2
      write_in(w1, h)
      write_in(w2, h)
      instr_at(id: w1, index: i1)
      instr_at(id: w2, index: i2)
      i1 < i2
    end

    @doc "The pairs that are findings."
    relation reported(func: func_id, read: instr_id, write: instr_id, kind: symbol)

    rule reported(func: f, read: r, write: w, kind: k) do
      chosen(func: f, read: r, write: w, kind: k)
      not later_branch(write: w)
    end

    @doc """
    The later writes of a reported race, with the function it is
    reported from: the finding's "also_writes" frames.
    """
    relation also_writes(first: instr_id, write: instr_id, func: func_id)

    rule also_writes(w1, w2, f) do
      later_branch(w2, w1)
      not later_branch(write: w1)
      chosen(func: f, write: w1)
    end
  end

  @doc """
  A decision also delivering a message

  Count sends and peer calls/casts controlled by the read, directly or one call down.
  Both racers can trigger the receiver. Stops and kills are excluded because repeating
  them does not duplicate a request's work. Requires otp.dl; consumers supply their
  pair-specific carried values.
  """
  relation delivers_message(func: func_id)

  rule delivers_message(f), do: sends_message(func: f)

  rule delivers_message(f) do
    call_site(caller: f, callee_mod: m, callee_func: n, arity: a)
    c = {:mfa, m, n, a}
    peer_call(c) or peer_cast(c)
  end

  component DecisionSends do
    @doc """
    A value in `func`, on the path of the pair meeting in `meet`, that
    carries `read`.
    """
    relation carried(meet: func_id, func: func_id, kind: symbol, source: symbol, read: instr_id)

    relation sends(meet: func_id, read: instr_id)

    rule sends(m, r) do
      carried(meet: m, func: f, kind: kind, source: src, read: r)
      effect_decided(f, kind, src)
      delivers_message(f)
    end

    rule sends(m, r) do
      carried(meet: m, func: f, kind: kind, source: src, read: r)
      call_decided(caller: f, callee: g, kind: kind, source: src)
      delivers_message(g)
    end
  end

  # Data derived from a read
  #
  # `MadeOfRead` follows data through results, helper returns, and parameter forwarding.
  # Helpers that map a parameter to a result by branching also count. A value merely
  # computed under a test in the write's own function does not. This component accepts
  # any read and caller path; consumers use PairCarries for pair-specific provenance.
  component MadeOfRead do
    relation read(site: instr_id)
    relation write(site: instr_id, func: func_id)

    @doc "The helper returns a value made of a read."
    relation returns_read(func: func_id)

    rule returns_read(g) do
      read(r)
      returns_reads(g, "site", r)
    end

    rule returns_read(g) do
      returns_reads(g, "call", called)
      returns_read(g2)
      func_text(g2, called)
    end

    @doc "The values the question reaches, in the function holding them."
    relation asked(func: func_id, kind: symbol, source: symbol)

    rule asked(h, k, s) do
      write(w, h)
      site_reads(site: w, func: h, kind: k, source: s)
    end

    rule asked(c, k, s) do
      asked(h, "param", p)
      call_arg_reads(caller: c, callee: h, arg_pos: n, kind: k, source: s)
      p = to_string(n)
    end

    rule asked(h, k, s) do
      asked(h, "call", called)
      returns_reads(g, "param", q)
      call_arg_reads(caller: h, callee: g, arg_pos: n, kind: k, source: s)
      q = to_string(n)
      func_text(g, called)
    end

    rule asked(h, k, s) do
      asked(h, "call", called)
      maps_param(g, q)
      call_arg_reads(caller: h, callee: g, arg_pos: n, kind: k, source: s)
      q = to_string(n)
      func_text(g, called)
    end

    @doc """
    A helper's result is derived from or selected by a parameter, directly or through
    returning helpers. Derive summaries only for demanded helper paths.
    """
    relation map_needed(func: func_id)

    rule map_needed(g) do
      asked(kind: "call", source: called)
      function_of_text(called, g)
    end

    rule map_needed(g2) do
      map_needed(g)
      returns_depends(g, "call", called)
      function_of_text(called, g2)
    end

    relation maps_param(func: func_id, pos: symbol), demand: map_needed(func)

    rule maps_param(g, q) do
      returns_depends(g, "param", q)
    end

    rule maps_param(g, q) do
      returns_reads(g, "param", q)
    end

    rule maps_param(g, q) do
      returns_depends(g, "call", called)
      call_arg_depends(caller: g, callee: g2, arg_pos: n, kind: "param", source: q)
      maps_param(g2, n_text)
      n_text = to_string(n)
      func_text(g2, called)
    end

    relation made(func: func_id, kind: symbol, source: symbol)

    rule made(h, "site", r) do
      asked(h, "site", r)
      read(r)
    end

    rule made(h, "call", called) do
      asked(h, "call", called)
      returns_read(g)
      func_text(g, called)
    end

    rule made(h, "call", called) do
      asked(h, "call", called)
      returns_reads(g, "param", q)
      call_arg_reads(caller: h, callee: g, arg_pos: n, kind: k, source: s)
      q = to_string(n)
      made(h, k, s)
      func_text(g, called)
    end

    # A helper mapping read-derived input to a selected result still transforms the read,
    # even without copying its bytes. For example, two callers mapping queued to running
    # can lose a state transition. `maps_param` includes control-selected returns;
    # `returns_reads` tracks data alone.
    rule made(h, "call", called) do
      asked(h, "call", called)
      maps_param(g, q)
      call_arg_reads(caller: h, callee: g, arg_pos: n, kind: k, source: s)
      q = to_string(n)
      made(h, k, s)
      func_text(g, called)
    end

    rule made(h, "param", p) do
      asked(h, "param", p)
      call_arg_reads(caller: c, callee: h, arg_pos: n, kind: k, source: s)
      p = to_string(n)
      made(c, k, s)
    end

    relation stores(write: instr_id)

    rule stores(w) do
      write(w, h)
      site_reads(site: w, func: h, kind: k, source: s)
      made(h, k, s)
    end
  end

  # Data from this pair's read
  #
  # `PairCarries` restricts provenance to the pair's read and the path from its meeting
  # function to its write. Follow direct results, returning/mapping helpers, and
  # forwarded parameters. The same accessor may write read-derived data for one caller
  # and a constant for another. Mere control dependence in the writing function is
  # insufficient.
  component PairCarries do
    @doc "In `func`, `read` decides or feeds `write` (a pair meets there)."
    relation pair(func: func_id, read: instr_id, write: instr_id)
    @doc "The function each read and each write sits in."
    relation read_in(read: instr_id, func: func_id)
    relation write_in(write: instr_id, func: func_id)

    @doc "A helper returns what the read found, or a value made of it."
    relation returns_read(func: func_id, read: instr_id)

    rule returns_read(g, r) do
      pair(read: r)
      read_in(r, g)
      returns_reads(g, "site", r)
    end

    rule returns_read(g, r) do
      returns_read(k, r)
      returns_reads(g, "call", called)
      func_text(k, called)
    end

    @doc "In the meeting function, the value (kind, src) is made of the read."
    relation value(func: func_id, kind: symbol, source: symbol, read: instr_id)

    rule value(func: f, kind: "site", source: r, read: r) do
      pair(func: f, read: r)
      read_in(r, f)
    end

    rule value(func: f, kind: "call", source: called, read: r) do
      pair(func: f, read: r)
      call_edge(f, g)
      returns_read(g, r)
      func_text(g, called)
    end

    rule value(func: f, kind: "call", source: called, read: r) do
      value(func: f, kind: kind, source: src, read: r)
      call_arg_reads(caller: f, callee: g, arg_pos: n, kind: kind, source: src)
      returns_reads(g, "param", n_text)
      n_text = to_string(n)
      func_text(g, called)
    end

    rule value(func: f, kind: "call", source: called, read: r) do
      value(func: f, kind: kind, source: src, read: r)
      call_arg_reads(caller: f, callee: g, arg_pos: n, kind: kind, source: src)
      maps_param(g, n_text)
      n_text = to_string(n)
      func_text(g, called)
    end

    @doc """
    A helper's result depends on a parameter through value construction or control
    flow, directly or through further helpers.
    """
    relation map_needed(func: func_id)

    rule map_needed(g) do
      value(func: f, kind: kind, source: src)
      call_arg_reads(caller: f, callee: g, kind: kind, source: src)
    end

    rule map_needed(g) do
      pair(write: w)
      write_in(w, h)
      site_reads(site: w, func: h, kind: "call", source: called)
      function_of_text(called, g)
    end

    rule map_needed(g2) do
      map_needed(g)
      returns_depends(g, "call", called)
      function_of_text(called, g2)
    end

    relation maps_param(func: func_id, pos: symbol), demand: map_needed(func)

    rule maps_param(g, q) do
      returns_depends(g, "param", q)
    end

    rule maps_param(g, q) do
      returns_depends(g, "call", called)
      call_arg_depends(caller: g, callee: g2, arg_pos: n, kind: "param", source: q)
      maps_param(g2, n_text)
      n_text = to_string(n)
      func_text(g2, called)
    end

    @doc """
    Track a read-derived value from the meeting function through forwarded parameters
    down to the write.
    """
    relation path_param(meet: func_id, read: instr_id, func: func_id, pos: symbol)

    rule path_param(meet: f, read: r, func: g, pos: to_string(n)) do
      value(func: f, kind: kind, source: src, read: r)
      call_arg_reads(caller: f, callee: g, arg_pos: n, kind: kind, source: src)
    end

    rule path_param(meet: f, read: r, func: h, pos: to_string(n)) do
      path_param(meet: f, read: r, func: g, pos: p)
      call_arg_reads(caller: g, callee: h, arg_pos: n, kind: "param", source: p)
    end

    @doc """
    The write stores the paired read's result or a derived value. Preserve the caller
    context so unrelated accessor invocations do not share reads.
    """
    relation carries(func: func_id, read: instr_id, write: instr_id)

    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, f)
      site_reads(site: w, func: f, kind: kind, source: src)
      value(func: f, kind: kind, source: src, read: r)
    end

    # Read-derived parameters reaching the write, including forwarding helpers and loop
    # parameters passed to the next iteration.
    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, kind: "param", source: p)
      path_param(meet: f, read: r, func: h, pos: p)
    end

    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, kind: "call", source: called)
      call_arg_reads(caller: h, callee: g, arg_pos: n, kind: "param", source: p)
      path_param(meet: f, read: r, func: h, pos: p)
      returns_reads(g, "param", n_text)
      n_text = to_string(n)
      func_text(g, called)
    end

    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, kind: "call", source: called)
      call_arg_reads(caller: h, callee: g, arg_pos: n, kind: "param", source: p)
      path_param(meet: f, read: r, func: h, pos: p)
      maps_param(g, n_text)
      n_text = to_string(n)
      func_text(g, called)
    end

    @doc "Where the pairs meet, a value made of their read."
    relation answers(func: func_id, read: instr_id)

    rule answers(f, r) do
      pair(func: f, read: r)
      value(func: f, kind: kind, source: src, read: r)
      returns_reads(f, kind, src)
    end

    @doc """
    A pair's write stores a fresh call result or other-store read, computed at the
    meeting function, in a helper, or forwarded down to the write.
    """
    relation fresh(kind: symbol, source: symbol)

    relation fresh_param(meet: func_id, func: func_id, pos: symbol, kind: symbol, source: symbol)

    rule fresh_param(meet: f, func: g, pos: to_string(n), kind: kind, source: src) do
      pair(func: f)
      call_arg_reads(caller: f, callee: g, arg_pos: n, kind: kind, source: src)
      fresh(kind, src)
    end

    rule fresh_param(meet: f, func: h, pos: to_string(n), kind: kind, source: src) do
      fresh_param(meet: f, func: g, pos: p, kind: kind, source: src)
      call_arg_reads(caller: g, callee: h, arg_pos: n, kind: "param", source: p)
    end

    @doc """
    fresh_used(f, r, w, kind, src): the fresh value (kind, src) is what
    the write stores, on the path of the pair meeting in `func`.
    """
    relation fresh_used(
               func: func_id,
               read: instr_id,
               write: instr_id,
               kind: symbol,
               source: symbol
             )

    rule fresh_used(func: f, read: r, write: w, kind: kind, source: src) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, kind: kind, source: src)
      fresh(kind, src)
    end

    rule fresh_used(func: f, read: r, write: w, kind: kind, source: src) do
      pair(f, r, w)
      write_in(w, h)
      h != f
      site_reads(site: w, func: h, kind: "param", source: p)
      fresh_param(meet: f, func: h, pos: p, kind: kind, source: src)
    end

    relation fills(func: func_id, read: instr_id, write: instr_id)

    rule fills(f, r, w), do: fresh_used(func: f, read: r, write: w)
  end
end
