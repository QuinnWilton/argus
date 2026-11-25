defmodule Herbrand.Pass.Constructors.Unspelled do
  @moduledoc false

  # A value that is none a term spells: `value != term` where the term
  # holds `_`, written as the ways to be some other value
  # (`Herbrand.Pass.Constructors`, "Held apart"). It reads a rule and
  # the program's types, and nothing of a rule's lowering.

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Pass
  alias Herbrand.Values.Schema

  # `value != term`, where the term holds `_` (`Normal.apart?/2`), holds
  # where the value is none the term spells. A union is closed, so that
  # is one of a few ways to be some other value, each a match: the value
  # is of another constructor of the term's type, or of the term's own
  # with one field apart from what the term gives it. The comparison is
  # the disjunction of them, and what is left is terms taken apart, as
  # any are. Nothing is negated, so the test stands inside a recursion.
  #
  #     s != {:param, _}       s = {:result, _} or s = {:load, _} or ...
  #     s != {:part, site, _}  s = {:alloc, _} or ... or (s = {:part, site1, _} and site1 != site)
  @doc false
  @spec rewrite(IR.Rule.t(), Schema.t()) :: IR.Rule.t()
  def rewrite(%IR.Rule{body: body} = rule, schema) do
    {body, _taken} = unspelled_body(body, rule, [], schema)
    %{rule | body: body}
  end

  defp unspelled_body(body, rule, taken, schema) do
    Enum.map_reduce(body, taken, fn
      %IR.Or{alternatives: alternatives} = disjunction, taken ->
        {alternatives, taken} =
          Enum.map_reduce(alternatives, taken, &unspelled_body(&1, rule, &2, schema))

        {%{disjunction | alternatives: alternatives}, taken}

      %IR.Compare{op: :ne, left: left, right: right} = compare, taken ->
        cond do
          Normal.apart?(left, right) -> unspelled(left, right, rule, taken, schema)
          Normal.apart?(right, left) -> unspelled(right, left, rule, taken, schema)
          true -> {compare, taken}
        end

      literal, taken ->
        {literal, taken}
    end)
  end

  defp unspelled(value, pattern, rule, taken, schema) do
    name = Pass.fresh("apart", rule, taken)
    field = %IR.Var{name: name}

    alternatives =
      for {spelled, given} <- ways(value, pattern, field, schema) do
        match =
          case spelled do
            {:other, tag} -> %IR.Atom{relation: {:other, tag}, args: [value]}
            term -> %IR.Compare{op: :eq, left: value, right: term}
          end

        case given do
          nil ->
            [match]

          {given, type} ->
            [match, %IR.Compare{op: :ne, left: typed(field, type, schema), right: given}]
        end
      end

    {%IR.Or{alternatives: alternatives}, [name | taken]}
  end

  # The field read out of the value, as what it is held apart from is
  # compared with it. A field that holds a union or a list says its
  # type: an equality elsewhere in the rule may give the value a term,
  # and the field is then a term too (`Herbrand.Pass.Constructors.Settle`),
  # a list or a constructor two unions name, which says no type of its
  # own. A cast changes no value, and a cast variable is the variable.
  defp typed(field, nil, _schema), do: field

  defp typed(field, type, schema) do
    if Schema.value(schema, type), do: %IR.Cast{expr: field, type: type}, else: field
  end

  # The ways `value` is none the pattern spells. A variable held apart
  # from a constructor's term is of another constructor in one way,
  # whichever that is: its id says so (`{:other, tag}`, which stands in
  # the body as an atom of the variable until the rule's equalities are
  # settled, `others/2`, and is then a test of the id,
  # `Herbrand.Pass.Constructors.Term.tagged/3`). Any
  # other value is matched with each of them in turn.
  defp ways(%IR.Var{}, %IR.Construct{args: args} = term, field, schema) do
    case Schema.constructor(schema, term) do
      {:ok, %{fields: fields} = constructor} when length(fields) == length(args) ->
        others =
          case Schema.tag(schema, constructor) do
            nil -> []
            tag -> [{{:other, tag}, nil}]
          end

        others ++ within(args, types(fields), field, schema, &%{term | args: &1})

      _other ->
        other(term, nil, field, schema)
    end
  end

  defp ways(_value, pattern, field, schema), do: other(pattern, nil, field, schema)

  # Each way to be a value the pattern does not spell: a term that
  # matches such values, and, where the term reads one field into
  # `field`, what that field must differ from and the type the field is
  # of (`nil` where the pattern's place says none). `type` is the type
  # the pattern stands at.
  defp other(%IR.Wildcard{}, _type, _field, _schema), do: []

  defp other(%IR.Construct{constructor: name, args: args} = term, _type, field, schema) do
    case Schema.constructor(schema, term) do
      {:ok, %{type: type, fields: fields}} when length(fields) == length(args) ->
        others =
          for %{name: other, fields: fields} <- Schema.constructors(schema, type),
              key(other) != key(name) do
            # Of the term's own union, which it says where another
            # union has a constructor of its name: the term's own name
            # may be one union's alone (`wrap`) and this one two's.
            said = if match?([_, _ | _], Schema.declaring(schema, other)), do: type

            {%IR.Construct{
               constructor: other,
               args: Enum.map(fields, fn _ -> %IR.Wildcard{} end),
               type: said
             }, nil}
          end

        others ++ within(args, types(fields), field, schema, &%{term | args: &1})

      _other ->
        raise Herbrand.Pass.Error,
              "`:#{name}` is no constructor of #{length(args)} fields: the program does not " <>
                "check (`Herbrand.Check`, H1107, H1108)"
    end
  end

  defp other(%IR.Tuple{elements: elements} = tuple, type, field, schema) do
    types =
      case type && Schema.kind(schema, type) do
        {:tuple, fields} when length(fields) == length(elements) -> types(fields)
        _unsaid -> Enum.map(elements, fn _ -> nil end)
      end

    within(elements, types, field, schema, &%{tuple | elements: &1})
  end

  defp other(given, type, field, _schema), do: [{field, {given, type}}]

  defp types(fields), do: Enum.map(fields, fn {_name, type} -> type end)

  # The ways one part differs, each with every other part left open.
  defp within(parts, types, field, schema, put) do
    open = Enum.map(parts, fn _ -> %IR.Wildcard{} end)

    for {{part, type}, at} <- Enum.with_index(Enum.zip(parts, types)),
        {spelled, given} <- other(part, type, field, schema) do
      {put.(List.replace_at(open, at, spelled)), given}
    end
  end

  # A value said to be of another constructor than one of its type
  # (`ways/4`), once the rule's equalities are settled: a variable an
  # equality gave a term for its value is that term by now, and a term
  # says its constructor here. The rule without the test where the
  # term is of another constructor, and `:never` where it is of that
  # one. A test of a variable is left for the id to answer.
  @doc false
  @spec others(IR.Rule.t() | :never, Schema.t()) :: IR.Rule.t() | :never
  def others(:never, _schema), do: :never

  def others(%IR.Rule{body: body} = rule, schema) do
    kept =
      Enum.reduce_while(body, [], fn
        %IR.Atom{
          relation: {:other, {place, _width}},
          args: [%IR.Construct{} = term]
        },
        kept ->
          {:ok, constructor} = Schema.constructor(schema, term)

          case Schema.tag(schema, constructor) do
            {^place, _width} -> {:halt, :never}
            _another -> {:cont, kept}
          end

        literal, kept ->
          {:cont, [literal | kept]}
      end)

    if kept == :never, do: :never, else: %{rule | body: Enum.reverse(kept)}
  end
end
