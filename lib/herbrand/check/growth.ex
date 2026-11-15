defmodule Herbrand.Check.Growth do
  @moduledoc false

  # The growth lint (`H110`): a rule that builds a value around a value of
  # its own recursion, of types that bound nothing.
  #
  # A type that holds itself has values without end, and a recursion that
  # wraps a value it reads in a new one each round may never be done. Two
  # declarations make such a solve answer that a bound was reached
  # instead: `max:` on a list type and `limit:` on a union or list type
  # (`docs/herbrand/semantics.md`, "Bounds"). The lint reports the rules
  # that grow a value where neither is declared.
  #
  # ## What is reported
  #
  # Draw the type graph: an edge from a union or list type to each union
  # or list type its fields or elements hold, through any record. A rule
  # is reported when all of these hold:
  #
  #   1. the rule's head relation is in a recursion;
  #   2. the head spells a term that the body does not spell: a build. The
  #      rule is read as rewritten (`Herbrand.Check.Normal`), so a term an
  #      equality gives a head variable is in the head;
  #   3. inside that term, below its outermost constructor, stands a
  #      variable of a union or list type `U` whose value comes from a
  #      positive atom of a relation of the same recursion, or from a
  #      term such a variable is matched with;
  #   4. the built type `T` and `U` lie on one cycle of the type graph:
  #      `T` reaches `U` and `U` reaches `T` (`T` is `U` for a list's own
  #      tail);
  #   5. no type on that cycle bounds anything: none of the types that
  #      `T` reaches and that reach `T` is a list with `max:` or has a
  #      `limit:`.
  #
  # ## What is not
  #
  # A build outside a recursion; a build whose values all come from
  # earlier strata, of which there are finitely many; a head that spells
  # again what its body matched; a build of `T` around a `U` that cannot
  # hold a `T`; anything on a cycle with a bound.
  #
  # The lint reads no counter. A rule that stops at `depth < 5` is
  # reported as one that does not stop is: that the number bounds the
  # nesting is a fact about what another relation means. Arithmetic that
  # grows for ever (`n + 1` round a cycle) is no matter of values, and is
  # not looked at.
  #
  # A bound on one type of a cycle quiets every build on it, and does not
  # always stop them: with `type t :: a(t: t) | b(u: u)` and `type u ::
  # c(t: t)`, a `limit:` on `u` bounds no recursion that builds `a`
  # around `a`. A build is certainly stopped when its own type has the
  # bound.

  alias Herbrand.Check.Normal
  alias Herbrand.Check.Stratify
  alias Herbrand.Check.Types
  alias Herbrand.IR

  @typedoc """
  The union and list types of a program, as `Herbrand.Check` resolves
  them: each name's constructors by the name in lower case, with their
  types and fields' types, and each list type's element type.
  """
  @type values :: %{
          required(:constructors) => %{optional(String.t()) => map()},
          required(:lists) => %{optional(Types.data()) => map()},
          optional(atom()) => term()
        }

  @doc """
  The rules that grow a value with no bound, by the rule's index, each
  with its fault. `entries` are the rules `graph` was made of,
  `relations` the program's relations by key with their columns, and
  `bounded` the names of the union and list types that declare a `max:`
  or a `limit:`.
  """
  @spec check([Stratify.entry()], Stratify.graph(), %{String.t() => map()}, values(), [
          String.t()
        ]) :: [{non_neg_integer(), Types.fault()}]
  def check(entries, %{component: component}, relations, values, bounded) do
    holds = holds(values)
    bounded = Map.from_keys(bounded, true)

    for {index, rule} <- entries,
        recursion = component[rule.relation],
        recursion != nil,
        %{columns: columns} <- [Map.get(relations, rule.relation)],
        fault = grows(rule, columns, recursion, component, values, holds, bounded) do
      {index, fault}
    end
  end

  # The first build of the rule's head that grows, as a fault.
  defp grows(rule, columns, recursion, component, values, holds, bounded) do
    spelled = spelled(rule.body)
    read = read(rule.body, recursion, component)

    rule.args
    |> Enum.zip(columns)
    |> Enum.flat_map(fn {arg, column} -> builds(arg, column.data, values) end)
    |> Enum.find_value(fn {term, type, inside} ->
      cycle = cycle(type, holds)

      around =
        Enum.find(inside, fn {name, held} ->
          is_map_key(read, name) and (held == type or is_map_key(cycle, held))
        end)

      cond do
        is_map_key(spelled, term) -> nil
        around == nil -> nil
        Enum.any?([type | Map.keys(cycle)], &is_map_key(bounded, Types.name(&1))) -> nil
        true -> fault(rule, term, type, around, cycle)
      end
    end)
  end

  defp fault(rule, term, type, {name, held}, cycle) do
    built = Types.name(type)
    wrapped = Types.name(held)
    on = [type | Map.keys(cycle)] |> Enum.map(&Types.name/1) |> Enum.uniq() |> Enum.sort()

    %{
      code: "H110",
      message:
        "this rule builds a `#{built}` around `#{name}`, a `#{wrapped}` of its own recursion, " <>
          "and nothing bounds how far",
      at: {rule.head, Types.spelled(term)},
      label: "a new `#{built}` for every `#{name}` the recursion finds",
      notes: [
        if(on == [built],
          do: "a `#{built}` holds a `#{built}`, so its values have no end",
          else:
            "#{Enum.map_join(on, ", ", &"`#{&1}`")} hold each other, so their values " <>
              "have no end"
        ),
        "a solve of such a recursion may never be done; with a bound it answers that the " <>
          "bound was reached, and names the type"
      ],
      help:
        "bound a list's length (`type t :: list(e, max: n)`), or limit a type's values " <>
          "(`type #{built} :: ..., limit: n`)"
    }
  end

  # ---------------------------------------------------------------------------
  # The rule's terms
  # ---------------------------------------------------------------------------

  # Every term the head spells with the type it is of and the variables
  # of union and list types that stand inside it, outermost first.
  defp builds(%IR.Construct{args: args} = term, data, values) do
    case Types.constructor(values, term, data) do
      {:ok, %{type: type, fields: fields}} when length(fields) == length(args) ->
        parts = Enum.zip(args, Enum.map(fields, & &1.data))
        [{term, type, inside(parts, values)} | Enum.flat_map(parts, &builds(&1, values))]

      _unknown ->
        []
    end
  end

  defp builds(%IR.Cons{head: head, tail: tail} = term, {:list, _name} = type, values) do
    case values.lists do
      %{^type => %{data: element}} ->
        parts = [{head, element}, {tail, type}]
        [{term, type, inside(parts, values)} | Enum.flat_map(parts, &builds(&1, values))]

      _unknown ->
        []
    end
  end

  defp builds(%IR.Tuple{elements: elements}, {:tuple, types}, values)
       when length(elements) == length(types),
       do: elements |> Enum.zip(types) |> Enum.flat_map(&builds(&1, values))

  defp builds(_other, _data, _values), do: []

  defp builds({part, data}, values), do: builds(part, data, values)

  # The variables of union and list types in a term's parts, each with
  # its type.
  defp inside(parts, values) do
    Enum.flat_map(parts, fn
      {%IR.Var{name: name}, {kind, _name} = type} when kind in [:union, :list] ->
        [{name, type}]

      {%IR.Tuple{elements: elements}, {:tuple, types}} when length(elements) == length(types) ->
        inside(Enum.zip(elements, types), values)

      {part, data} ->
        case builds(part, data, values) do
          [{_term, _type, inside} | _] -> inside
          [] -> []
        end
    end)
  end

  # Every term the body spells, in an atom or as what a value is matched
  # with, and every term inside one.
  defp spelled(body) do
    body
    |> Enum.flat_map(fn
      {:atom, _sign, _relation, args, _path} -> args
      {:compare, _op, left, right, _path} -> [left, right]
      {:aggregate, _var, _op, _target, _inner, _path} -> []
    end)
    |> Enum.flat_map(&terms/1)
    |> Map.from_keys(true)
  end

  defp terms({:proj, value, _index}), do: terms(value)

  defp terms(value) do
    inner = value |> IR.parts() |> Enum.flat_map(&terms/1)
    if IR.term?(value), do: [value | inner], else: inner
  end

  # The variables whose values come from the recursion: those of its
  # relations' positive atoms, and those of a term such a variable is
  # held equal to.
  defp read(body, recursion, component) do
    from_atoms =
      for {:atom, :positive, relation, args, _path} <- body,
          component[relation] == recursion,
          arg <- args,
          name <- Normal.vars(arg),
          into: %{},
          do: {name, true}

    matched(body, from_atoms)
  end

  defp matched(body, read) do
    more =
      for {:compare, op, left, right, _path} <- body,
          op in [:eq, :unify],
          {value, term} <- [{left, right}, {right, left}],
          Enum.any?(Normal.vars(value), &is_map_key(read, &1)),
          name <- Normal.vars(term),
          not is_map_key(read, name),
          into: %{},
          do: {name, true}

    if more == %{}, do: read, else: matched(body, Map.merge(read, more))
  end

  # ---------------------------------------------------------------------------
  # The type graph
  # ---------------------------------------------------------------------------

  # Each union and list type with the union and list types it holds.
  defp holds(values) do
    unions =
      for {_key, declared} <- values.constructors,
          %{type: type, fields: fields} <- declared,
          field <- fields,
          held <- held(field.data),
          do: {type, held}

    lists =
      for {type, %{data: element}} <- values.lists,
          held <- [type | held(element)],
          do: {type, held}

    Enum.group_by(unions ++ lists, &elem(&1, 0), &elem(&1, 1))
  end

  defp held({kind, _name} = type) when kind in [:union, :list], do: [type]
  defp held({:tuple, types}), do: Enum.flat_map(types, &held/1)
  defp held(_scalar), do: []

  # The types on a cycle with `type`: those it reaches that reach it.
  defp cycle(type, holds) do
    reached = reach(Map.get(holds, type, []), holds, %{})

    for {other, true} <- reached,
        other == type or is_map_key(reach(Map.get(holds, other, []), holds, %{}), type),
        into: %{},
        do: {other, true}
  end

  defp reach([], _holds, seen), do: seen
  defp reach([type | rest], holds, seen) when is_map_key(seen, type), do: reach(rest, holds, seen)

  defp reach([type | rest], holds, seen),
    do: reach(Map.get(holds, type, []) ++ rest, holds, Map.put(seen, type, true))
end
