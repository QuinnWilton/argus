defmodule Herbrand.Test.SpikeRules do
  @moduledoc """
  Three groups of rules in the shapes the Nx tensor package writes
  them, which `test/herbrand/fixtures/values_spike/spike.dl` holds in
  Soufflé's dialect (`Herbrand.ValuesSouffleTest`): a list of strings built from indexed rows and merged in
  order under a demand relation and a bound on its length; a context
  pushed at each call, bounded by depth, with forwarding sites that
  take none; and a union value matched in every way a rule can.
  """

  use Herbrand.Rules

  type factors :: list(symbol)
  type context :: canonical(function: symbol) | called(site: symbol, caller: context)
  type value :: tensor(factors: factors) | integer(n: number) | opaque(path: symbol)

  relation factor_at(list: symbol, index: number, factor: symbol), mode: :mutable
  input factor_at
  relation list_length(list: symbol, length: number), mode: :mutable
  input list_length
  relation product_in(left: symbol, right: symbol), mode: :mutable
  input product_in
  relation chain_call(caller: symbol, site: symbol, callee: symbol), mode: :mutable
  input chain_call
  relation forwarding_site(site: symbol), mode: :mutable
  input forwarding_site
  relation entry(function: symbol), mode: :mutable
  input entry
  relation int_in(name: symbol, n: number), mode: :mutable
  input int_in
  relation tensor_in(name: symbol, list: symbol), mode: :mutable
  input tensor_in
  relation opaque_in(name: symbol, path: symbol), mode: :mutable
  input opaque_in

  # A list built from indexed rows, then merged in order.

  relation suffix(list: symbol, index: number, factors: factors)
  relation named(list: symbol, factors: factors)
  relation factors_merge_demand(left: factors, right: factors)
  relation factors_length_demand(factors: factors)
  relation factors_length(factors: factors, length: number)
  relation factors_merged(left: factors, right: factors, merged: factors, length: number)
  relation spell_demand(factors: factors)
  relation spelled(factors: factors, text: symbol)
  relation product_out(left: symbol, right: symbol, text: symbol, length: number)

  rule suffix(list, length, []), do: list_length(list, length)

  rule suffix(list, index, [factor | rest]) do
    suffix(list, next, rest)
    factor_at(list, index, factor)
    next = index + 1
  end

  rule named(list, factors), do: suffix(list, 0, factors)

  rule factors_merge_demand(left, right) do
    product_in(a, b)
    named(a, left)
    named(b, right)
  end

  rule factors_merge_demand(rest, [other | others]) do
    factors_merge_demand([one | rest], [other | others])
    one <= other
  end

  rule factors_merge_demand([one | rest], others) do
    factors_merge_demand([one | rest], [other | others])
    one > other
  end

  rule factors_length_demand(right), do: factors_merge_demand([], right)
  rule factors_length_demand(left), do: factors_merge_demand(left, [])
  rule factors_length_demand(rest), do: factors_length_demand([_ | rest])
  rule factors_length_demand(factors), do: value_of(_, {:tensor, factors})

  rule factors_length([], 0), do: factors_length_demand([])

  rule factors_length([factor | rest], length + 1) do
    factors_length_demand([factor | rest])
    factors_length(rest, length)
  end

  rule factors_merged(left: [], right: right, merged: right, length: length) do
    factors_merge_demand([], right)
    factors_length(right, length)
  end

  rule factors_merged(left: [one | rest], right: [], merged: [one | rest], length: length) do
    factors_merge_demand([one | rest], [])
    factors_length([one | rest], length)
  end

  rule factors_merged(
         left: [one | rest],
         right: [other | others],
         merged: [one | merged],
         length: length + 1
       ) do
    factors_merge_demand([one | rest], [other | others])
    one <= other
    factors_merged(left: rest, right: [other | others], merged: merged, length: length)
    length < 6
  end

  rule factors_merged(
         left: [one | rest],
         right: [other | others],
         merged: [other | merged],
         length: length + 1
       ) do
    factors_merge_demand([one | rest], [other | others])
    one > other
    factors_merged(left: [one | rest], right: others, merged: merged, length: length)
    length < 6
  end

  rule spell_demand(merged) do
    product_in(a, b)
    named(a, left)
    named(b, right)
    factors_merged(left: left, right: right, merged: merged)
  end

  rule spell_demand(rest), do: spell_demand([_ | rest])

  rule spelled([], ""), do: spell_demand([])

  rule spelled([factor | rest], factor <> "*" <> text) do
    spell_demand([factor | rest])
    spelled(rest, text)
  end

  rule product_out(left: a, right: b, text: text, length: length) do
    product_in(a, b)
    named(a, left)
    named(b, right)
    factors_merged(left: left, right: right, merged: merged, length: length)
    spelled(merged, text)
  end

  output product_out

  # A context pushed at each call, bounded by depth.

  relation deepest_context(depth: number)
  relation active(context: context, function: symbol)
  relation context_depth(context: context, depth: number)
  relation invocation(context: context, site: symbol, callee: symbol, callee_context: context)
  relation cut_off(context: context, site: symbol)
  relation context_spelled(context: context, text: symbol)
  relation active_out(context: symbol, function: symbol, depth: number)
  relation cut_off_out(context: symbol, site: symbol)

  fact deepest_context(5)

  rule active({:canonical, function}, function), do: entry(function)
  rule active(context, function), do: invocation(callee: function, callee_context: context)

  rule context_depth({:canonical, function}, 0), do: active({:canonical, function}, function)

  rule context_depth({:called, site, context}, depth + 1) do
    invocation(context: context, site: site, callee_context: {:called, site, context})
    not forwarding_site(site)
    context_depth(context, depth)
  end

  rule context_depth({:called, site, context}, depth) do
    invocation(context: context, site: site, callee_context: {:called, site, context})
    forwarding_site(site)
    context_depth(context, depth)
  end

  rule invocation(
         context: context,
         site: site,
         callee: callee,
         callee_context: {:called, site, context}
       ) do
    active(context, function)
    chain_call(function, site, callee)
    context_depth(context, depth)
    deepest_context(limit)
    depth < limit
  end

  rule invocation(
         context: context,
         site: site,
         callee: callee,
         callee_context: {:called, site, context}
       ) do
    active(context, function)
    chain_call(function, site, callee)
    forwarding_site(site)
    context_depth(context, _)
  end

  rule cut_off(context, site) do
    active(context, function)
    chain_call(function, site, _)
    not forwarding_site(site)
    context_depth(context, limit)
    deepest_context(limit)
  end

  rule context_spelled({:canonical, function}, function),
    do: active({:canonical, function}, function)

  rule context_spelled({:called, site, caller}, site <> "<" <> text) do
    active({:called, site, caller}, _)
    context_spelled(caller, text)
  end

  rule active_out(text, function, depth) do
    active(context, function)
    context_spelled(context, text)
    context_depth(context, depth)
  end

  rule cut_off_out(text, site) do
    cut_off(context, site)
    context_spelled(context, text)
  end

  output active_out
  output cut_off_out

  # A value of several shapes, matched.

  relation value_of(name: symbol, value: value)
  relation rank_out(name: symbol, rank: number)
  relation known_out(name: symbol)
  relation scalar_out(name: symbol, n: number)
  relation first_two_out(name: symbol, first: symbol, second: symbol)
  relation never_anonymous_out(name: symbol)
  relation same_value_out(left: symbol, right: symbol)
  relation unit_out(name: symbol)

  rule value_of(name, {:integer, n}), do: int_in(name, n)

  rule value_of(name, {:tensor, factors}) do
    tensor_in(name, list)
    named(list, factors)
  end

  rule value_of(name, {:opaque, path}), do: opaque_in(name, path)

  rule value_of(name, {:opaque, ""}) do
    tensor_in(name, list)
    not list_length(list, _)
  end

  rule rank_out(name, rank) do
    value_of(name, {:tensor, factors})
    factors_length(factors, rank)
  end

  rule known_out(name) do
    value_of(name, value)
    value != {:opaque, ""}
  end

  rule scalar_out(name, n), do: value_of(name, {:integer, n})

  rule first_two_out(name, first, second) do
    value_of(name, value)
    value = {:tensor, [first, second | _]}
  end

  rule never_anonymous_out(name) do
    value_of(name, _)
    not value_of(name, {:opaque, ""})
  end

  rule same_value_out(left, right) do
    value_of(left, value)
    value_of(right, value)
    left < right
  end

  rule unit_out(name), do: value_of(name, {:tensor, []})

  output rank_out
  output known_out
  output scalar_out
  output first_two_out
  output never_anonymous_out
  output same_value_out
  output unit_out
end
