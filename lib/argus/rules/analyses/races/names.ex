defmodule Argus.Rules.Analyses.Races.Names do
  @moduledoc """
  Lookup followed by a name claim or release

  Two callers can both observe an unused name before either starts or registers it. An
  unregister can also race with process exit or another unregister. Follow check/act
  dependence across functions and match registry, source, and key. For start_child's
  hidden name, accept a deciding nil check.
  Suppress when the losing result or exception is handled, or when no competing process
  can run the pair.
  """

  use Herbrand.Rules

  include Argus.Rules.Analyses.Races.Shared

  instance names = CheckThenAct

  @doc """
  A lookup observes a free name and controls a claim, but another process can claim it
  first. The losing outcome is unhandled. `func` is their meeting point, and `name` what
  names the name there, such as a literal or the caller's parameter, shared by the lookup
  and the claim.
  """
  relation lookup_then_claim_race(
             func: func_id,
             lookup: instr_id,
             claim: instr_id,
             name: ident
           ),
           private: true

  rule lookup_then_claim_race(func: func, lookup: lookup, claim: claim, name: name) do
    decides_claim(func: func, lookup: lookup, claim: claim, name: name)
    claimed_by_another_process(claim, func)
    not loser_taken(func, claim)
    not loser_dropped(func, claim)
  end

  @doc """
  The lookup's absence result controls the claim, possibly across helpers. For
  start_child's hidden name, require an explicit nil check.
  """
  relation decides_claim(func: func_id, lookup: instr_id, claim: instr_id, name: ident),
    private: true

  rule decides_claim(func: f, lookup: c, claim: a, name: k) do
    names.meets(func: f, check: c, act: a, key: k)
    name_act(act: a, api: api)
    api != "start_child"
  end

  rule decides_claim(func: f, lookup: c, claim: a, name: k) do
    names.meets(func: f, check: c, act: a, key: k)
    name_lookup(id: c, checked: "checked")
  end

  # The resource is the names a registry holds: the node's own, or a Registry's.
  rule names.check(site: c, func: f, resource: {:names, scope}, key: k) do
    name_lookup(id: c, func: f, scope: scope, key: k)
    scope != {:dynamic}
  end

  rule names.check(site: c, func: f, resource: {:dynamic}, key: k) do
    name_lookup(id: c, func: f, scope: {:dynamic}, key: k)
  end

  rule names.act(site: a, func: f, resource: {:any}, key: {:any}) do
    creating_operation(id: a, func: f, api: "start_child")
  end

  rule names.act(site: a, func: f, resource: {:names, scope}, key: k) do
    creating_operation(id: a, func: f, api: api, scope: scope, key: k)
    api != "start_child"
    scope != {:dynamic}
  end

  rule names.act(site: a, func: f, resource: {:dynamic}, key: k) do
    creating_operation(id: a, func: f, api: api, scope: {:dynamic}, key: k)
    api != "start_child"
  end

  rule names.act(site: a, func: f, resource: {:names, {:registered}}, key: k) do
    name_release(id: a, func: f, key: k)
  end

  relation name_act(act: instr_id, func: func_id, api: name_api), inline: true, private: true

  rule name_act(a, f, api), do: creating_operation(id: a, func: f, api: api)
  rule name_act(a, f, api), do: name_release(id: a, func: f, api: api)

  @doc """
  The losing start result is compared, or its badarg is caught, at the meeting function
  or a caller receiving the result.
  """
  relation start_error_handled(func: func_id), private: true

  rule start_error_handled(f), do: start_error_compared(func: f)

  rule start_error_handled(f) do
    call_edge(g, f)
    start_error_compared(func: g)
  end

  rule start_error_handled(f), do: rescues_argument_error(f)

  rule start_error_handled(f) do
    returns_call(g, f)
    start_error_handled(g)
  end

  @doc "The loser's outcome is taken where the pair meets or where the act is."
  relation loser_taken(meet: func_id, act: instr_id), private: true

  rule loser_taken(f, a) do
    names.meets(func: f, act: a)
    name_act(act: a, api: api)
    api != "unregister"
    start_error_handled(f)
  end

  rule loser_taken(f, a) do
    names.meets(func: f, act: a)
    name_act(a, g, api)
    api != "unregister"
    start_error_handled(g)
  end

  rule loser_taken(f, a) do
    names.meets(func: f, act: a)
    name_act(act: a, api: "unregister")
    rescues_argument_error(f)
  end

  rule loser_taken(f, a) do
    names.meets(func: f, act: a)
    name_act(a, g, "unregister")
    rescues_argument_error(g)
  end

  @doc """
  A named start whose failure is a returned value may be safe when that result is
  ignored all the way back to the check: either winner leaves the name registered.
  Require unused results along every forwarding step. Exclude start_child,
  Registry.register, and raising APIs, whose losing outcomes have different effects.
  """
  relation act_callee(act: instr_id, callee: func_id), private: true

  rule act_callee(a, {:mfa, m, n, ar}) do
    name_act(act: a)
    remote_call(id: a, mod: m, func: n, arity: ar)
  end

  relation act_result_read(act: instr_id), private: true

  rule act_result_read(a) do
    name_act(act: a)
    site_depends(origin: {:site, a})
  end

  rule act_result_read(a) do
    name_act(act: a)
    call_decided(origin: {:site, a})
  end

  rule act_result_read(a) do
    name_act(act: a)
    call_arg_depends(origin: {:site, a})
  end

  relation act_returned_by(act: instr_id, func: func_id), private: true

  rule act_returned_by(a, g) do
    name_act(act: a)
    returns_depends(g, {:site, a})
  end

  rule act_returned_by(a, h) do
    act_returned_by(a, g)
    returns_depends(h, {:call, g})
  end

  relation result_used(func: func_id), private: true

  rule result_used(g) do
    act_returned_by(func: g)
    site_depends(origin: {:call, g})
  end

  rule result_used(g) do
    act_returned_by(func: g)
    call_decided(origin: {:call, g})
  end

  rule result_used(g) do
    act_returned_by(func: g)
    call_arg_depends(origin: {:call, g})
  end

  @doc """
  A named start's loser answer is dropped on its way back to the
  meeting function, and the program goes on by the name (above).
  """
  relation loser_dropped(meet: func_id, act: instr_id), private: true

  rule loser_dropped(f, a) do
    names.meets(func: f, act: a)
    name_act(act: a, api: api)
    (api = "start") or (api = "start_link") or (api = "start_via")
    act_callee(a, callee)
    callee_returns(callee, "can_fail")
    not act_result_read(a)
    not act_returned_by(a, f)
    not returned_and_used(a)
  end

  relation returned_and_used(act: instr_id), private: true

  rule returned_and_used(a) do
    act_returned_by(a, g)
    result_used(g)
  end

  rule runs.seed(f), do: names.meets(func: f)

  @doc """
  Competing name operations

  A rival may be another execution of the pair or a separate process claiming the same
  literal name in the same registry. Resolve names at the operation or at callers
  handing literals to helpers.
  """
  relation claims_name(act: instr_id, func: func_id, scope: name_scope, key: symbol),
    private: true

  rule claims_name(act: a, func: g, scope: scope, key: k) do
    creating_operation(id: a, func: g, api: api, scope: scope, key: {:literal, k})
    api != "start_child"
  end

  rule claims_name(act: a, func: g, scope: {:registered}, key: k) do
    name_release(id: a, func: g, key: {:literal, k})
  end

  # A helper claiming the name its parameter holds claims, in each caller,
  # the literals that caller hands it: its own, or ones its own callers
  # hand it through any chain of wrappers (the values stage's arg_value).
  rule claims_name(act: a, func: g, scope: scope, key: k) do
    creating_operation(id: a, func: h, api: api, scope: scope, key: {:param, q})
    api != "start_child"
    arg_value(caller: g, callee: h, pos: q, value: k)
  end

  rule runs.seed(g), do: claims_name(func: g)

  relation pair_scope(func: func_id, act: instr_id, scope: name_scope),
    inline: true,
    private: true

  rule pair_scope(f, a, scope), do: names.meets(func: f, act: a, resource: {:names, scope})

  @doc """
  Another process claims the pair's name while the pair's own process is
  between its lookup and its act.
  """
  relation other_claimant(func: func_id, act: instr_id), private: true

  rule other_claimant(f, a) do
    names.meets(func: f, act: a, key: {:literal, k})
    pair_scope(f, a, scope)
    claims_name(act: a2, func: g, scope: scope, key: k)
    a2 != a
    runs.beside_single_process(f, g)
  end

  @doc """
  A rival can claim the name: another execution of this multi-process function, or a
  separate process claiming the same literal name.
  """
  relation claimed_by_another_process(claim: instr_id, func: func_id), private: true

  rule claimed_by_another_process(a, f) do
    names.meets(func: f, act: a)
    not runs.single_process(f)
  end

  rule claimed_by_another_process(a, f), do: other_claimant(f, a)

  relation registry_race(
             mod: module_name,
             func: func_id,
             lookup_api: lookup_api,
             create_api: name_api,
             key: ident,
             check: instr_id,
             act: instr_id
           )

  output registry_race

  rule registry_race(
         mod: mod,
         func: func,
         lookup_api: lookup_api,
         create_api: create_api,
         key: key,
         check: lookup,
         act: claim
       ) do
    lookup_then_claim_race(func: func, lookup: lookup, claim: claim, name: key)
    name_lookup(id: lookup, api: lookup_api)
    name_act(act: claim, api: create_api)
    function_def(func: func, mod: mod)
  end
end
