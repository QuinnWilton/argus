defmodule Herbrand.Check.Safety do
  @moduledoc false

  # Range restriction of one rewritten rule (`Herbrand.Check.Normal`), as
  # FlowLog validates it: every variable has a value.
  #
  # Positive atoms and aggregates bind. After
  # `Herbrand.Check.Normal.substitute/1` no equality does: one that gave a
  # variable its value is gone, the value written in its place, so a
  # variable still standing in a head, a negated atom or a comparison must
  # be one a positive atom or an aggregate binds. A `_` in a head or a
  # comparison is a variable nothing binds.
  #
  # Inside an aggregate, a variable the rest of the rule also names
  # chooses what is counted and must be bound outside; one only the
  # aggregate names must be bound by the aggregate's own atoms.
  #
  # A rule's first fault is returned, in the order FlowLog looks:
  # aggregates, the head, negations and comparisons, then whether the body
  # reads any rows at all.

  alias Herbrand.Check.Normal
  alias Herbrand.Check.Types
  alias Herbrand.IR

  @doc "The rule's first safety fault, or `nil`."
  @spec check(Normal.rule()) :: Types.fault() | nil
  def check(%{args: args, head: head, body: body}) do
    bound = Normal.bound(body)
    head_vars = Enum.flat_map(args, &Normal.vars/1)

    aggregates(body, Map.from_keys(head_vars, true), bound) ||
      head(head_vars, head, bound, body) ||
      body(body, bound) ||
      rows(body)
  end

  # ---------------------------------------------------------------------------
  # The head
  # ---------------------------------------------------------------------------

  defp head(vars, path, bound, body) do
    case Enum.find(vars, &(not is_map_key(bound, &1))) do
      nil ->
        nil

      var ->
        if Normal.anonymous?(var),
          do: %{
            code: :wildcard_value,
            message: "`_` stands in a head, where a rule derives every column",
            at: {path, "_"},
            label: "no value is given for this column"
          },
          else: unbound_head(var, path, body)
    end
  end

  # What to point at in a literal: the relation an atom reads.
  defp reads({:atom, _sign, relation, _args, _path}), do: relation
  defp reads(_other), do: nil

  defp unbound_head(var, path, body) do
    readers =
      for {:atom, :negative, _relation, args, at} <- body,
          Enum.any?(args, &match?(%IR.Var{name: ^var}, &1)),
          do: {{at, var}, "a negated atom tests `#{var}` and gives it no value"}

    # A rule with a disjunction is one rule for each alternative: the
    # fault is in the one whose literals are these.
    alternative =
      for pred <- body,
          at = elem(pred, tuple_size(pred) - 1),
          Enum.any?(at, &match?({:alt, _}, &1)),
          do: {{at, reads(pred)}, "when this alternative holds, nothing binds `#{var}`"}

    %{
      code: :unbound_head,
      message: "the head's variable `#{var}` is bound by no literal of the body",
      at: {path, var},
      label: "`#{var}` has no value here",
      labels: Enum.take(readers ++ alternative, 1),
      notes: ["a positive atom binds its variables, and so does `#{var} = value`"]
    }
  end

  # ---------------------------------------------------------------------------
  # Negations and comparisons
  # ---------------------------------------------------------------------------

  defp body(body, bound) do
    Enum.find_value(body, fn
      {:atom, :negative, relation, args, path} ->
        vars = Enum.flat_map(args, &Normal.vars/1)

        negated_term(args, bound, relation, path) ||
          unbound(vars, bound, path, "the negated atom `#{relation}`")

      {:compare, :range, %IR.Var{}, range, path} ->
        unbound(Normal.vars(range), bound, path, "a `range`")

      {:compare, :range, tested, range, path} ->
        unbound(Normal.vars(tested) ++ Normal.vars(range), bound, path, "a `range`")

      {:compare, op, left, right, path} ->
        unbound(Normal.vars(left) ++ Normal.vars(right), bound, path, comparison(op))

      _binder ->
        nil
    end)
  end

  # A term of a negated atom tests: a variable it names has its value
  # from elsewhere, where one in a positive atom's term would be given
  # it by the match.
  defp negated_term(args, bound, relation, path) do
    Enum.find_value(args, fn arg ->
      with true <- IR.term?(arg),
           var when var != nil <- Enum.find(Normal.vars(arg), &(not is_map_key(bound, &1))) do
        %{
          code: :negated_term_variable,
          message:
            "`#{var}` stands in a term of the negated atom `#{relation}` and is bound by " <>
              "nothing else",
          at: {path, var},
          label: "`#{var}` has no value here",
          notes: [
            "a negated atom tests the values it is given: the term of one matches nothing " <>
              "and binds nothing"
          ],
          help:
            "write `_` for a field that may hold anything, or bind `#{var}` with a positive atom"
        }
      else
        _bound -> nil
      end
    end)
  end

  defp comparison({constraint, _negated}), do: "`#{constraint}`"
  defp comparison(:unify), do: "a match"
  defp comparison(_op), do: "a comparison"

  defp unbound(vars, bound, path, reader) do
    case Enum.find(vars, &(not is_map_key(bound, &1))) do
      nil ->
        nil

      var ->
        if Normal.anonymous?(var),
          do: %{
            code: :wildcard_value,
            message: "`_` stands in a value that #{reader} reads",
            at: {path, "_"},
            notes: [
              "`_` skips an atom's column or a component of a tuple that is taken apart",
              "`value != {:constructor, _}` holds where the value is none the term spells: " <>
                "the term is a constructor's, its `_` stand as fields, and the value holds none"
            ]
          },
          else: %{
            code: :unbound_read,
            message: "`#{var}` is read by #{reader} and bound by no positive atom",
            at: {path, var},
            label: "`#{var}` has no value here",
            notes: [
              "a negation and a comparison test values that a positive atom or an equality gave"
            ]
          }
    end
  end

  # ---------------------------------------------------------------------------
  # Rows
  # ---------------------------------------------------------------------------

  defp rows(body) do
    reads? =
      Enum.any?(body, fn pred ->
        match?({:atom, :positive, _, _, _}, pred) or match?({:aggregate, _, _, _, _, _}, pred) or
          match?({:compare, :range, _, _, _}, pred)
      end)

    if not reads? do
      path =
        case body do
          [first | _] -> elem(first, tuple_size(first) - 1)
          [] -> []
        end

      no_rows(path)
    end
  end

  @doc "The fault of a rule whose body reads no relation."
  @spec no_rows(Normal.path()) :: Types.fault()
  def no_rows(path) do
    %{
      code: :no_positive_atom,
      message: "the rule's body has no positive atom to derive its head from",
      at: {path, nil},
      notes: [
        "a rule derives a row for each match of its positive atoms; write a fact for a row that always holds"
      ]
    }
  end

  # ---------------------------------------------------------------------------
  # Aggregates
  # ---------------------------------------------------------------------------

  # `outside` holds the variables the rule names outside `body`, and
  # `enclosing` those the bodies around these aggregates bind.
  defp aggregates(body, outside, enclosing) do
    body
    |> Enum.with_index()
    |> Enum.find_value(fn
      {{:aggregate, _var, _op, target, inner, path} = aggregate, index} ->
        outside = others(body, index, outside)
        own = Normal.bound(inner)

        empty(aggregate) ||
          reads_itself(aggregate) ||
          aggregate_vars(aggregate, outside, enclosing, own) ||
          fixed_target(target, enclosing, path) ||
          aggregates(inner, put(outside, Normal.vars(target)), Map.merge(enclosing, own))

      _other ->
        nil
    end)
  end

  defp others(body, index, outside) do
    body
    |> Enum.with_index()
    |> Enum.reduce(outside, fn
      {_same, ^index}, acc ->
        acc

      # What only another aggregate names is remembered with it: a
      # fault of such a variable says both.
      {{:aggregate, var, op, _, _, path} = other, _}, acc ->
        other
        |> mentioned()
        |> Enum.reduce(acc, &Map.put_new(&2, &1, {:aggregate, op, path}))
        |> put([var])

      {other, _}, acc ->
        put(acc, mentioned(other))
    end)
  end

  defp put(set, vars), do: Enum.reduce(vars, set, &Map.put(&2, &1, true))

  # Every variable a literal names; for an aggregate, its target's and
  # its body's, not the one it binds.
  defp mentioned({:atom, _sign, _relation, args, _path}), do: Enum.flat_map(args, &Normal.vars/1)
  defp mentioned({:compare, _op, left, right, _path}), do: Normal.vars(left) ++ Normal.vars(right)

  defp mentioned({:aggregate, _var, _op, target, body, _path}),
    do: Normal.vars(target) ++ Enum.flat_map(body, &mentioned/1)

  defp empty({:aggregate, _var, op, _target, body, path} = aggregate) do
    atoms? = Enum.any?(body, &reads_atom?/1)

    if not atoms? and mentioned(aggregate) == [] do
      %{
        code: :aggregate_empty,
        message: "`#{op}` is taken over nothing: its body reads no relation and no variable",
        at: {path, Atom.to_string(op)}
      }
    end
  end

  # An aggregate's value is there once its body is solved, so nothing
  # in the body or the target reads it.
  defp reads_itself({:aggregate, var, op, _target, _body, path} = aggregate) do
    if var in mentioned(aggregate) do
      %{
        code: :aggregate_self,
        message: "`#{var}` is the value of `#{op}`, and is read inside it",
        at: {path, spell(var)},
        notes: ["an aggregate's value is known only after everything inside it"]
      }
    end
  end

  defp reads_atom?({:atom, _, _, _, _}), do: true
  defp reads_atom?({:aggregate, _, _, _, body, _}), do: Enum.any?(body, &reads_atom?/1)
  defp reads_atom?(_compare), do: false

  # This aggregate's own variables; a nested aggregate's are checked
  # with it.
  defp aggregate_vars({:aggregate, _var, op, target, body, path}, outside, enclosing, own) do
    inside =
      body
      |> Enum.reject(&match?({:aggregate, _, _, _, _, _}, &1))
      |> Enum.flat_map(&mentioned/1)
      |> Kernel.++(Normal.vars(target))
      |> Enum.uniq()
      |> Enum.sort()

    Enum.find_value(inside, fn var ->
      cond do
        is_map_key(outside, var) and not is_map_key(enclosing, var) ->
          group_inside(var, op, path, Map.fetch!(outside, var))

        not is_map_key(outside, var) and not is_map_key(own, var) ->
          %{
            code: :aggregate_unbound,
            message: "`#{var}` is read inside `#{op}` and bound by no atom there",
            at: {path, spell(var)}
          }

        true ->
          nil
      end
    end)
  end

  # A variable two aggregates both name, and nothing else: each is the
  # other's "outside", and a reader of the one message looks for an
  # atom outside that the rule never had.
  defp group_inside(var, op, path, {:aggregate, other, elsewhere}) do
    article = if other == op, do: "another", else: "a"

    %{
      code: :aggregate_group_inside,
      message:
        "`#{var}` is named inside this `#{op}` and inside " <>
          "#{article} `#{other}` of the " <>
          "rule, so it is one variable of the rule, and nothing outside them binds it",
      at: {path, spell(var)},
      labels: [{{elsewhere, spell(var)}, "the same `#{var}`"}],
      notes: [
        "a variable two aggregates of a rule both name is shared with the rule, as one " <>
          "named inside and outside an aggregate is: it picks each aggregate's group"
      ],
      help:
        "name the variable apart in each aggregate where each ranges over its own, " <>
          "or bind it with a positive atom outside both"
    }
  end

  defp group_inside(var, op, path, _named_by_the_rule) do
    %{
      code: :aggregate_group_inside,
      message: "`#{var}` chooses what `#{op}` is taken over, and is bound only inside it",
      at: {path, spell(var)},
      notes: [
        "a variable named inside and outside an aggregate is one variable: " <>
          "a positive atom outside must bind it"
      ]
    }
  end

  defp spell(var), do: if(Normal.made?(var), do: "_", else: var)

  defp fixed_target(nil, _enclosing, _path), do: nil

  defp fixed_target(target, enclosing, path) do
    vars = Normal.vars(target)

    if vars != [] and Enum.all?(vars, &is_map_key(enclosing, &1)) do
      %{
        code: :aggregate_fixed_target,
        message:
          "the aggregate's target has one value for each group, so there is nothing to combine",
        at: {path, Types.spelled(target)},
        notes: ["every variable of the target is bound outside the aggregate"]
      }
    end
  end
end
