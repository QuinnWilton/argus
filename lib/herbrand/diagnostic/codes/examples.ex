defmodule Herbrand.Diagnostic.Codes.Examples do
  @moduledoc false

  # A program at fault for each diagnostic, the program put right, and
  # what the check says of the first: the part of the table of codes
  # (`Herbrand.Diagnostic.Codes`) that is programs. A test holds every
  # one of them to the check. A message that names the example's module
  # names it `Example`.
  #
  # Each is the statements of a rule module, written after the
  # statements of `prelude/0` unless it is `whole?`. A diagnostic with
  # no example says why in `unshown/0`.

  @prelude """
  input edge(from: symbol, to: symbol)
  input size(node: symbol, n: number)
  relation out(node: symbol)
  output out
  rule out(n), do: edge(n, _)
  """

  @examples %{
    unknown_relation: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edg(n, _)
      """,
      right: ~S"""
      rule out(n), do: edge(n, _)
      """,
      says: "no relation is named `edg`"
    },
    unknown_field: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(form: n)
      """,
      right: ~S"""
      rule out(n), do: edge(from: n)
      """,
      says: "relation `edge` has no field `form`"
    },
    arity: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n)
      """,
      right: ~S"""
      rule out(n), do: edge(n, _)
      """,
      says: "`edge` has 2 columns and is given 1 by position; a positional atom gives every field"
    },
    positional_too_wide: %{
      whole?: false,
      wrong: ~S"""
      input wide(a: symbol, b: symbol, c: symbol, d: symbol)
      rule out(n), do: wide(n, _, _, _)
      """,
      right: ~S"""
      input wide(a: symbol, b: symbol, c: symbol, d: symbol)
      rule out(n), do: wide(a: n)
      """,
      says:
        "`wide` has 4 columns; name the fields of a relation wider than 3 (`a`, `b`, `c`, `d`)"
    },
    incomplete: %{
      whole?: false,
      wrong: ~S"""
      relation pair(a: symbol, b: symbol)
      output pair
      rule pair(a: n), do: edge(n, _)
      """,
      right: ~S"""
      relation pair(a: symbol, b: symbol)
      output pair
      rule pair(a: n, b: m), do: edge(n, m)
      """,
      says: "the head `pair` leaves out `b`; a rule derives every field, and so does a fact"
    },
    not_rules: %{
      whole?: false,
      wrong: ~S"""
      include Enum
      """,
      right: nil,
      says: "Example includes Enum, which is not a rule module"
    },
    ambiguous_relation: %{
      whole?: false,
      wrong: ~S"""
      component Inner do
        relation got(a: symbol)
        rule got(a: x), do: src(a: x)
      end

      component One do
        relation src(a: symbol, b: symbol)
        instance i = Inner
      end

      component Two do
        relation src(a: symbol)
        instance i = Inner
      end

      instance one = One
      instance two = Two
      """,
      right: nil,
      says: "`src` names relations of different fields in different instances of this component"
    },
    unknown_component: %{
      whole?: false,
      wrong: ~S"""
      instance walk = Nowhere
      """,
      right: ~S"""
      component Nowhere do
        relation seen(n: symbol), library: true
      end

      instance walk = Nowhere
      """,
      says: "no component is named `Nowhere`"
    },
    type_parameter_missing: %{
      whole?: false,
      wrong: ~S"""
      component Walk do
        type node
        relation seen(n: node), library: true
      end

      instance walk = Walk
      """,
      right: ~S"""
      component Walk do
        type node
        relation seen(n: node), library: true
      end

      instance walk = Walk[node: symbol]
      """,
      says: "the instance `walk` gives the component `Walk` no type for its parameter `node`"
    },
    type_parameter_unknown: %{
      whole?: false,
      wrong: ~S"""
      component Walk do
        type node, default: symbol
        relation seen(n: node), library: true
      end

      instance walk = Walk[nod: symbol]
      """,
      right: ~S"""
      component Walk do
        type node, default: symbol
        relation seen(n: node), library: true
      end

      instance walk = Walk[node: symbol]
      """,
      says: "the component `Walk` has no type parameter `nod` (it has `node`)"
    },
    type_parameter_outside: %{
      whole?: false,
      wrong: ~S"""
      type node
      """,
      right: ~S"""
      type node :: subtype(symbol)
      """,
      says: "the type parameter `node` is declared outside any component"
    },
    circular_inheritance: %{
      whole?: false,
      wrong: ~S"""
      component A, extends: B do
      end

      component B, extends: A do
      end

      instance a = A
      """,
      right: nil,
      says: "component `A` inherits itself: A : B : A"
    },
    circular_instantiation: %{
      whole?: false,
      wrong: ~S"""
      component A do
        instance b = B
      end

      component B do
        instance a = A
      end

      instance a = A
      """,
      right: nil,
      says: "component `A` instantiates itself (as `a.b.a`)"
    },
    unresolved_instance: %{
      whole?: false,
      wrong: ~S"""
      component C do
        relation seen(n: symbol)
        rule seen(n), do: walk.reaches(n)
      end

      instance c = C
      """,
      right: nil,
      says: "`walk.reaches` is read inside `c`, where no instance is named `walk`"
    },
    binding_unknown_member: %{
      whole?: false,
      wrong: ~S"""
      component Reach do
        relation step(from: symbol, to: symbol)
        relation reaches(n: symbol)
        rule reaches(t), do: step(_, t)
      end

      instance walk = Reach, steps: edge
      rule out(n), do: walk.reaches(n)
      """,
      right: ~S"""
      component Reach do
        relation step(from: symbol, to: symbol)
        relation reaches(n: symbol)
        rule reaches(t), do: step(_, t)
      end

      instance walk = Reach, step: edge
      rule out(n), do: walk.reaches(n)
      """,
      says: "the component `Reach` declares no relation `steps`"
    },
    binding_width: %{
      whole?: false,
      wrong: ~S"""
      component Reach do
        relation step(from: symbol, to: symbol)
        relation reaches(n: symbol)
        rule reaches(t), do: step(_, t)
      end

      instance walk = Reach, step: out
      rule out(n), do: walk.reaches(n)
      """,
      right: nil,
      says: "`step` of the component `Reach` has 2 columns and `out` has 1 column"
    },
    binding_derived_member: %{
      whole?: false,
      wrong: ~S"""
      component Reach do
        relation step(from: symbol, to: symbol)
        relation reaches(n: symbol)
        rule reaches(t), do: step(_, t)
      end

      instance walk = Reach, step: edge, reaches: out
      rule out(n), do: walk.reaches(n)
      """,
      right: nil,
      says: "the component `Reach` derives its `reaches` itself"
    },
    duplicate_relation: %{
      whole?: false,
      wrong: ~S"""
      component Seen do
        relation seen(node: symbol), library: true
        relation seen(node: symbol), library: true
      end

      instance once = Seen
      """,
      right: ~S"""
      component Seen do
        relation seen(node: symbol), library: true
      end

      instance once = Seen
      """,
      says: "relation `once.seen` is declared twice"
    },
    duplicate_type: %{
      whole?: false,
      wrong: ~S"""
      type id :: subtype(symbol)
      type id :: subtype(symbol)
      """,
      right: ~S"""
      type id :: subtype(symbol)
      """,
      says: "type `id` is declared twice"
    },
    unknown_type: %{
      whole?: false,
      wrong: ~S"""
      relation named(n: nme)
      """,
      right: ~S"""
      relation named(n: symbol), library: true
      """,
      says: "no type is named `nme`"
    },
    recursive_type: %{
      whole?: false,
      wrong: ~S"""
      type chain :: record(next: chain)
      """,
      right: ~S"""
      type chain :: stop() | link(next: chain)
      """,
      says: "the type `chain` is declared in terms of itself"
    },
    duplicate_directive: %{
      whole?: false,
      wrong: ~S"""
      output out
      """,
      right: nil,
      says: "relation `out` is given two `output` directives"
    },
    lattice_columns: %{
      whole?: false,
      wrong: ~S"""
      relation best(k: symbol, low: min(number), high: max(number)), library: true
      """,
      right: ~S"""
      relation best(k: symbol, low: min(number)), library: true
      """,
      says: "relation `best` has more than one lattice column"
    },
    lattice_unordered: %{
      whole?: false,
      wrong: ~S"""
      relation best(k: symbol, on: min(bool)), library: true
      """,
      right: ~S"""
      relation best(k: symbol, low: min(number)), library: true
      """,
      says: "`best.on` keeps the least `bool`, which has no order"
    },
    no_output: %{
      whole?: true,
      wrong: ~S"""
      input edge(from: symbol, to: symbol)
      relation out(node: symbol)
      rule out(n), do: edge(n, _)
      """,
      right: ~S"""
      input edge(from: symbol, to: symbol)
      relation out(node: symbol)
      output out
      rule out(n), do: edge(n, _)
      """,
      says: "the program has no output, so nothing it derives could be read"
    },
    derives_input: %{
      whole?: false,
      wrong: ~S"""
      rule edge(a, b), do: edge(b, a)
      """,
      right: ~S"""
      rule edge(a, b), derives_input: true, do: edge(b, a)
      """,
      says: "this rule derives `edge`, which is an input"
    },
    unreached_relation: %{
      whole?: false,
      wrong: ~S"""
      relation spare(n: symbol)
      rule spare(n), do: edge(n, _)
      """,
      right: ~S"""
      relation spare(n: symbol), library: true
      rule spare(n), do: edge(n, _)
      """,
      says: "no output depends on relation `spare`"
    },
    underived: %{
      whole?: false,
      wrong: ~S"""
      relation ghost(n: symbol)
      rule out(n), do: ghost(n)
      """,
      right: ~S"""
      input ghost(n: symbol)
      rule out(n), do: ghost(n)
      """,
      says: "relation `ghost` is read, and nothing derives it or gives it"
    },
    type_conflict: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, _) and size(_, n)
      """,
      right: ~S"""
      rule out(n), do: edge(n, _) and size(n, _)
      """,
      says: "field types disagree"
    },
    constant_kind: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, 1)
      """,
      right: ~S"""
      rule out(n), do: edge(n, "1")
      """,
      says: "a number is given where `edge.to` holds a `symbol`"
    },
    integer_width: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: size(n, 4_294_967_296)
      """,
      right: ~S"""
      rule out(n), do: size(n, 4_294_967)
      """,
      says: "4294967296 does not fit a `number`"
    },
    compare_types: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: size(n, k) and n == k
      """,
      right: ~S"""
      rule out(n), do: size(n, k) and n == to_string(k)
      """,
      says: "a `symbol` is compared with a `number`"
    },
    unordered_compare: %{
      whole?: false,
      wrong: ~S"""
      relation flag(node: symbol, on: bool)
      rule flag(n, true), do: edge(n, _)
      rule out(n), do: flag(n, a) and flag(_, b) and a < b
      """,
      right: ~S"""
      relation flag(node: symbol, on: bool)
      rule flag(n, true), do: edge(n, _)
      rule out(n), do: flag(n, a) and flag(_, b) and a != b
      """,
      says: "a `bool` has no order to compare by"
    },
    string_test_type: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: size(n, k) and contains?(k, "1")
      """,
      right: ~S"""
      rule out(n), do: size(n, k) and contains?(to_string(k), "1")
      """,
      says: "`contains` tests strings, and is given a `number`"
    },
    arithmetic_mixed: %{
      whole?: false,
      wrong: ~S"""
      input ratio(node: symbol, r: f64)
      rule out(n), do: size(n, k) and ratio(n, r) and k + r > 1.0
      """,
      right: ~S"""
      input ratio(node: symbol, r: f64)
      rule out(n), do: size(n, k) and ratio(n, r) and to_float(k) + r > 1.0
      """,
      says: "arithmetic mixes a `number` and a `f64`"
    },
    arithmetic_operand: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, m) and n + m == n
      """,
      right: ~S"""
      rule out(n), do: edge(n, m) and n <> m == n
      """,
      says: "`+` is applied to a `symbol`"
    },
    function_arity: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, m) and strlen(n, m) > 0
      """,
      right: ~S"""
      rule out(n), do: edge(n, _) and strlen(n) > 0
      """,
      says: "`strlen` takes 1 argument and is given 2"
    },
    function_types: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: size(n, k) and strlen(k) > 0
      """,
      right: ~S"""
      rule out(n), do: size(n, k) and strlen(to_string(k)) > 0
      """,
      says: "`strlen` is given a `number` and takes a `symbol`"
    },
    unknown_function: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, m) and shout(m) == n
      """,
      right: ~S"""
      rule out(n), do: edge(n, m) and m <> "!" == n
      """,
      says: "no function is named `shout`"
    },
    tuple_shape: %{
      whole?: false,
      wrong: ~S"""
      type place :: record(x: number, y: number)
      relation at(node: symbol, place: place)
      rule at(n, {k, k, k}), do: size(n, k)
      rule out(n), do: at(n, _)
      """,
      right: ~S"""
      type place :: record(x: number, y: number)
      relation at(node: symbol, place: place)
      rule at(n, {k, k}), do: size(n, k)
      rule out(n), do: at(n, _)
      """,
      says: "a tuple of 3 values is given where `at.place` holds 2 components"
    },
    head_type: %{
      whole?: false,
      wrong: ~S"""
      rule out(k), do: size(_, k)
      """,
      right: ~S"""
      rule out(to_string(k)), do: size(_, k)
      """,
      says: "a `number` is derived where `out.node` holds a `symbol`"
    },
    aggregate_type: %{
      whole?: false,
      wrong: ~S"""
      rule out(n) do
        edge(n, _)
        t = sum(m, over: edge(n, m))
        t > 0
      end
      """,
      right: ~S"""
      rule out(n) do
        edge(n, _)
        t = sum(k, over: size(n, k))
        t > 0
      end
      """,
      says: "`sum` is taken of a `symbol`, which is not a number"
    },
    nominal_meet: %{
      whole?: false,
      wrong: ~S"""
      type func_id :: subtype(symbol)
      type site_id :: subtype(symbol)
      input calls(func: func_id, site: site_id)
      relation entry(func: func_id)
      output entry
      rule entry(f), do: calls(f, f)
      """,
      right: ~S"""
      type func_id :: subtype(symbol)
      type site_id :: subtype(symbol)
      input calls(func: func_id, site: site_id)
      relation entry(func: func_id)
      output entry
      rule entry(f), do: calls(f, s) and as(s, func_id) == f
      """,
      says: "two nominal types meet in `f`: `func_id` and `site_id`"
    },
    nominal_compare: %{
      whole?: false,
      wrong: ~S"""
      type func_id :: subtype(symbol)
      type site_id :: subtype(symbol)
      input calls(func: func_id, site: site_id)
      relation entry(func: func_id)
      output entry
      rule entry(f), do: calls(f, s) and f != s
      """,
      right: ~S"""
      type func_id :: subtype(symbol)
      type site_id :: subtype(symbol)
      input calls(func: func_id, site: site_id)
      relation entry(func: func_id)
      output entry
      rule entry(f), do: calls(f, s) and f != as(s, func_id)
      """,
      says: "`func_id` is compared with `site_id`"
    },
    nominal_head: %{
      whole?: false,
      wrong: ~S"""
      type func_id :: subtype(symbol)
      relation entry(func: func_id)
      output entry
      rule entry(n), do: edge(n, _)
      """,
      right: ~S"""
      type func_id :: subtype(symbol)
      relation entry(func: func_id)
      output entry
      rule entry(as(n, func_id)), do: edge(n, _)
      """,
      says: "`symbol` is derived where `entry.func` holds `func_id`"
    },
    cast_representation: %{
      whole?: false,
      wrong: ~S"""
      type func_id :: subtype(symbol)
      relation entry(func: func_id)
      output entry
      rule entry(as(k, func_id)), do: size(_, k)
      """,
      right: ~S"""
      type func_id :: subtype(symbol)
      relation entry(func: func_id)
      output entry
      rule entry(as(to_string(k), func_id)), do: size(_, k)
      """,
      says: "`as` reads a `number` as `func_id`, which is a `symbol`"
    },
    closed_member: %{
      whole?: false,
      wrong: ~S"""
      type restart :: one_of("permanent", "transient")
      input spec(node: symbol, restart: restart)
      rule out(n), do: spec(n, "permenant")
      """,
      right: ~S"""
      type restart :: one_of("permanent", "transient")
      input spec(node: symbol, restart: restart)
      rule out(n), do: spec(n, "permanent")
      """,
      says: "\"permenant\" is no member of the closed type `restart`"
    },
    sealed_value: %{
      whole?: false,
      wrong: ~S"""
      type module_name :: subtype(symbol), made_by: [named]
      relation named(mod: module_name)
      relation other(mod: module_name)
      output other
      rule named(as(m, module_name)), do: edge(m, _)
      rule other(as(m, module_name)), do: edge(_, m)
      """,
      right: ~S"""
      type module_name :: subtype(symbol), made_by: [named]
      relation named(mod: module_name)
      relation other(mod: module_name)
      output other
      rule named(as(m, module_name)), do: edge(m, _)
      rule other(m), do: named(m)
      """,
      says: "`as` makes a `module_name` of a value, and `module_name` is sealed"
    },
    closed_value: %{
      whole?: false,
      wrong: ~S"""
      type restart :: one_of("permanent", "transient")
      relation policy(node: symbol, restart: restart)
      output policy
      rule policy(n, as(m, restart)), do: edge(n, m)
      """,
      right: ~S"""
      type restart :: one_of("permanent", "transient")
      relation policy(node: symbol, restart: restart)
      output policy
      rule policy(n, "permanent"), do: edge(n, "permanent")
      rule policy(n, "transient"), do: edge(n, "transient")
      """,
      says: "`as` makes a `restart` of a value, and `restart` is closed"
    },
    unbound_head: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, _) or edge(_, _)
      """,
      right: ~S"""
      rule out(n), do: edge(n, _) or edge(_, n)
      """,
      says: "the head's variable `n` is bound by no literal of the body"
    },
    impossible_unbound: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: (edge(n, _) or edge(_, _)) and 1 > 2
      """,
      right: ~S"""
      rule out(n), do: (edge(n, _) or edge(_, n)) and 1 > 2
      """,
      says: "the head's variable `n` is bound by no literal of the body"
    },
    unbound_read: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, _) and m != "a"
      """,
      right: ~S"""
      rule out(n), do: edge(n, m) and m != "a"
      """,
      says: "`m` is read by a comparison and bound by no positive atom"
    },
    no_positive_atom: %{
      whole?: false,
      wrong: ~S"""
      rule out("a"), do: not edge("a", "a")
      """,
      right: ~S"""
      rule out(n), do: edge(n, _) and not edge(n, n)
      """,
      says: "the rule's body has no positive atom to derive its head from"
    },
    aggregate_empty: %{
      whole?: false,
      wrong: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = sum(1, over: 2 > 1)
      end
      """,
      right: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = sum(k, over: size(n, k))
      end
      """,
      says: "`sum` is taken over nothing: its body reads no relation and no variable"
    },
    aggregate_self: %{
      whole?: false,
      wrong: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = count(size(n, t))
      end
      """,
      right: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = count(size(n, _))
      end
      """,
      says: "`@agg_0` is the value of `count`, and is read inside it"
    },
    aggregate_group_inside: %{
      whole?: false,
      wrong: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = count(size(m, _))
        m != n
      end
      """,
      right: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, m)
        t = count(size(m, _))
        m != n
      end
      """,
      says: "`m` chooses what `count` is taken over, and is bound only inside it"
    },
    aggregate_unbound: %{
      whole?: false,
      wrong: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = sum(k, over: size(n, k) and k > least)
      end
      """,
      right: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = sum(k, over: size(n, k) and k > 0)
      end
      """,
      says: "`least` is read inside `sum` and bound by no atom there"
    },
    computed_in_test: %{
      whole?: false,
      wrong: ~S"""
      relation last(node: symbol, n: number)
      output last
      rule last(n, v) do
        size(n, v)
        w = v + 1
        not size(n, w)
      end
      """,
      right: ~S"""
      relation next(n: number, w: number)
      relation last(node: symbol, n: number)
      output last
      rule next(v, v + 1), do: size(_, v)
      rule last(n, v) do
        size(n, v)
        next(v, w)
        not size(n, w)
      end
      """,
      says: "`w` is a computed value, and stands in an atom that only tests"
    },
    aggregate_fixed_target: %{
      whole?: false,
      wrong: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        size(n, k)
        t = sum(k, over: edge(n, _))
      end
      """,
      right: ~S"""
      relation total(node: symbol, t: number)
      output total
      rule total(n, t) do
        edge(n, _)
        t = sum(k, over: size(n, k))
      end
      """,
      says: "the aggregate's target has one value for each group, so there is nothing to combine"
    },
    negated_term_variable: %{
      whole?: false,
      wrong: ~S"""
      type shape :: circle(r: number) | square(side: number)
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: edge(n, _) and not made(n, {:circle, r})
      """,
      right: ~S"""
      type shape :: circle(r: number) | square(side: number)
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: edge(n, _) and not made(n, {:circle, _})
      """,
      says: "`r` stands in a term of the negated atom `made` and is bound by nothing else"
    },
    unused_variable: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), do: edge(n, m)
      """,
      right: ~S"""
      rule out(n), do: edge(n, _)
      """,
      says: "the variable `m` is used once in this rule"
    },
    negation_in_recursion: %{
      whole?: false,
      wrong: ~S"""
      relation kept(node: symbol)
      rule kept(n), do: edge(n, _) and not out(n)
      rule out(n), do: kept(n)
      """,
      right: ~S"""
      relation kept(node: symbol)
      rule kept(n), do: edge(n, _) and not edge(_, n)
      rule out(n), do: kept(n)
      """,
      says: "`out` is negated inside the recursion that derives it"
    },
    aggregate_in_recursion: %{
      whole?: false,
      wrong: ~S"""
      relation fan(node: symbol, n: number)

      rule fan(n, c) do
        edge(n, _)
        c = count(out(n))
      end

      rule out(n), do: fan(n, _)
      """,
      right: ~S"""
      relation fan(node: symbol, n: number)

      rule fan(n, c) do
        edge(n, _)
        c = count(edge(n, _))
      end

      rule out(n), do: fan(n, _)
      """,
      says: "`out` is counted inside the recursion that derives it"
    },
    lattice_read: %{
      whole?: false,
      wrong: ~S"""
      relation depth(node: symbol, d: min(number))
      rule depth(n, 0), do: edge(n, _)
      rule depth(m, 4), do: depth(n, 3) and edge(n, m)
      rule out(n), do: depth(n, _)
      """,
      right: ~S"""
      relation depth(node: symbol, d: min(number))
      rule depth(n, 0), do: edge(n, _)
      rule depth(m, d + 1), do: depth(n, d) and edge(n, m) and d < 3
      rule out(n), do: depth(n, _)
      """,
      says: "`depth` is read for one exact least value inside the recursion that derives it"
    },
    prefer_by: %{
      whole?: false,
      wrong: ~S"""
      relation pick(node: symbol, via: symbol), prefer: [by: [:nod]], library: true
      """,
      right: ~S"""
      relation pick(node: symbol, via: symbol), prefer: [by: [:node]], library: true
      """,
      says: "`pick` is grouped by `nod`, which is no column of it"
    },
    prefer_lattice: %{
      whole?: false,
      wrong: ~S"""
      relation pick(node: symbol, d: min(number)), prefer: [by: [:node]], library: true
      """,
      right: ~S"""
      relation pick(node: symbol, d: min(number)), library: true
      """,
      says: "relation `pick` has a preference and a lattice column, `d`"
    },
    tier_without_preference: %{
      whole?: false,
      wrong: ~S"""
      rule out(n), tier: 1, do: edge(_, n)
      """,
      right: ~S"""
      rule out(n), do: edge(_, n)
      """,
      says: "this rule is in tier 1, and `out` has no preference"
    },
    prefer_in_recursion: %{
      whole?: false,
      wrong: ~S"""
      relation pick(node: symbol, via: symbol), prefer: [by: [:node]]
      rule pick(n, m), do: edge(n, m) and out(m)
      rule pick(n, ""), tier: 1, do: edge(n, _)
      rule out(n), do: pick(n, _)
      """,
      right: ~S"""
      relation pick(node: symbol, via: symbol), prefer: [by: [:node]]
      rule pick(n, m), do: edge(n, m) and size(m, _)
      rule pick(n, ""), tier: 1, do: edge(n, _)
      rule out(n), do: pick(n, _)
      """,
      says: "`pick` has a preference and is derived inside a recursion"
    },
    witness_without_lattice: %{
      whole?: false,
      wrong: ~S"""
      relation near(node: symbol, via: witness(symbol)), library: true
      """,
      right: ~S"""
      relation near(node: symbol, d: min(number), via: witness(symbol)), library: true
      """,
      says: "`near.via` is a witness, and `near` has no lattice column to be a witness of"
    },
    witness_unordered: %{
      whole?: false,
      wrong: ~S"""
      relation near(node: symbol, d: min(number), via: witness(bool)), library: true
      """,
      right: ~S"""
      relation near(node: symbol, d: min(number), via: witness(symbol)), library: true
      """,
      says: "`near.via` is a witness of `bool`, which has no order"
    },
    witness_on_input: %{
      whole?: false,
      wrong: ~S"""
      input near(node: symbol, d: min(number), via: witness(symbol))
      """,
      right: ~S"""
      input near(node: symbol, d: number, via: symbol)
      """,
      says: "relation `near` has a witness column, `via`, and is an input"
    },
    inline_declared: %{
      whole?: false,
      wrong: ~S"""
      relation small(n: number), inline: true
      output small
      rule small(k), do: size(_, k) and k < 3
      """,
      right: ~S"""
      relation small(n: number)
      output small
      rule small(k), do: size(_, k) and k < 3
      """,
      says: "the inline relation `small` is an output"
    },
    inline_without_rule: %{
      whole?: false,
      wrong: ~S"""
      relation small(n: number), inline: true
      rule out(n), do: size(n, k) and small(k)
      """,
      right: ~S"""
      relation small(n: number), inline: true
      rule small(k), do: k < 3
      rule out(n), do: size(n, k) and small(k)
      """,
      says: "the inline relation `small` has no rule"
    },
    inline_cycle: %{
      whole?: false,
      wrong: ~S"""
      relation even(n: number), inline: true
      relation odd(n: number), inline: true
      rule even(k), do: odd(k)
      rule odd(k), do: even(k)
      rule out(n), do: size(n, k) and even(k)
      """,
      right: nil,
      says: "the inline relation `even` reads itself"
    },
    inline_not_alone: %{
      whole?: false,
      wrong: ~S"""
      relation small(n: number), inline: true
      rule small(k), do: k < 3
      rule out(n), do: edge(n, _) and not small(_)
      """,
      right: ~S"""
      relation small(n: number), inline: true
      rule small(k), do: k < 3
      rule out(n), do: size(n, k) and not small(k)
      """,
      says:
        "a rule of the inline relation `small` does not stand alone: the head's variable `k` is bound by no literal of the body"
    },
    range_place: %{
      whole?: false,
      wrong: ~S"""
      relation upto(n: number, m: number)
      output upto
      rule upto(k, range(0, k)), do: size(_, k)
      """,
      right: ~S"""
      relation upto(n: number, m: number)
      output upto

      rule upto(k, m) do
        size(_, k)
        m = range(0, k)
      end
      """,
      says: "`range` stands in a head"
    },
    demand_unasked: %{
      whole?: false,
      wrong: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      rule reach(f, t), do: edge(f, t)
      rule out(t), do: reach(_, t)
      """,
      right: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      rule reach(f, t), do: edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(t), do: reach(_, t)
      """,
      says: "`reach` is demanded, and nothing asks for it"
    },
    demand_key: %{
      whole?: false,
      wrong: ~S"""
      relation depth(node: symbol, d: min(number)), demand: [:d]
      rule depth(n, k), do: size(n, k)
      rule depth_asked(k), do: size(_, k)
      rule out(n), do: depth(n, _)
      """,
      right: ~S"""
      relation depth(node: symbol, d: min(number)), demand: [:node]
      rule depth(n, k), do: size(n, k)
      rule depth_asked(n), do: size(n, _)
      rule out(n), do: depth(n, _)
      """,
      says: "the key column `d` of `depth` is a lattice's or a witness"
    },
    demanded_member_bound: %{
      whole?: false,
      wrong: ~S"""
      component Reach do
        relation hop(from: symbol, to: symbol), demand: [:from]
      end

      instance walk = Reach, hop: edge
      rule walk.hop_asked(f), do: size(f, _)
      rule out(t), do: walk.hop(_, t)
      """,
      right: ~S"""
      component Reach do
        relation hop(from: symbol, to: symbol), demand: [:from]
      end

      instance walk = Reach
      rule walk.hop(f, t), do: edge(f, t)
      rule walk.hop_asked(f), do: size(f, _)
      rule out(t), do: walk.hop(_, t)
      """,
      says: "the instance `walk` gives the demanded relation `hop` a relation"
    },
    demand_heads: %{
      whole?: false,
      wrong: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      relation seen(from: symbol, to: symbol)
      rule [reach(f, t), seen(f, t)], do: edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(t), do: reach(_, t) and seen(_, t)
      """,
      right: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      relation seen(from: symbol, to: symbol)
      rule reach(f, t), do: edge(f, t)
      rule seen(f, t), do: edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(t), do: reach(_, t) and seen(_, t)
      """,
      says: "a rule of several heads derives the demanded relation `reach`"
    },
    demand_negated: %{
      whole?: false,
      wrong: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      rule reach(f, t), do: edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(n), do: edge(_, n) and not reach(n, _)

      relation fanout(node: symbol, n: number)
      output fanout

      rule fanout(n, c) do
        edge(_, n)
        c = count(reach(n, _))
      end
      """,
      right: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      rule reach(f, t), do: edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(n), do: reach_asked(n) and not reach(n, _)

      relation fanout(node: symbol, n: number)
      output fanout

      rule fanout(n, c) do
        edge(_, n)
        c = count(reach(n, _) and reach_asked(n))
      end
      """,
      says: "`reach` is negated at a key this rule does not say is asked for"
    },
    guard_written: %{
      whole?: false,
      wrong: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      rule reach(f, t), do: reach_asked(f) and edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(t), do: reach(_, t)
      """,
      right: ~S"""
      relation reach(from: symbol, to: symbol), demand: [:from]
      rule reach(f, t), do: edge(f, t)
      rule reach_asked(f), do: size(f, _)
      rule out(t), do: reach(_, t)
      """,
      says: "this rule writes the guard of `reach` itself"
    },
    value_type_in_component: %{
      whole?: false,
      wrong: ~S"""
      component Box do
        type inner :: list(symbol)
      end

      instance box = Box
      """,
      right: ~S"""
      type inner :: list(symbol)
      """,
      says: "the list type `inner` is declared in a component"
    },
    constructor_twice: %{
      whole?: false,
      wrong: ~S"""
      type shape :: dot() | dot()
      """,
      right: ~S"""
      type shape :: dot() | line()
      """,
      says: "the constructor `dot` is declared twice"
    },
    subtype_of_value: %{
      whole?: false,
      wrong: ~S"""
      type shape :: circle(r: number) | dot()
      type round :: subtype(shape)
      """,
      right: ~S"""
      type shape :: circle(r: number) | dot()
      """,
      says: "`round` is declared a subtype of `shape`, a union or list type"
    },
    unknown_constructor: %{
      whole?: false,
      wrong: ~S"""
      type shape :: circle(r: number) | dot()
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: made(n, {:oval, _})
      """,
      right: ~S"""
      type shape :: circle(r: number) | dot()
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: made(n, {:circle, _})
      """,
      says: "no constructor of `shape` is named `oval`"
    },
    constructor_arity: %{
      whole?: false,
      wrong: ~S"""
      type shape :: circle(r: number) | dot()
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k, k}), do: size(n, k)
      rule out(n), do: made(n, _)
      """,
      right: ~S"""
      type shape :: circle(r: number) | dot()
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: made(n, _)
      """,
      says: "`:circle` is given 2 fields and `shape`'s `circle` has 1"
    },
    term_type: %{
      whole?: false,
      wrong: ~S"""
      type shape :: circle(r: number) | dot()
      type names :: list(symbol)
      relation made(node: symbol, names: names)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: made(n, _)
      """,
      right: ~S"""
      type shape :: circle(r: number) | dot()
      type names :: list(symbol)
      relation made(node: symbol, names: names)
      rule made(n, [n]), do: size(n, _)
      rule out(n), do: made(n, _)
      """,
      says: "`:circle` makes a `shape`, and `made.names` holds a `names`"
    },
    value_operation: %{
      whole?: false,
      wrong: ~S"""
      type shape :: circle(r: number) | dot()
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: made(n, v) and made(_, w) and v < w
      """,
      right: ~S"""
      type shape :: circle(r: number) | dot()
      relation made(node: symbol, shape: shape)
      rule made(n, {:circle, k}), do: size(n, k)
      rule out(n), do: made(n, v) and made(_, w) and v != w
      """,
      says: "a `shape` has no order to compare by"
    },
    ambiguous_constructor: %{
      whole?: false,
      wrong: ~S"""
      type where :: at(site: symbol) | nowhere()
      type place :: at(x: number) | nowhere()
      rule out(n), do: edge(n, _) and {:nowhere} == {:nowhere}
      """,
      right: ~S"""
      type where :: at(site: symbol) | nowhere()
      type place :: at(x: number) | nowhere()
      rule out(n), do: edge(n, _) and as({:nowhere}, place) == {:nowhere}
      """,
      says:
        "`:nowhere` is a constructor of `where` and of `place`, and nothing says which this term is of"
    },
    list_max: %{
      whole?: false,
      wrong: ~S"""
      type names :: list(symbol, max: 300)
      """,
      right: ~S"""
      type names :: list(symbol, max: 30)
      """,
      says: "the list type `names` bounds its length at 300"
    },
    bound_type: %{
      whole?: false,
      wrong: ~S"""
      type id :: subtype(symbol), bound: 3
      """,
      right: ~S"""
      type id :: subtype(symbol)
      """,
      says: "`id` bounds its values, and is neither a union nor a list type"
    },
    bound_value: %{
      whole?: false,
      wrong: ~S"""
      type names :: list(symbol), bound: 0
      """,
      right: ~S"""
      type names :: list(symbol), bound: 10
      """,
      says: "the type `names` bounds its values at 0"
    },
    reserved_name: %{
      whole?: false,
      wrong: ~S"""
      relation herbrand__range0(n: number), library: true
      relation upto(n: number, m: number)
      output upto

      rule upto(k, m) do
        size(_, k)
        m = range(0, k)
      end
      """,
      right: ~S"""
      relation range0(n: number), library: true
      relation upto(n: number, m: number)
      output upto

      rule upto(k, m) do
        size(_, k)
        m = range(0, k)
      end
      """,
      says: "relation `herbrand__range0` has a name that lowering a range makes"
    },
    unbounded_growth: %{
      whole?: false,
      wrong: ~S"""
      type trail :: start() | step(at: symbol, before: trail)
      relation walk(trail: trail)
      rule walk({:start}), do: edge(_, _)
      rule walk({:step, n, t}), do: walk(t) and edge(n, _)
      rule out(n), do: walk({:step, n, _})
      """,
      right: ~S"""
      type trail :: start() | step(at: symbol, before: trail), bound: 1_000
      relation walk(trail: trail)
      rule walk({:start}), do: edge(_, _)
      rule walk({:step, n, t}), do: walk(t) and edge(n, _)
      rule out(n), do: walk({:step, n, _})
      """,
      says:
        "this rule builds a `trail` around `t`, a `trail` of its own recursion, and nothing bounds how far"
    },
    input_tuple_column: %{
      whole?: false,
      wrong: ~S"""
      type place :: record(x: number, y: number)
      input at(node: symbol, place: place)
      rule out(n), do: at(n, _)
      """,
      right: ~S"""
      input at(node: symbol, x: number, y: number)
      rule out(n), do: at(n, _, _)
      """,
      says: "input relation `at` has a tuple column, `place`"
    },
    no_live_input: %{
      whole?: true,
      wrong: ~S"""
      relation known(node: symbol)
      fact known("a")
      relation out(node: symbol)
      output out
      rule out(n), do: known(n)
      """,
      right: ~S"""
      input known(node: symbol)
      relation out(node: symbol)
      output out
      rule out(n), do: known(n)
      """,
      says: "the program reads no input relation that anything depends on"
    },
    no_live_output: %{
      whole?: true,
      wrong: ~S"""
      input edge(from: symbol, to: symbol)
      relation out(node: symbol)
      output out
      """,
      right: ~S"""
      input edge(from: symbol, to: symbol)
      relation out(node: symbol)
      output out
      rule out(n), do: edge(n, _)
      """,
      says: "the program derives no output relation that anything depends on"
    },
    output_file_twice: %{
      whole?: false,
      wrong: ~S"""
      relation back(node: symbol)
      output back, file: "out.csv"
      rule back(n), do: edge(_, n)
      """,
      right: ~S"""
      relation back(node: symbol)
      output back, file: "back.csv"
      rule back(n), do: edge(_, n)
      """,
      says: "two output relations are written to `out.csv`"
    },
    io_without_columns: %{
      whole?: false,
      wrong: ~S"""
      relation any()
      output any
      rule any(), do: edge(_, _)
      """,
      right: nil,
      says: "output relation `any` has no columns"
    },
    io_column_type: %{
      whole?: false,
      wrong: ~S"""
      relation flags(on: bool)
      output flags
      rule flags(true), do: edge(_, _)
      """,
      right: ~S"""
      relation flags(on: symbol)
      output flags
      rule flags("true"), do: edge(_, _)
      """,
      says: "output relation `flags` has a column of type `bool`, `on`"
    },
    io_boolean_field: %{
      whole?: false,
      wrong: ~S"""
      type flag :: set(on: bool) | unset()
      input given(node: symbol, flag: flag)
      rule out(n), do: given(n, {:unset})
      """,
      right: ~S"""
      type flag :: set(on: number) | unset()
      input given(node: symbol, flag: flag)
      rule out(n), do: given(n, {:unset})
      """,
      says:
        "input relation `given` holds values of `flag`, and the constructor `set` they reach has a boolean field, `on`"
    },
    engine_name_clash: %{
      whole?: false,
      wrong: ~S"""
      relation zed_1(node: symbol)
      output zed_1
      rule zed_1(n), do: edge(n, _)
      relation zed1(node: symbol)
      output zed1
      rule zed1(n), do: edge(_, n)
      """,
      right: ~S"""
      relation zed_1(node: symbol)
      output zed_1
      rule zed_1(n), do: edge(n, _)
      relation zed_2(node: symbol)
      output zed_2
      rule zed_2(n), do: edge(_, n)
      """,
      says: "FlowLog cannot host both `zed_1` and `zed1` as inputs or outputs"
    },
    engine_string_test: %{
      whole?: false,
      wrong: ~S"""
      input match(a: symbol, b: symbol)
      rule out(n), do: match(n, _)
      """,
      right: ~S"""
      input matched(a: symbol, b: symbol)
      rule out(n), do: matched(n, _)
      """,
      says: "FlowLog's program text reads an atom of `match` as its string test"
    }
  }

  # Why a diagnostic has no example here.
  @macros "the macros of `Herbrand.Rules` refuse it where it is written: only a program read " <>
            "from FlowLog's text, or built as data, holds it"
  @modules "it takes more than one module to show"
  @long "no short program shows it"

  @unshown %{
    circular_include: @modules,
    private_relation: @modules,
    stale_build: "it is a fault of a build, and of no program",
    fact_not_constant: @macros,
    closed_declaration: @macros,
    wildcard_value: @macros,
    record_in_test: @long,
    tier_on_input: @macros,
    witness_read: @long,
    demanded_input: @macros,
    demand_relation: @macros,
    union_without_constructor: @macros,
    field_twice: @macros,
    type_in_place: @macros,
    mode_on_derived: @macros,
    input_not_mutable: @macros,
    engine_name: @macros,
    engine_keyword: @long,
    project_duplicate_relation: @modules,
    errors_elsewhere: @modules,
    lint_unloadable: @modules
  }

  @typedoc "A program at fault, the program put right, and the message of the first."
  @type t :: Herbrand.Diagnostic.Codes.example()

  @doc false
  @spec prelude() :: String.t()
  def prelude, do: @prelude

  @doc false
  @spec all() :: %{atom() => t()}
  def all, do: @examples

  @doc false
  @spec unshown() :: %{atom() => String.t()}
  def unshown, do: @unshown

  @doc false
  @spec source(t(), :wrong | :right) :: String.t() | nil
  def source(example, which) do
    case Map.fetch!(example, which) do
      nil -> nil
      body -> if example.whole?, do: body, else: @prelude <> body
    end
  end
end
