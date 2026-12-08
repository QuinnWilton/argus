defmodule Herbrand.Check.Monotone do
  @moduledoc false

  # Monotone reads of lattice values inside the recursion that derives
  # them (`docs/herbrand/semantics.md`, "Lattice reads in recursion").
  #
  # A lattice relation holds one value for each key, and inside its own
  # recursion that value is not final: a later round may replace it with
  # a better one. A rule of the recursion that reads the value must
  # therefore derive, from the better value, everything it derived from
  # the worse one, or a row at least as good. A rule that does not can
  # keep a recursion from ever settling, and FlowLog does not terminate
  # on one.
  #
  # This is not a check FlowLog makes. It is made on the rules as FlowLog
  # rewrites them (`Herbrand.Check.Normal`), so a value bound by an
  # equality is judged where it is used.
  #
  # ## The definition
  #
  # A *lattice read* is the argument a positive atom gives the lattice
  # column of a relation `L`, in a rule whose head is derived in the same
  # recursion as `L`. A read of `_` reads nothing. A read that is a
  # constant is refused. A read that is a variable makes that variable
  # *falling* when the column keeps the least value (`min`), and *rising*
  # when it keeps the greatest (`max`): the direction its value moves as
  # it improves.
  #
  # An expression is falling when no improvement of a variable it reads
  # can make it greater, and rising when none can make it less:
  #
  #   * a constant, and a variable that is no lattice read, is both;
  #   * `a + b` is falling when both are, and rising when both are;
  #   * `a - b` is falling when `a` is falling and `b` rising, and rising
  #     when `a` is rising and `b` falling;
  #   * `a * k` and `k * a`, `k` an integer constant, is as `a` when `k`
  #     is not negative, and the other way round when it is;
  #   * `as(a, T)` is as `a`, and so is a conversion to an integer type
  #     (`to_int64(a)`);
  #   * any other expression that reads a lattice variable is neither.
  #
  # Arithmetic is judged over the integers, not at a type's width, and
  # so is a conversion: it is the number it is given. A cast that names
  # an integer a wider type is written as that conversion in a program
  # lowered for an engine of widths (`Herbrand.Pass.Widen`), which is a
  # program this check accepts as it accepted the one it was lowered
  # from.
  #
  # A lattice variable may stand, beside the read itself, only:
  #
  #   * in the head, in a `min` column as part of a falling expression,
  #     or in a `max` column as part of a rising one;
  #   * in a comparison `a < b` or `a <= b` with `a` falling and `b`
  #     rising (`b > a` and `b >= a` are the same comparisons).
  #
  # Anywhere else it is refused: in another atom or twice in its own (a
  # join on the exact value), in a negated atom or an aggregate, in a
  # plain column of the head, in a lattice column of the other direction,
  # in `=` or `!=`, and in `match` or `contains`.

  alias Herbrand.Check.Normal
  alias Herbrand.Check.Stratify
  alias Herbrand.Check.Types
  alias Herbrand.IR

  @typedoc "A relation's lattice column: where it is, and which value it keeps."
  @type lattice :: {non_neg_integer(), :min | :max}

  @doc """
  Every lattice read that is not monotone, by the index of its rule, in
  rule order: at most one fault for each variable read.

  `lattices` holds the lattice column of each relation that has one, by
  the relation's key, and `names` every relation's name as declared.
  """
  @spec check([Stratify.entry()], Stratify.graph(), %{String.t() => lattice()}, %{
          String.t() => String.t()
        }) :: [{non_neg_integer(), Types.fault()}]
  def check(_entries, _graph, lattices, _names) when map_size(lattices) == 0, do: []

  def check(entries, %{component: component}, lattices, names) do
    for {index, rule} <- entries,
        inside = component[{:rule, index}],
        inside != nil,
        reads = reads(rule.body, inside, component, lattices),
        reads != [],
        fault <- rule(rule, reads, lattices, names),
        do: {index, fault}
  end

  # The lattice columns a rule reads of its own recursion: the relation,
  # the direction, the argument and the atom's path.
  defp reads(body, inside, component, lattices) do
    for {:atom, :positive, relation, args, path} <- body,
        component[relation] == inside,
        {at, direction} <- [Map.get(lattices, relation)],
        arg = Enum.at(args, at),
        not match?(%IR.Wildcard{}, arg),
        do: %{relation: relation, direction: direction, arg: arg, path: path}
  end

  defp rule(rule, reads, lattices, names) do
    directions = for %{arg: %IR.Var{name: name}} = read <- reads, into: %{}, do: {name, read}
    ctx = %{rule: rule, directions: directions, lattices: lattices, names: names}

    constants =
      for %{arg: arg} = read <- reads, not is_struct(arg, IR.Var), do: constant(read, names)

    variables =
      for {name, read} <- Enum.sort_by(directions, fn {_name, read} -> read.path end),
          use = misuse(name, ctx),
          do: fault(name, read, use, names)

    constants ++ variables
  end

  # ---------------------------------------------------------------------------
  # Where a lattice variable stands
  # ---------------------------------------------------------------------------

  # The first use of the variable that is not monotone: where, and why.
  defp misuse(name, ctx) do
    joined(name, ctx) || compared(name, ctx) || head(name, ctx)
  end

  # In atoms the variable stands once: where it is read.
  defp joined(name, %{rule: rule, directions: directions}) do
    read = Map.fetch!(directions, name)

    Enum.find_value(rule.body, fn
      {:atom, sign, relation, args, path} ->
        # A term of a negated atom reads the variables it names.
        count = Enum.count(args, &(name in Normal.vars(&1)))
        own = if path == read.path and relation == read.relation, do: 1, else: 0

        cond do
          count <= own -> nil
          sign == :negative -> {path, relation, {:negated, relation}}
          true -> {path, relation, {:joined, relation}}
        end

      {:aggregate, _var, _op, target, inner, path} ->
        if name in Normal.vars(target) or name in body_vars(inner),
          do: {path, nil, :aggregated}

      {:compare, _op, _left, _right, _path} ->
        nil
    end)
  end

  defp body_vars(body) do
    Enum.flat_map(body, fn
      {:atom, _sign, _relation, args, _path} -> Enum.flat_map(args, &Normal.vars/1)
      {:compare, _op, left, right, _path} -> Normal.vars(left) ++ Normal.vars(right)
      {:aggregate, _var, _op, target, inner, _path} -> Normal.vars(target) ++ body_vars(inner)
    end)
  end

  defp compared(name, %{rule: rule, directions: directions}) do
    Enum.find_value(rule.body, fn
      {:compare, op, left, right, path} ->
        if name in Normal.vars(left) or name in Normal.vars(right) do
          if holds_as_improved?(op, left, right, directions),
            do: nil,
            else: {path, name, {:compared, op}}
        end

      _other ->
        nil
    end)
  end

  # A comparison that stays true as the lattice variables it reads
  # improve: its lesser side falling and its greater side rising.
  defp holds_as_improved?(op, left, right, directions) when op in [:lt, :le],
    do: variance(left, directions).falling and variance(right, directions).rising

  defp holds_as_improved?(op, left, right, directions) when op in [:gt, :ge],
    do: holds_as_improved?(:lt, right, left, directions)

  defp holds_as_improved?(_equality_or_constraint, _left, _right, _directions), do: false

  defp head(name, %{rule: rule, directions: directions, lattices: lattices}) do
    lattice = Map.get(lattices, rule.relation)

    rule.args
    |> Enum.with_index()
    |> Enum.find_value(fn {arg, index} ->
      if name in Normal.vars(arg) do
        variance = variance(arg, directions)

        case lattice do
          {^index, :min} when variance.falling -> nil
          {^index, :max} when variance.rising -> nil
          {^index, direction} -> {rule.head, name, {:head, direction, variance}}
          _plain -> {rule.head, name, :plain}
        end
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # The way an expression moves
  # ---------------------------------------------------------------------------

  # The conversions to an integer type: each is the number it is given.
  @conversions ~w[to_int8 to_int16 to_int32 to_int64 to_uint8 to_uint16 to_uint32 to_uint64]

  @steady %{falling: true, rising: true}
  @neither %{falling: false, rising: false}

  defp variance(%IR.Var{name: name}, directions) do
    case directions do
      %{^name => %{direction: :min}} -> %{falling: true, rising: false}
      %{^name => %{direction: :max}} -> %{falling: false, rising: true}
      _other -> @steady
    end
  end

  defp variance(%IR.BinOp{op: :add, left: left, right: right}, directions) do
    left = variance(left, directions)
    right = variance(right, directions)
    %{falling: left.falling and right.falling, rising: left.rising and right.rising}
  end

  defp variance(%IR.BinOp{op: :sub, left: left, right: right}, directions) do
    left = variance(left, directions)
    right = variance(right, directions)
    %{falling: left.falling and right.rising, rising: left.rising and right.falling}
  end

  defp variance(%IR.BinOp{op: :mul, left: %IR.Int{value: by}, right: right}, directions),
    do: scaled(variance(right, directions), by)

  defp variance(%IR.BinOp{op: :mul, left: left, right: %IR.Int{value: by}}, directions),
    do: scaled(variance(left, directions), by)

  defp variance(%IR.Cast{expr: inner}, directions), do: variance(inner, directions)

  defp variance(%IR.Call{name: name, args: [inner]}, directions) when name in @conversions,
    do: variance(inner, directions)

  defp variance(other, directions) do
    if Enum.any?(Normal.vars(other), &is_map_key(directions, &1)), do: @neither, else: @steady
  end

  defp scaled(variance, by) when by >= 0, do: variance
  defp scaled(%{falling: falling, rising: rising}, _by), do: %{falling: rising, rising: falling}

  # ---------------------------------------------------------------------------
  # Faults
  # ---------------------------------------------------------------------------

  @note "a later round may replace the value, and what was derived from the old one must " <>
          "still hold: a recursion that reads it otherwise may never settle, and FlowLog " <>
          "does not terminate on one"

  defp constant(read, names) do
    relation = Map.fetch!(names, read.relation)

    %{
      code: :lattice_read,
      message:
        "`#{relation}` is read for one exact #{extreme(read.direction)} value inside the " <>
          "recursion that derives it",
      at: {read.path, relation},
      label: "a #{better(read.direction)} value replaces the one this atom matches",
      notes: [@note],
      help: help(read.direction)
    }
  end

  defp fault(name, read, {path, token, use}, names) do
    relation = Map.fetch!(names, read.relation)

    %{
      code: :lattice_read,
      message:
        "`#{name}`, the #{extreme(read.direction)} value of `#{relation}`, is read inside the " <>
          "recursion that derives it in a way a #{better(read.direction)} value undoes",
      at: {read.path, name},
      label: "`#{name}` is the #{extreme(read.direction)} value so far",
      labels: [{{path, label_token(token, names)}, why(use, name, read.direction, names)}],
      notes: [@note],
      help: help(read.direction)
    }
  end

  defp label_token(nil, _names), do: nil
  defp label_token(token, names), do: Map.get(names, token, token)

  defp why({:joined, relation}, name, _direction, names),
    do: "`#{Map.fetch!(names, relation)}` is matched on the exact value of `#{name}`"

  defp why({:negated, relation}, name, _direction, names),
    do: "`#{Map.fetch!(names, relation)}` is tested for the exact value of `#{name}`"

  defp why(:aggregated, name, _direction, _names),
    do: "the aggregate reads the exact value of `#{name}`"

  defp why({:compared, op}, name, direction, _names) when op in [:lt, :le, :gt, :ge],
    do: "this comparison can turn false as `#{name}` gets #{better(direction)}"

  defp why({:compared, _op}, name, _direction, _names),
    do: "this tests the exact value of `#{name}`"

  defp why(:plain, name, _direction, _names),
    do: "`#{name}` goes into a plain column, where the old value's row stays"

  defp why({:head, column, %{falling: false, rising: false}}, name, _direction, _names),
    do: "this value of the `#{column}` column does not keep the order of `#{name}`"

  defp why({:head, column, _variance}, name, direction, _names),
    do:
      "the column keeps the #{extreme(column)} value, and this gets " <>
        "#{better(direction)} as `#{name}` improves"

  defp help(direction) do
    {column, test} =
      case direction do
        :min -> {"min", "`d < 5`, `d <= n`"}
        :max -> {"max", "`d > 5`, `d >= n`"}
      end

    "inside its own recursion a #{extreme(direction)} value may flow into a `#{column}` column " <>
      "(`d`, `d + 1`), be tested by a comparison that stays true as it gets " <>
      "#{better(direction)} (#{test}), or be left unread (`_`); read its exact value in " <>
      "a rule of a relation the recursion does not read"
  end

  defp extreme(:min), do: "least"
  defp extreme(:max), do: "greatest"

  defp better(:min), do: "lesser"
  defp better(:max), do: "greater"
end
