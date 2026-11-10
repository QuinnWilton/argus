defmodule Herbrand.Test.Mutate do
  @moduledoc """
  One small change to a whole program's IR, of a kind that a checker may
  or may not have to refuse: the mutations of the test that holds
  `Herbrand.Check` to FlowLog's verdict.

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
    :change_arity
  ]

  @doc "Every kind of mutation."
  @spec kinds() :: [atom(), ...]
  def kinds, do: @kinds

  @doc """
  The program with one mutation of `kind` made, and what was changed, or
  `:none` when the kind applies nowhere in the program.
  """
  @spec mutate(IR.Program.t(), atom(), non_neg_integer()) ::
          {:ok, String.t(), IR.Program.t()} | :none
  def mutate(%IR.Program{} = program, kind, pick) when kind in @kinds do
    case sites(kind, program) do
      [] ->
        :none

      sites ->
        site = choose(preferred(kind, sites, pick), pick, :site)

        case change(kind, site, program, pick) do
          :none -> :none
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

  defp sites(:delete_literal, program) do
    for {_id, %IR.Rule{body: [_, _ | _]}} = site <- statements(program), do: site
  end

  defp sites(kind, program) when kind in [:swap_arguments, :negate_atom] do
    for {_id, %IR.Rule{} = rule} = site <- statements(program), atoms(rule, kind) != [], do: site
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
    plain = for {field, index} <- Enum.with_index(fields), not lattice?(field), do: index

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

  defp unwrap(%IR.Atom{} = atom), do: atom
  defp unwrap(%IR.Not{literal: %IR.Atom{} = atom}), do: atom
  defp unwrap(_other), do: nil

  defp rewrap(%IR.Atom{}, atom), do: atom
  defp rewrap(%IR.Not{} = negation, atom), do: %{negation | literal: atom}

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
