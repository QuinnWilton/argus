defmodule Herbrand.Pass.Decided do
  @moduledoc false

  # A preference inside a recursion, where what decides it lies below
  # the recursion.
  #
  # Which rows of a relation with a preference stand is decided from
  # tiers that are complete, and inside a recursion no tier is complete
  # until the relation is. One shape of program needs no complete tier:
  # the good way and its fallback read the same things, and the good
  # way asks one thing more, of relations the recursion does not
  # derive.
  #
  #     relation site_clause(func: symbol, site: symbol, tag: symbol),
  #       prefer: [by: [:func, :site]]
  #
  #     rule site_clause(f, s, t) do
  #       asked(f, s)            # derived from site_clause
  #       clause(s, t)           # an input
  #     end
  #
  #     rule site_clause(f, s, "any"), tier: 1, do: asked(f, s)
  #
  # Wherever the later rule derives a row of a group, `asked(f, s)`
  # holds, so the earlier rule derives a row of that group exactly
  # where `clause(s, _)` holds: the group is decided by `clause` alone,
  # which is solved before the recursion starts. The program is
  # therefore read as
  #
  #     relation site_clause(func: symbol, site: symbol, tag: symbol)
  #     relation site_clause__decided0(site: symbol)
  #     rule site_clause__decided0(s), do: clause(s, t)
  #
  #     rule site_clause(f, s, t) do
  #       asked(f, s)
  #       clause(s, t)
  #     end
  #
  #     rule site_clause(f, s, "any") do
  #       asked(f, s)
  #       not site_clause__decided0(s)
  #     end
  #
  # which is the negation an author would write by hand, and
  # stratifies.
  #
  # ## The shape
  #
  # A relation with a preference whose rules are in more than one tier
  # and which is derived inside a recursion is read so when every rule
  # of a later tier fits every rule of an earlier tier (`fit/4`). The
  # later rule `L` and the earlier rule `E` fit when `E`'s body is two
  # parts:
  #
  #   * what `L` holds too: literals that are literals of `L`'s body
  #     once `E`'s variables are renamed, the variables in the grouping
  #     columns of `E`'s head to those in `L`'s;
  #   * the condition: the rest, which is not empty, reads no relation
  #     of the recursion, shares no variable with the first part but
  #     those of the grouping columns, and binds by its own positive
  #     atoms every variable it names.
  #
  # Then where `L` derives a row of a group the first part holds, and
  # `E` derives a row of the group exactly where the condition holds
  # of it. Both rules are plain: one conjunction of atoms, negated
  # atoms, string tests and comparisons other than `=`, over variables,
  # constants and `_`, with variables and constants in the head. Their
  # heads hold, in each grouping column, a variable each or the same
  # constant.
  #
  # `rewrite/1` reads a flat program (`Herbrand.Pass.Instantiate`) with
  # its inline relations written in (`Herbrand.Pass.Inline`). A relation
  # that does not fit is left as it is, for `Herbrand.Check` to have
  # refused (`H074`, with why, from `verdicts/1`).

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR
  alias Herbrand.Pass

  @typedoc "Why a later rule and an earlier one do not fit, as a sentence's end."
  @type reason :: String.t()

  @typedoc """
  What decides one earlier rule's groups for one later rule: the
  condition's literals, the earlier rule's variables that say the group
  in it, each with the column it is of, and the later rule's values for
  them.
  """
  @type condition :: %{
          literals: [IR.literal()],
          columns: [non_neg_integer()],
          group: [IR.Var.t()],
          asked: [IR.expr()]
        }

  @doc "The name of the `index`th relation that decides groups of `name`."
  @spec name(String.t(), non_neg_integer()) :: String.t()
  def name(name, index), do: "#{name}__decided#{index}"

  @doc "Whether a relation's name is one `name/2` makes for `name`."
  @spec made?(String.t(), String.t()) :: boolean()
  def made?(relation, name) do
    case String.split(Herbrand.Name.key(relation), Herbrand.Name.key(name) <> "__decided",
           parts: 2
         ) do
      ["", digits] -> digits =~ ~r/^\d+$/
      _other -> false
    end
  end

  @doc """
  Whether some relation of a flat program has a preference, rules in
  more than one tier, and is derived inside a recursion.
  """
  @spec recursive?(IR.Program.t()) :: boolean()
  def recursive?(%IR.Program{statements: statements}) do
    case candidates(statements) do
      [] ->
        false

      candidates ->
        reads = reads(statements)
        Enum.any?(candidates, fn {key, _relation, _at} -> inside?(key, key, reads) end)
    end
  end

  @doc """
  For each relation of a flat program that has a preference, rules in
  more than one tier, and is derived inside a recursion, by its key:
  `:ok` when it is read as its conditions' negations, or why it is
  not, as the tiers of the two rules that do not fit and the reason.
  """
  @spec verdicts(IR.Program.t()) ::
          %{String.t() => :ok | {:error, {non_neg_integer(), non_neg_integer(), reason()}}}
  def verdicts(%IR.Program{statements: statements}) do
    reads = reads(statements)

    for {key, relation, _at} <- candidates(statements),
        inside?(key, key, reads),
        into: %{} do
      case plan(key, relation, statements, reads) do
        {:ok, _plan} -> {key, :ok}
        {:error, fault} -> {key, {:error, fault}}
      end
    end
  end

  @doc """
  The flat program with each such relation that fits read as its
  conditions' negations: the relation without its preference, a
  relation for each condition, and each rule of a later tier holding
  the negation of each earlier rule's. With where each statement came
  from (`t:Herbrand.Pass.sources/0`): a condition's relation and its
  rule stand with the relation it decides.

  `where: :fitting` reads so every relation with a preference that
  fits, in a recursion or not. Outside a recursion the preference has
  its own meaning, and the two are the same: tests hold this reading
  to that one there.
  """
  @spec rewrite(IR.Program.t(), where: :recursive | :fitting) ::
          {IR.Program.t(), Pass.sources()}
  def rewrite(%IR.Program{statements: statements} = program, opts \\ []) do
    everywhere? = Keyword.get(opts, :where, :recursive) == :fitting

    identity = Enum.to_list(0..(length(statements) - 1)//1)

    case candidates(statements) do
      [] ->
        {program, identity}

      candidates ->
        reads = reads(statements)

        plans =
          for {key, relation, at} <- candidates,
              everywhere? or inside?(key, key, reads),
              {:ok, plan} <- [plan(key, relation, statements, reads)],
              do: {at, relation, plan}

        if plans == [], do: {program, identity}, else: rewritten(statements, plans)
    end
  end

  # ---------------------------------------------------------------------------
  # Which relations, and what they read
  # ---------------------------------------------------------------------------

  # Each relation with a preference and rules in more than one tier:
  # its key, its declaration and the declaration's index.
  defp candidates(statements) do
    tiers =
      for %IR.Rule{heads: heads, tier: tier} <- statements,
          %IR.Atom{relation: relation} <- heads,
          reduce: %{} do
        acc -> Map.update(acc, key(relation), MapSet.new([tier]), &MapSet.put(&1, tier))
      end

    for {%IR.Relation{name: name, prefer: by} = relation, at} <- Enum.with_index(statements),
        by != nil,
        MapSet.size(Map.get(tiers, key(name), MapSet.new())) > 1,
        do: {key(name), relation, at}
  end

  # What each relation's rules read, by key: every relation a body or
  # an aggregate of a head names.
  defp reads(statements) do
    for %IR.Rule{heads: heads, body: body} <- statements,
        read =
          for(
            {_how, name} <- IR.body_references(body) ++ IR.head_references(heads),
            do: key(name)
          ),
        %IR.Atom{relation: relation} <- heads,
        reduce: %{} do
      acc -> Map.update(acc, key(relation), MapSet.new(read), &MapSet.union(&1, MapSet.new(read)))
    end
  end

  # Whether `relation` is derived from `target`: in `target`'s
  # recursion, for a relation `target` is derived from.
  defp inside?(relation, target, reads), do: reaches?([relation], target, reads, %{})

  defp reaches?([], _target, _reads, _seen), do: false

  defp reaches?([next | rest], target, reads, seen) do
    read = reads |> Map.get(next, MapSet.new()) |> MapSet.to_list()

    if target in read do
      true
    else
      new = Enum.reject(read, &is_map_key(seen, &1))
      reaches?(new ++ rest, target, reads, Map.merge(seen, Map.from_keys(new, true)))
    end
  end

  # ---------------------------------------------------------------------------
  # One relation's plan
  # ---------------------------------------------------------------------------

  # The relation's rules, each as its conjunctive rules of one head
  # (`Herbrand.Pass.conjunctive/1`), and for each later one the
  # conditions of the earlier ones: `{:ok, %{index => [{rule, [condition]}]}}`
  # by the written rule's index, or the first pair that does not fit.
  defp plan(key, %IR.Relation{fields: fields, prefer: by}, statements, reads) do
    columns = for {%IR.Field{name: name}, at} <- Enum.with_index(fields), name in by, do: at

    rules =
      for {%IR.Rule{} = written, index} <- Enum.with_index(statements),
          %IR.Rule{heads: [head]} = rule <- Pass.conjunctive(written),
          key(head.relation) == key,
          do: {index, rule}

    below? = fn relation -> not inside?(key(relation), key, reads) end

    Enum.reduce_while(rules, {:ok, []}, fn {index, later}, {:ok, done} ->
      earlier = for {_index, rule} <- rules, rule.tier < later.tier, do: rule

      conditions =
        Enum.reduce_while(earlier, {:ok, []}, fn rule, {:ok, conditions} ->
          case fit(later, rule, columns, below?) do
            {:ok, condition} -> {:cont, {:ok, [condition | conditions]}}
            {:error, reason} -> {:halt, {:error, {later.tier, rule.tier, reason}}}
          end
        end)

      case conditions do
        {:ok, conditions} -> {:cont, {:ok, [{index, later, Enum.reverse(conditions)} | done]}}
        {:error, fault} -> {:halt, {:error, fault}}
      end
    end)
    |> case do
      {:ok, done} -> {:ok, Enum.reverse(done)}
      {:error, fault} -> {:error, fault}
    end
  end

  @doc """
  What decides the earlier rule's groups for the later rule, or why
  the two do not fit ("The shape" above). Each rule has one head and a
  body with no disjunction; `columns` are the grouping columns'
  places, and `below?` says of a relation that it is not derived
  inside the recursion.
  """
  @spec fit(IR.Rule.t(), IR.Rule.t(), [non_neg_integer()], (String.t() -> boolean())) ::
          {:ok, condition()} | {:error, reason()}
  def fit(%IR.Rule{} = later, %IR.Rule{} = earlier, columns, below?) do
    with :ok <- plain(later, "later"),
         :ok <- plain(earlier, "earlier"),
         {:ok, renaming} <- grouped(later, earlier, columns),
         {:ok, condition} <-
           split(earlier.body, witnessed(later.body), renaming, below?, earlier, columns) do
      {:ok, condition}
    end
  end

  # The later rule's body with each `_` of a positive atom as a value
  # of its own: the atom holds of some value there, which a variable of
  # the earlier rule may be.
  defp witnessed(body) do
    {body, _next} =
      Enum.map_reduce(body, 0, fn
        %IR.Atom{args: args} = atom, next ->
          {args, next} =
            Enum.map_reduce(args, next, fn
              %IR.Wildcard{}, next -> {{:some, next}, next + 1}
              other, next -> {other, next}
            end)

          {%{atom | args: args}, next}

        other, next ->
          {other, next}
      end)

    body
  end

  # The earlier rule's grouping variables as the later rule's.
  defp grouped(%IR.Rule{heads: [later]}, %IR.Rule{heads: [earlier]}, columns) do
    Enum.reduce_while(columns, {:ok, %{}}, fn column, {:ok, renaming} ->
      case {Enum.at(earlier.args, column), Enum.at(later.args, column)} do
        {%IR.Var{name: name}, %IR.Var{} = to} ->
          case renaming do
            %{^name => ^to} ->
              {:cont, {:ok, renaming}}

            %{^name => _other} ->
              {:halt,
               {:error,
                "the earlier rule's groups hold `#{name}` in two columns, and the later rule's hold two values there"}}

            _new ->
              {:cont, {:ok, Map.put(renaming, name, to)}}
          end

        {same, same} ->
          {:cont, {:ok, renaming}}

        _differ ->
          {:halt,
           {:error,
            "the two heads hold, in a grouping column, neither a variable each nor the same constant"}}
      end
    end)
  end

  # `E`'s body as what `L` holds too and the condition. Each literal is
  # tried as a literal of `L` first, under every way to rename it, and
  # as part of the condition otherwise.
  defp split(body, held, renaming, below?, earlier, columns) do
    group = Map.keys(renaming)

    body
    |> search(held, renaming, [], [], below?)
    |> Enum.find_value({:error, reason(body, held, renaming, below?)}, fn {common, rest} ->
      condition(Enum.reverse(rest), Enum.reverse(common), group, renaming, earlier, columns)
    end)
  end

  # Every split of the body: `[{common, condition}]`, lazily, the
  # splits that hold more in common first.
  defp search([], _held, _renaming, common, rest, _below?), do: [{common, rest}]

  defp search([literal | more], held, renaming, common, rest, below?) do
    matched =
      Stream.flat_map(held, fn candidate ->
        case match(literal, candidate, renaming) do
          {:ok, renaming} -> search(more, held, renaming, [literal | common], rest, below?)
          :error -> []
        end
      end)

    apart =
      if below_literal?(literal, below?),
        do:
          Stream.flat_map([:apart], fn _ ->
            search(more, held, renaming, common, [literal | rest], below?)
          end),
        else: []

    Stream.concat(matched, apart)
  end

  defp below_literal?(%IR.Atom{relation: relation}, below?), do: below?.(relation)
  defp below_literal?(%IR.Not{literal: literal}, below?), do: below_literal?(literal, below?)
  defp below_literal?(_test, _below?), do: true

  # A split that is a condition: not empty, sharing only grouping
  # variables with what is held in common, and standing alone.
  defp condition([], _common, _group, _renaming, _earlier, _columns), do: nil

  defp condition(rest, common, group, renaming, %IR.Rule{heads: [head]}, columns) do
    named = rest |> Enum.flat_map(&literal_vars/1) |> Enum.uniq()
    shared = common |> Enum.flat_map(&literal_vars/1) |> Enum.uniq()
    bound = for %IR.Atom{} = atom <- rest, name <- literal_vars(atom), uniq: true, do: name

    in_common = named -- (named -- shared)

    if in_common -- group == [] and named -- bound == [] do
      # The grouping variables the condition names, each once, in the
      # order of their columns.
      said =
        for column <- columns,
            %IR.Var{name: name} <- [Enum.at(head.args, column)],
            name in named,
            uniq: true,
            do: {column, name}

      {:ok,
       %{
         literals: rest,
         columns: Enum.map(said, &elem(&1, 0)),
         group: Enum.map(said, fn {_column, name} -> %IR.Var{name: name} end),
         asked: Enum.map(said, fn {_column, name} -> Map.fetch!(renaming, name) end)
       }}
    end
  end

  # Why no split is a condition, from the first thing in the way.
  defp reason(body, held, renaming, below?) do
    stuck =
      Enum.find(body, fn literal ->
        not below_literal?(literal, below?) and
          not Enum.any?(held, &match?({:ok, _}, match(literal, &1, renaming)))
      end)

    cond do
      stuck != nil ->
        "the earlier rule reads `#{relation_of(stuck)}`, which is derived inside the recursion, " <>
          "where the later rule does not read it of the same values"

      Enum.all?(body, fn literal ->
        Enum.any?(held, &match?({:ok, _}, match(literal, &1, renaming)))
      end) ->
        "the earlier rule asks nothing the later rule does not, so the later rule would never stand"

      true ->
        "what the earlier rule asks beyond the later one shares a variable with the rest of " <>
          "its body that is no grouping column, or names a variable no positive atom of it binds"
    end
  end

  defp relation_of(%IR.Atom{relation: relation}), do: relation
  defp relation_of(%IR.Not{literal: literal}), do: relation_of(literal)

  # `literal` of `E` as `candidate` of `L`: the renaming extended, or
  # `:error`. A `_` of `E` is any value; a variable of `E` is one
  # value of `L` throughout, which may be the value a `_` of a positive
  # atom of `L` stands for (`witnessed/1`).
  defp match(%IR.Atom{relation: one, args: args}, %IR.Atom{relation: other, args: held}, renaming) do
    if key(one) == key(other) and length(args) == length(held),
      do: match_all(args, held, renaming),
      else: :error
  end

  defp match(%IR.Not{literal: literal}, %IR.Not{literal: held}, renaming),
    do: match_exact(literal, held, renaming)

  defp match(%IR.Compare{op: op, left: left, right: right}, %IR.Compare{op: op} = held, renaming),
    do: match_all([left, right], [held.left, held.right], renaming)

  defp match(%IR.StringConstraint{op: op} = test, %IR.StringConstraint{op: op} = held, renaming),
    do: match_all([test.left, test.right], [held.left, held.right], renaming)

  defp match(_literal, _candidate, _renaming), do: :error

  # Under a negation a `_` asks that no value at all is there, which
  # only the same `_` says.
  defp match_exact(
         %IR.Atom{relation: one, args: args},
         %IR.Atom{relation: other, args: held},
         renaming
       ) do
    if key(one) == key(other) and length(args) == length(held) and
         Enum.all?(Enum.zip(args, held), fn {arg, value} ->
           is_struct(arg, IR.Wildcard) == is_struct(value, IR.Wildcard)
         end),
       do: match_all(args, held, renaming),
       else: :error
  end

  defp match_exact(%IR.StringConstraint{} = test, %IR.StringConstraint{} = held, renaming),
    do: match(test, held, renaming)

  defp match_exact(_literal, _held, _renaming), do: :error

  defp match_all(args, held, renaming) do
    Enum.reduce_while(Enum.zip(args, held), {:ok, renaming}, fn
      {%IR.Wildcard{}, _any}, acc ->
        {:cont, acc}

      {%IR.Var{}, %IR.Wildcard{}}, _acc ->
        {:halt, :error}

      {%IR.Var{name: name}, value}, {:ok, renaming} ->
        case renaming do
          %{^name => ^value} -> {:cont, {:ok, renaming}}
          %{^name => _other} -> {:halt, :error}
          _new -> {:cont, {:ok, Map.put(renaming, name, value)}}
        end

      {same, same}, acc ->
        {:cont, acc}

      _differ, _acc ->
        {:halt, :error}
    end)
  end

  # A rule the shape reads: one conjunction of atoms, negated atoms and
  # tests over variables, constants and `_`.
  defp plain(%IR.Rule{heads: [%IR.Atom{args: args}], body: body}, which) do
    cond do
      not is_list(args) or not Enum.all?(args, &(simple?(&1) and not is_struct(&1, IR.Wildcard))) ->
        {:error, "the #{which} rule's head computes a value"}

      not Enum.all?(body, &plain_literal?/1) ->
        {:error,
         "the #{which} rule's body holds more than atoms, negated atoms, string tests and " <>
           "comparisons other than `=` of variables and constants"}

      true ->
        :ok
    end
  end

  defp plain_literal?(%IR.Atom{args: args}), do: is_list(args) and Enum.all?(args, &simple?/1)
  defp plain_literal?(%IR.Not{literal: literal}), do: plain_literal?(literal)

  defp plain_literal?(%IR.Compare{op: op, left: left, right: right}),
    do: op != :eq and value?(left) and value?(right)

  defp plain_literal?(%IR.StringConstraint{left: left, right: right}),
    do: value?(left) and value?(right)

  defp plain_literal?(_other), do: false

  defp simple?(%IR.Wildcard{}), do: true
  defp simple?(expr), do: value?(expr)

  defp value?(%struct{}), do: struct in [IR.Var, IR.Str, IR.Int, IR.Float, IR.Bool]

  defp literal_vars(%IR.Atom{args: args}), do: for(%IR.Var{name: name} <- args, do: name)
  defp literal_vars(%IR.Not{literal: literal}), do: literal_vars(literal)

  defp literal_vars(%{left: left, right: right}),
    do: for(%IR.Var{name: name} <- [left, right], do: name)

  # ---------------------------------------------------------------------------
  # The program rewritten
  # ---------------------------------------------------------------------------

  defp rewritten(statements, plans) do
    # What stands in place of each relation's declaration (the relation
    # without its preference, each condition's relation and rule) and
    # of each of its written rules, by index.
    {declared, replaced} =
      Enum.reduce(plans, {%{}, %{}}, fn {at, relation, plan}, {declared, replaced} ->
        {named, replaced} = read(relation, plan, statements, replaced)

        made =
          for {condition, index} <- Enum.with_index(named) do
            fields =
              case condition.columns do
                [] -> [%IR.Field{name: "any", type: :symbol}]
                columns -> Enum.map(columns, &Enum.at(relation.fields, &1))
              end

            name = name(relation.name, index)

            {%IR.Relation{name: name, fields: fields, library: relation.library},
             %IR.Rule{
               heads: [%IR.Atom{relation: name, args: said(condition.group)}],
               body: blanked(condition)
             }}
          end

        {relations, rules} = Enum.unzip(made)
        {Map.put(declared, at, [%{relation | prefer: nil}] ++ relations ++ rules), replaced}
      end)

    {statements, sources} =
      statements
      |> Enum.with_index()
      |> Enum.flat_map(fn {statement, index} ->
        made =
          case {declared, replaced} do
            {%{^index => made}, _} -> made
            {_, %{^index => rules}} -> rules
            _other -> [statement]
          end

        Enum.map(made, &{&1, index})
      end)
      |> Enum.unzip()

    {%IR.Program{statements: statements}, sources}
  end

  # One relation's distinct conditions, in the order first asked, and
  # its written rules as they are read: each conjunctive rule of the
  # relation in tier 0 with the negation of every earlier rule's
  # condition. A written rule's parts that derive another relation stay
  # as they were.
  defp read(relation, plan, statements, replaced) do
    key = key(relation.name)

    {named, mine} =
      Enum.reduce(plan, {[], %{}}, fn {index, rule, conditions}, {named, mine} ->
        {negations, named} =
          Enum.map_reduce(conditions, named, fn condition, named ->
            shape = {condition.literals, condition.group}

            {at, named} =
              case Enum.find_index(named, &({&1.literals, &1.group} == shape)) do
                nil -> {length(named), named ++ [condition]}
                at -> {at, named}
              end

            atom = %IR.Atom{relation: name(relation.name, at), args: said(condition.asked)}
            {%IR.Not{literal: atom}, named}
          end)

        read = %{rule | tier: 0, body: rule.body ++ Enum.uniq(negations)}
        {named, Map.update(mine, index, [read], &(&1 ++ [read]))}
      end)

    replaced =
      Enum.reduce(mine, replaced, fn {index, rules}, replaced ->
        others =
          for %IR.Rule{heads: [head]} = part <- Pass.conjunctive(Enum.at(statements, index)),
              key(head.relation) != key,
              do: part

        # A rule that derives two relations of this kind is read for each in turn.
        case replaced do
          %{^index => already} ->
            kept =
              Enum.reject(already, fn %IR.Rule{heads: [head]} -> key(head.relation) == key end)

            Map.put(replaced, index, kept ++ rules)

          _first ->
            Map.put(replaced, index, others ++ rules)
        end
      end)

    {named, replaced}
  end

  # The condition's literals with `_` for each variable that only one
  # atom of it names, once: nothing reads such a variable.
  defp blanked(%{literals: literals, group: group}) do
    counts =
      (Enum.map(group, & &1.name) ++ Enum.flat_map(literals, &literal_vars/1))
      |> Enum.frequencies()

    Enum.map(literals, fn
      %IR.Atom{args: args} = atom ->
        args =
          Enum.map(args, fn
            %IR.Var{name: name} = var -> if counts[name] == 1, do: %IR.Wildcard{}, else: var
            other -> other
          end)

        %{atom | args: args}

      other ->
        other
    end)
  end

  defp said([]), do: [%IR.Str{value: "any"}]
  defp said(values), do: values
end
