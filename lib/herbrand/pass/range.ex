defmodule Herbrand.Pass.Range do
  @moduledoc false

  # Lowers `range` to a relation of the numbers it gives, for an engine
  # whose functions give one value each.
  #
  # `x = range(a, b)` holds for each whole number from `a` toward `b`,
  # and not for `b` (`docs/herbrand/semantics.md`, "Ranges"). The pass
  # gives each range of a rule a relation of its own that holds those
  # numbers, and the rule reads it as it reads any relation:
  #
  #     rule axis(axes, at) do
  #       rank(axes, n)
  #       at = range(0, n)
  #     end
  #
  # becomes
  #
  #     relation herbrand__range0__demand(low: number, high: number)
  #     relation herbrand__range0(low: number, high: number, value: number)
  #
  #     rule herbrand__range0__demand(0, n), do: rank(axes, n)
  #
  #     rule axis(axes, at) do
  #       rank(axes, n)
  #       herbrand__range0(0, n, at)
  #     end
  #
  # with the rules below for `herbrand__range0`.
  #
  # ## The numbers of a range
  #
  # A range is asked for by its two ends (`herbrand__range<n>__demand`),
  # and its relation holds, for each pair of ends asked, the numbers
  # between them. They are found by doubling, in as many rounds as the
  # count has bits and not one round a number: the first end, then each
  # number found so far plus each power of two greater than its distance
  # from the first end. A number's distance has one highest bit, so each
  # is derived once.
  #
  #     rule herbrand__range0(l, u, l) do
  #       herbrand__range0__demand(l, u)
  #       u - l > 0
  #     end
  #
  #     rule herbrand__range0(l, u, x + p) do
  #       herbrand__range0(l, u, x)
  #       herbrand__pow2__int32(p)
  #       l < u
  #       x - l < p
  #       x + p < u
  #     end
  #
  # and the same downward, where the first end is the greater. `u - l`
  # has no value where the count of numbers is past the type's greatest
  # (`integer.overflow`), and such a range has none, as the semantics
  # say. `herbrand__pow2__<type>` holds the powers of two of a type.
  #
  # A range of two constants a little way apart is written out as facts
  # of `herbrand__range<n>(value)`, with no ends and no rule.
  #
  # ## What asks for a range
  #
  # The ends are asked for by a part of the rule: for each variable an
  # end reads, the first literal that binds it; then every other atom
  # that shares a variable with what is taken, and with those in turn;
  # and every test of what all of these bind. So a rule that reads an
  # end from a wide relation and says of the same row that it is one of
  # a few asks for the few.
  #
  # Any part of a rule's body asks for at least the ends the whole body
  # joins, since a conjunction with fewer literals holds for no fewer
  # bindings, and a relation of more ends than the rule ever joins costs
  # rows of the range's relation and changes no answer: the rule still
  # reads the range by the ends it has. A negation or an aggregate among
  # the tests is of a relation the rule's head is already above, and the
  # range's relations are read by this rule alone, so the demand stands
  # where the rule could.
  #
  # An atom that only narrows is left out where its relation is derived
  # from the rule's own head, or is another range's of this rule: the
  # demand of a rule outside a recursion then stays outside it. An atom
  # that binds an end is taken whatever derives it.
  #
  # An engine joins on a column, not on a computed value, so ends that
  # are computed (`range(0, strlen(text))`) are derived once more into
  # `herbrand__range<n>__site`, beside the variables they are computed
  # from, and the rule reads its ends from there.
  #
  # ## Where a range may stand
  #
  # Alone on one side of `=`, in a rule's body (`H120`). Against a
  # variable it gives the variable its numbers; any other value is held
  # equal to a variable of the pass's own that takes them. A rule with a
  # disjunction is lowered as the rules it stands for
  # (`Herbrand.Pass.conjunctive/1`).
  #
  # The pass reads a program whose components are instantiated
  # (`Herbrand.Pass.Instantiate`), and `Herbrand.Pass` instantiates one
  # that has both.

  @behaviour Herbrand.Pass

  import Bitwise

  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Values.Resolve
  alias Herbrand.Values.Schema

  # A range of constants up to this many numbers is written as facts.
  @facts_up_to 256

  @bits %{
    int8: {8, true},
    int16: {16, true},
    int32: {32, true},
    int64: {64, true},
    uint8: {8, false},
    uint16: {16, false},
    uint32: {32, false},
    uint64: {64, false}
  }

  @impl true
  def feature, do: :range

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.Rule{body: body}), do: Enum.any?(body, &ranged?/1)
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  defp ranged?(%IR.Or{alternatives: alternatives}),
    do: Enum.any?(alternatives, fn literals -> Enum.any?(literals, &ranged?/1) end)

  defp ranged?(%IR.Compare{op: :eq, left: %IR.Call{name: "range"}}), do: true
  defp ranged?(%IR.Compare{op: :eq, right: %IR.Call{name: "range"}}), do: true
  defp ranged?(_other), do: false

  # A literal that is `x = range(a, b)`, as `{x, a, b}`.
  defp range(%IR.Compare{op: :eq, left: %IR.Var{name: var}, right: %IR.Call{name: "range"} = r}),
    do: ends(var, r)

  defp range(%IR.Compare{op: :eq, left: %IR.Call{name: "range"} = r, right: %IR.Var{name: var}}),
    do: ends(var, r)

  defp range(_other), do: nil

  # A value that is no variable held to a range is tested against the
  # range's numbers: a variable of the rule's own takes each, and the
  # value is held equal to it.
  defp named(%IR.Rule{body: body} = rule) do
    {body, _taken} =
      Enum.flat_map_reduce(body, [], fn literal, taken ->
        case literal do
          %IR.Compare{op: :eq, left: %IR.Call{name: "range"} = r, right: value}
          when not is_struct(value, IR.Var) ->
            name = Pass.fresh("number", rule, taken)
            var = %IR.Var{name: name}

            {[%{literal | left: var, right: r}, %IR.Compare{op: :eq, left: var, right: value}],
             [name | taken]}

          %IR.Compare{op: :eq, left: value, right: %IR.Call{name: "range"} = r}
          when not is_struct(value, IR.Var) ->
            name = Pass.fresh("number", rule, taken)
            var = %IR.Var{name: name}

            {[%{literal | left: var, right: r}, %IR.Compare{op: :eq, left: var, right: value}],
             [name | taken]}

          literal ->
            {[literal], taken}
        end
      end)

    %{rule | body: body}
  end

  defp ends(var, %IR.Call{args: [low, high]}), do: {var, low, high}
  defp ends(_var, _call), do: nil

  @doc "The prefix of every relation the pass makes."
  @spec prefix() :: String.t()
  def prefix, do: "herbrand__range"

  @doc "The name of the relation of a type's powers of two."
  @spec powers(IR.primitive()) :: String.t()
  def powers(type), do: "herbrand__pow2__#{type}"

  @impl true
  def lower(%IR.Program{statements: statements} = program) do
    for %IR.Component{name: name} <- statements do
      raise Herbrand.Pass.Error,
            "the component `#{name}` is not instantiated; ranges are lowered in a program " <>
              "with none (`Herbrand.Pass.Instantiate`)"
    end

    # A term of a name two unions declare says which it is of.
    %IR.Program{statements: statements} = program = Resolve.program(program)

    ctx = %{
      relations:
        for(%IR.Relation{name: name} = r <- statements, into: %{}, do: {String.downcase(name), r}),
      schema: Schema.new(program),
      read_by: read_by(statements)
    }

    # What a rule becomes, and the relations made for its ranges, stand
    # where the rule stood.
    {placed, state} =
      statements
      |> Enum.with_index()
      |> Enum.flat_map_reduce(%{next: 0, powers: %{}, made: %{}, at: 0}, fn
        {%IR.Rule{body: body} = rule, index}, state ->
          if Enum.any?(body, &ranged?/1) do
            {made, state} =
              rule
              |> Pass.conjunctive()
              |> Enum.map(&named/1)
              |> Enum.flat_map_reduce(%{state | at: index}, &rule(&1, &2, ctx))

            {Enum.map(made, &{&1, index}), state}
          else
            {[{rule, index}], state}
          end

        {other, index}, state ->
          {[{other, index}], state}
      end)

    # A type's powers of two are read by every range of the type, and
    # stand with the first rule that needs them.
    powers =
      for {type, index} <- Enum.sort(state.powers), made <- powers_of(type), do: {made, index}

    {statements, sources} = Enum.unzip(powers ++ placed)
    {%IR.Program{statements: statements}, sources}
  end

  # ---------------------------------------------------------------------------
  # One rule
  # ---------------------------------------------------------------------------

  # A rule of one conjunction with each of its ranges read from a
  # relation, and the statements that make those relations.
  defp rule(%IR.Rule{body: body} = rule, state, ctx) do
    case next_range(body) do
      nil ->
        {[rule], state}

      {at, {var, low, high}} ->
        rest = List.delete_at(body, at)
        # A range lowered before this one is an atom of a relation made here.
        ctx = %{ctx | relations: Map.merge(ctx.relations, state.made)}
        types = types(rule.heads, rest, ctx)
        tied = tied(rule.heads, ctx.read_by)

        # An atom that may narrow what asks for the range: one of a
        # relation the program declares, derived apart from the head.
        apart? = fn relation ->
          key = String.downcase(relation)
          not is_map_key(state.made, key) and not is_map_key(tied, key)
        end

        site = %{n: state.next, var: var, low: low, high: high, rest: rest, apart?: apart?}
        {made, atoms, state} = site(site, types, %{state | next: state.next + 1}, ctx)

        relations =
          for %IR.Relation{name: name} = r <- made, into: %{}, do: {String.downcase(name), r}

        state = %{state | made: Map.merge(state.made, relations)}
        {before, later} = Enum.split(rest, at)
        {more, state} = rule(%{rule | body: before ++ atoms ++ later}, state, ctx)
        {made ++ more, state}
    end
  end

  # The first range whose ends read no other range's variable that is
  # still to be lowered: an end may be computed from a range's number.
  defp next_range(body) do
    ranges = for {literal, at} <- Enum.with_index(body), r = range(literal), do: {at, r}
    given = for {_at, {var, _low, _high}} <- ranges, do: var

    Enum.find(ranges, fn {_at, {var, low, high}} ->
      Enum.all?(vars(low) ++ vars(high), &(&1 not in given or &1 == var))
    end) || List.first(ranges)
  end

  defp site(%{var: var, low: low, high: high, n: n, rest: rest} = site, types, state, ctx) do
    type = primitive(type_of(low, types) || type_of(high, types) || types[var], ctx)
    of_var = types[var] || type
    name = "#{prefix()}#{n}"
    held = binders(rest)

    cond do
      # Two constants a little way apart: the numbers themselves.
      match?({%IR.Int{}, %IR.Int{}}, {low, high}) and abs(high.value - low.value) <= @facts_up_to ->
        relation = %IR.Relation{name: name, fields: [%IR.Field{name: "value", type: of_var}]}

        # A range of more numbers than its type's greatest has none.
        facts =
          for value <- numbers(low.value, high.value),
              count?(abs(high.value - low.value), type),
              do: %IR.Fact{relation: name, args: [%IR.Int{value: value}]}

        {[relation | facts], [%IR.Atom{relation: name, args: [%IR.Var{name: var}]}], state}

      plain?(low, held, types, type) and plain?(high, held, types, type) ->
        demand = demand(site, [low, high], name, type)
        atom = %IR.Atom{relation: name, args: [low, high, %IR.Var{name: var}]}
        {demand ++ numbers_of(name, type, of_var), [atom], need(state, type)}

      true ->
        {made, atoms} = computed(site, name, type, types, ctx)
        {made ++ numbers_of(name, type, of_var), atoms, need(state, type)}
    end
  end

  # Whether a count of numbers is one the type holds.
  defp count?(count, type) do
    {bits, signed?} = Map.fetch!(@bits, type)
    count < 1 <<< if(signed?, do: bits - 1, else: bits)
  end

  defp need(state, type),
    do: %{state | powers: Map.put_new(state.powers, type, state.at)}

  # An end an atom can hold as it is: a constant, or a variable of the
  # range's own type that a column gave its value.
  defp plain?(%IR.Int{}, _held, _types, _type), do: true

  defp plain?(%IR.Var{name: name}, held, types, type),
    do: is_map_key(held, name) and types[name] == type

  defp plain?(_computed, _held, _types, _type), do: false

  defp numbers(low, high) when low < high, do: low..(high - 1)//1
  defp numbers(low, high) when low > high, do: low..(high + 1)//-1
  defp numbers(_low, _high), do: []

  # ---------------------------------------------------------------------------
  # What asks for a range
  # ---------------------------------------------------------------------------

  # The relation of the ends asked for, by the least of the rule that
  # gives them a value.
  defp demand(site, ends, name, type) do
    relation = demand_relation(name, type)

    case slice(site, Enum.flat_map(ends, &vars/1)) do
      {[], _keys} ->
        [relation, %IR.Fact{relation: relation.name, args: ends}]

      {body, _keys} ->
        [relation, %IR.Rule{heads: [%IR.Atom{relation: relation.name, args: ends}], body: body}]
    end
  end

  defp demand_relation(name, type) do
    %IR.Relation{
      name: name <> "__demand",
      fields: [%IR.Field{name: "low", type: type}, %IR.Field{name: "high", type: type}]
    }
  end

  # Ends that are computed: a relation that holds them beside the
  # variables they are computed from, which the rule joins on.
  defp computed(%{var: var, low: low, high: high} = site, name, type, types, ctx) do
    {body, keys} = slice(site, vars(low) ++ vars(high))
    [l, u] = fresh(["low", "high"], site)

    fields =
      for key <- keys do
        case types do
          %{^key => type} ->
            %IR.Field{name: key, type: type}

          _untyped ->
            raise Herbrand.Pass.Error,
                  "the pass cannot tell the type of `#{key}`, which an end of a range is " <>
                    "computed from"
        end
      end

    ends = [%IR.Field{name: l, type: type}, %IR.Field{name: u, type: type}]
    relation = %IR.Relation{name: name <> "__site", fields: fields ++ ends}
    key_vars = Enum.map(keys, &%IR.Var{name: &1})

    # An end of a nominal type is read as the range's own.
    heads = key_vars ++ [as(low, types, type, ctx), as(high, types, type, ctx)]

    statement =
      case body do
        [] -> %IR.Fact{relation: relation.name, args: heads}
        body -> %IR.Rule{heads: [%IR.Atom{relation: relation.name, args: heads}], body: body}
      end

    ends = [%IR.Var{name: l}, %IR.Var{name: u}]
    wild = Enum.map(keys, fn _ -> %IR.Wildcard{} end)
    demand = demand_relation(name, type)

    asked = %IR.Rule{
      heads: [%IR.Atom{relation: demand.name, args: ends}],
      body: [%IR.Atom{relation: relation.name, args: wild ++ ends}]
    }

    atoms = [
      %IR.Atom{relation: relation.name, args: key_vars ++ ends},
      %IR.Atom{relation: name, args: ends ++ [%IR.Var{name: var}]}
    ]

    {[relation, statement, demand, asked], atoms}
  end

  defp as(value, types, type, ctx) do
    case type_of(value, types) do
      nil ->
        value

      ^type ->
        value

      other ->
        if primitive(other, ctx) == type, do: %IR.Cast{expr: value, type: type}, else: value
    end
  end

  defp fresh(stems, %{rest: rest, var: var}) do
    probe = %IR.Rule{heads: [%IR.Atom{relation: "probe", args: [%IR.Var{name: var}]}], body: rest}

    {names, _taken} =
      Enum.map_reduce(stems, [], fn stem, taken ->
        name = Pass.fresh(stem, probe, taken)
        {name, [name | taken]}
      end)

    names
  end

  # The variables positive atoms give a value, in a term too.
  defp binders(body) do
    for %IR.Atom{args: args} <- body, arg <- args, name <- vars(arg), into: %{}, do: {name, true}
  end

  # The part of the rule's other literals that gives `needed` values,
  # and the variables those values are computed from that an atom holds
  # (the keys a rule joins the ends on). For each variable the first
  # literal that binds it is taken, whatever that reads in turn, then
  # the atoms joined to those (`joined/3`), and then every test of what
  # all of them bind. Nothing that reads the range's own number is
  # taken, nor anything computed from it.
  defp slice(%{rest: rest, var: var, apart?: apart?}, needed) do
    # Where an atom gives the range's variable its value the range only
    # tests it, and nothing is computed from the range.
    usable =
      if is_map_key(binders(rest), var) do
        Enum.reject(rest, &(range(&1) != nil))
      else
        rest
        |> Enum.reject(&(var in literal_vars(&1) or range(&1) != nil))
        |> settle_usable([var])
      end

    found =
      Enum.uniq(needed)
      |> bind(usable, %{taken: [], bound: %{}, keys: []})
      |> joined(usable, apart?)

    tests =
      for literal <- usable,
          literal not in found.taken,
          test?(literal),
          Enum.all?(literal_vars(literal), &is_map_key(found.bound, &1)),
          do: literal

    {Enum.filter(usable, &(&1 in found.taken or &1 in tests)), Enum.reverse(found.keys)}
  end

  # The atoms that share a variable with what is taken, and with each
  # other in turn: the rule joins them to the ends, so fewer ends are
  # asked for with them than without. Only an atom of a relation
  # derived apart from the rule's head is taken (`apart?`), which keeps
  # what asks for the range out of a recursion the ends are not in.
  defp joined(found, usable, apart?) do
    more =
      Enum.filter(usable, fn
        %IR.Atom{relation: relation, args: args} = atom ->
          atom not in found.taken and apart?.(relation) and
            Enum.any?(args, fn arg -> Enum.any?(vars(arg), &is_map_key(found.bound, &1)) end)

        _other ->
          false
      end)

    case more do
      [] ->
        found

      more ->
        bound =
          for atom <- more, name <- literal_vars(atom), reduce: found.bound do
            bound -> Map.put_new(bound, name, :atom)
          end

        joined(%{found | taken: more ++ found.taken, bound: bound}, usable, apart?)
    end
  end

  # The relations that are derived from each relation: those a rule
  # with it in its body gives rows, by each relation's name in lower
  # case.
  defp read_by(statements) do
    for %IR.Rule{heads: heads, body: body} <- statements,
        read <- Enum.uniq(Enum.flat_map(body, &relations_read/1)),
        %IR.Atom{relation: head} <- heads,
        reduce: %{} do
      read_by ->
        Map.update(read_by, read, [String.downcase(head)], &[String.downcase(head) | &1])
    end
  end

  # The relations whose rows depend on a rule's heads, the heads' own
  # included.
  defp tied(heads, read_by) do
    heads = for %IR.Atom{relation: relation} <- heads, do: String.downcase(relation)
    reach(heads, read_by, %{})
  end

  defp reach([], _read_by, seen), do: seen

  defp reach([relation | rest], read_by, seen) when is_map_key(seen, relation),
    do: reach(rest, read_by, seen)

  defp reach([relation | rest], read_by, seen),
    do: reach(Map.get(read_by, relation, []) ++ rest, read_by, Map.put(seen, relation, true))

  # Every relation a literal reads, negated or inside an aggregate too.
  defp relations_read(%IR.Atom{relation: relation, args: args}),
    do: [String.downcase(relation) | Enum.flat_map(args, &relations_in/1)]

  defp relations_read(%IR.Not{literal: literal}), do: relations_read(literal)

  defp relations_read(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> Enum.flat_map(&relations_read/1)

  defp relations_read(%{left: left, right: right}),
    do: relations_in(left) ++ relations_in(right)

  defp relations_in(%IR.Aggregate{target: target, body: body}),
    do: if(target, do: relations_in(target), else: []) ++ Enum.flat_map(body, &relations_read/1)

  defp relations_in(value), do: value |> IR.parts() |> Enum.flat_map(&relations_in/1)

  # A value computed from the range's number is none the demand can read.
  defp settle_usable(usable, dependent) do
    more =
      for %IR.Compare{op: :eq, left: left, right: right} <- usable,
          {%IR.Var{name: name}, value} <- [{left, right}, {right, left}],
          Enum.any?(all_vars(value), &(&1 in dependent)),
          name not in dependent,
          do: name

    case Enum.uniq(more) do
      [] ->
        usable

      more ->
        dependent = dependent ++ more

        usable
        |> Enum.reject(fn literal -> Enum.any?(literal_vars(literal), &(&1 in dependent)) end)
        |> settle_usable(dependent)
    end
  end

  defp bind([], _usable, found), do: found

  # A variable an atom already taken holds is one more column to join on.
  defp bind([name | rest], usable, found) when is_map_key(found.bound, name) do
    keys =
      if found.bound[name] == :atom and name not in found.keys,
        do: [name | found.keys],
        else: found.keys

    bind(rest, usable, %{found | keys: keys})
  end

  defp bind([name | rest], usable, found) do
    case binder(name, usable) do
      # A variable an atom holds is one the rule joins on.
      {:atom, atom} ->
        bound = Enum.reduce(literal_vars(atom), found.bound, &Map.put_new(&2, &1, :atom))
        taken = if atom in found.taken, do: found.taken, else: [atom | found.taken]
        bind(rest, usable, %{found | taken: taken, bound: bound, keys: [name | found.keys]})

      # One an equality gives a value is computed from what the value reads.
      {:equality, literal, gives, reads} ->
        bound = Enum.reduce(gives, found.bound, &Map.put_new(&2, &1, :equality))
        bind(reads ++ rest, usable, %{found | taken: [literal | found.taken], bound: bound})

      nil ->
        raise Herbrand.Pass.Error,
              "nothing gives `#{name}` a value before the range that reads it; " <>
                "`Herbrand.Check` refuses the rule (`H031`)"
    end
  end

  # The first literal that gives a variable its value: an atom that
  # holds it, an equality with it alone on one side, or an equality
  # that matches a term or a tuple it stands in.
  defp binder(name, usable) do
    atom =
      Enum.find(usable, fn
        %IR.Atom{args: args} -> Enum.any?(args, &(name in vars(&1)))
        _other -> false
      end)

    if atom do
      {:atom, atom}
    else
      Enum.find_value(usable, fn
        %IR.Compare{op: :eq, left: left, right: right} = literal ->
          cond do
            match?(%IR.Var{name: ^name}, left) ->
              {:equality, literal, [name], read_by(right, usable)}

            match?(%IR.Var{name: ^name}, right) ->
              {:equality, literal, [name], read_by(left, usable)}

            pattern?(left) and name in vars(left) ->
              {:equality, literal, vars(left), read_by(right, usable)}

            pattern?(right) and name in vars(right) ->
              {:equality, literal, vars(right), read_by(left, usable)}

            true ->
              nil
          end

        _other ->
          nil
      end)
    end
  end

  defp pattern?(value), do: IR.term?(value) or is_struct(value, IR.Tuple)

  # The variables a value is computed from: its own, and those an
  # aggregate in it shares with the rest of the rule. An aggregate's
  # other variables are bound inside it.
  defp read_by(value, body) do
    own = vars(value)
    inside = all_vars(value) -- own
    everywhere = body |> Enum.flat_map(&literal_vars/1) |> Enum.frequencies()
    counted = Enum.frequencies(inside)
    shared = for {name, count} <- counted, Map.get(everywhere, name, 0) > count, do: name
    Enum.uniq(own ++ shared)
  end

  defp test?(%IR.Compare{}), do: true
  defp test?(%IR.Not{}), do: true
  defp test?(%IR.StringConstraint{}), do: true
  defp test?(_other), do: false

  # ---------------------------------------------------------------------------
  # The numbers of a range
  # ---------------------------------------------------------------------------

  # The relation of the numbers between each pair of ends asked for.
  # `of_var` is the type the rule reads the numbers at, the range's own
  # or a subtype of it.
  defp numbers_of(name, type, of_var) do
    [l, u, x, p] = Enum.map(~w[l u x p], &%IR.Var{name: &1})
    demand = %IR.Atom{relation: name <> "__demand", args: [l, u]}
    held = %IR.Atom{relation: name, args: [l, u, x]}
    power = %IR.Atom{relation: powers(type), args: [p]}
    number = if of_var == type, do: x, else: %IR.Cast{expr: x, type: type}
    out = fn value -> if of_var == type, do: value, else: %IR.Cast{expr: value, type: of_var} end
    zero = %IR.Int{value: 0}
    op = fn op, left, right -> %IR.BinOp{op: op, left: left, right: right} end
    is = fn op, left, right -> %IR.Compare{op: op, left: left, right: right} end

    [
      %IR.Relation{
        name: name,
        fields: [
          %IR.Field{name: "low", type: type},
          %IR.Field{name: "high", type: type},
          %IR.Field{name: "value", type: of_var}
        ]
      },
      %IR.Rule{
        heads: [%IR.Atom{relation: name, args: [l, u, out.(l)]}],
        body: [demand, is.(:gt, op.(:sub, u, l), zero)]
      },
      %IR.Rule{
        heads: [%IR.Atom{relation: name, args: [l, u, out.(l)]}],
        body: [demand, is.(:gt, op.(:sub, l, u), zero)]
      },
      %IR.Rule{
        heads: [%IR.Atom{relation: name, args: [l, u, out.(op.(:add, number, p))]}],
        body: [
          held,
          power,
          is.(:lt, l, u),
          is.(:lt, op.(:sub, number, l), p),
          is.(:lt, op.(:add, number, p), u)
        ]
      },
      %IR.Rule{
        heads: [%IR.Atom{relation: name, args: [l, u, out.(op.(:sub, number, p))]}],
        body: [
          held,
          power,
          is.(:gt, l, u),
          is.(:lt, op.(:sub, l, number), p),
          is.(:gt, op.(:sub, number, p), u)
        ]
      }
    ]
  end

  # A type's powers of two, up to the highest bit a count of its
  # numbers can have.
  defp powers_of(type) do
    {bits, signed?} = Map.fetch!(@bits, type)
    highest = if signed?, do: bits - 2, else: bits - 1
    name = powers(type)

    [
      %IR.Relation{name: name, fields: [%IR.Field{name: "power", type: type}]}
      | for(bit <- 0..highest, do: %IR.Fact{relation: name, args: [%IR.Int{value: 1 <<< bit}]})
    ]
  end

  # ---------------------------------------------------------------------------
  # Types of variables
  # ---------------------------------------------------------------------------

  # The type of each variable a column, a term or a head gives one, as
  # declared: what a relation the pass makes holds it as.
  defp types(heads, body, ctx) do
    from_atoms =
      for %IR.Atom{relation: relation, args: args} <- body,
          %IR.Relation{fields: fields} <- [ctx.relations[String.downcase(relation)]],
          {arg, field} <- Enum.zip(args, fields),
          {name, type} <- typed(arg, plain(field.type), ctx),
          reduce: %{} do
        types -> Map.put_new(types, name, type)
      end

    from_heads =
      for %IR.Atom{relation: relation, args: args} <- heads,
          %IR.Relation{fields: fields} <- [ctx.relations[String.downcase(relation)]],
          {%IR.Var{name: name}, field} <- Enum.zip(args, fields),
          reduce: from_atoms do
        types -> Map.put_new(types, name, plain(field.type))
      end

    carry(body, from_heads)
  end

  defp plain({kind, type}) when kind in [:min, :max, :witness], do: type
  defp plain(type), do: type

  defp typed(%IR.Var{name: name}, type, _ctx), do: [{name, type}]

  defp typed(%IR.Construct{args: args} = term, _type, ctx) do
    case Schema.constructor(ctx.schema, term) do
      {:ok, %{fields: fields}} when length(fields) == length(args) ->
        args
        |> Enum.zip(fields)
        |> Enum.flat_map(fn {arg, {_field, type}} -> typed(arg, type, ctx) end)

      _unknown ->
        []
    end
  end

  defp typed(%IR.Cons{head: head, tail: tail}, type, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:list, _name, element} -> typed(head, element, ctx) ++ typed(tail, type, ctx)
      _other -> []
    end
  end

  defp typed(%IR.Tuple{elements: elements}, type, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        elements
        |> Enum.zip(fields)
        |> Enum.flat_map(fn {element, {_field, type}} -> typed(element, type, ctx) end)

      _other ->
        []
    end
  end

  defp typed(_other, _type, _ctx), do: []

  # A variable an equality gives a value has the value's type.
  defp carry(body, types) do
    next =
      Enum.reduce(body, types, fn
        %IR.Compare{op: :eq, left: left, right: right}, types ->
          types |> give(left, type_of(right, types)) |> give(right, type_of(left, types))

        _other, types ->
          types
      end)

    if next == types, do: types, else: carry(body, next)
  end

  defp give(types, _value, nil), do: types
  defp give(types, %IR.Var{name: name}, type), do: Map.put_new(types, name, type)
  defp give(types, _other, _type), do: types

  # The type of a value, where the rule says it: `nil` for a constant,
  # which takes the type of what it meets.
  defp type_of(%IR.Var{name: name}, types), do: types[name]
  defp type_of(%IR.Cast{type: type}, _types), do: type

  defp type_of(%IR.BinOp{left: left, right: right}, types),
    do: type_of(left, types) || type_of(right, types)

  defp type_of(%IR.Call{name: name}, _types) when name in ~w[strlen to_number ord ftoi],
    do: :int32

  defp type_of(%IR.Call{name: "hash"}, _types), do: :uint64
  defp type_of(%IR.Call{name: "to_float"}, _types), do: :f64

  defp type_of(%IR.Call{name: name, args: args}, types) when name in ~w[min max range],
    do: Enum.find_value(args, &type_of(&1, types))

  defp type_of(%IR.Call{}, _types), do: :symbol
  defp type_of(%IR.Str{}, _types), do: :symbol
  defp type_of(%IR.Bool{}, _types), do: :bool
  defp type_of(%IR.Aggregate{op: :count}, _types), do: nil
  defp type_of(%IR.Aggregate{target: target}, types), do: type_of(target, types)
  defp type_of(_other, _types), do: nil

  # The integer type a range is of: its ends' or its variable's, with a
  # subtype read as its parent, and `int32` where only constants say.
  defp primitive(nil, _ctx), do: :int32

  defp primitive(type, ctx) do
    case Schema.kind(ctx.schema, type) do
      {:scalar, primitive} when is_map_key(@bits, primitive) -> primitive
      _other -> :int32
    end
  end

  # ---------------------------------------------------------------------------
  # Variables
  # ---------------------------------------------------------------------------

  # The variables of a value outside any aggregate.
  defp vars(%IR.Var{name: name}), do: [name]
  defp vars(%IR.Aggregate{}), do: []
  defp vars(value), do: value |> IR.parts() |> Enum.flat_map(&vars/1)

  # Every variable of a value, an aggregate's own included.
  defp all_vars(%IR.Var{name: name}), do: [name]

  defp all_vars(%IR.Aggregate{target: target, body: body}),
    do: if(target, do: all_vars(target), else: []) ++ Enum.flat_map(body, &literal_vars/1)

  defp all_vars(value), do: value |> IR.parts() |> Enum.flat_map(&all_vars/1)

  defp literal_vars(%IR.Atom{args: args}), do: Enum.flat_map(args, &all_vars/1)
  defp literal_vars(%IR.Not{literal: literal}), do: literal_vars(literal)

  defp literal_vars(%IR.Or{alternatives: alternatives}),
    do: alternatives |> Enum.concat() |> Enum.flat_map(&literal_vars/1)

  defp literal_vars(%{left: left, right: right}), do: all_vars(left) ++ all_vars(right)
end
