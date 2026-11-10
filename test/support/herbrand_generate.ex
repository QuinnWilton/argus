defmodule Herbrand.Test.Generate do
  @moduledoc """
  A generator of whole programs with inputs, for properties that hold
  one engine to another.

  Every program it makes passes `Herbrand.Check` and is one FlowLog's
  generic engine hosts: it is well typed, safe and stratified, every
  recursion in it ends, and a lattice value is read in its own
  recursion only as `Herbrand.Check` allows (`H042`): to flow into a
  lattice column of the same direction, or by a comparison that stays
  true as the value improves.

  ## How a program is made

  A program is made from a list of small integers, each read as one
  choice (which relation, how many rules, a variable or a constant). The
  choices run out into zeros, and zero is always the plainest choice,
  so a failing program shrinks toward a short one of single-atom rules.

  The program is built in layers. First come its inputs, then groups of
  one or two relations. A group's rules read the inputs and the groups
  before it in any way (negated, aggregated), and its own relations
  only positively, which keeps the program stratified. A group may be
  written as a component, instantiated twice, with half of its rules
  in a parent component.

  ## What it covers

  Inputs and facts; recursion and mutual recursion; negation;
  disjunction; several heads; head expressions; equalities that bind;
  comparisons of numbers and strings; `count`, `sum`, `min` and `max`
  with and without groups and filters; arithmetic with partial
  operators (`/`, `%`); `cat`, `to_string`, `strlen`, `to_number`,
  `substr`, `match` and `contains`; tuples built and taken apart; a
  nominal subtype with casts; `number` and `int64` columns; `min` and
  `max` lattice columns over numbers and strings, in and out of
  recursion; one `.limitsize`; components, inheritance and instances.

  ## What it does not

  Nested instances and shadowed names (hand-written cases have them);
  arithmetic near a type's width (a recursion here never computes a new
  value, so that it ends); unsigned and narrow integers, booleans,
  floats, `^` and the bitwise operators; a limit on a lattice relation
  (FlowLog miscounts it); a greatest value that grows on its way round
  a recursion (it may never end); a binding nothing reads (FlowLog
  never computes it); a pattern that is not a constant.
  """

  alias Herbrand.IR

  @symbols ~w[a b c ab]
  @numbers [0, 1, 2, 3, -1, 5]
  @patterns ["a.*", "[ab]+", ".", "b|c", ".*b"]

  @type generated :: %{program: IR.Program.t(), inputs: Herbrand.Reference.rows()}

  @doc "A generator of programs with their inputs."
  @spec program() :: StreamData.t(generated())
  def program do
    StreamData.integer(0..255)
    |> StreamData.list_of(length: 400)
    |> StreamData.map(&build/1)
  end

  @doc "The program a list of choices makes."
  @spec build([non_neg_integer()]) :: generated()
  def build(choices) do
    st = %{choices: choices, fresh: 0, limited: false}

    {inputs, st} = inputs(st)
    {count, st} = pick(st, 4)

    {groups, _readable, _st} =
      Enum.reduce(0..count, {[], inputs, st}, fn index, {groups, readable, st} ->
        {group, st} = group(index, readable, st)
        {[group | groups], readable ++ group.exported, st}
      end)

    groups = Enum.reverse(groups)

    statements =
      [
        %IR.TypeDecl{name: "Tag", kind: :subtype, type: :symbol},
        %IR.TypeDecl{name: "Pair", kind: :alias, type: {:tuple, [{"a", :symbol}, {"n", :int32}]}}
      ] ++
        Enum.flat_map(inputs, fn relation ->
          [declaration(relation, :mutable), %IR.Input{relation: relation.name}]
        end) ++
        Enum.flat_map(groups, & &1.statements) ++ ensure_output(groups, inputs)

    %{
      program: %IR.Program{statements: statements},
      inputs: Map.new(inputs, &{&1.name, &1.rows})
    }
  end

  # ---------------------------------------------------------------------------
  # Choices
  # ---------------------------------------------------------------------------

  # The next choice, as a number below `n`.
  defp pick(%{choices: [choice | rest]} = st, n), do: {rem(choice, n), %{st | choices: rest}}
  defp pick(%{choices: []} = st, _n), do: {0, st}

  defp choose(st, options) do
    {at, st} = pick(st, length(options))
    {Enum.at(options, at), st}
  end

  # True for `percent` of choices, and never for a choice of zero.
  defp flip(st, percent) do
    {roll, st} = pick(st, 100)
    {roll > 100 - percent, st}
  end

  defp fresh(st, prefix), do: {"#{prefix}#{st.fresh}", %{st | fresh: st.fresh + 1}}

  defp times(st, count, fun) do
    Enum.reduce(List.duplicate(nil, count), {[], st}, fn _, {made, st} ->
      {one, st} = fun.(st)
      {made ++ [one], st}
    end)
  end

  # ---------------------------------------------------------------------------
  # Relations
  # ---------------------------------------------------------------------------

  # A relation here: its name where it is declared and where the rest of
  # the program reads it, its columns' types, and its lattice column.
  defp inputs(st) do
    {count, st} = pick(st, 2)

    {inputs, st} =
      Enum.reduce(0..(count + 1), {[], st}, fn index, {inputs, st} ->
        {types, st} = columns(st, [:symbol, :int32, :symbol, :tag, :int64])
        {rows, st} = pick(st, 9)
        {rows, st} = times(st, rows + 2, &row(&1, types))
        name = "in#{index}"
        relation = %{name: name, local: name, types: types, lattice: nil, rows: Enum.uniq(rows)}
        {inputs ++ [relation], st}
      end)

    {inputs, st}
  end

  defp columns(st, pool) do
    {arity, st} = pick(st, 3)
    times(st, arity + 1, &choose(&1, pool))
  end

  defp row(st, types) do
    Enum.reduce(types, {[], st}, fn type, {row, st} ->
      {value, st} = constant(st, type)
      {row ++ [value], st}
    end)
  end

  defp constant(st, type) when type in [:symbol, :tag], do: choose(st, @symbols)
  defp constant(st, type) when type in [:int32, :int64], do: choose(st, @numbers)

  defp declaration(relation, mode \\ nil) do
    fields =
      for {type, index} <- Enum.with_index(relation.types) do
        column =
          case relation.lattice do
            {^index, direction} -> {direction, ir_type(type)}
            _other -> ir_type(type)
          end

        %IR.Field{name: "c#{index}", type: column}
      end

    %IR.Relation{name: relation.local, fields: fields, mode: mode}
  end

  defp ir_type(:tag), do: {:named, "Tag"}
  defp ir_type(:pair), do: {:named, "Pair"}
  defp ir_type(primitive), do: primitive

  defp exchanged?(relation), do: :pair not in relation.types

  # ---------------------------------------------------------------------------
  # Groups
  # ---------------------------------------------------------------------------

  defp group(index, readable, st) do
    {second, st} = flip(st, 35)

    {relations, st} =
      Enum.reduce(if(second, do: [0, 1], else: [0]), {[], st}, fn member, {relations, st} ->
        pool =
          [:symbol, :int32, :symbol, :int32, :tag, :int64] ++
            if(member == 1, do: [:pair], else: [])

        {types, st} = columns(st, pool)
        {lattice, st} = lattice(st, types)
        name = "r#{index}_#{member}"
        {relations ++ [%{name: name, local: name, types: types, lattice: lattice}], st}
      end)

    {rules, st} =
      Enum.reduce(relations, {[], st}, fn relation, {rules, st} ->
        {more, st} = pick(st, 3)

        {own, st} =
          Enum.reduce(0..more, {[], st}, fn at, {own, st} ->
            # A relation's first rule reads nothing of its own group, so
            # that the group's recursion has rows to start from.
            {rule, st} = rule(relation, relations, readable, at > 0, st)
            {own ++ [rule], st}
          end)

        {rules ++ own, st}
      end)

    {facts, st} = facts(relations, st)
    {wrapped, st} = flip(st, 30)

    if wrapped,
      do: component(index, relations, rules, facts, st),
      else: plain(relations, rules, facts, st)
  end

  defp lattice(st, types) do
    last = length(types) - 1
    {roll, st} = pick(st, 10)

    case {roll, List.last(types)} do
      {7, type} when type in [:int32, :symbol] -> {{last, :min}, st}
      {8, type} when type in [:int32, :symbol] -> {{last, :max}, st}
      {9, _type} when hd(types) == :int32 and last > 0 -> {{0, :min}, st}
      _plain -> {nil, st}
    end
  end

  defp facts(relations, st) do
    Enum.reduce(relations, {[], st}, fn relation, {facts, st} ->
      {some, st} = flip(st, 30)

      if some and Enum.all?(relation.types, &(&1 in [:symbol, :int32, :int64])) do
        {row, st} = row(st, relation.types)

        args =
          Enum.map(row, fn
            value when is_integer(value) -> %IR.Int{value: value}
            value -> %IR.Str{value: value}
          end)

        {facts ++ [%IR.Fact{relation: relation.local, args: args}], st}
      else
        {facts, st}
      end
    end)
  end

  defp plain(relations, rules, facts, st) do
    {directives, st} = directives(relations, st)

    {%{
       statements: Enum.map(relations, &declaration/1) ++ rules ++ facts ++ directives,
       exported: relations
     }, st}
  end

  # The group as a component with half of its rules in a parent,
  # instantiated twice. The rest of the program reads the first instance.
  defp component(index, relations, rules, facts, st) do
    {inherited, own} = Enum.split(rules, div(length(rules), 2))
    {split, st} = flip(st, 50)
    parent = "P#{index}"
    name = "C#{index}"
    declarations = Enum.map(relations, &declaration/1)

    components =
      if split do
        [
          %IR.Component{name: parent, body: declarations ++ inherited},
          %IR.Component{name: name, parent: parent, body: own ++ facts}
        ]
      else
        [%IR.Component{name: name, body: declarations ++ rules ++ facts}]
      end

    exported = Enum.map(relations, &%{&1 | name: "i#{index}." <> &1.local})
    {directives, st} = directives(exported, st)

    {%{
       statements:
         components ++
           [
             %IR.Init{name: "i#{index}", component: name},
             %IR.Init{name: "j#{index}", component: name}
           ] ++ directives,
       exported: exported
     }, st}
  end

  defp directives(relations, st) do
    Enum.reduce(relations, {[], st}, fn relation, {directives, st} ->
      {output, st} = flip(st, 70)
      {limit, st} = flip(st, 12)
      {rows, st} = pick(st, 12)

      outputs =
        if output and exchanged?(relation), do: [%IR.Output{relation: relation.name}], else: []

      # One limit a program at most: which of two relations past their
      # limits a solve names is not specified.
      if limit and not st.limited and relation.lattice == nil do
        limits = [%IR.Limit{relation: relation.name, rows: rows}]
        {directives ++ outputs ++ limits, %{st | limited: true}}
      else
        {directives ++ outputs, st}
      end
    end)
  end

  # A program FlowLog hosts has an output.
  defp ensure_output(groups, inputs) do
    statements = Enum.flat_map(groups, & &1.statements)

    if Enum.any?(statements, &is_struct(&1, IR.Output)) do
      []
    else
      [first | _] = inputs
      args = for {_type, index} <- Enum.with_index(first.types), do: %IR.Var{name: "v#{index}"}

      [
        %IR.Relation{
          name: "out",
          fields:
            for(
              {type, index} <- Enum.with_index(first.types),
              do: %IR.Field{name: "c#{index}", type: ir_type(type)}
            )
        },
        %IR.Output{relation: "out"},
        %IR.Rule{
          heads: [%IR.Atom{relation: "out", args: args}],
          body: [%IR.Atom{relation: first.name, args: args}]
        }
      ]
    end
  end

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  # A variable in scope: its type, and how it came by its value. One an
  # atom bound holds a value some relation held, and so does a part of a
  # tuple taken apart. A computed one may hold a value no relation has,
  # and stays out of a recursive rule's head so that the recursion ends.
  # A lattice one was read from a lattice column of the rule's own
  # group: it goes into a lattice column of the same direction, or into
  # a comparison that stays true as it improves, and nowhere else.
  defp rule(relation, group, lower, recursive, st) do
    {atoms, st} = choose(st, [0, 1, 0, 2, 1])
    {recursive, st} = if recursive, do: flip(st, 60), else: {false, st}

    {first, vars, st} =
      if recursive do
        {source, st} = choose(st, group)
        atom(source, [], true, st)
      else
        {source, st} = choose(st, lower)
        atom(source, [], false, st)
      end

    {positive, vars, st} =
      Enum.reduce(List.duplicate(nil, atoms), {[first], vars, st}, fn _, {literals, vars, st} ->
        {own, st} = if recursive, do: flip(st, 30), else: {false, st}
        {source, st} = choose(st, if(own, do: group, else: lower))
        {literal, vars, st} = atom(source, vars, own, st)
        {literals ++ [literal], vars, st}
      end)

    {extras, st} = pick(st, 3)

    {literals, vars, st} =
      Enum.reduce(List.duplicate(nil, extras), {positive, vars, st}, fn _, {literals, vars, st} ->
        {more, vars, st} = extra(vars, lower, st)
        {literals ++ more, vars, st}
      end)

    # A rule that read a lattice value of its own group tests it, often.
    {tested, st} = flip(st, 45)
    {tests, st} = if tested, do: lattice_test(vars, st), else: {[], st}
    literals = literals ++ tests

    {head, st} = head(relation, vars, recursive, st)
    {second, st} = flip(st, 15)

    {heads, st} =
      if second do
        {other, st} = choose(st, group)
        {another, st} = head(other, vars, recursive, st)
        {[head, another], st}
      else
        {[head], st}
      end

    # FlowLog reads a rule of two heads as two rules, so a binding only
    # one head reads is computed for that head alone: such a rule keeps
    # its first head.
    case Enum.uniq(Enum.map(heads, &live(literals, [&1]))) do
      [body] -> {%IR.Rule{heads: heads, body: body}, st}
      [body | _differing] -> {%IR.Rule{heads: [hd(heads)], body: body}, st}
    end
  end

  # The body without the bindings nothing reads. FlowLog writes a bound
  # value in place of its variable, so one that is read nowhere is never
  # computed, and a partial function in it drops no row, where the
  # semantics say it does (a hand-written case holds that difference).
  defp live(literals, heads) do
    kept =
      Enum.reject(literals, fn
        %IR.Compare{op: :eq, left: %IR.Var{name: name}, right: %struct{}} = literal
        when struct in [IR.BinOp, IR.Call] ->
          rest = List.delete(literals, literal)
          name not in reads(rest) and name not in Enum.flat_map(heads, &names(&1.args))

        _other ->
          false
      end)

    if kept == literals, do: literals, else: live(kept, heads)
  end

  defp reads(literals) do
    Enum.flat_map(literals, fn
      %IR.Atom{args: args} -> names(args)
      %IR.Not{literal: literal} -> reads([literal])
      %IR.Or{alternatives: alternatives} -> Enum.flat_map(alternatives, &reads/1)
      %{left: left, right: right} -> names([left, right])
    end)
  end

  defp names(exprs) do
    Enum.flat_map(exprs, fn
      %IR.Var{name: name} -> [name]
      %IR.BinOp{left: left, right: right} -> names([left, right])
      %IR.Call{args: args} -> names(args)
      %IR.Tuple{elements: elements} -> names(elements)
      %IR.Cast{expr: inner} -> names([inner])
      %IR.Aggregate{target: target, body: body} -> names(List.wrap(target)) ++ reads(body)
      _constant -> []
    end)
  end

  # A positive atom: each column a new variable, a variable in scope, a
  # constant or a placeholder. A lattice column of the rule's own group
  # is read into a new variable, or not read.
  defp atom(relation, vars, own, st) do
    {args, vars, st} =
      relation.types
      |> Enum.with_index()
      |> Enum.reduce({[], vars, st}, fn {type, index}, {args, vars, st} ->
        lattice =
          case relation.lattice do
            {^index, direction} when own -> direction
            _other -> nil
          end

        {arg, vars, st} = column(type, lattice, vars, st)
        {args ++ [arg], vars, st}
      end)

    name = if own, do: relation.local, else: relation.name
    {%IR.Atom{relation: name, args: args}, vars, st}
  end

  defp column(type, lattice, vars, st) when lattice != nil do
    {read, st} = flip(st, 80)

    if read do
      {name, st} = fresh(st, "l")
      {%IR.Var{name: name}, vars ++ [{name, type, {:lattice, lattice}}], st}
    else
      {%IR.Wildcard{}, vars, st}
    end
  end

  defp column(type, nil, vars, st) do
    known = bound(vars, type)
    {roll, st} = pick(st, 10)

    cond do
      roll in [1, 2, 3] and known != [] ->
        {name, st} = choose(st, known)
        {%IR.Var{name: name}, vars, st}

      roll == 4 and type in [:symbol, :int32, :int64] ->
        {value, st} = constant(st, type)
        {literal(value), vars, st}

      roll == 5 ->
        {%IR.Wildcard{}, vars, st}

      true ->
        {name, st} = fresh(st, "v")
        {%IR.Var{name: name}, vars ++ [{name, type, :atom}], st}
    end
  end

  defp literal(value) when is_integer(value), do: %IR.Int{value: value}
  defp literal(value) when is_binary(value), do: %IR.Str{value: value}

  # The variables of a type that an expression or a comparison may read.
  defp usable(vars, type),
    do: for({name, ^type, how} <- vars, how in [:atom, :part, :computed], do: name)

  # Those an atom may hold: FlowLog writes a computed value in place of
  # its variable, and an atom's argument is a variable or a constant.
  defp bound(vars, type), do: for({name, ^type, :atom} <- vars, do: name)

  # One more literal, or a few: a test of variables in scope, or a
  # binding of a new one.
  defp extra(vars, lower, st) do
    {kind, st} =
      choose(st, [
        :none,
        :compare,
        :negation,
        :arithmetic,
        :string,
        :constraint,
        :aggregate,
        :disjunction,
        :apart,
        :aggregate
      ])

    case kind do
      :none ->
        {[], vars, st}

      :compare ->
        {literals, st} = compare(vars, st)
        {literals, vars, st}

      :negation ->
        {source, st} = choose(st, lower)
        {atom, st} = filter_atom(source, vars, st)
        {[%IR.Not{literal: atom}], vars, st}

      :arithmetic ->
        arithmetic(vars, st)

      :string ->
        string(vars, st)

      :constraint ->
        {literals, st} = constraint(vars, st)
        {literals, vars, st}

      :aggregate ->
        {source, st} = choose(st, lower)
        aggregate(source, vars, st)

      :disjunction ->
        # FlowLog reads a disjunction as one rule for each alternative,
        # and computes a binding only for the alternatives that read it:
        # an alternative here reads no computed value.
        held = Enum.reject(vars, &match?({_name, _type, :computed}, &1))
        {source, st} = choose(st, lower)
        {left, st} = filter(source, held, st)
        {right, st} = filter(source, held, st)

        if left == [] or right == [],
          do: {[], vars, st},
          else: {[%IR.Or{alternatives: [left, right]}], vars, st}

      :apart ->
        case bound(vars, :pair) do
          [] ->
            {[], vars, st}

          pairs ->
            {pair, st} = choose(st, pairs)
            {a, st} = fresh(st, "v")
            {n, st} = fresh(st, "v")

            literal = %IR.Compare{
              op: :eq,
              left: %IR.Var{name: pair},
              right: %IR.Tuple{elements: [%IR.Var{name: a}, %IR.Var{name: n}]}
            }

            {[literal], vars ++ [{a, :symbol, :part}, {n, :int32, :part}], st}
        end
    end
  end

  # A filter for a disjunction's alternative: it binds nothing.
  defp filter(source, vars, st) do
    {kind, st} = choose(st, [:compare, :atom, :negation, :constraint])

    case kind do
      :compare ->
        compare(vars, st)

      :constraint ->
        constraint(vars, st)

      :atom ->
        {atom, st} = filter_atom(source, vars, st)
        {[atom], st}

      :negation ->
        {atom, st} = filter_atom(source, vars, st)
        {[%IR.Not{literal: atom}], st}
    end
  end

  # An atom that binds nothing: variables in scope, constants and
  # placeholders.
  defp filter_atom(relation, vars, st) do
    {args, st} =
      Enum.reduce(relation.types, {[], st}, fn type, {args, st} ->
        known = bound(vars, type)
        {roll, st} = pick(st, 4)

        cond do
          roll in [0, 1] and known != [] ->
            {name, st} = choose(st, known)
            {args ++ [%IR.Var{name: name}], st}

          roll == 2 and type in [:symbol, :int32, :int64] ->
            {value, st} = constant(st, type)
            {args ++ [literal(value)], st}

          true ->
            {args ++ [%IR.Wildcard{}], st}
        end
      end)

    {%IR.Atom{relation: relation.name, args: args}, st}
  end

  defp compare(vars, st) do
    {type, st} = choose(st, [:int32, :symbol, :int64, :tag, :pair])

    case usable(vars, type) do
      [] ->
        {[], st}

      known ->
        {left, st} = choose(st, known)
        {constant?, st} = flip(st, 50)

        {op, st} =
          choose(
            st,
            if(type in [:tag, :pair], do: [:eq, :ne], else: [:ne, :lt, :le, :eq, :gt, :ge])
          )

        {right, st} =
          if constant? and type in [:int32, :symbol, :int64] do
            {value, st} = constant(st, type)
            {literal(value), st}
          else
            {name, st} = choose(st, known)
            {%IR.Var{name: name}, st}
          end

        {[%IR.Compare{op: op, left: %IR.Var{name: left}, right: right}], st}
    end
  end

  # A test of a lattice value read in its own recursion that stays true
  # as the value improves: a least value is below a bound, a greatest
  # one above it. The bound is a constant, or a value that is no
  # lattice value; the test is written either way round.
  defp lattice_test(vars, st) do
    case for({name, type, {:lattice, direction}} <- vars, do: {name, type, direction}) do
      [] ->
        {[], st}

      read ->
        {{name, type, direction}, st} = choose(st, read)
        {strict, st} = flip(st, 50)
        {constant?, st} = flip(st, 60)
        {flipped, st} = flip(st, 30)

        {bound, st} =
          case {constant?, usable(vars, type)} do
            {false, [_ | _] = known} ->
              {other, st} = choose(st, known)
              {%IR.Var{name: other}, st}

            _constant ->
              {value, st} = constant(st, type)
              {literal(value), st}
          end

        var = %IR.Var{name: name}

        # `{below, above}`: the comparison holds while `below` is under `above`.
        {below, above} = if direction == :min, do: {var, bound}, else: {bound, var}

        literal =
          case {flipped, strict} do
            {false, true} -> %IR.Compare{op: :lt, left: below, right: above}
            {false, false} -> %IR.Compare{op: :le, left: below, right: above}
            {true, true} -> %IR.Compare{op: :gt, left: above, right: below}
            {true, false} -> %IR.Compare{op: :ge, left: above, right: below}
          end

        {[literal], st}
    end
  end

  # A new number: arithmetic over the numbers in scope.
  defp arithmetic(vars, st) do
    {type, st} = choose(st, [:int32, :int64])

    case usable(vars, type) do
      [] ->
        {[], vars, st}

      known ->
        {left, st} = choose(st, known)
        {op, st} = choose(st, [:add, :sub, :mul, :div, :mod])
        {constant?, st} = flip(st, 50)

        {right, st} =
          if constant? do
            {value, st} = constant(st, type)
            {literal(value), st}
          else
            {name, st} = choose(st, known)
            {%IR.Var{name: name}, st}
          end

        {name, st} = fresh(st, "n")
        value = %IR.BinOp{op: op, left: %IR.Var{name: left}, right: right}
        literal = %IR.Compare{op: :eq, left: %IR.Var{name: name}, right: value}
        {[literal], vars ++ [{name, type, :computed}], st}
    end
  end

  # A new value from a string function.
  defp string(vars, st) do
    symbols = usable(vars, :symbol)
    numbers = usable(vars, :int32)
    {kind, st} = choose(st, [:cat, :strlen, :to_string, :to_number, :substr])

    cond do
      kind == :to_string and numbers != [] ->
        {number, st} = choose(st, numbers)
        bind(%IR.Call{name: "to_string", args: [%IR.Var{name: number}]}, :symbol, vars, st)

      symbols == [] ->
        {[], vars, st}

      true ->
        {symbol, st} = choose(st, symbols)
        {other, st} = choose(st, symbols)
        {at, st} = choose(st, [0, 1, 2, 5, -1])
        var = %IR.Var{name: symbol}

        case kind do
          :cat ->
            bind(%IR.Call{name: "cat", args: [var, %IR.Var{name: other}]}, :symbol, vars, st)

          :strlen ->
            bind(%IR.Call{name: "strlen", args: [var]}, :int32, vars, st)

          :to_number ->
            bind(%IR.Call{name: "to_number", args: [var]}, :int32, vars, st)

          _substr ->
            call = %IR.Call{name: "substr", args: [var, %IR.Int{value: at}, %IR.Int{value: 1}]}
            bind(call, :symbol, vars, st)
        end
    end
  end

  defp bind(value, type, vars, st) do
    {name, st} = fresh(st, "s")
    literal = %IR.Compare{op: :eq, left: %IR.Var{name: name}, right: value}
    {[literal], vars ++ [{name, type, :computed}], st}
  end

  defp constraint(vars, st) do
    case usable(vars, :symbol) do
      [] ->
        {[], st}

      symbols ->
        {symbol, st} = choose(st, symbols)
        {other, st} = choose(st, symbols)
        {pattern, st} = choose(st, @patterns)
        {needle, st} = choose(st, @symbols)
        {kind, st} = choose(st, [:match, :contains, :contains_var])
        {negated, st} = flip(st, 30)

        constraint =
          case kind do
            :match ->
              %IR.StringConstraint{
                op: :match,
                left: %IR.Str{value: pattern},
                right: %IR.Var{name: symbol}
              }

            :contains ->
              %IR.StringConstraint{
                op: :contains,
                left: %IR.Str{value: needle},
                right: %IR.Var{name: symbol}
              }

            :contains_var ->
              %IR.StringConstraint{
                op: :contains,
                left: %IR.Var{name: other},
                right: %IR.Var{name: symbol}
              }
          end

        {[if(negated, do: %IR.Not{literal: constraint}, else: constraint)], st}
    end
  end

  # An aggregate over a relation of an earlier group: its columns are
  # variables in scope (which select a group), new ones (which tell
  # matches apart), constants or placeholders.
  defp aggregate(relation, vars, st) do
    {args, locals, st} =
      Enum.reduce(relation.types, {[], [], st}, fn type, {args, locals, st} ->
        known = bound(vars, type)
        {roll, st} = pick(st, 6)

        cond do
          roll in [1, 2] and known != [] ->
            {name, st} = choose(st, known)
            {args ++ [%IR.Var{name: name}], locals, st}

          roll == 3 ->
            {args ++ [%IR.Wildcard{}], locals, st}

          roll == 4 and type in [:symbol, :int32, :int64] ->
            {value, st} = constant(st, type)
            {args ++ [literal(value)], locals, st}

          true ->
            {name, st} = fresh(st, "a")
            {args ++ [%IR.Var{name: name}], locals ++ [{name, type}], st}
        end
      end)

    atom = %IR.Atom{relation: relation.name, args: args}
    targets = for {name, :int32} <- locals, do: name
    {op, st} = choose(st, [:count, :sum, :min, :max, :count])
    {filtered, st} = flip(st, 30)
    {bound, st} = constant(st, :int32)

    {aggregate, st} =
      case {op, targets} do
        {op, [_ | _]} when op != :count ->
          {target, st} = choose(st, targets)

          body =
            if filtered,
              do: [
                atom,
                %IR.Compare{op: :gt, left: %IR.Var{name: target}, right: %IR.Int{value: bound}}
              ],
              else: [atom]

          {%IR.Aggregate{op: op, target: %IR.Var{name: target}, body: body}, st}

        _count ->
          {%IR.Aggregate{op: :count, body: [atom]}, st}
      end

    {tested, st} = flip(st, 30)

    if tested do
      {op, st} = choose(st, [:eq, :gt, :le])
      {[%IR.Compare{op: op, left: aggregate, right: %IR.Int{value: bound}}], vars, st}
    else
      {name, st} = fresh(st, "n")
      literal = %IR.Compare{op: :eq, left: %IR.Var{name: name}, right: aggregate}
      {[literal], vars ++ [{name, :int32, :computed}], st}
    end
  end

  # ---------------------------------------------------------------------------
  # Heads
  # ---------------------------------------------------------------------------

  defp head(relation, vars, recursive, st) do
    {args, st} =
      relation.types
      |> Enum.with_index()
      |> Enum.reduce({[], st}, fn {type, index}, {args, st} ->
        direction =
          case relation.lattice do
            {^index, direction} -> direction
            _other -> nil
          end

        {arg, st} = head_value(type, direction, vars, recursive, st)
        {args ++ [arg], st}
      end)

    {%IR.Atom{relation: relation.local, args: args}, st}
  end

  defp head_value(type, direction, vars, recursive, st) do
    flowing = for {name, ^type, {:lattice, ^direction}} <- vars, direction != nil, do: name
    # A recursive rule's head holds only values a relation held.
    known =
      for {name, ^type, how} <- vars,
          how in [:atom, :part] or (how == :computed and not recursive),
          do: name

    {roll, st} = pick(st, 10)
    {step, st} = choose(st, [0, 1, 2])

    cond do
      flowing != [] and roll < 8 ->
        {name, st} = choose(st, flowing)
        var = %IR.Var{name: name}

        # A least value may grow on its way round: the least still ends.
        if direction == :min and type == :int32 and step > 0,
          do: {%IR.BinOp{op: :add, left: var, right: %IR.Int{value: step}}, st},
          else: {var, st}

      known != [] and roll < 7 ->
        {name, st} = choose(st, known)
        {%IR.Var{name: name}, st}

      known != [] and roll == 7 and not recursive and type in [:int32, :int64] ->
        {name, st} = choose(st, known)
        {op, st} = choose(st, [:add, :mul, :sub, :div])
        {%IR.BinOp{op: op, left: %IR.Var{name: name}, right: %IR.Int{value: step}}, st}

      known != [] and roll == 7 and not recursive and type == :symbol ->
        {name, st} = choose(st, known)
        {%IR.Call{name: "cat", args: [%IR.Var{name: name}, %IR.Str{value: "!"}]}, st}

      true ->
        made(type, vars, recursive, st)
    end
  end

  # A value for a column no variable in scope fits.
  defp made(type, _vars, _recursive, st) when type in [:symbol, :int32, :int64] do
    {value, st} = constant(st, type)
    {literal(value), st}
  end

  defp made(:tag, vars, recursive, st) do
    {inner, st} = head_value(:symbol, nil, vars, recursive, st)
    {%IR.Cast{expr: inner, type: {:named, "Tag"}}, st}
  end

  defp made(:pair, vars, recursive, st) do
    {a, st} = head_value(:symbol, nil, vars, recursive, st)
    {n, st} = head_value(:int32, nil, vars, recursive, st)
    {%IR.Tuple{elements: [a, n]}, st}
  end
end
