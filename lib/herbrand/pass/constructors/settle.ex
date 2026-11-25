defmodule Herbrand.Pass.Constructors.Settle do
  @moduledoc false

  # A variable that is a term, and terms equal to terms: a rule's
  # equalities settled before its terms are lowered, so that what is
  # left to lower is terms taken apart, built and compared. It reads a
  # rule and the program's types, and nothing of a rule's lowering.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Values.Schema

  # The rule with every variable that an equality gives a term for its
  # value replaced by the term, and every equality of two terms or two
  # tuples that hold terms taken field by field. `:never` for a rule
  # with an equality of two terms of different shapes, or an inequality
  # of one term of constants with itself.
  @doc false
  @spec settle(IR.Rule.t(), Schema.t()) :: IR.Rule.t() | :never
  def settle(%IR.Rule{heads: [head], body: body} = rule, schema) do
    case Enum.reduce_while(body, [], &split(&1, &2, schema)) do
      :never ->
        :never

      reversed ->
        body = Enum.reverse(reversed)

        case assignment(body) do
          nil ->
            %{rule | body: body}

          {at, name, term} ->
            replace = &substitute(&1, name, term)

            settle(
              %{
                rule
                | heads: [%{head | args: Enum.map(head.args, replace)}],
                  body: body |> List.delete_at(at) |> Enum.map(&substitute_literal(&1, replace))
              },
              schema
            )
        end
    end
  end

  # `_` beside a field is no comparison: it matches whatever the field
  # holds.
  defp split(%IR.Compare{op: :eq, left: %IR.Wildcard{}}, acc, _schema), do: {:cont, acc}
  defp split(%IR.Compare{op: :eq, right: %IR.Wildcard{}}, acc, _schema), do: {:cont, acc}

  defp split(%IR.Compare{op: :eq, left: left, right: right} = compare, acc, schema) do
    if structured?(left) and structured?(right) and
         (IR.holds_term?(left) or IR.holds_term?(right)) do
      case zip(left, right, schema) do
        :never ->
          {:halt, :never}

        pairs ->
          Enum.reduce_while(pairs, {:cont, acc}, fn {left, right}, {:cont, acc} ->
            case split(%IR.Compare{op: :eq, left: left, right: right}, acc, schema) do
              {:halt, :never} -> {:halt, {:halt, :never}}
              {:cont, acc} -> {:cont, {:cont, acc}}
            end
          end)
      end
    else
      {:cont, [compare | acc]}
    end
  end

  # Two terms of constants are two values or one, whatever their ids: an
  # inequality of two says nothing, and of one never holds. The rule is
  # then left out, not given a comparison of constants to fail: an
  # engine folds one away, and with it an output that no other rule
  # derives. Which it is, is asked of the values the terms spell and not
  # of their spelling (`spelled/3`); where that cannot be told here the
  # comparison is left for the ids to answer.
  defp split(%IR.Compare{op: :ne, left: left, right: right} = compare, acc, schema) do
    if IR.holds_term?(left) and Normal.ground?(uncast(left)) and Normal.ground?(uncast(right)) do
      case spelled(left, right, schema) do
        :same -> {:halt, :never}
        :apart -> {:cont, acc}
        :unknown -> {:cont, [compare | acc]}
      end
    else
      {:cont, [compare | acc]}
    end
  end

  defp split(literal, acc, _schema), do: {:cont, [literal | acc]}

  # Whether a value is one an equality takes part by part.
  @doc false
  @spec structured?(IR.expr()) :: boolean()
  def structured?(%struct{}), do: struct in [IR.Tuple, IR.Construct, IR.Cons, IR.Nil]

  defp zip(%IR.Tuple{elements: left}, %IR.Tuple{elements: right}, _schema)
       when length(left) == length(right),
       do: Enum.zip(left, right)

  defp zip(%IR.Construct{args: left} = one, %IR.Construct{args: right} = other, schema)
       when length(left) == length(right),
       do: if(same_constructor?(one, other, schema), do: Enum.zip(left, right), else: :never)

  defp zip(%IR.Cons{head: h1, tail: t1}, %IR.Cons{head: h2, tail: t2}, _schema),
    do: [{h1, h2}, {t1, t2}]

  defp zip(%IR.Nil{}, %IR.Nil{}, _schema), do: []
  defp zip(_left, _right, _schema), do: :never

  # Whether two terms name one constructor: the constructor each names
  # as its union declares it, since a name is matched without regard to
  # case and one term may say its union where the other need not.
  defp same_constructor?(%IR.Construct{} = one, %IR.Construct{} = other, schema) do
    case {Schema.constructor(schema, one), Schema.constructor(schema, other)} do
      {{:ok, found}, {:ok, also}} ->
        {key(found.type), key(found.name)} == {key(also.type), key(also.name)}

      # A term that names no constructor is the checker's to refuse.
      _unresolved ->
        key(one.constructor) == key(other.constructor)
    end
  end

  # Whether two values of constants are one value (`:same`) or two
  # (`:apart`), by what they spell: a cast is the value under it, a
  # constructor is the one its union declares, and a float is its
  # number. `:unknown` where the spelling does not say: two floats that
  # differ as an `f64` and are one as an `f32`, of a width nothing here
  # knows, and any value that is no constant.
  defp spelled(%IR.Cast{expr: inner}, other, schema), do: spelled(inner, other, schema)
  defp spelled(one, %IR.Cast{expr: inner}, schema), do: spelled(one, inner, schema)

  defp spelled(%struct{value: one}, %struct{value: other}, _schema)
       when struct in [IR.Int, IR.Str, IR.Bool],
       do: if(one == other, do: :same, else: :apart)

  defp spelled(%IR.Float{text: one}, %IR.Float{text: other}, _schema) do
    held = fn text, type ->
      case Herbrand.Reference.Value.float_of_decimal(text, type) do
        {:ok, value} -> value
        :error -> {:unread, text}
      end
    end

    cond do
      held.(one, :f64) === held.(other, :f64) -> :same
      held.(one, :f32) === held.(other, :f32) -> :unknown
      true -> :apart
    end
  end

  defp spelled(%IR.Construct{args: left} = one, %IR.Construct{args: right} = other, schema) do
    if length(left) == length(right) and same_constructor?(one, other, schema),
      do: all_spelled(Enum.zip(left, right), schema),
      else: :apart
  end

  defp spelled(%IR.Tuple{elements: left}, %IR.Tuple{elements: right}, schema)
       when length(left) == length(right),
       do: all_spelled(Enum.zip(left, right), schema)

  defp spelled(%IR.Cons{head: h1, tail: t1}, %IR.Cons{head: h2, tail: t2}, schema),
    do: all_spelled([{h1, h2}, {t1, t2}], schema)

  defp spelled(%IR.Nil{}, %IR.Nil{}, _schema), do: :same
  defp spelled(%IR.Nil{}, %IR.Cons{}, _schema), do: :apart
  defp spelled(%IR.Cons{}, %IR.Nil{}, _schema), do: :apart
  defp spelled(_one, _other, _schema), do: :unknown

  # A value with its casts taken off, at any depth: a cast says a type
  # and changes no value.
  defp uncast(%IR.Cast{expr: inner}), do: uncast(inner)
  defp uncast(value), do: IR.map_parts(value, &uncast/1)

  # Values of several parts are one where every part is, and two where
  # any part is.
  defp all_spelled(pairs, schema) do
    verdicts = Enum.map(pairs, fn {one, other} -> spelled(one, other, schema) end)

    cond do
      :apart in verdicts -> :apart
      :unknown in verdicts -> :unknown
      true -> :same
    end
  end

  # The first equality that gives a variable nothing else binds a value
  # that holds a term: its place, the variable and the value.
  defp assignment(body) do
    bound = bound(body)

    body
    |> Enum.with_index()
    |> Enum.find_value(fn
      {%IR.Compare{op: :eq, left: left, right: right}, at} ->
        assigned(left, right, at, bound) || assigned(right, left, at, bound)

      _other ->
        nil
    end)
  end

  defp assigned(%IR.Var{name: name}, value, at, bound) do
    if IR.holds_term?(value) and Map.get(bound, name) == {:assigned, at}, do: {at, name, value}
  end

  defp assigned(_side, _value, _at, _bound), do: nil

  # How each variable of a body comes by its value: from a positive
  # atom or a match (`:bound`), or from the equality at an index that
  # gives it a value computed from what is bound (`{:assigned, at}`).
  defp bound(body) do
    # A test of a value's constructor
    # (`Herbrand.Pass.Constructors.Unspelled`) binds nothing.
    init =
      for %IR.Atom{relation: relation, args: args} when is_binary(relation) <- body,
          arg <- args,
          name <- Normal.pattern_vars(arg),
          into: %{},
          do: {name, :bound}

    equalities =
      for {%IR.Compare{op: :eq, left: left, right: right}, at} <- Enum.with_index(body),
          do: {at, left, right}

    settle_bound(equalities, init, %{})
  end

  defp settle_bound(equalities, bound, done) do
    {next, done_next} =
      Enum.reduce(equalities, {bound, done}, fn {at, left, right}, {bound, done} ->
        cond do
          is_map_key(done, at) ->
            {bound, done}

          name = gives(left, right, bound) || gives(right, left, bound) ->
            {Map.put(bound, name, {:assigned, at}), Map.put(done, at, true)}

          closed?(left, bound) and opens?(right, bound) and structured?(right) ->
            {put_bound(bound, right), Map.put(done, at, true)}

          closed?(right, bound) and opens?(left, bound) and structured?(left) ->
            {put_bound(bound, left), Map.put(done, at, true)}

          true ->
            {bound, done}
        end
      end)

    if map_size(done_next) == map_size(done),
      do: next,
      else: settle_bound(equalities, next, done_next)
  end

  defp gives(%IR.Var{name: name}, value, bound) when not is_map_key(bound, name) do
    if name not in IR.outer_variables(value) and closed?(value, bound), do: name
  end

  defp gives(_side, _value, _bound), do: nil

  defp put_bound(bound, pattern),
    do: Enum.reduce(Normal.pattern_vars(pattern), bound, &Map.put_new(&2, &1, :bound))

  defp closed?(value, bound),
    do: not Normal.wild?(value) and Enum.all?(IR.outer_variables(value), &is_map_key(bound, &1))

  defp opens?(value, bound) do
    open = Normal.pattern_vars(value)

    (Normal.wild?(value) or Enum.any?(open, &(not is_map_key(bound, &1)))) and
      Enum.all?(IR.outer_variables(value) -- open, &is_map_key(bound, &1))
  end

  defp substitute(%IR.Var{name: name}, name, term), do: term

  defp substitute(%IR.Aggregate{target: target, body: body} = aggregate, name, term) do
    replace = &substitute(&1, name, term)

    %{
      aggregate
      | target: target && replace.(target),
        body: Enum.map(body, &substitute_literal(&1, replace))
    }
  end

  defp substitute(value, name, term), do: IR.map_parts(value, &substitute(&1, name, term))

  defp substitute_literal(%IR.Atom{args: args} = atom, replace),
    do: %{atom | args: Enum.map(args, replace)}

  defp substitute_literal(%IR.Not{literal: literal} = negation, replace),
    do: %{negation | literal: substitute_literal(literal, replace)}

  defp substitute_literal(%{left: left, right: right} = literal, replace),
    do: %{literal | left: replace.(left), right: replace.(right)}
end
