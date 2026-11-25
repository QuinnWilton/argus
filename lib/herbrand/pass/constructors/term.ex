defmodule Herbrand.Pass.Constructors.Term do
  @moduledoc false

  # A term as the lowered rule holds it: an id, and its constructor's
  # columns. A term is taken apart (`pattern/4`: an atom of its
  # constructor's relation), built (`value/4` with `:build`: its row is
  # derived too) or only compared (`value/4` with `:compare`: its id
  # alone). What a term needs said beside it (a literal of the body, a
  # head, a fact, a list's bound) is left in the rule's state
  # (`Herbrand.Pass.Constructors.Lowering`) for the rule to place.

  import Herbrand.Pass.Constructors.Lowering, only: [fresh: 2, put_type: 3]
  import Herbrand.Pass.Constructors.Made, only: [variable: 1]

  alias Herbrand.Check.Normal
  alias Herbrand.IR
  alias Herbrand.Pass.Constructors.Context
  alias Herbrand.Pass.Constructors.Lowering
  alias Herbrand.Values
  alias Herbrand.Values.Schema

  # A list is built where its length is within its type's bound.
  @doc false
  @spec guard(String.t(), non_neg_integer()) :: IR.Compare.t()
  def guard(length, max),
    do: %IR.Compare{op: :le, left: %IR.Var{name: length}, right: %IR.Int{value: max}}

  # A term taken apart: the literals that hold `var` (a variable of the
  # term's type) to it.
  @doc false
  @spec pattern(IR.expr(), IR.Var.t(), IR.type(), Lowering.t()) :: {[IR.literal()], Lowering.t()}
  def pattern(%IR.Nil{}, var, _type, state),
    do: {[%IR.Compare{op: :eq, left: var, right: %IR.Int{value: 0}}], state}

  def pattern(term, var, type, state) do
    case state.memo do
      %{^term => ^var} ->
        {[], state}

      %{^term => id} ->
        {[%IR.Compare{op: :eq, left: var, right: id}], state}

      _new ->
        constructor = constructor!(term, type, state)

        state =
          if Normal.wild?(term), do: state, else: %{state | memo: Map.put(state.memo, term, var)}

        {columns, state} = columns(term, constructor, :pattern, state)
        after_atom = state.pending
        state = %{state | pending: []}

        # A union's term that reads no field asks only which constructor
        # the value is of, and the id says: no relation is read. Of a
        # type's only constructor it asks nothing.
        match =
          case {Enum.all?(columns, &is_struct(&1, IR.Wildcard)), term} do
            {true, %IR.Construct{}} ->
              case Schema.tag(state.ctx.schema, constructor) do
                nil -> []
                tag -> [tagged(var, tag, :eq)]
              end

            _reads ->
              [%IR.Atom{relation: {:read, constructor}, args: [var | columns]}]
          end

        {match ++ Enum.reverse(after_atom), state}
    end
  end

  # A value of `type` as the lowered rule spells it. A term the rule has
  # an id for is that id. Any other is built (`:build`, in a head: its
  # rows are derived too) or only hashed (`:compare`).
  @doc false
  @spec value(IR.expr(), IR.type(), :build | :compare, Lowering.t()) :: {IR.expr(), Lowering.t()}
  def value(%IR.Nil{}, _type, _how, state), do: {%IR.Int{value: 0}, state}

  def value(%struct{} = term, type, how, state) when struct in [IR.Construct, IR.Cons] do
    # A term of constants that is only compared is its id, a constant,
    # whatever variable the body holds the same value in: an atom takes
    # the constant, and no expression.
    known = if how == :compare and Normal.ground?(term), do: %{}, else: state.memo

    case known do
      %{^term => id} ->
        {id, state}

      _new ->
        constructor = constructor!(term, type, state)
        {columns, state} = columns(term, constructor, how, state)
        state = %{state | extra: state.pending ++ state.extra, pending: []}

        {id, state} =
          if Enum.all?(columns, &constant?/1),
            do: constant_id(constructor, columns, how, state),
            else: computed_id(term, constructor, columns, how, state)

        if how == :build,
          do: built(term, id, constructor, columns, state),
          else: {id, held_apart(constructor, id, columns, state)}
    end
  end

  def value(%IR.Tuple{elements: elements} = tuple, type, how, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} when length(fields) == length(elements) ->
        {elements, state} =
          elements
          |> Enum.zip(fields)
          |> Enum.map_reduce(state, fn {element, {_field, type}}, state ->
            {lowered, state} = value(element, type, how, state)
            {typed_id(lowered, element, type), state}
          end)

        {%{tuple | elements: elements}, state}

      _other ->
        {tuple, state}
    end
  end

  # A cast around a term says which type the term is of (the way to say
  # it of a list, which names none), and the value is the term's id.
  def value(%IR.Cast{expr: %struct{} = term, type: cast}, _type, how, state)
      when struct in [IR.Construct, IR.Cons, IR.Nil],
      do: value(term, cast, how, state)

  def value(other, _type, _how, state), do: {other, state}

  # The id of a term whose columns are all constants, computed here.
  defp constant_id(constructor, columns, how, state) do
    prefix = Values.prefix(constructor, state.ctx.salt)
    max = Schema.max(state.ctx.schema, constructor.type)
    hashed = Values.hash(prefix ++ Enum.map(columns, & &1.value))
    length = max && Values.length_of(List.last(columns).value) + 1

    id = %IR.Int{
      value: Values.identify(hashed, state.ctx.bits, length || tag(constructor, state))
    }

    # A list of constants past its bound: a fact states it in every
    # solve, and a rule builds it where its body holds.
    cond do
      not (how == :build and max != nil and length > max) ->
        {id, state}

      state.fact? ->
        {id, %{state | facts: [{:reached, constructor.type} | state.facts], over?: true}}

      true ->
        bounds = [{:always, max, constructor.type} | state.bounds]
        {id, %{state | bounds: bounds, strict?: true, over?: true}}
    end
  end

  # The id of a term with a column the rule binds: its hash, as an
  # expression, or (built) the variable an equality gives it.
  defp computed_id(term, constructor, columns, how, state) do
    prefix = Values.prefix(constructor, state.ctx.salt)
    max = Schema.max(state.ctx.schema, constructor.type)

    # A hash's argument says its type, as a column's variable does: a
    # bare number there is read as a `number`, and a count would take
    # the hash's own width.
    typed =
      for {column, %{type: type}} <-
            Enum.zip(columns, Schema.columns(state.ctx.schema, constructor)) do
        case Schema.kind(state.ctx.schema, type) do
          {:scalar, primitive} when primitive in [:symbol, :bool] -> column
          {:scalar, :int32} when is_struct(column, IR.Int) -> column
          _number_or_id -> %IR.Cast{expr: column, type: type}
        end
      end

    length = max && measured(List.last(columns), state)

    # A list of a bounded type says its length in its id, and a value of
    # a union of several constructors its constructor.
    hash = fn length ->
      hash(prefix, typed, constructor.type, state.ctx.bits, length || tag(constructor, state))
    end

    cond do
      how != :build ->
        {hash.(length), state}

      max == nil ->
        bind(term, hash.(nil), state)

      # The list's length is known here: its tail is a list of
      # constants, or one this rule builds. Within the bound it is
      # built with no test, and past it the rule builds nothing and
      # says so wherever its body holds.
      is_struct(length, IR.Int) ->
        {var, state} = bind(term, hash.(%IR.Int{value: min(length.value, 255)}), state)
        state = %{state | lengths: Map.put(state.lengths, var.name, length.value), strict?: true}

        if length.value > max do
          bounds = [{:always, max, constructor.type} | state.bounds]
          {var, %{state | bounds: bounds, over?: true}}
        else
          {var, state}
        end

      # A list of a bounded type is built where its length is within
      # the bound, and the length is in its id.
      true ->
        {measure, state} = fresh(state, "length")
        held = %IR.Var{name: measure}

        measured = [
          guard(measure, max),
          %IR.Compare{op: :eq, left: held, right: length}
        ]

        {var, state} = bind(term, hash.(held), %{state | extra: measured ++ state.extra})
        bounds = [{measure, max, constructor.type} | state.bounds]
        {var, %{state | bounds: bounds, strict?: true}}
    end
  end

  # A new variable of the rule, given a term's id by an equality.
  defp bind(term, id, state) do
    {name, state} = fresh(state, stem(term))
    var = %IR.Var{name: name}
    {var, %{state | extra: [%IR.Compare{op: :eq, left: var, right: id} | state.extra]}}
  end

  # A term built in a head: its id, and the row of its constructor's
  # relation.
  defp built(term, id, constructor, columns, state) do
    cond do
      # A list past its bound is no value, and has no row.
      state.over? ->
        {id, state}

      # A term of constants is the same value whatever the rule binds:
      # its row is a fact, and no head of the rule. A type that limits
      # its values counts the ones a solve builds, so a rule's term of
      # constants of such a type is built with the rule's row, as any
      # other term is.
      is_struct(id, IR.Int) and (state.fact? or not Context.limited?(state.ctx, constructor)) ->
        fact = {:built, constructor, [id | columns]}
        {id, %{state | facts: [fact | state.facts], memo: Map.put(state.memo, term, id)}}

      true ->
        head = %IR.Atom{relation: {:build, constructor}, args: [id | columns]}

        state = %{
          state
          | memo: Map.put(state.memo, term, id),
            strict?: state.strict? or Context.limited?(state.ctx, constructor)
        }

        if is_struct(id, IR.Var) and counted_inside?(constructor, state),
          do: {id, %{state | joined: [head | state.joined]}},
          else: {id, %{state | heads: [head | state.heads]}}
    end
  end

  # A term that a rule writes and only compares (a term of constants as
  # an atom's argument, positive, negated or counted, or inside a
  # pattern; any term on a side of `!=`) is a value the solve holds,
  # though no row holds it: its id is compared with the ids of values
  # that rows do hold, and under another value's id it would be read as
  # that value. So it is held apart as a built value is, without being
  # built: its id and columns are a row of `type__constructor__compared`,
  # which no rule of the program reads, no limit counts and no output
  # writes, and the collision rules hold that row against the
  # constructor's own (`Herbrand.Pass.Constructors.Statements`). A term
  # of constants is
  # a fact of that relation. A computed one is a row for each binding of
  # the rule's body, the comparisons of such terms left out: a
  # comparison that two values under one id decide wrongly must not keep
  # back the row that says so. Two terms compared with each other
  # (`{:at, s} != {:at, t}`) are held apart from each other too.
  #
  # A constructor with no field has one value, and nothing to hold it
  # apart from.
  defp held_apart(_constructor, _id, [], state), do: state

  defp held_apart(constructor, id, columns, state),
    do: %{state | compared: [{constructor, id, columns} | state.compared]}

  # Whether a value the rule builds is counted where it is built: its
  # type limits its values, and the rule reads the recursion its head is
  # in, which may build them without end.
  defp counted_inside?(constructor, state) do
    %IR.Rule{heads: [%IR.Atom{relation: relation} | _], body: body} = state.rule

    recursion = Context.recursion(state.ctx, relation)

    Context.limited?(state.ctx, constructor) and recursion != nil and
      Enum.any?(IR.body_references(body), fn {_how, read} ->
        Context.recursion(state.ctx, read) == recursion
      end)
  end

  # The length of a list from its tail's column: one more than a
  # constant's, than that of a list the rule has just built, or than the
  # low byte of the tail's id.
  defp measured(%IR.Int{value: tail}, _state), do: %IR.Int{value: Values.length_of(tail) + 1}

  defp measured(%IR.Var{name: name}, %{lengths: lengths}) when is_map_key(lengths, name),
    do: %IR.Int{value: Map.fetch!(lengths, name) + 1}

  defp measured(tail, _state) do
    %IR.BinOp{
      op: :add,
      left: %IR.BinOp{
        op: :band,
        left: %IR.Cast{expr: tail, type: :uint64},
        right: %IR.Int{value: 255}
      },
      right: %IR.Int{value: 1}
    }
  end

  # An id written as a number inside a tuple says its type: a tuple of
  # numbers alone is read as one of plain numbers.
  defp typed_id(%IR.Int{} = id, element, type) do
    if IR.term?(element), do: %IR.Cast{expr: id, type: type}, else: id
  end

  defp typed_id(lowered, _element, _type), do: lowered

  # Whether a column holds a constant an engine's atom takes.
  @doc false
  @spec constant?(IR.expr()) :: boolean()
  def constant?(%struct{}), do: struct in [IR.Int, IR.Str, IR.Bool]

  # What a constructor's ids say of it in their low bits
  # (`Herbrand.Values.identify/3`), or `nil` for its type's only one.
  defp tag(constructor, state) do
    case Schema.tag(state.ctx.schema, constructor) do
      nil -> nil
      {place, width} -> {:tag, place, width}
    end
  end

  # The id of a value as an expression: the hash of its contents, held
  # to `bits` bits; for a list of a bounded type its length in the low
  # byte, and for a value of a union of several constructors its
  # constructor's place in the low bits (`Herbrand.Values.identify/3`).
  defp hash(prefix, columns, type, bits, mark) do
    words =
      Enum.map(prefix, fn
        word when is_binary(word) -> %IR.Str{value: word}
        word when is_integer(word) -> %IR.Int{value: word}
      end)

    call = %IR.Call{name: "hash", args: words ++ columns}
    band = &%IR.BinOp{op: :band, left: call, right: %IR.Int{value: &1}}
    bor = &%IR.BinOp{op: :bor, left: &1, right: &2}

    sized =
      case mark do
        nil when bits == 64 ->
          call

        nil ->
          band.(Bitwise.bsl(1, bits) - 1)

        {:tag, place, width} ->
          bor.(band.(Values.tag_mask(bits, width)), %IR.Int{value: place})

        length ->
          bor.(band.(Bitwise.band(Bitwise.bsl(1, bits) - 1, Values.length_mask())), length)
      end

    %IR.Cast{expr: sized, type: {:named, type}}
  end

  # Whether a value held in `value` is of the constructor, or of another
  # of its type (`op` is `:eq` or `:ne`): read from the id's low bits,
  # with no relation.
  @doc false
  @spec tagged(IR.expr(), {non_neg_integer(), pos_integer()}, :eq | :ne) :: IR.Compare.t()
  def tagged(value, {place, width}, op) do
    %IR.Compare{
      op: op,
      left: %IR.BinOp{
        op: :band,
        left: %IR.Cast{expr: value, type: :uint64},
        right: %IR.Int{value: Bitwise.bsl(1, width) - 1}
      },
      right: %IR.Int{value: place}
    }
  end

  # The constructor a term is of, where a value of `type` is held.
  @doc false
  @spec constructor!(IR.Construct.t() | IR.Cons.t(), IR.type(), Lowering.t()) ::
          Schema.constructor()
  def constructor!(%IR.Construct{constructor: name, args: args} = term, _type, state) do
    case Schema.constructor(state.ctx.schema, term) do
      {:ok, %{fields: fields} = constructor} when length(fields) == length(args) ->
        constructor

      _other ->
        raise Herbrand.Pass.Error,
              "`:#{name}` is no constructor of #{length(args)} fields: the program does not " <>
                "check (`Herbrand.Check`, H1107, H1108)"
    end
  end

  def constructor!(%IR.Cons{}, type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:list, name, _element} ->
        [cell] = Schema.constructors(state.ctx.schema, name)
        cell

      _other ->
        raise Herbrand.Pass.Error,
              "a list stands where #{inspect(type)} is held: the program does not check " <>
                "(`Herbrand.Check`, H1109)"
    end
  end

  # A term's fields as the columns of its constructor's relation: each
  # a variable, a constant or `_`. A field that is a record is laid
  # flat. What must be said beside the columns (a record variable's
  # components, a computed field's value) is left in `pending`.
  defp columns(term, constructor, how, state) do
    term
    |> IR.parts()
    |> Enum.zip(constructor.fields)
    |> Enum.flat_map_reduce(state, fn {part, {_field, type}}, state ->
      flat(part, type, how, state)
    end)
  end

  defp flat(part, type, how, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} ->
        case part do
          %IR.Tuple{elements: elements} when length(elements) == length(fields) ->
            elements
            |> Enum.zip(fields)
            |> Enum.flat_map_reduce(state, fn {element, {_field, type}}, state ->
              flat(element, type, how, state)
            end)

          %IR.Wildcard{} ->
            {for(_leaf <- leaves(type, state), do: %IR.Wildcard{}), state}

          record ->
            # A record held whole: its components are named, and the
            # record is said to be the tuple of them.
            {names, state} =
              Enum.map_reduce(fields, state, fn {field, type}, state ->
                {name, state} = fresh(state, variable(field))
                {name, put_type(state, name, type)}
              end)

            parts = Enum.map(names, &%IR.Var{name: &1})
            whole = %IR.Compare{op: :eq, left: record, right: %IR.Tuple{elements: parts}}
            state = %{state | pending: [whole | state.pending]}

            state =
              case record do
                %IR.Var{name: name} -> put_type(state, name, type)
                _other -> state
              end

            parts
            |> Enum.zip(fields)
            |> Enum.flat_map_reduce(state, fn {part, {_field, type}}, state ->
              flat(part, type, how, state)
            end)
        end

      _leaf ->
        {column, state} = leaf(part, type, how, state)
        {[column], state}
    end
  end

  defp leaves(type, state) do
    case Schema.kind(state.ctx.schema, type) do
      {:tuple, fields} -> Enum.flat_map(fields, fn {_field, type} -> leaves(type, state) end)
      _leaf -> [type]
    end
  end

  defp leaf(%IR.Wildcard{} = skip, _type, _how, state), do: {skip, state}
  defp leaf(%IR.Var{name: name} = var, type, _how, state), do: {var, put_type(state, name, type)}

  defp leaf(%struct{} = constant, _type, _how, state) when struct in [IR.Int, IR.Str, IR.Bool],
    do: {constant, state}

  defp leaf(%struct{} = term, type, :pattern, state) when struct in [IR.Construct, IR.Cons] do
    cond do
      is_map_key(state.memo, term) ->
        {Map.fetch!(state.memo, term), state}

      Normal.ground?(term) ->
        pending = state.pending
        {id, state} = value(term, type, :compare, %{state | pending: []})
        {id, %{state | pending: pending}}

      true ->
        {name, state} = fresh(state, stem(term))
        var = %IR.Var{name: name}
        pending = state.pending
        {literals, state} = pattern(term, var, type, put_type(%{state | pending: []}, name, type))
        {var, %{state | pending: Enum.reverse(literals) ++ pending}}
    end
  end

  defp leaf(%struct{} = term, type, how, state) when struct in [IR.Construct, IR.Cons, IR.Nil] do
    pending = state.pending
    {id, state} = value(term, type, how, %{state | pending: []})
    {id, %{state | pending: pending}}
  end

  # A computed field has a variable of its own in a relation's column;
  # a hash takes the expression as it is.
  defp leaf(computed, _type, :compare, state), do: {computed, state}

  defp leaf(computed, type, _how, state) do
    {name, state} = fresh(state, "field")
    var = %IR.Var{name: name}
    bind = %IR.Compare{op: :eq, left: var, right: computed}
    {var, put_type(%{state | pending: [bind | state.pending]}, name, type)}
  end

  # What a variable that holds a term's id is named after.
  @doc false
  @spec stem(IR.expr()) :: String.t()
  def stem(%IR.Construct{constructor: name}), do: variable(name)
  def stem(%IR.Cons{}), do: "list"
  def stem(_other), do: "value"
end
