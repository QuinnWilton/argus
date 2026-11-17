defmodule Herbrand.Pass.Prefer do
  @moduledoc false

  # Lowers preference (`prefer:` on a relation, `tier:` on its rules) to
  # negation in the next stratum.
  #
  # A relation with a preference holds, of the rows its rules derive for
  # one group (the rows that agree on the `by` columns), those of the
  # earliest tier that derives any (`docs/herbrand/semantics.md`,
  # "Preference"). For a relation `r` whose rules are in more than one
  # tier, the pass makes, for each tier `n`:
  #
  #   * `r__tier<n>`, with `r`'s columns: the rows tier `n` derives. Each
  #     rule of tier `n`, and each fact for tier 0, derives it in place
  #     of `r`;
  #   * `r__any<n>`, with the `by` columns: the groups tier `n` derives a
  #     row for (the last tier needs none);
  #   * a rule that puts a row of `r__tier<n>` in `r` where no earlier
  #     tier has a row of its group.
  #
  # So
  #
  #     relation site(f: symbol, at: symbol), prefer: [by: [:f]]
  #     rule site(f, s), do: call(f, s)
  #     rule site(f, ""), tier: 1, do: func(f)
  #
  # becomes
  #
  #     relation site(f: symbol, at: symbol)
  #     relation site__tier0(f: symbol, at: symbol)
  #     relation site__tier1(f: symbol, at: symbol)
  #     relation site__any0(f: symbol)
  #     rule site__any0(f), do: site__tier0(f, _)
  #     rule site(f, at), do: site__tier0(f, at)
  #     rule site(f, at) do
  #       site__tier1(f, at)
  #       not site__any0(f)
  #     end
  #     rule site__tier0(f, s), do: call(f, s)
  #     rule site__tier1(f, ""), do: func(f)
  #
  # A relation grouped by no column (`by: []`) is one group, and its
  # `r__any<n>` holds the one row `("any")` once tier `n` derives
  # anything. A relation whose rules are all in one tier keeps every row:
  # only its `prefer:` goes.
  #
  # A relation with a preference that is derived inside a recursion has
  # no complete tier to decide from. Where what decides it lies below
  # the recursion it is read as the negations of that
  # (`Herbrand.Pass.Decided`), before anything above, and has no
  # `r__tier<n>`: `r__decided<k>` holds the groups an earlier rule's
  # condition holds of.
  #
  # What the pass makes stands where the relation was declared, in its
  # component when it has one, and a rule keeps its place. A relation
  # declared in a component is given every tier some instance's rules
  # use, so an instance may hold a tier nothing in it derives.

  @behaviour Herbrand.Pass

  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Pass.Decided
  alias Herbrand.Program

  @impl true
  def feature, do: :prefer

  @impl true
  def used?(%IR.Program{statements: statements}), do: Enum.any?(statements, &uses?/1)

  defp uses?(%IR.Relation{prefer: by}), do: by != nil
  defp uses?(%IR.Rule{tier: tier}), do: tier != 0
  defp uses?(%IR.Component{body: body}), do: Enum.any?(body, &uses?/1)
  defp uses?(_other), do: false

  @doc """
  The names the pass makes for a relation named `name` whose rules are
  in `tiers`: none when they are in one tier or in none.
  """
  @spec generated(String.t(), [non_neg_integer()]) :: [String.t()]
  def generated(name, tiers) do
    case tiers |> Enum.uniq() |> Enum.sort() do
      [_first, _second | _] = tiers ->
        Enum.map(tiers, &tier(name, &1)) ++ Enum.map(Enum.drop(tiers, -1), &any(name, &1))

      _one_or_none ->
        []
    end
  end

  defp tier(name, tier), do: "#{name}__tier#{tier}"
  defp any(name, tier), do: "#{name}__any#{tier}"

  @impl true
  def lower(%IR.Program{statements: statements} = program) do
    # A preference inside a recursion is read as negations of what
    # decides it below the recursion (`Herbrand.Pass.Decided`), in a
    # flat program: `Herbrand.Pass` instantiates one that has such a
    # relation and components both.
    if Enum.any?(statements, &is_struct(&1, IR.Component)) do
      tiered(program)
    else
      {read, from} = Decided.rewrite(program)
      {lowered, sources} = tiered(read)
      from = List.to_tuple(from)
      {lowered, Enum.map(sources, &elem(from, &1))}
    end
  end

  @doc """
  Whether the program has a preference derived inside a recursion,
  which is lowered in a program with no component.
  """
  @spec recursive?(IR.Program.t()) :: boolean()
  def recursive?(%IR.Program{} = program) do
    used?(program) and program |> Pass.Instantiate.run!() |> Decided.recursive?()
  end

  defp tiered(%IR.Program{} = program) do
    resolutions = Program.resolutions(program)
    tiers = tiers(program, resolutions)

    # Whether the reference a statement spells is to a relation the pass
    # splits by tier.
    split? = fn id, spelled ->
      case resolutions |> Map.get(id, %{}) |> Map.get(spelled, []) do
        [] ->
          false

        declared ->
          case Enum.uniq(Enum.map(declared, &match?([_, _ | _], Map.get(tiers, &1.id, [])))) do
            [split?] ->
              split?

            _mixed ->
              raise Herbrand.Pass.Error,
                    "`#{spelled}` names a relation with tiers in one instance and one " <>
                      "without in another; instantiate the program first " <>
                      "(`Herbrand.Pass.Instantiate`)"
          end
      end
    end

    Pass.rewrite(program, fn
      %IR.Relation{prefer: nil} = relation, _id ->
        [relation]

      %IR.Relation{} = relation, id ->
        declaration(relation, Map.get(tiers, id, []))

      %IR.Rule{heads: heads, tier: tier} = rule, id ->
        heads =
          Enum.map(heads, fn %IR.Atom{relation: spelled} = head ->
            if split?.(id, spelled), do: %{head | relation: tier(spelled, tier)}, else: head
          end)

        [%{rule | heads: heads, tier: 0}]

      %IR.Fact{relation: spelled} = fact, id ->
        if split?.(id, spelled), do: [%{fact | relation: tier(spelled, 0)}], else: [fact]

      other, _id ->
        [other]
    end)
  end

  # The tiers of each relation with a preference, by its declaration's
  # id: those of the rules and facts that derive it, in any instance.
  defp tiers(%IR.Program{statements: statements}, resolutions) do
    derivations =
      statements
      |> Enum.with_index()
      |> Enum.flat_map(fn
        {%IR.Component{body: body}, index} ->
          for {member, at} <- Enum.with_index(body), do: {member, [index, at]}

        {statement, index} ->
          [{statement, [index]}]
      end)
      |> Enum.flat_map(fn
        {%IR.Rule{heads: heads, tier: tier}, id} ->
          for head <- heads, do: {id, head.relation, tier}

        {%IR.Fact{relation: relation}, id} ->
          [{id, relation, 0}]

        _other ->
          []
      end)

    for {id, spelled, tier} <- derivations,
        declared <- resolutions |> Map.get(id, %{}) |> Map.get(spelled, []),
        declared.prefer != nil,
        reduce: %{} do
      acc -> Map.update(acc, declared.id, [tier], &Enum.uniq([tier | &1]))
    end
    |> Map.new(fn {id, tiers} -> {id, Enum.sort(tiers)} end)
  end

  defp declaration(%IR.Relation{} = relation, tiers) when length(tiers) < 2,
    do: [%{relation | prefer: nil}]

  defp declaration(%IR.Relation{name: name, fields: fields, prefer: by} = relation, tiers) do
    made = fn name, fields ->
      %IR.Relation{name: name, fields: fields, library: relation.library}
    end

    row = Enum.map(fields, &%IR.Var{name: &1.name})
    grouped = Enum.filter(fields, &(&1.name in by))

    # A relation of no column cannot be declared, so one group of every
    # row is told by a constant.
    {group_fields, group, group_of_row} =
      case grouped do
        [] ->
          {[%IR.Field{name: "any", type: :symbol}], [%IR.Str{value: "any"}],
           Enum.map(fields, fn _field -> %IR.Wildcard{} end)}

        grouped ->
          of_row =
            Enum.map(fields, &if(&1.name in by, do: %IR.Var{name: &1.name}, else: %IR.Wildcard{}))

          {grouped, Enum.map(grouped, &%IR.Var{name: &1.name}), of_row}
      end

    earlier = Enum.drop(tiers, -1)

    declarations =
      [%{relation | prefer: nil}] ++
        Enum.map(tiers, &made.(tier(name, &1), fields)) ++
        Enum.map(earlier, &made.(any(name, &1), group_fields))

    found =
      for tier <- earlier do
        %IR.Rule{
          heads: [%IR.Atom{relation: any(name, tier), args: group}],
          body: [%IR.Atom{relation: tier(name, tier), args: group_of_row}]
        }
      end

    kept =
      for tier <- tiers do
        unbeaten =
          for before <- tiers, before < tier do
            %IR.Not{literal: %IR.Atom{relation: any(name, before), args: group}}
          end

        %IR.Rule{
          heads: [%IR.Atom{relation: name, args: row}],
          body: [%IR.Atom{relation: tier(name, tier), args: row} | unbeaten]
        }
      end

    declarations ++ found ++ kept
  end
end
