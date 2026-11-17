defmodule Herbrand.Test.Mutate do
  @moduledoc """
  One small change to a whole program's IR, of a kind that a checker may
  or may not have to refuse: the mutations of the property that a
  mutant is refused with a code or runs (`Herbrand.InvariantsPropertyTest`),
  and of the host's test that holds `Herbrand.Check` to FlowLog's
  verdict.

  A mutation is chosen by its kind and a number. The number picks, among
  the places of the program the kind applies to, the one to change, so
  the same kind and number always make the same change to the same
  program.
  """

  alias Herbrand.IR

  @kinds [
    :swap_arguments,
    :constant_kind,
    :delete_literal,
    :negate_atom,
    :rename_variable,
    :negative_cycle,
    :second_lattice,
    :undeclared_relation,
    :change_arity,
    :swap_subtypes,
    :retype_column,
    :add_cast,
    :rename_relation,
    :unname_head
  ]

  # The kinds that are about nominal subtypes. `:drop_cast` applies only
  # to a program that holds a cast, which none of argus's does.
  @nominal [:swap_subtypes, :retype_column, :add_cast, :drop_cast]

  @doc "Every kind of mutation that any program takes."
  @spec kinds() :: [atom(), ...]
  def kinds, do: @kinds

  @doc """
  The kinds that change how nominal subtypes meet: two arguments of
  different types swapped, a column declared as another type, a cast
  added, a cast dropped.
  """
  @spec nominal_kinds() :: [atom(), ...]
  def nominal_kinds, do: @nominal

  @doc """
  The program with one mutation of `kind` made, and what was changed, or
  `:none` when the kind applies nowhere in the program.
  """
  @spec mutate(IR.Program.t(), atom(), non_neg_integer()) ::
          {:ok, String.t(), IR.Program.t()} | :none
  def mutate(%IR.Program{} = program, kind, pick) when kind in @kinds or kind in @nominal do
    case sites(kind, program) do
      [] ->
        :none

      sites ->
        site = choose(preferred(kind, sites, pick), pick, :site)

        case change(kind, site, program, pick) do
          :none -> :none
          {:program, what, program} -> {:ok, "#{kind}: #{what}", program}
          {what, statement} -> {:ok, "#{kind}: #{what}", put(program, elem(site, 0), statement)}
          {:add, what, statement} -> {:ok, "#{kind}: #{what}", add(program, statement)}
        end
    end
  end

  # Half the time a lattice is added to a relation that has one already,
  # which is the change a checker must refuse.
  defp preferred(:second_lattice, sites, pick) when rem(pick, 2) == 0 do
    case Enum.filter(sites, fn {_id, relation} -> Enum.any?(relation.fields, &lattice?/1) end) do
      [] -> sites
      with_lattice -> with_lattice
    end
  end

  defp preferred(_kind, sites, _pick), do: sites

  defp lattice?(%IR.Field{type: type}),
    do: match?({lattice, _} when lattice in [:min, :max], type)

  defp choose(list, pick, salt), do: Enum.at(list, :erlang.phash2({pick, salt}, length(list)))

  # ---------------------------------------------------------------------------
  # Places
  # ---------------------------------------------------------------------------

  # Every statement of the top level and of each component, with its id.
  defp statements(%IR.Program{statements: statements}) do
    statements
    |> Enum.with_index()
    |> Enum.flat_map(fn
      {%IR.Component{body: body}, index} ->
        for {member, at} <- Enum.with_index(body), do: {[index, at], member}

      {statement, index} ->
        [{[index], statement}]
    end)
  end

  defp put(%IR.Program{statements: statements} = program, [index], statement),
    do: %{program | statements: List.replace_at(statements, index, statement)}

  defp put(%IR.Program{statements: statements} = program, [index, member], statement) do
    component = Enum.at(statements, index)
    component = %{component | body: List.replace_at(component.body, member, statement)}
    %{program | statements: List.replace_at(statements, index, component)}
  end

  defp add(%IR.Program{statements: statements} = program, statement),
    do: %{program | statements: statements ++ [statement]}

  # A relation of the top level that is an input or an output: the
  # relations an engine names.
  defp sites(:rename_relation, program) do
    exchanged =
      for %struct{relation: name} <- program.statements,
          struct in [IR.Input, IR.Output],
          into: MapSet.new(),
          do: String.downcase(name)

    for {[_], %IR.Relation{name: name}} = site <- statements(program),
        String.downcase(name) in exchanged,
        do: site
  end

  defp sites(:second_lattice, program) do
    for {_id, %IR.Relation{fields: [_, _ | _]}} = site <- statements(program), do: site
  end

  defp sites(:negative_cycle, program) do
    derived = for %IR.Rule{heads: heads} <- program.statements, head <- heads, do: head.relation
    for {[_], %IR.Relation{name: name}} = site <- statements(program), name in derived, do: site
  end

  defp sites(:constant_kind, program) do
    for {_id, statement} = site <- statements(program),
        match?(%IR.Rule{}, statement) or match?(%IR.Fact{}, statement),
        leaves(statement, &constant?/1) != [],
        do: site
  end

  defp sites(:rename_variable, program) do
    for {_id, %IR.Rule{} = rule} = site <- statements(program),
        leaves(rule, &variable?/1) != [],
        do: site
  end

  # A rule whose head holds a variable: one of an inline relation where
  # the program has any. A rule of any other is refused for a head
  # variable nothing binds. An inline rule may say nothing of a column:
  # it then holds whatever its reader has there, a `_` included.
  defp sites(:unname_head, program) do
    inline =
      for {_id, %IR.Relation{name: name, inline: true}} <- statements(program),
          into: MapSet.new(),
          do: name

    headed =
      for {_id, %IR.Rule{heads: [%IR.Atom{args: args} | _]}} = site <- statements(program),
          Enum.any?(args, &variable?/1),
          do: site

    case Enum.filter(headed, fn {_id, rule} -> hd(rule.heads).relation in inline end) do
      [] -> headed
      of_inline -> of_inline
    end
  end

  defp sites(:delete_literal, program) do
    for {_id, %IR.Rule{body: [_, _ | _]}} = site <- statements(program), do: site
  end

  defp sites(kind, program) when kind in [:swap_arguments, :negate_atom] do
    for {_id, %IR.Rule{} = rule} = site <- statements(program), atoms(rule, kind) != [], do: site
  end

  defp sites(:swap_subtypes, program) do
    declared = declared(program)

    for {[_], %IR.Rule{} = rule} = site <- statements(program),
        typed_swaps(rule, declared) != [],
        do: site
  end

  defp sites(:retype_column, program) do
    for {[_], %IR.Relation{fields: fields}} = site <- statements(program),
        Enum.any?(fields, &scalar?/1),
        do: site
  end

  defp sites(:add_cast, program) do
    for {[_], %IR.Rule{} = rule} = site <- statements(program), castable(rule) != [], do: site
  end

  defp sites(:drop_cast, program) do
    for {_id, %IR.Rule{} = rule} = site <- statements(program),
        leaves(rule, &cast?/1) != [],
        do: site
  end

  defp sites(kind, program) when kind in [:undeclared_relation, :change_arity] do
    for {_id, statement} = site <- statements(program),
        match?(%IR.Rule{}, statement) or match?(%IR.Fact{}, statement),
        do: site
  end

  # ---------------------------------------------------------------------------
  # Changes
  # ---------------------------------------------------------------------------

  defp change(:second_lattice, {_id, %IR.Relation{fields: fields} = relation}, _program, pick) do
    # A witness column holds a type as a lattice column does: one made a
    # lattice too would be a type no program spells.
    plain =
      for {field, index} <- Enum.with_index(fields),
          not lattice?(field),
          not match?(%IR.Field{type: {:witness, _}}, field),
          do: index

    case plain do
      [] ->
        :none

      plain ->
        index = choose(plain, pick, :column)
        field = Enum.at(fields, index)
        lattice = choose([:min, :max], pick, :lattice)
        fields = List.replace_at(fields, index, %{field | type: {lattice, field.type}})

        {"`#{relation.name}.#{field.name}` becomes a #{lattice} column",
         %{relation | fields: fields}}
    end
  end

  defp change(:negative_cycle, {_id, %IR.Relation{name: name, fields: fields}}, _program, _pick) do
    vars = for index <- 1..length(fields)//1, do: %IR.Var{name: "v#{index}"}
    atom = %IR.Atom{relation: name, args: vars}

    {:add, "`#{name}` is derived from its own absence",
     %IR.Rule{heads: [atom], body: [atom, %IR.Not{literal: atom}]}}
  end

  # The relation renamed wherever the program names it: to a word an
  # engine may not take, to a name that differs from another exchanged
  # relation's by an underscore, or to a name nothing else has.
  defp change(:rename_relation, {_id, %IR.Relation{name: old}}, program, pick) do
    others =
      for {[_], %IR.Relation{name: name}} <- sites(:rename_relation, program),
          name != old,
          String.contains?(name, "_"),
          do: String.replace(name, "_", "__", global: false)

    new =
      case {rem(pick, 3), others} do
        {0, _others} ->
          choose(~w[loop self type match yield self_ use ref gen union], pick, :name)

        {1, [_ | _]} ->
          choose(others, pick, :name)

        _fresh ->
          "zz_fresh"
      end

    {:program, "relation `#{old}` becomes `#{new}`",
     %{program | statements: renamed(program.statements, String.downcase(old), new)}}
  end

  defp change(:constant_kind, {_id, statement}, _program, pick) do
    count = length(leaves(statement, &constant?/1))
    target = :erlang.phash2({pick, :leaf}, count)

    {statement, _seen} =
      map_leaves(statement, 0, fn leaf, seen ->
        cond do
          not constant?(leaf) -> {leaf, seen}
          seen == target -> {other_kind(leaf), seen + 1}
          true -> {leaf, seen + 1}
        end
      end)

    {"constant #{target} of #{describe(statement)} changes kind", statement}
  end

  defp change(:rename_variable, {_id, %IR.Rule{} = rule}, _program, pick) do
    names = rule |> leaves(&variable?/1) |> Enum.map(& &1.name)
    target = :erlang.phash2({pick, :leaf}, length(names))
    old = Enum.at(names, target)

    # A name nothing else has, or the name of another variable of the rule.
    new =
      case {rem(pick, 2), Enum.uniq(names) -- [old]} do
        {0, [_ | _] = others} -> choose(others, pick, :name)
        _fresh -> "zz_fresh"
      end

    {rule, _seen} =
      map_leaves(rule, 0, fn leaf, seen ->
        cond do
          not variable?(leaf) -> {leaf, seen}
          seen == target -> {%IR.Var{name: new}, seen + 1}
          true -> {leaf, seen + 1}
        end
      end)

    {"occurrence #{target} of `#{old}` in #{describe(rule)} becomes `#{new}`", rule}
  end

  # One variable of the head becomes a variable no literal names.
  defp change(:unname_head, {_id, %IR.Rule{heads: [head | more]} = rule}, _program, pick) do
    places = for {arg, at} <- Enum.with_index(head.args), variable?(arg), do: at
    at = choose(places, pick, :head)
    %IR.Var{name: old} = Enum.at(head.args, at)
    head = %{head | args: List.replace_at(head.args, at, %IR.Var{name: "zz_unnamed"})}

    {"`#{old}` in the head of #{describe(rule)} becomes a variable no literal names",
     %{rule | heads: [head | more]}}
  end

  defp change(:delete_literal, {_id, %IR.Rule{body: body} = rule}, _program, pick) do
    index = :erlang.phash2({pick, :literal}, length(body))

    {"literal #{index} of #{describe(rule)} is deleted",
     %{rule | body: List.delete_at(body, index)}}
  end

  defp change(:negate_atom, {_id, %IR.Rule{body: body} = rule}, _program, pick) do
    index = choose(atoms(rule, :negate_atom), pick, :atom)
    atom = Enum.at(body, index)
    body = List.replace_at(body, index, %IR.Not{literal: atom})
    {"`#{atom.relation}` in #{describe(rule)} is negated", %{rule | body: body}}
  end

  defp change(:swap_arguments, {_id, %IR.Rule{body: body} = rule}, _program, pick) do
    index = choose(atoms(rule, :swap_arguments), pick, :atom)
    atom = unwrap(Enum.at(body, index))
    count = length(atom.args)
    one = :erlang.phash2({pick, :one}, count)
    other = rem(one + 1 + :erlang.phash2({pick, :other}, count - 1), count)

    args =
      atom.args
      |> List.replace_at(one, Enum.at(atom.args, other))
      |> List.replace_at(other, Enum.at(atom.args, one))

    body = List.replace_at(body, index, rewrap(Enum.at(body, index), %{atom | args: args}))

    {"arguments #{one} and #{other} of `#{atom.relation}` in #{describe(rule)} are swapped",
     %{rule | body: body}}
  end

  defp change(:swap_subtypes, {_id, %IR.Rule{} = rule}, program, pick) do
    {place, one, other} = choose(typed_swaps(rule, declared(program)), pick, :swap)
    atom = atom_at(rule, place)

    args =
      atom.args
      |> List.replace_at(one, Enum.at(atom.args, other))
      |> List.replace_at(other, Enum.at(atom.args, one))

    {"arguments #{one} and #{other} of `#{atom.relation}`, of different types, in " <>
       "#{describe(rule)} are swapped", put_atom(rule, place, %{atom | args: args})}
  end

  defp change(:retype_column, {_id, %IR.Relation{fields: fields} = relation}, program, pick) do
    scalar = for {field, index} <- Enum.with_index(fields), scalar?(field), do: index
    index = choose(scalar, pick, :column)
    field = Enum.at(fields, index)

    case type_names(program) -- [field.type] do
      [] ->
        :none

      others ->
        type = choose(others, pick, :type)
        fields = List.replace_at(fields, index, %{field | type: type})

        {"`#{relation.name}.#{field.name}` is declared #{inspect(type)}, not " <>
           "#{inspect(field.type)}", %{relation | fields: fields}}
    end
  end

  defp change(:add_cast, {_id, %IR.Rule{} = rule}, program, pick) do
    place = choose(castable(rule), pick, :value)
    type = choose(type_names(program) ++ [:int64], pick, :type)
    cast = fn value -> %IR.Cast{expr: value, type: type} end

    rule =
      case place do
        {:head, head, arg} ->
          atom = Enum.at(rule.heads, head)
          atom = %{atom | args: List.update_at(atom.args, arg, cast)}
          %{rule | heads: List.replace_at(rule.heads, head, atom)}

        {:body, literal, side} ->
          compare = Enum.at(rule.body, literal)
          compare = Map.update!(compare, side, cast)
          %{rule | body: List.replace_at(rule.body, literal, compare)}
      end

    {"a value of #{describe(rule)} at #{inspect(place)} is cast to #{inspect(type)}", rule}
  end

  defp change(:drop_cast, {_id, %IR.Rule{} = rule}, _program, pick) do
    target = :erlang.phash2({pick, :leaf}, length(leaves(rule, &cast?/1)))

    {rule, _seen} =
      map_leaves(rule, 0, fn leaf, seen ->
        cond do
          not cast?(leaf) -> {leaf, seen}
          seen == target -> {leaf.expr, seen + 1}
          true -> {leaf, seen + 1}
        end
      end)

    {"cast #{target} of #{describe(rule)} is dropped", rule}
  end

  defp change(:undeclared_relation, {_id, statement}, _program, pick) do
    retarget(statement, pick, "is read as `nowhere_declared`", fn atom ->
      %{atom | relation: "nowhere_declared"}
    end)
  end

  defp change(:change_arity, {_id, statement}, _program, pick) do
    if rem(pick, 2) == 0 do
      retarget(statement, pick, "is given one argument more", fn atom ->
        %{atom | args: atom.args ++ [%IR.Str{value: "extra"}]}
      end)
    else
      retarget(statement, pick, "is given one argument fewer", fn atom ->
        %{atom | args: Enum.drop(atom.args, -1)}
      end)
    end
  end

  # One atom of a rule (a head, or a body's top-level atom, negated or
  # not) or a fact, changed by `fun`.
  defp retarget(%IR.Fact{relation: relation, args: args} = fact, _pick, what, fun) do
    %IR.Atom{relation: relation, args: args} = fun.(%IR.Atom{relation: relation, args: args})
    {"a fact of `#{fact.relation}` #{what}", %{fact | relation: relation, args: args}}
  end

  defp retarget(%IR.Rule{heads: heads, body: body} = rule, pick, what, fun) do
    in_body =
      for {literal, index} <- Enum.with_index(body), unwrap(literal) != nil, do: {:body, index}

    in_head = for index <- 0..(length(heads) - 1)//1, do: {:head, index}

    case choose(in_head ++ in_body, pick, :atom) do
      {:head, index} ->
        atom = Enum.at(heads, index)

        {"the head `#{atom.relation}` #{what}",
         %{rule | heads: List.replace_at(heads, index, fun.(atom))}}

      {:body, index} ->
        literal = Enum.at(body, index)
        atom = unwrap(literal)

        {"`#{atom.relation}` in #{describe(rule)} #{what}",
         %{rule | body: List.replace_at(body, index, rewrap(literal, fun.(atom)))}}
    end
  end

  # The indexes of a body's top-level atoms a kind applies to.
  defp atoms(%IR.Rule{body: body}, :negate_atom),
    do: for({%IR.Atom{}, index} <- Enum.with_index(body), do: index)

  defp atoms(%IR.Rule{body: body}, :swap_arguments) do
    for {literal, index} <- Enum.with_index(body),
        %IR.Atom{args: [_, _ | _] = args} <- [unwrap(literal)],
        length(Enum.uniq(args)) > 1,
        do: index
  end

  # Each top-level relation's column types, by its name.
  defp declared(%IR.Program{statements: statements}) do
    for %IR.Relation{name: name, fields: fields} <- statements,
        into: %{},
        do: {name, Enum.map(fields, & &1.type)}
  end

  # Every type a column may be declared: the program's own types and the
  # primitives its subtypes are of.
  defp type_names(%IR.Program{statements: statements}) do
    for(%IR.TypeDecl{name: name} <- statements, do: {:named, name}) ++ [:symbol, :int32]
  end

  defp scalar?(%IR.Field{type: type}), do: is_atom(type) or match?({:named, _}, type)

  defp cast?(%struct{}), do: struct == IR.Cast

  # Every pair of arguments of one atom whose columns are declared with
  # different types, one of them a named type: `{place, one, other}`.
  defp typed_swaps(%IR.Rule{heads: heads, body: body}, declared) do
    in_head = for {atom, index} <- Enum.with_index(heads), do: {{:head, index}, atom}

    in_body =
      for {literal, index} <- Enum.with_index(body),
          atom = unwrap(literal),
          atom != nil,
          do: {{:body, index}, atom}

    for {place, %IR.Atom{relation: relation, args: args}} <- in_head ++ in_body,
        types = Map.get(declared, relation, []),
        length(types) == length(args),
        {one_type, one} <- Enum.with_index(types),
        {other_type, other} <- Enum.with_index(types),
        one < other and one_type != other_type,
        match?({:named, _}, one_type) or match?({:named, _}, other_type),
        Enum.at(args, one) != Enum.at(args, other),
        do: {place, one, other}
  end

  defp atom_at(%IR.Rule{heads: heads}, {:head, index}), do: Enum.at(heads, index)
  defp atom_at(%IR.Rule{body: body}, {:body, index}), do: unwrap(Enum.at(body, index))

  defp put_atom(%IR.Rule{heads: heads} = rule, {:head, index}, atom),
    do: %{rule | heads: List.replace_at(heads, index, atom)}

  defp put_atom(%IR.Rule{body: body} = rule, {:body, index}, atom) do
    literal = rewrap(Enum.at(body, index), atom)
    %{rule | body: List.replace_at(body, index, literal)}
  end

  # The values of a rule a cast can wrap: a head's variable, and a
  # variable that is one side of a comparison. An atom's argument is a
  # variable or a constant, never a cast.
  defp castable(%IR.Rule{heads: heads, body: body}) do
    in_head =
      for {%IR.Atom{args: args}, head} <- Enum.with_index(heads),
          {%IR.Var{}, arg} <- Enum.with_index(args),
          do: {:head, head, arg}

    in_body =
      for {%IR.Compare{} = compare, literal} <- Enum.with_index(body),
          side <- [:left, :right],
          is_struct(Map.fetch!(compare, side), IR.Var),
          do: {:body, literal, side}

    in_head ++ in_body
  end

  defp unwrap(%IR.Atom{} = atom), do: atom
  defp unwrap(%IR.Not{literal: %IR.Atom{} = atom}), do: atom
  defp unwrap(_other), do: nil

  defp rewrap(%IR.Atom{}, atom), do: atom
  defp rewrap(%IR.Not{} = negation, atom), do: %{negation | literal: atom}

  # Every place a term names the relation, a component's included. A
  # name with a dot is an instance's relation, and is left.
  defp renamed(terms, old, new) when is_list(terms), do: Enum.map(terms, &renamed(&1, old, new))

  defp renamed(%IR.Relation{name: name} = relation, old, new),
    do: %{relation | name: swap(name, old, new)}

  defp renamed(%struct{relation: name} = statement, old, new)
       when struct in [IR.Input, IR.Output, IR.Limit],
       do: %{statement | relation: swap(name, old, new)}

  defp renamed(%struct{relation: name, args: args} = atom, old, new)
       when struct in [IR.Atom, IR.Fact],
       do: %{atom | relation: swap(name, old, new), args: renamed(args, old, new)}

  defp renamed(%IR.Rule{heads: heads, body: body} = rule, old, new),
    do: %{rule | heads: renamed(heads, old, new), body: renamed(body, old, new)}

  defp renamed(%IR.Component{body: body} = component, old, new),
    do: %{component | body: renamed(body, old, new)}

  defp renamed(%IR.Not{literal: literal} = negation, old, new),
    do: %{negation | literal: renamed(literal, old, new)}

  defp renamed(%IR.Or{alternatives: alternatives} = disjunction, old, new),
    do: %{disjunction | alternatives: Enum.map(alternatives, &renamed(&1, old, new))}

  defp renamed(%struct{left: left, right: right} = literal, old, new)
       when struct in [IR.Compare, IR.StringConstraint, IR.BinOp],
       do: %{literal | left: renamed(left, old, new), right: renamed(right, old, new)}

  defp renamed(%IR.Aggregate{body: body} = aggregate, old, new),
    do: %{aggregate | body: renamed(body, old, new)}

  defp renamed(other, _old, _new), do: other

  defp swap(name, old, new), do: if(String.downcase(name) == old, do: new, else: name)

  defp describe(%IR.Rule{heads: [head | _]}), do: "a rule of `#{head.relation}`"
  defp describe(%IR.Fact{relation: relation}), do: "a fact of `#{relation}`"

  defp constant?(%struct{}), do: struct in [IR.Int, IR.Str]
  defp variable?(%struct{}), do: struct == IR.Var

  defp other_kind(%IR.Int{value: value}), do: %IR.Str{value: Integer.to_string(value)}
  defp other_kind(%IR.Str{}), do: %IR.Int{value: 7}

  # ---------------------------------------------------------------------------
  # A statement's variables and constants, in one order
  # ---------------------------------------------------------------------------

  defp leaves(statement, keep?) do
    {_statement, found} =
      map_leaves(statement, [], fn leaf, acc ->
        {leaf, if(keep?.(leaf), do: [leaf | acc], else: acc)}
      end)

    Enum.reverse(found)
  end

  defp map_leaves(%IR.Fact{args: args} = fact, acc, fun) do
    {args, acc} = Enum.map_reduce(args, acc, &map_expr(&1, &2, fun))
    {%{fact | args: args}, acc}
  end

  defp map_leaves(%IR.Rule{heads: heads, body: body} = rule, acc, fun) do
    {heads, acc} = Enum.map_reduce(heads, acc, &map_literal(&1, &2, fun))
    {body, acc} = Enum.map_reduce(body, acc, &map_literal(&1, &2, fun))
    {%{rule | heads: heads, body: body}, acc}
  end

  defp map_literal(%IR.Atom{args: args} = atom, acc, fun) do
    {args, acc} = Enum.map_reduce(args, acc, &map_expr(&1, &2, fun))
    {%{atom | args: args}, acc}
  end

  defp map_literal(%IR.Not{literal: literal} = negation, acc, fun) do
    {literal, acc} = map_literal(literal, acc, fun)
    {%{negation | literal: literal}, acc}
  end

  defp map_literal(%IR.Or{alternatives: alternatives} = disjunction, acc, fun) do
    {alternatives, acc} =
      Enum.map_reduce(alternatives, acc, fn literals, acc ->
        Enum.map_reduce(literals, acc, &map_literal(&1, &2, fun))
      end)

    {%{disjunction | alternatives: alternatives}, acc}
  end

  defp map_literal(%{left: left, right: right} = literal, acc, fun) do
    {left, acc} = map_expr(left, acc, fun)
    {right, acc} = map_expr(right, acc, fun)
    {%{literal | left: left, right: right}, acc}
  end

  defp map_expr(%IR.BinOp{left: left, right: right} = op, acc, fun) do
    {left, acc} = map_expr(left, acc, fun)
    {right, acc} = map_expr(right, acc, fun)
    {%{op | left: left, right: right}, acc}
  end

  defp map_expr(%IR.Call{args: args} = call, acc, fun) do
    {args, acc} = Enum.map_reduce(args, acc, &map_expr(&1, &2, fun))
    {%{call | args: args}, acc}
  end

  defp map_expr(%IR.Tuple{elements: elements} = tuple, acc, fun) do
    {elements, acc} = Enum.map_reduce(elements, acc, &map_expr(&1, &2, fun))
    {%{tuple | elements: elements}, acc}
  end

  defp map_expr(%IR.Aggregate{body: body} = aggregate, acc, fun) do
    {body, acc} = Enum.map_reduce(body, acc, &map_literal(&1, &2, fun))
    {%{aggregate | body: body}, acc}
  end

  defp map_expr(leaf, acc, fun), do: fun.(leaf, acc)
end
