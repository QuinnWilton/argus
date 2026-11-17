defmodule Herbrand.Check.Features do
  @moduledoc false

  # What a preference and a witness column ask of a program beyond what
  # FlowLog asks of the program they lower to
  # (`docs/herbrand/semantics.md`, "Preference" and "Witnesses").
  #
  # The checks read the program as written, so each fault is found at the
  # declaration or the rule its author wrote, and the passes that lower
  # the two features (`Herbrand.Pass.Prefer`, `Herbrand.Pass.Witness`) are
  # given programs these checks accept.
  #
  # ## Preference
  #
  #   * `H0801` — `by:` names something that is no column of the relation,
  #     or names a column twice;
  #   * `H0802` — a relation with a preference and a lattice or witness
  #     column: each is a way of choosing among a group's rows, and a
  #     relation has one;
  #   * `H0803` — a rule in a later tier that derives an input relation:
  #     an input's rows are given, and are of no tier a rule could come
  #     after;
  #   * `H0804` — a rule in a later tier whose relation has no preference;
  #   * `H0805` — a relation with a preference that is derived inside a
  #     recursion: which rows stand is decided from tiers that are
  #     complete. `Herbrand.Check` lifts it where what decides the
  #     preference lies below the recursion (`Herbrand.Pass.Decided`).
  #
  # ## Witnesses
  #
  #   * `H0806` — a witness column in a relation with no lattice column,
  #     or one of a type that has no order;
  #   * `H0808` — a relation with witness columns that is an input;
  #   * `H0809` — a witness read inside the recursion that derives it,
  #     other than by carrying every witness of the atom into the same
  #     witness of the head, with the head's lattice value the atom's or
  #     that plus or minus a constant.
  #
  # ## Generated names
  #
  #   * `H1115` — a relation declared under a name that lowering another
  #     relation makes (`Herbrand.Pass`).

  alias Herbrand.Check.Normal
  alias Herbrand.Check.Stratify
  alias Herbrand.Check.Types
  alias Herbrand.IR
  alias Herbrand.Pass

  @typedoc "A relation as the checker holds it, with its preference and its columns."
  @type relation :: %{
          :name => String.t(),
          :prefer => [String.t()] | nil,
          :columns => [
            %{
              :name => String.t(),
              :data => term(),
              :lattice => :min | :max | nil,
              :witness => boolean(),
              optional(atom()) => term()
            }
          ],
          optional(atom()) => term()
        }

  @typedoc "A rewritten rule with the tier of the rule it was written as."
  @type entry :: {non_neg_integer(), %{rule: Normal.rule(), tier: non_neg_integer()}}

  # ---------------------------------------------------------------------------
  # One declaration
  # ---------------------------------------------------------------------------

  @doc "What is wrong with one relation's declaration (`H0801`, `H0802`, `H0806`)."
  @spec declaration(relation()) :: [Types.fault()]
  def declaration(%{name: name, prefer: by, columns: columns}) do
    lattice = Enum.find(columns, & &1.lattice)
    witnesses = Enum.filter(columns, & &1.witness)

    grouping(name, by, columns) ++
      chooses_twice(name, by, lattice || List.first(witnesses)) ++
      witnesses(name, witnesses, lattice)
  end

  defp grouping(_name, nil, _columns), do: []

  defp grouping(name, by, columns) do
    names = Enum.map(columns, & &1.name)

    unknown =
      for column <- Enum.uniq(by), column not in names do
        %{
          code: :prefer_by,
          message: "`#{name}` is grouped by `#{column}`, which is no column of it",
          at: {[], column},
          help: Types.nearest(column, names),
          notes: ["`by:` names the columns that say which rows of `#{name}` compete"]
        }
      end

    twice =
      for column <- Enum.uniq(by -- Enum.uniq(by)) do
        %{
          code: :prefer_by,
          message: "`#{name}` is grouped by `#{column}` twice",
          at: {[], column}
        }
      end

    unknown ++ twice
  end

  defp chooses_twice(_name, nil, _column), do: []
  defp chooses_twice(_name, _by, nil), do: []

  defp chooses_twice(name, _by, column) do
    kind = if column.lattice, do: "lattice", else: "witness"

    [
      %{
        code: :prefer_lattice,
        message: "relation `#{name}` has a preference and a #{kind} column, `#{column.name}`",
        at: {[], column.name},
        notes: [
          "a lattice keeps the one row of a key that has the best value, and a preference " <>
            "the rows of a group's earliest tier: a relation is held by one of the two"
        ]
      }
    ]
  end

  defp witnesses(_name, [], _lattice), do: []

  defp witnesses(name, [first | _], nil) do
    [
      %{
        code: :witness_without_lattice,
        message:
          "`#{name}.#{first.name}` is a witness, and `#{name}` has no lattice column to " <>
            "be a witness of",
        at: {[], first.name},
        notes: [
          "a witness is carried with the least or greatest value of a `min` or `max` column"
        ]
      }
    ]
  end

  defp witnesses(name, witnesses, _lattice) do
    for column <- witnesses, not (Types.numeric?(column.data) or column.data == :symbol) do
      %{
        code: :witness_unordered,
        message:
          "`#{name}.#{column.name}` is a witness of `#{Types.name(column.data)}`, which " <>
            "has no order",
        at: {[], column.name},
        notes: ["the least witness is the one kept: a witness column is over numbers or strings"]
      }
    end
  end

  # ---------------------------------------------------------------------------
  # Rules against declarations
  # ---------------------------------------------------------------------------

  @doc """
  Rules whose tier their relation cannot take (`H0803`, `H0804`), by the
  rule's index. `inputs` holds the key of every input relation.
  """
  @spec tiers([entry()], %{String.t() => relation()}, %{String.t() => term()}) ::
          [{non_neg_integer(), Types.fault()}]
  def tiers(entries, relations, inputs) do
    for {index, %{rule: rule, tier: tier}} <- entries,
        tier > 0,
        %{name: name, prefer: by} <- [Map.get(relations, rule.relation)],
        fault <- tier(name, tier, by, is_map_key(inputs, rule.relation), rule.head),
        do: {index, fault}
  end

  defp tier(name, tier, nil, _input?, head) do
    [
      %{
        code: :tier_without_preference,
        message: "this rule is in tier #{tier}, and `#{name}` has no preference",
        at: {head, name},
        help: "declare `relation #{name}(...), prefer: [by: [...]]`, or leave `tier:` out"
      }
    ]
  end

  defp tier(name, tier, _by, true, head) do
    [
      %{
        code: :tier_on_input,
        message: "this rule derives `#{name}`, which is an input, in tier #{tier}",
        at: {head, name},
        notes: [
          "an input's rows are given to the program: no rule that derives it comes " <>
            "before them or after"
        ]
      }
    ]
  end

  defp tier(_name, _tier, _by, false, _head), do: []

  @doc """
  Rules that derive a relation with a preference inside a recursion
  (`H0805`), by the rule's index. `entries` are the rules `graph` was
  made of.
  """
  @spec recursive([Stratify.entry()], Stratify.graph(), %{String.t() => relation()}) ::
          [{non_neg_integer(), Types.fault()}]
  def recursive(entries, %{component: component}, relations) do
    for {index, rule} <- entries,
        %{name: name, prefer: by} <- [Map.get(relations, rule.relation)],
        by != nil,
        inside = component[rule.relation],
        inside != nil and component[{:rule, index}] == inside do
      fault = %{
        code: :prefer_in_recursion,
        message: "`#{name}` has a preference and is derived inside a recursion",
        at: {rule.head, name},
        label: "this rule reads what is derived from `#{name}`",
        notes: [
          "which rows of `#{name}` stand is decided from tiers that are complete, and " <>
            "a recursion through `#{name}` is not complete until `#{name}` is",
          "a `min` or `max` column chooses among rows inside a recursion"
        ]
      }

      {index, fault}
    end
  end

  # ---------------------------------------------------------------------------
  # Witnesses in recursion
  # ---------------------------------------------------------------------------

  @doc """
  Every witness read inside the recursion that derives it that is not
  carried (`H0809`), by the rule's index.
  """
  @spec carried([Stratify.entry()], Stratify.graph(), %{String.t() => relation()}) ::
          [{non_neg_integer(), Types.fault()}]
  def carried(entries, %{component: component}, relations) do
    # A relation with a witness column and no lattice column is at fault
    # where it is declared (`H0806`), and has no lattice value for a rule
    # to carry: nothing more is said of its rules here.
    shapes =
      for {key, %{columns: columns}} <- relations,
          witnesses = for({%{witness: true}, at} <- Enum.with_index(columns), do: at),
          witnesses != [],
          lattice = Enum.find_index(columns, & &1.lattice),
          lattice != nil,
          into: %{} do
        {key, %{witnesses: witnesses, lattice: lattice}}
      end

    if map_size(shapes) == 0 do
      []
    else
      for {index, rule} <- entries,
          inside = component[{:rule, index}],
          inside != nil,
          {:atom, :positive, relation, args, path} <- rule.body,
          component[relation] == inside,
          shape = Map.get(shapes, relation),
          shape != nil,
          read = Enum.map(shape.witnesses, &Enum.at(args, &1)),
          not Enum.all?(read, &match?(%IR.Wildcard{}, &1)),
          why = uncarried(rule, args, read, shape, Map.get(shapes, rule.relation), relations) do
        name = Map.fetch!(relations, relation).name

        fault = %{
          code: :witness_read,
          message: "a witness of `#{name}` is read inside the recursion that derives it",
          at: {path, name},
          label: why,
          notes: [
            "inside its recursion a witness is not final. A rule there may carry it: every " <>
              "witness of the atom into the same witness of the head, and nowhere else, " <>
              "with the head's lattice value the atom's, or that plus or minus a constant",
            "a rule after the recursion reads a witness as any column"
          ]
        }

        {index, fault}
      end
    end
  end

  # Why the atom's witnesses are not carried into the head, or `nil`.
  defp uncarried(rule, _args, _read, _shape, nil, relations) do
    "`#{Map.fetch!(relations, rule.relation).name}`, which this rule derives, has no witness " <>
      "column to carry it into"
  end

  defp uncarried(rule, args, read, shape, head, relations) do
    head_name = Map.fetch!(relations, rule.relation).name
    into = Enum.map(head.witnesses, &Enum.at(rule.args, &1))
    counts = Enum.frequencies(variables(rule))

    cond do
      length(read) != length(into) ->
        "`#{head_name}`, which this rule derives, has #{length(into)} witness " <>
          "#{if length(into) == 1, do: "column", else: "columns"}, and this atom " <>
          "#{length(read)}"

      not Enum.all?(read, &is_struct(&1, IR.Var)) or read != Enum.uniq(read) ->
        "each witness is read into a variable of its own, or all are left out"

      name = Enum.find_value(Enum.zip(read, into), &misplaced(&1, counts)) ->
        "`#{name}` stands only here and as the same witness of `#{head_name}`"

      not stepped?(Enum.at(args, shape.lattice), Enum.at(rule.args, head.lattice)) ->
        "the lattice value of `#{head_name}` is not this atom's, or that plus or minus a " <>
          "constant"

      true ->
        nil
    end
  end

  defp misplaced({%IR.Var{name: name} = var, var}, counts),
    do: if(counts[name] == 2, do: nil, else: name)

  defp misplaced({%IR.Var{name: name}, _other}, _counts), do: name

  # The head's lattice value moves exactly as the atom's does.
  defp stepped?(%IR.Var{} = read, %IR.Cast{expr: inner}), do: stepped?(read, inner)
  defp stepped?(%IR.Var{} = read, read), do: true

  defp stepped?(%IR.Var{} = read, %IR.BinOp{op: op, left: read, right: %IR.Int{}})
       when op in [:add, :sub],
       do: true

  defp stepped?(%IR.Var{} = read, %IR.BinOp{op: :add, left: %IR.Int{}, right: read}), do: true
  defp stepped?(_read, _head), do: false

  defp variables(%{args: args, body: body}),
    do: Enum.flat_map(args, &Normal.vars/1) ++ body_variables(body)

  defp body_variables(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, _relation, args, _path} ->
        Enum.flat_map(args, &Normal.vars/1)

      {:compare, _op, left, right, _path} ->
        Normal.vars(left) ++ Normal.vars(right)

      {:aggregate, var, _op, target, inner, _path} ->
        [var | Normal.vars(target)] ++ body_variables(inner)
    end)
  end

  # ---------------------------------------------------------------------------
  # Names a pass makes
  # ---------------------------------------------------------------------------

  @doc """
  Every relation declared under a name that lowering another makes
  (`H1115`): a part of a relation with a preference or a witness column,
  or an instance's relation as it is written out with no dot. The key
  of the relation so named, and the fault. `tiers`
  holds the tiers of each relation's rules and facts, by its key.
  """
  @spec generated(%{String.t() => relation()}, %{String.t() => [non_neg_integer()]}) ::
          [{String.t(), Types.fault()}]
  def generated(relations, tiers) do
    # An instance's relation is written out with no dot where lowering
    # instantiates the components for an engine of text
    # (`Herbrand.Pass.flat_name/1`), so a name lowering makes for
    # `walk.near` is met by a relation declared `walk__near__value` too.
    flat = Map.new(relations, fn {key, _relation} -> {Pass.flat_name(key), key} end)

    instanced =
      for {key, %{name: name} = relation} <- Enum.sort(relations),
          Pass.flat_name(key) != key,
          %{name: other} <- [Map.get(relations, Pass.flat_name(key))] do
        fault = %{
          code: :reserved_name,
          message: "relation `#{other}` has a name that lowering `#{name}` makes",
          at: {[], other},
          labels: [
            {{relation.origin, [], name},
             "`#{name}` is written out as `#{Pass.flat_name(name)}` where its component " <>
               "is instantiated"}
          ],
          notes: [
            "an instance's relation is named with two underscores in place of the dot for " <>
              "an engine whose text names no relation with a dot"
          ],
          help: "name `#{other}` otherwise"
        }

        {Pass.flat_name(key), fault}
      end

    made =
      for {key, %{name: name, prefer: by, columns: columns} = relation} <- Enum.sort(relations),
          made <- taken(name, by, columns, Map.get(tiers, key, []), relations),
          taken <- Enum.uniq([made, Map.get(flat, Pass.flat_name(made), made)]),
          taken != key,
          %{name: other} <- [Map.get(relations, taken)] do
        fault = %{
          code: :reserved_name,
          message: "relation `#{other}` has a name that lowering `#{name}` makes",
          at: {[], other},
          labels: [
            {{relation.origin, [], name}, "`#{name}` is lowered to relations named for it"}
          ],
          notes: [
            "a relation with a preference or a witness column is lowered to relations " <>
              "named `#{name}__...` for an engine that does not hold the feature"
          ],
          help: "name `#{other}` otherwise"
        }

        {taken, fault}
      end

    instanced ++ made
  end

  # The keys of the declared relations named as lowering `name` names
  # its parts: a tier's, a witness's, and a relation of what decides a
  # preference inside a recursion, of whatever number.
  defp taken(name, by, columns, tiers, relations) do
    decided =
      if by != nil and match?([_, _ | _], Enum.uniq(tiers)),
        do: for({key, %{name: other}} <- relations, Pass.Decided.made?(other, name), do: key),
        else: []

    Enum.map(made(name, by, columns, tiers), &Herbrand.Name.key/1) ++ Enum.sort(decided)
  end

  defp made(name, by, columns, tiers) do
    preferred = if by, do: Pass.Prefer.generated(name, tiers), else: []

    witnessed =
      case for(%{witness: true, name: column} <- columns, do: column) do
        [] -> []
        witnesses -> Pass.Witness.generated(name, witnesses)
      end

    preferred ++ witnessed
  end
end
