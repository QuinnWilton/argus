defmodule Argus.Rules.Clientlib.CheckThenAct do
  @moduledoc """
  Check-then-act dependencies across functions. A check must control an act or supply
  its data; ordering alone is insufficient. Compose per-function dependence summaries
  through returned results, arguments, and loops.
  Consumers supply checks and acts with a resource and a key, each an `ident`: what
  names it in the function holding the site. Parameters and tuple elements are
  translated at calls. A literal, `any()`, the calling process and a table an allocation
  site makes or the program's users hand in cross unchanged; a module's field table
  crosses within that module. A local or a field identity does not cross.
  `CheckThenActOnNamed` is the component for resources that have a name beyond the
  function: there a parameter the caller fills from a field is also what the instance
  says the field holds in the caller.
  Captured closure arguments and unknown higher-order calls are not followed.
  `meets(func, check, act, resource, key)` identifies a dependent pair sharing a known
  identity, or `any()`, in `func`'s terms. Pairs may first match in a caller that unifies
  distinct parameter identities.
  Requires `Argus.Rules.Clientlib.Imports` and the dependence, argument-value, forwarding, field,
  element, and tuple relations used below. See Christakis and Sagonas, PADL 2010.
  """

  use Herbrand.Rules

  @doc """
  Derive parameter-fed arguments once for all component instances: `caller` hands
  `callee`, at position `arg_pos`, a value that depends on its own parameter
  `param_pos`.
  """
  relation param_arg(caller: func_id, callee: func_id, arg_pos: number, param_pos: number),
    private: true

  rule param_arg(caller: h, callee: g, arg_pos: q, param_pos: p) do
    call_arg_depends(caller: h, callee: g, arg_pos: q, origin: {:param, p})
  end

  @doc """
  The elements of a parameter a caller's arguments can rename: those some call hands
  on, or builds a tuple around (0 is the first). A parameter itself always can be.
  """
  relation liftable_index(index: number)

  rule liftable_index(i), do: call_arg_element(index: i)
  rule liftable_index(i), do: call_arg_tuple(index: i)

  # What an identity is to the question of whether two may be one: `any()`; a literal;
  # one a caller's arguments can rename (a parameter, or an element of one at a liftable
  # index); or any other.
  type ident_shape :: one_of("any", "liftable", "literal", "other")

  @doc "Shapes that agree whatever the identities are: either is `any()`."
  relation shapes_agree(left: ident_shape, right: ident_shape), private: true

  facts shapes_agree: [
          {"any", "any"},
          {"any", "liftable"},
          {"any", "literal"},
          {"any", "other"},
          {"liftable", "any"},
          {"literal", "any"},
          {"other", "any"}
        ]

  @doc """
  Shapes that may agree once a caller's arguments are written in: those that agree, two
  renamable identities, and a renamable one with a literal.
  """
  relation shapes_may_agree(left: ident_shape, right: ident_shape), private: true

  rule shapes_may_agree(a, b), do: shapes_agree(a, b)

  facts shapes_may_agree: [
          {"liftable", "liftable"},
          {"liftable", "literal"},
          {"literal", "liftable"}
        ]

  @doc """
  Identities crossing calls unchanged: literals, `any()`, a registry's names, the
  calling process (a callee runs in its caller's process, and a fun handed to a spawn
  is not followed), and the tables an allocation site makes or the program's users hand
  in (`table_resource`).
  """
  relation crosses_calls(ident: ident), private: true, inline: true

  rule crosses_calls(s) do
    (s = {:literal, _}) or (s = {:any}) or (s = {:names, _}) or (s = {:self}) or
      (s = {:ets_table, {:new, _}}) or (s = {:ets_table, {:slice, _, _}}) or
      (s = {:ets_table, {:handed_in, _, _}})
  end

  @doc """
  The half of an identity a row shows beside what kind of identity it is: a literal's
  spelling, a parameter's position, a field's key, the instruction that made a local
  value, a tuple's spelling, and nothing for the calling process, `dynamic()` and
  `any()`. An `element_of` and a `mapped` show what the identity inside shows. An analysis whose
  output holds a key so asks for it with a rule of `shown_key`. A table has none: an
  analysis shows a table by its own words.
  """
  relation key_text(key: ident, text: symbol)

  relation shown_key(key: ident)

  rule shown_key(k), do: shown_key({:element_of, _, k})
  rule shown_key(k), do: shown_key({:mapped, _, k})

  rule key_text(k, text), do: shown_key(k) and (k = {:literal, text})
  rule key_text(k, to_string(p)), do: shown_key(k) and (k = {:param, p})
  rule key_text(k, text), do: shown_key(k) and (k = {:field, text})
  rule key_text(k, to_string(p)), do: shown_key(k) and (k = {:element, _, p})
  rule key_text(k, site), do: shown_key(k) and (k = {:local, site})
  rule key_text(k, text), do: shown_key(k) and (k = {:tuple, text})

  rule key_text(k, held <> " value " <> text) do
    shown_key(k)
    k = {:held, f, text}
    func_text(f, held)
  end

  rule key_text(k, "") do
    shown_key(k)
    (k = {:self}) or (k = {:dynamic}) or (k = {:any})
  end

  rule key_text(k, text) do
    shown_key(k)
    (k = {:element_of, _, inner}) or (k = {:mapped, _, inner})
    key_text(inner, text)
  end

  # When a callee's act runs: whenever the callee does, or as its parameter decides.
  type act_when :: always() | when_param(pos: number)

  component CheckThenAct do
    # The columns' vocabulary, the same word for the same thing in every member:
    #
    #   func            the function a row is stated in, its identities in that
    #                   function's terms
    #   caller, callee  the two ends of a call an identity is translated across
    #   check, act      the instruction of a check and of an act
    #   resource, key   what a site is on: the check's, where a row holds a pair
    #                   whose identities are not yet known to be one
    #   act_resource,   the act's, in such a row
    #   act_key
    #   ident, lifted   an identity in a callee's terms, and what it is in the
    #                   caller's
    #   left, right     two identities compared
    #   origin          the value in `func` that carries a check

    @doc "The instance's checks: `site`, in `func`, tests `key` of `resource`."
    relation check(site: instr_id, func: func_id, resource: ident, key: ident)

    @doc "The instance's acts: `site`, in `func`, changes `key` of `resource`."
    relation act(site: instr_id, func: func_id, resource: ident, key: ident)

    @doc """
    An identity one of `func`'s summaries holds: the only ones a call to `func` is
    translated for (`lift`).
    """
    relation needs(func: func_id, ident: ident)

    rule [needs(g, r), needs(g, k)], do: returns_check(func: g, resource: r, key: k)
    rule [needs(g, r), needs(g, k)], do: acts_if(func: g, resource: r, key: k)

    rule [needs(g, r), needs(g, k), needs(g, r2), needs(g, k2)] do
      deferred(func: g, resource: r, key: k, act_resource: r2, act_key: k2)
    end

    @doc """
    Across a call of `callee` by `caller`, the callee's identity `ident` is `lifted` in
    the caller's terms.
    """
    relation lift(caller: func_id, callee: func_id, ident: ident, lifted: ident)

    rule lift(caller: f, callee: g, ident: s, lifted: s) do
      needs(g, s)
      crosses_calls(s)
      call_edge(f, g)
    end

    # A module's field table crosses same-module calls only. An ordinary map-field
    # key is function-local and does not cross.
    rule lift(caller: f, callee: g, ident: s, lifted: s) do
      needs(g, s)
      s = {:ets_table, {:read_from, _, _}}
      call_edge(f, g)
      function_def(func: f, mod: m)
      function_def(func: g, mod: m)
    end

    rule lift(caller: f, callee: g, ident: {:param, n}, lifted: {:param, p}) do
      needs(g, {:param, n})
      call_arg_forward(caller: f, callee: g, arg_pos: n, forward_pos: p)
    end

    rule lift(caller: f, callee: g, ident: {:param, n}, lifted: {:literal, v}) do
      needs(g, {:param, n})
      call_arg(caller: f, callee: g, arg_pos: n, value: v)
      v != "dynamic"
    end

    rule lift(caller: f, callee: g, ident: {:param, n}, lifted: {:field, key}) do
      needs(g, {:param, n})
      call_arg_field(caller: f, callee: g, arg_pos: n, key: key)
    end

    # An element of what the caller passes: `elem(record, 1)` handed on.
    rule lift(caller: f, callee: g, ident: {:param, n}, lifted: {:element, i, p}) do
      needs(g, {:param, n})
      call_arg_element(caller: f, callee: g, arg_pos: n, param_pos: p, index: i)
    end

    # A forwarded parameter element keeps its index; a constructed tuple element resolves
    # to the value the caller placed there.
    rule lift(caller: f, callee: g, ident: {:element, i, n}, lifted: {:element, i, p}) do
      needs(g, {:element, i, n})
      liftable_index(i)
      call_arg_forward(caller: f, callee: g, arg_pos: n, forward_pos: p)
    end

    rule lift(caller: f, callee: g, ident: {:element, i, n}, lifted: s2) do
      needs(g, {:element, i, n})
      call_arg_tuple(caller: f, callee: g, arg_pos: n, index: i, value: s2)
    end

    # A value the caller made and hands whole: the tuple `{key, window(scale)}` built
    # once and handed to the helper that reads and to the one that writes is, in the
    # caller, the key its own operation on that value names (call_arg_made). The name
    # is the caller's alone, so it is lifted no further: a caller of the caller is
    # handed its parts, or nothing.
    rule lift(caller: f, callee: g, ident: {:param, n}, lifted: made) do
      needs(g, {:param, n})
      call_arg_made(caller: f, callee: g, arg_pos: n, value: made)
    end

    # Check carriers

    @doc """
    In `func`, the value `origin` is `check`'s result or made from it, the check being
    on `key` of `resource` in `func`'s terms. Parameters are not carriers here; their
    caller determines the check and meeting point.
    """
    relation carries(func: func_id, origin: origin, check: instr_id, resource: ident, key: ident)

    rule carries(func: f, origin: {:site, c}, check: c, resource: r, key: k) do
      check(site: c, func: f, resource: r, key: k)
    end

    # A helper returns the check, or something decided by or made from it.
    rule carries(func: f, origin: {:call, g}, check: c, resource: r2, key: k2) do
      returns_check(func: g, check: c, resource: r, key: k)
      lift(caller: f, callee: g, ident: r, lifted: r2)
      lift(caller: f, callee: g, ident: k, lifted: k2)
    end

    # A helper is handed the check and returns something made from it.
    rule carries(func: f, origin: {:call, g}, check: c, resource: r, key: k) do
      carries(func: f, origin: src, check: c, resource: r, key: k)
      call_arg_depends(caller: f, callee: g, arg_pos: n, origin: src)
      returns_depends(g, {:param, n})
    end

    @doc "`func` returns `check`'s result or a value made from it, in `func`'s terms."
    relation returns_check(func: func_id, check: instr_id, resource: ident, key: ident)

    rule returns_check(func: g, check: c, resource: r, key: k) do
      returns_depends(g, src)
      carries(func: g, origin: src, check: c, resource: r, key: k)
    end

    # Reachable acts

    @doc """
    A function a check carrier decides a call of or is handed to, or one such a function
    calls: the only functions whose acts are summarized (`acts_if`).
    """
    relation reach_needed(func: func_id)

    rule reach_needed(g) do
      carries(func: f, origin: src)
      call_decided(caller: f, callee: g, origin: src)
    end

    rule reach_needed(g) do
      carries(func: f, origin: src)
      call_arg_depends(caller: f, callee: g, origin: src)
    end

    rule reach_needed(g) do
      reach_needed(h)
      call_edge(h, g)
    end

    @doc """
    Running `func` reaches `act`, on `key` of `resource` in `func`'s terms: whenever it
    runs, or as one of its parameters decides (`cond`).
    """
    relation acts_if(func: func_id, act: instr_id, cond: act_when, resource: ident, key: ident)

    rule acts_if(func: h, act: a, cond: {:always}, resource: r, key: k) do
      reach_needed(h)
      act(site: a, func: h, resource: r, key: k)
    end

    rule acts_if(func: h, act: a, cond: {:when_param, q}, resource: r, key: k) do
      reach_needed(h)
      act(site: a, func: h, resource: r, key: k)
      site_depends(site: a, func: h, origin: {:param, q})
    end

    # The act depends on what a helper returns from the function's parameter.
    rule acts_if(func: h, act: a, cond: {:when_param, p}, resource: r, key: k) do
      reach_needed(h)
      act(site: a, func: h, resource: r, key: k)
      site_depends(site: a, func: h, origin: {:call, g})
      returns_depends(g, {:param, n})
      call_arg_depends(caller: h, callee: g, arg_pos: n, origin: {:param, p})
    end

    # Everything a callee reaches, its caller reaches.
    rule acts_if(func: h, act: a, cond: {:always}, resource: r2, key: k2) do
      reach_needed(h)
      call_edge(h, g)
      acts_if(func: g, act: a, resource: r, key: k)
      lift(caller: h, callee: g, ident: r, lifted: r2)
      lift(caller: h, callee: g, ident: k, lifted: k2)
    end

    # Each semi-naive version starts from its new tuples: a new act of a callee
    # looks up its callers, a new lift its call edge.

    # The caller's parameter decides the call.
    rule acts_if(func: h, act: a, cond: {:when_param, p}, resource: r2, key: k2) do
      reach_needed(h)
      call_decided(caller: h, callee: g, origin: {:param, p})
      acts_if(func: g, act: a, resource: r, key: k)
      lift(caller: h, callee: g, ident: r, lifted: r2)
      lift(caller: h, callee: g, ident: k, lifted: k2)
    end

    # Propagate parameter dependence from relevant callee acts, joining arguments by
    # callee and position. Self-calls cover loop iterations without scanning every
    # parameter flow.
    rule acts_if(func: h, act: a, cond: {:when_param, p}, resource: r2, key: k2) do
      acts_if(func: g, act: a, cond: {:when_param, q}, resource: r, key: k)
      param_arg(caller: h, callee: g, arg_pos: q, param_pos: p)
      reach_needed(h)
      lift(caller: h, callee: g, ident: r, lifted: r2)
      lift(caller: h, callee: g, ident: k, lifted: k2)
    end

    # Identity compatibility
    #
    # Whether two identities may be one is a matter of their shapes alone, so it is
    # worked out once over the shapes (`shapes_agree`, `shapes_may_agree`) and each
    # identity a check, an act or a lift holds is given its shape here. A rule that
    # asked the constructors of both identities itself would be a rule for every pair
    # of them.

    @doc "An identity some check, act or lift holds: those given a shape."
    relation present(ident: ident)

    rule present(s), do: check(resource: s)
    rule present(s), do: check(key: s)
    rule present(s), do: act(resource: s)
    rule present(s), do: act(key: s)
    rule present(s), do: lift(lifted: s)

    @doc "What `ident` is to the question of whether two identities may be one."
    relation shape(ident: ident, shape: ident_shape)

    rule shape(s, "any"), do: present(s) and (s = {:any})
    rule shape(s, "literal"), do: present(s) and (s = {:literal, _})
    rule shape(s, "literal"), do: present(s) and (s = {:names, _})
    rule shape(s, "liftable"), do: present(s) and (s = {:param, _})

    rule shape(s, "liftable") do
      present(s)
      s = {:element, i, _}
      liftable_index(i)
    end

    rule shape(s, "other") do
      present(s)
      s = {:element, i, _}
      not liftable_index(i)
    end

    rule shape(s, "other") do
      present(s)

      (s = {:field, _}) or (s = {:local, _}) or (s = {:held, _, _}) or (s = {:self}) or
        (s = {:tuple, _}) or (s = {:dynamic}) or (s = {:ets_table, _}) or
        (s = {:element_of, _, _}) or
        (s = {:mapped, _, _})
    end

    @doc "Both are known and equal, or either is `any()`."
    relation agree(left: ident, right: ident), inline: true

    rule agree(s, s2), do: (s = s2) and s != {:dynamic}

    rule agree(s, s2) do
      shape(s, a)
      shape(s2, b)
      shapes_agree(a, b)
    end

    @doc """
    Identities agree now or may agree after caller substitution: parameter-derived
    identities can match each other or literals.
    """
    relation may_agree(left: ident, right: ident), inline: true

    rule may_agree(s, s2), do: (s = s2) and s != {:dynamic}

    rule may_agree(s, s2) do
      shape(s, a)
      shape(s2, b)
      shapes_may_agree(a, b)
    end

    @doc "Two identities that differ, neither of them `any()`."
    relation apart(left: ident, right: ident), inline: true

    rule apart(s, s2), do: s != s2 and s != {:any} and s2 != {:any}

    # Pair meetings

    @doc """
    In `func`, a value carrying `check` decides or feeds `act`, and the check's
    identities and the act's already match or differ only by what a caller's arguments
    can rename.
    """
    relation joined(
               func: func_id,
               check: instr_id,
               act: instr_id,
               resource: ident,
               key: ident,
               act_resource: ident,
               act_key: ident
             )

    rule joined(func: f, check: c, act: a, resource: r, key: k, act_resource: r2, act_key: k2) do
      carries(func: f, origin: src, check: c, resource: r, key: k)
      decides(func: f, origin: src, act: a, resource: r2, key: k2)
      may_agree(r, r2)
      may_agree(k, k2)
    end

    @doc "In `func`, the value `origin` carries some check."
    relation carrier(func: func_id, origin: origin)

    rule carrier(f, src), do: carries(func: f, origin: src)

    @doc """
    In `func`, the check carrier `origin` decides or feeds `act`, on `key` of `resource`
    in `func`'s terms. Which carriers decide each act is computed once and then joined
    to the checks those values carry, so the act traversal is not repeated per check.
    """
    relation decides(func: func_id, origin: origin, act: instr_id, resource: ident, key: ident)

    # The act is in the function itself.
    rule decides(func: f, origin: src, act: a, resource: r, key: k) do
      carrier(f, src)
      site_depends(site: a, func: f, origin: src)
      act(site: a, func: f, resource: r, key: k)
    end

    # The carrier decides a call that reaches the act.
    rule decides(func: f, origin: src, act: a, resource: r2, key: k2) do
      carrier(f, src)
      call_decided(caller: f, callee: g, origin: src)
      acts_if(func: g, act: a, resource: r, key: k)
      lift(caller: f, callee: g, ident: r, lifted: r2)
      lift(caller: f, callee: g, ident: k, lifted: k2)
    end

    # The carrier is handed to a callee whose act depends on it.
    rule decides(func: f, origin: src, act: a, resource: r2, key: k2) do
      carrier(f, src)
      call_arg_depends(caller: f, callee: g, arg_pos: n, origin: src)
      acts_if(func: g, act: a, cond: {:when_param, n}, resource: r, key: k)
      lift(caller: f, callee: g, ident: r, lifted: r2)
      lift(caller: f, callee: g, ident: k, lifted: k2)
    end

    @doc """
    In `func`, `check` decides or feeds `act` and both are on `key` of `resource`: the
    pair meets there, or in a function it meets below (`met_below`).
    """
    relation met(func: func_id, check: instr_id, act: instr_id, resource: ident, key: ident)

    # Identities agree when both are known and equal, or either is any. The
    # comparisons are positive so recursive rules need no negation.
    rule met(func: f, check: c, act: a, resource: r, key: k) do
      joined(func: f, check: c, act: a, resource: r, key: k, act_resource: r2, act_key: k2)
      agree(r, r2)
      agree(k, k2)
    end

    @doc """
    A joined pair whose identities do not yet agree in `func`: both are lifted together
    through callers until they agree or can no longer be substituted from parameters.
    """
    relation deferred(
               func: func_id,
               check: instr_id,
               act: instr_id,
               resource: ident,
               key: ident,
               act_resource: ident,
               act_key: ident
             )

    rule deferred(func: f, check: c, act: a, resource: r, key: k, act_resource: r2, act_key: k2) do
      joined(func: f, check: c, act: a, resource: r, key: k, act_resource: r2, act_key: k2)
      apart(r, r2) or apart(k, k2)
    end

    @doc "A deferred pair of a callee, its identities in the caller `func`'s terms."
    relation lifted(
               func: func_id,
               check: instr_id,
               act: instr_id,
               resource: ident,
               key: ident,
               act_resource: ident,
               act_key: ident
             )

    rule lifted(func: h, check: c, act: a, resource: x, key: y, act_resource: x2, act_key: y2) do
      deferred(func: g, check: c, act: a, resource: r, key: k, act_resource: r2, act_key: k2)
      lift(caller: h, callee: g, ident: r, lifted: x)
      lift(caller: h, callee: g, ident: k, lifted: y)
      lift(caller: h, callee: g, ident: r2, lifted: x2)
      lift(caller: h, callee: g, ident: k2, lifted: y2)
    end

    rule met(func: h, check: c, act: a, resource: x, key: y) do
      lifted(func: h, check: c, act: a, resource: x, key: y, act_resource: x2, act_key: y2)
      agree(x, x2)
      agree(y, y2)
    end

    rule deferred(func: h, check: c, act: a, resource: x, key: y, act_resource: x2, act_key: y2) do
      lifted(func: h, check: c, act: a, resource: x, key: y, act_resource: x2, act_key: y2)
      may_agree(x, x2)
      may_agree(y, y2)
      apart(x, x2) or apart(y, y2)
    end

    @doc """
    `check`, which meets an act in `func`, reached `func` through what `below` returned,
    directly or through the functions between them. A pair may meet again in callers
    receiving the check result and deciding the act, and the meeting closest to the
    check is preferred: this walks one returned-call edge at a time from actual
    meetings, and self-recursion remains a local meeting.
    """
    relation carried_through(func: func_id, check: instr_id, below: func_id)

    rule carried_through(f, c, called) do
      met(func: f, check: c)
      carries(func: f, origin: {:call, called}, check: c)
    end

    rule carried_through(f, c, called) do
      carried_through(f, c, g)
      carries(func: g, origin: {:call, called}, check: c)
    end

    @doc "The pair that meets in `func` also meets in a function its check came through."
    relation met_below(func: func_id, check: instr_id, act: instr_id)

    rule met_below(f, c, a) do
      met(func: f, check: c, act: a)
      carried_through(f, c, g)
      g != f
      met(func: g, check: c, act: a)
    end

    @doc """
    The component's answer: in `func`, `check` decides or feeds `act`, both on `key` of
    `resource` in `func`'s terms, at the meeting closest to the check.
    """
    relation meets(func: func_id, check: instr_id, act: instr_id, resource: ident, key: ident)

    rule meets(func: f, check: c, act: a, resource: r, key: k) do
      met(func: f, check: c, act: a, resource: r, key: k)
      not met_below(f, c, a)
    end
  end

  # Check-then-act over resources that have a name of their own beyond the function
  # holding a site, as an ETS table has. A callee's parameter the caller fills from a
  # field (`put(state.table, key)`) is, in the caller, the field and nothing more: the
  # caller's own sites name the resource itself, and the two never meet. Here the
  # instance says what a field of the caller's holds (`under_field`), and the parameter
  # is that resource too.
  component CheckThenActOnNamed, extends: CheckThenAct do
    @doc "In `func`, the value read from the field `field` is the resource `resource`."
    relation under_field(func: func_id, field: symbol, resource: ident)

    rule lift(caller: f, callee: g, ident: {:param, n}, lifted: s2) do
      needs(g, {:param, n})
      call_arg_field(caller: f, callee: g, arg_pos: n, key: key)
      under_field(f, key, s2)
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
  them does not duplicate a request's work. Requires `Argus.Rules.Clientlib.Otp`; consumers supply
  their pair-specific carried values.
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
    relation carried(meet: func_id, func: func_id, origin: origin, read: instr_id)

    relation sends(meet: func_id, read: instr_id)

    rule sends(m, r) do
      carried(meet: m, func: f, origin: src, read: r)
      effect_decided(f, src)
      delivers_message(f)
    end

    rule sends(m, r) do
      carried(meet: m, func: f, origin: src, read: r)
      call_decided(caller: f, callee: g, origin: src)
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
      returns_reads(g, {:site, r})
    end

    rule returns_read(g) do
      returns_reads(g, {:call, g2})
      returns_read(g2)
    end

    @doc "The values the question reaches, in the function holding them."
    relation asked(func: func_id, origin: origin)

    rule asked(h, s) do
      write(w, h)
      site_reads(site: w, func: h, origin: s)
    end

    rule asked(c, s) do
      asked(h, {:param, n})
      call_arg_reads(caller: c, callee: h, arg_pos: n, origin: s)
    end

    rule asked(h, s) do
      asked(h, {:call, g})
      returns_reads(g, {:param, n})
      call_arg_reads(caller: h, callee: g, arg_pos: n, origin: s)
    end

    rule asked(h, s) do
      asked(h, {:call, g})
      maps_param(g, n)
      call_arg_reads(caller: h, callee: g, arg_pos: n, origin: s)
    end

    # A helper's result is derived from or selected by a parameter, directly or through
    # returning helpers. Derive summaries only for demanded helper paths.
    #

    rule maps_param_asked(g) do
      asked(origin: {:call, g})
    end

    rule maps_param_asked(g2) do
      maps_param_asked(g)
      returns_depends(g, {:call, g2})
    end

    relation maps_param(func: func_id, pos: number), demand: [:func]

    rule maps_param(g, q) do
      returns_depends(g, {:param, q})
    end

    rule maps_param(g, q) do
      returns_reads(g, {:param, q})
    end

    rule maps_param(g, q) do
      returns_depends(g, {:call, g2})
      call_arg_depends(caller: g, callee: g2, arg_pos: n, origin: {:param, q})
      maps_param(g2, n)
    end

    relation made(func: func_id, origin: origin)

    rule made(h, {:site, r}) do
      asked(h, {:site, r})
      read(r)
    end

    rule made(h, {:call, g}) do
      asked(h, {:call, g})
      returns_read(g)
    end

    rule made(h, {:call, g}) do
      asked(h, {:call, g})
      returns_reads(g, {:param, n})
      call_arg_reads(caller: h, callee: g, arg_pos: n, origin: s)
      made(h, s)
    end

    # A helper mapping read-derived input to a selected result still transforms the read,
    # even without copying its bytes. For example, two callers mapping queued to running
    # can lose a state transition. `maps_param` includes control-selected returns;
    # `returns_reads` tracks data alone.
    rule made(h, {:call, g}) do
      asked(h, {:call, g})
      maps_param(g, n)
      call_arg_reads(caller: h, callee: g, arg_pos: n, origin: s)
      made(h, s)
    end

    rule made(h, {:param, n}) do
      asked(h, {:param, n})
      call_arg_reads(caller: c, callee: h, arg_pos: n, origin: s)
      made(c, s)
    end

    relation stores(write: instr_id)

    rule stores(w) do
      write(w, h)
      site_reads(site: w, func: h, origin: s)
      made(h, s)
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
      returns_reads(g, {:site, r})
    end

    rule returns_read(g, r) do
      returns_read(k, r)
      returns_reads(g, {:call, k})
    end

    @doc "In the meeting function, the value (kind, src) is made of the read."
    relation value(func: func_id, origin: origin, read: instr_id)

    rule value(func: f, origin: {:site, r}, read: r) do
      pair(func: f, read: r)
      read_in(r, f)
    end

    rule value(func: f, origin: {:call, g}, read: r) do
      pair(func: f, read: r)
      call_edge(f, g)
      returns_read(g, r)
    end

    rule value(func: f, origin: {:call, g}, read: r) do
      value(func: f, origin: src, read: r)
      call_arg_reads(caller: f, callee: g, arg_pos: n, origin: src)
      returns_reads(g, {:param, n})
    end

    rule value(func: f, origin: {:call, g}, read: r) do
      value(func: f, origin: src, read: r)
      call_arg_reads(caller: f, callee: g, arg_pos: n, origin: src)
      maps_param(g, n)
    end

    # A helper's result depends on a parameter through value construction or control
    # flow, directly or through further helpers.
    #

    rule maps_param_asked(g) do
      value(func: f, origin: src)
      call_arg_reads(caller: f, callee: g, origin: src)
    end

    rule maps_param_asked(g) do
      pair(write: w)
      write_in(w, h)
      site_reads(site: w, func: h, origin: {:call, g})
    end

    rule maps_param_asked(g2) do
      maps_param_asked(g)
      returns_depends(g, {:call, g2})
    end

    relation maps_param(func: func_id, pos: number), demand: [:func]

    rule maps_param(g, q) do
      returns_depends(g, {:param, q})
    end

    rule maps_param(g, q) do
      returns_depends(g, {:call, g2})
      call_arg_depends(caller: g, callee: g2, arg_pos: n, origin: {:param, q})
      maps_param(g2, n)
    end

    @doc """
    Track a read-derived value from the meeting function through forwarded parameters
    down to the write.
    """
    relation path_param(meet: func_id, read: instr_id, func: func_id, pos: number)

    rule path_param(meet: f, read: r, func: g, pos: n) do
      value(func: f, origin: src, read: r)
      call_arg_reads(caller: f, callee: g, arg_pos: n, origin: src)
    end

    rule path_param(meet: f, read: r, func: h, pos: n) do
      path_param(meet: f, read: r, func: g, pos: p)
      call_arg_reads(caller: g, callee: h, arg_pos: n, origin: {:param, p})
    end

    @doc """
    The write stores the paired read's result or a derived value. Preserve the caller
    context so unrelated accessor invocations do not share reads.
    """
    relation carries(func: func_id, read: instr_id, write: instr_id)

    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, f)
      site_reads(site: w, func: f, origin: src)
      value(func: f, origin: src, read: r)
    end

    # Read-derived parameters reaching the write, including forwarding helpers and loop
    # parameters passed to the next iteration.
    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, origin: {:param, p})
      path_param(meet: f, read: r, func: h, pos: p)
    end

    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, origin: {:call, g})
      call_arg_reads(caller: h, callee: g, arg_pos: n, origin: {:param, p})
      path_param(meet: f, read: r, func: h, pos: p)
      returns_reads(g, {:param, n})
    end

    rule carries(f, r, w) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, origin: {:call, g})
      call_arg_reads(caller: h, callee: g, arg_pos: n, origin: {:param, p})
      path_param(meet: f, read: r, func: h, pos: p)
      maps_param(g, n)
    end

    @doc "Where the pairs meet, a value made of their read."
    relation answers(func: func_id, read: instr_id)

    rule answers(f, r) do
      pair(func: f, read: r)
      value(func: f, origin: src, read: r)
      returns_reads(f, src)
    end

    @doc """
    A pair's write stores a fresh call result or other-store read, computed at the
    meeting function, in a helper, or forwarded down to the write.
    """
    relation fresh(origin: origin)

    relation fresh_param(meet: func_id, func: func_id, pos: number, origin: origin)

    rule fresh_param(meet: f, func: g, pos: n, origin: src) do
      pair(func: f)
      call_arg_reads(caller: f, callee: g, arg_pos: n, origin: src)
      fresh(src)
    end

    rule fresh_param(meet: f, func: h, pos: n, origin: src) do
      fresh_param(meet: f, func: g, pos: p, origin: src)
      call_arg_reads(caller: g, callee: h, arg_pos: n, origin: {:param, p})
    end

    @doc """
    fresh_used(f, r, w, kind, src): the fresh value (kind, src) is what
    the write stores, on the path of the pair meeting in `func`.
    """
    relation fresh_used(
               func: func_id,
               read: instr_id,
               write: instr_id,
               origin: origin
             )

    rule fresh_used(func: f, read: r, write: w, origin: src) do
      pair(f, r, w)
      write_in(w, h)
      site_reads(site: w, func: h, origin: src)
      fresh(src)
    end

    rule fresh_used(func: f, read: r, write: w, origin: src) do
      pair(f, r, w)
      write_in(w, h)
      h != f
      site_reads(site: w, func: h, origin: {:param, p})
      fresh_param(meet: f, func: h, pos: p, origin: src)
    end

    relation fills(func: func_id, read: instr_id, write: instr_id)

    rule fills(f, r, w), do: fresh_used(func: f, read: r, write: w)
  end
end
