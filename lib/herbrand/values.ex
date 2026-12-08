defmodule Herbrand.Values.Type do
  @moduledoc """
  A type of a program made ready to compute ids of its values
  (`Herbrand.Values.type/2`): the type and the program's schema.

  Documented, not promised, as `Herbrand.Values` is.
  """

  @enforce_keys [:type, :schema]
  defstruct [:type, :schema]

  @type t :: %__MODULE__{
          type: Herbrand.IR.type(),
          schema: Herbrand.Values.Schema.t()
        }
end

defmodule Herbrand.Values.Boundary do
  @moduledoc """
  What stands between a program with union and list values and an
  engine that holds each value as an id
  (`Herbrand.Pass.lower/2`, in its `Herbrand.Lowered`): which relations of the
  lowered program hold the constructors' rows, and what each output's
  columns hold, so that an answer of ids can be read back as values
  (`Herbrand.Values.decode/2`).

    * `outputs` — for each output of the program as written, by its
      relation's name, the lowered relation that holds its rows and the
      type of each column;
    * `constructors` — for each union or list type some output holds,
      by name, its constructors, each with the lowered relation that
      holds every row of it (`nil` for one that no rule and no fact
      builds);
    * `bound` — the lowered output that holds the name of a list type a
      rule would have built a list of past its `max:`, or `nil` when the
      program builds no list of a bounded type;
    * `limited` — for each relation of the lowered program that is held
      to a type's `bound:` (it counts the type's values), by its name,
      the type: an engine that stops at one names the relation, and the
      stop is the type's (`Herbrand.Lowered.stop/2`);
    * `uncounted` — each type with a `bound:` that an input's values
      may be of and the program builds no value of, with the bound:
      every value of it the solve holds is a given one, the solve counts
      none, and whoever gives the rows answers for their number
      (`Herbrand.Values.encode/2` does);
    * `inputs` — for each input of the program as written that has a
      column of a union or list type, by its relation's name, the
      lowered relation that holds its rows, the type of each column, and
      whether any output depends on it;
    * `given` — for each constructor whose given rows the solve reads
      (`Herbrand.Pass.Constructors`, "Values an input gives"), the
      lowered input that is given them (`Herbrand.Values.encode/2`);
    * `schema` — the program's types.

  ## Stability

  Documented, not promised: its fields are what the constructor pass
  makes. While Herbrand is 0.x a minor release may change it; a caller
  pins `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  @enforce_keys [:schema, :outputs, :constructors]
  defstruct [
    :schema,
    :outputs,
    :constructors,
    bound: nil,
    limited: %{},
    uncounted: %{},
    inputs: %{},
    given: %{}
  ]

  @type t :: %__MODULE__{
          schema: Herbrand.Values.Schema.t(),
          inputs: %{String.t() => {String.t(), [Herbrand.IR.type()], boolean()}},
          given: %{Herbrand.Values.Schema.constructor() => String.t()},
          outputs: %{String.t() => {String.t(), [Herbrand.IR.type()]}},
          constructors: %{
            String.t() => [
              %{constructor: Herbrand.Values.Schema.constructor(), relation: String.t() | nil}
            ]
          },
          bound: String.t() | nil,
          limited: %{String.t() => String.t()},
          uncounted: %{String.t() => non_neg_integer()}
        }
end

defmodule Herbrand.Values do
  @moduledoc """
  Union values and lists at an engine's boundary.

  A value of a union type is, in Elixir, a tuple of the constructor's
  name as an atom and then its fields: `{:called, "site", caller}`,
  `{:nothing}`. A list is a list, a record is a tuple of its fields, a
  string is a binary and a number an integer. That is how a rule module
  spells a value (`Herbrand.Rules`), how the reference engine holds one,
  and what `decode/2` answers.

  ## Ids

  FlowLog holds a value as a 128-bit id computed from its contents
  (`Herbrand.Pass.Constructors`), in a column of its type `id128`.
  `id/2` computes the same id here:

      id = hash128(tag, columns...)

  where `hash128/1` is FlowLog's `hash128`; `tag` is
  `"Type.constructor"` for a union value and `"Type"` for a list cell,
  the type named as it is declared; the columns are the constructor's
  fields in order, a field that is itself a union value or a list by its
  id, and a record by its fields in order
  (`Herbrand.Values.Schema.columns/2`). The empty list of every list
  type is the id 0.

  A value of a union type with more than one constructor carries its
  constructor in its id's low bits: the constructor's place among its
  type's as declared, counted from 0, in as many bits as tell them
  apart (`Herbrand.Values.Schema.tag/2`), with the hash's bits above
  them:

      id = id_with(hash128(tag, columns...), width, place)

  So what constructor a value is of is read from its id with no
  relation (`Herbrand.Pass.Constructors`, "Held apart"), and two values
  of two constructors never share an id.

  A list of a type that bounds its length (`max:`) carries its length in
  its id's low byte, so that a rule can tell how long a list it is about
  to build would be from its tail's id alone, with no relation read:

      id = id_with(hash128(tag, columns...), 8, length)

  The length of a list is at most its bound, which is at most 254, and
  the empty list's id, 0, says its length too. Lists of two lengths
  never share an id.

  Two different values of one constructor are taken never to share an
  id, and nothing looks for two that do
  (`docs/herbrand/semantics.md`, "Identity", says how unlikely they
  are): equal ids are equal values, in a rule's join, in a
  constructor's rows and across the programs that hand ids on.

  ## Values an input gives

  An input's rows hold values as an output's do, and `encode/2` writes
  them for an engine that holds ids: each value as its id, and a row of
  its constructor's input for it and for every value inside it
  (`Herbrand.Pass.Constructors`, "Values an input gives"). The ids are
  the ones a rule computes for the same contents, so given values and
  built ones are in one id space.

  ## Values handed from one program to the next

  Where one program's outputs are another's inputs, the ids in them are
  handed on with the rows of the values they stand for: `handed/2` names
  the outputs of the first that hold those rows for each input of the
  second that is given them. `refused/2` says whether the first solve
  has an answer to hand on at all.

  ## Bounds

  A solve that would build a list past its type's `max:`, or more
  values of a type than its `bound:`, answers `{:bound, type}` and no
  rows (`docs/herbrand/semantics.md`, "Bounds"). The lowered program
  says the first in an output of its own, which `decode/2` reads, and
  the second by stopping at a limit on a relation that counts the
  type's values, which `Herbrand.Lowered.stop/2` reads back as the
  type.

  ## Stability

  Documented, not promised: how a value becomes an id follows the
  constructor pass and the engine's `hash`. While Herbrand is 0.x a
  minor release may change it; a caller pins `~> 0.1.0` (see `Herbrand`,
  "What is promised").
  """

  alias Herbrand.IR
  alias Herbrand.Reference.Value
  alias Herbrand.Values.Boundary
  alias Herbrand.Values.Schema
  alias Herbrand.Values.Type

  @typedoc "A value as Elixir holds it (see the module's documentation)."
  @type value :: integer() | String.t() | boolean() | tuple() | [value()]

  # ---------------------------------------------------------------------------
  # FlowLog's hashes and ids
  # ---------------------------------------------------------------------------

  @typedoc """
  The columns of a program's inputs, by the relation's key: the
  relation as declared, and each column's name, type, what the type is
  held as and the closed type it is, with the program's schema. A
  prepared program carries it (`Herbrand.FlowLog.Prepared`), and the
  rows an input is given are held to it where they are given.
  """
  @type columns :: %{
          schema: Herbrand.Values.Schema.t(),
          inputs: %{
            String.t() => %{
              name: String.t(),
              columns: [
                %{
                  name: String.t(),
                  type: Herbrand.IR.type(),
                  kind: term(),
                  members: {String.t(), [String.t(), ...]} | nil
                }
              ]
            }
          }
        }

  @typedoc "A value `hash/1` and `hash128/1` take; `{:id, id}` is a 128-bit id."
  @type hashed ::
          integer()
          | String.t()
          | boolean()
          | float()
          | :infinity
          | :neg_infinity
          | :nan
          | {:id, non_neg_integer()}

  @id_bits 128
  @largest_id Bitwise.bsl(1, @id_bits) - 1

  @doc """
  FlowLog's `hash(v1, ..., vn)`: the first eight bytes, read big-endian,
  of the SHA-256 digest of the values' encodings laid end to end. An
  integer encodes as `i` and its 128-bit big-endian two's complement, a
  string as `s`, its length in bytes as 64 bits big-endian and its
  bytes, a boolean as `b` and a byte of 1 or 0, a float as `f` and the
  64 bits of its `f64` (`Herbrand.Reference.Value.float_bits/1`).

  A string is UTF-8 text, as every string an engine holds is: `id/2`
  and `encode/2` refuse one that is not before it is hashed here.
  """
  @spec hash([hashed(), ...]) :: non_neg_integer()
  def hash([_ | _] = values) do
    <<id::unsigned-big-64, _rest::binary>> = digest(values)
    id
  end

  @doc """
  FlowLog's `hash128(v1, ..., vn)`: the first sixteen bytes, read
  big-endian, of the digest `hash/1` takes eight of. A 128-bit id among
  the values (`{:id, id}`) encodes as `d` and its sixteen bytes
  big-endian: the integer encoding is signed and cannot hold one.
  """
  @spec hash128([hashed(), ...]) :: non_neg_integer()
  def hash128([_ | _] = values) do
    <<id::unsigned-big-128, _rest::binary>> = digest(values)
    id
  end

  defp digest(values), do: :crypto.hash(:sha256, Enum.map(values, &encode/1))

  defp encode(value) when is_float(value) or value in [:infinity, :neg_infinity, :nan],
    do: [?f, <<Value.float_bits(value)::unsigned-big-64>>]

  defp encode(value) when is_boolean(value), do: [?b, if(value, do: 1, else: 0)]
  defp encode(value) when is_integer(value), do: [?i, <<value::signed-big-128>>]
  defp encode(value) when is_binary(value), do: [?s, <<byte_size(value)::unsigned-big-64>>, value]
  defp encode({:id, id}) when is_integer(id), do: [?d, <<id::unsigned-big-128>>]

  @doc "Whether a term is a 128-bit id."
  @spec id?(term()) :: boolean()
  def id?(term), do: is_integer(term) and term >= 0 and term <= @largest_id

  @doc """
  FlowLog's `id_with(id, width, low)`: the id with its low `width` bits
  replaced by the low `width` bits of the integer `low`. A width below
  0 is taken as 0, which leaves the id as it is, and one above 64 as
  64; a negative `low` gives its two's complement bits.
  """
  @spec id_with(non_neg_integer(), integer(), integer()) :: non_neg_integer()
  def id_with(id, width, low) when is_integer(id) and is_integer(width) and is_integer(low) do
    mask = Bitwise.bsl(1, width |> max(0) |> min(64)) - 1
    Bitwise.bor(Bitwise.band(id, Bitwise.bxor(@largest_id, mask)), Bitwise.band(low, mask))
  end

  @doc "FlowLog's `id_low(id)`: the low 64 bits of an id."
  @spec id_low(non_neg_integer()) :: non_neg_integer()
  def id_low(id) when is_integer(id), do: Bitwise.band(id, 0xFFFF_FFFF_FFFF_FFFF)

  @doc "A constructor's tag: `Type.constructor`, or `Type` for a list's cell."
  @spec tag(Schema.constructor()) :: String.t()
  def tag(%{type: type, name: name}),
    do: if(name == Schema.cell(), do: type, else: type <> "." <> name)

  # ---------------------------------------------------------------------------
  # Ids
  # ---------------------------------------------------------------------------

  @doc """
  A type of `program` (whose components are instantiated), by name or
  as a declaration spells it, ready for `id/2`.
  """
  @spec type(IR.Program.t() | Schema.t(), String.t() | IR.type()) :: Type.t()
  def type(%IR.Program{} = program, type), do: type(Schema.new(program), type)
  def type(%Schema{} = schema, name) when is_binary(name), do: type(schema, {:named, name})

  def type(%Schema{} = schema, type) do
    if Schema.kind(schema, type) == :unknown do
      raise ArgumentError, "the program declares no type #{inspect(type)}"
    end

    %Type{type: type, schema: schema}
  end

  @doc """
  The id of a value of a union or list type, as FlowLog computes it (see
  the module's documentation). Raises `ArgumentError` for a term that is
  no value of the type.
  """
  @spec id(value(), Type.t()) :: non_neg_integer()
  def id(term, %Type{type: type} = context) do
    case Schema.kind(context.schema, type) do
      {kind, _name, _} when kind in [:union, :list] ->
        try do
          {id, nil} = column(term, type, context, nil)
          id
        catch
          {:herbrand_bound, name} ->
            raise ArgumentError,
                  "a list of `#{name}` holds at most #{Schema.max(context.schema, name)} " <>
                    "elements, and this one holds more: it is no value a solve builds"
        end

      _other ->
        raise ArgumentError, "#{inspect(type)} is neither a union nor a list type"
    end
  end

  # What a value is held as in one column: itself, or its id. `given`
  # is `nil`, or the rows of the constructors' inputs so far, each
  # value's row put with its id (`encode/2`).
  #
  # An encode sees a value many times over (a function's id in every
  # row that names the function), and a value's id and rows are the
  # same each time. Where `given` keeps a memo, a value of a union or
  # list type met before is its id, looked up: nothing is hashed, and
  # its rows, and those of every value inside it, are there already.
  defp column(term, type, context, %{memo: memo} = given)
       when is_tuple(term) or (is_list(term) and term != []) do
    key = {type, term}

    case memo do
      %{^key => id} ->
        {id, given}

      _new ->
        {id, given} = column_new(term, type, context, given)
        {id, %{given | memo: Map.put(given.memo, key, id)}}
    end
  end

  defp column(term, type, context, given), do: column_new(term, type, context, given)

  defp held_float(float, primitive, type) do
    if not Value.float?(float),
      do: raise(ArgumentError, "#{inspect(float)} is no value of #{inspect(type)}")

    Value.float(float, primitive)
  end

  defp held_integer(number, primitive, type) do
    if Value.integer_type?(primitive) and not Value.fits?(number, primitive) do
      raise ArgumentError,
            "#{number} is no value of #{inspect(type)}: it is outside the width of " <>
              "`#{primitive}`"
    end

    number
  end

  defp column_new(term, type, context, given) do
    case {Schema.kind(context.schema, type), term} do
      # A string is text (`docs/herbrand/semantics.md`, "Values"). An
      # engine holds no byte that is not UTF-8 as the byte, whatever its
      # host makes of one, so an id hashed from such a string here is the
      # id of a value no solve builds: it is refused, as the reference
      # engine refuses the row.
      {{:scalar, :symbol}, text} when is_binary(text) ->
        if not String.valid?(text) do
          raise ArgumentError,
                "#{inspect(text)} is no value of `symbol`: a string is UTF-8 text, and an " <>
                  "engine computes the id of a value from the text it holds, which is not " <>
                  "these bytes"
        end

        {text, given}

      {{:scalar, :bool}, flag} when is_boolean(flag) ->
        {flag, given}

      # An integer of its type's width: one outside it is no value of the
      # type, and its id would be the id of a number no solve holds there.
      {{:scalar, primitive}, number}
      when is_integer(number) and primitive not in [:symbol, :bool, :f32, :f64] ->
        {held_integer(number, primitive, type), given}

      # A float as its column, field or element holds it, which is what
      # an engine reads the text of a row as: the one zero, and an `f32`
      # the nearest of its width.
      {{:scalar, primitive}, float} when primitive in [:f32, :f64] ->
        {held_float(float, primitive, type), given}

      {{:list, _name, _element}, []} ->
        {0, given}

      {{:list, name, _element}, [head | tail]} ->
        [cell] = Schema.constructors(context.schema, name)
        built(cell, [head, tail], context, given)

      {{:union, name, constructors}, tuple} when is_tuple(tuple) and tuple_size(tuple) > 0 ->
        [tag | fields] = Tuple.to_list(tuple)

        case Enum.find(constructors, &(is_atom(tag) and &1.name == Atom.to_string(tag))) do
          %{fields: declared} = constructor when length(declared) == length(fields) ->
            built(constructor, fields, context, given)

          _none ->
            raise ArgumentError, "#{inspect(term)} is no value of `#{name}`"
        end

      {_kind, _term} ->
        raise ArgumentError, "#{inspect(term)} is no value of #{inspect(type)}"
    end
  end

  defp built(constructor, fields, context, given) do
    declared = Schema.columns(context.schema, constructor)

    {columns, given} =
      Enum.map_reduce(declared, given, fn %{type: type, path: path}, given ->
        column(at(fields, path, constructor, context), type, context, given)
      end)

    hashed = hash128([tag(constructor) | hashed(columns, declared, context.schema)])

    id =
      case Schema.max(context.schema, constructor.type) do
        nil ->
          identify(hashed, tagged(Schema.tag(context.schema, constructor)))

        max ->
          length = length_of(List.last(columns)) + 1
          if length > max, do: throw({:herbrand_bound, constructor.type})
          identify(hashed, length)
      end

    {id, put_given(given, constructor, [id | columns])}
  end

  @doc """
  A constructor's columns as `hash128/1` takes them: a column that holds
  an id (a union value's, a list's, or an `id128`) says so, since an id
  is hashed as one and not as the number that writes it.
  """
  @spec hashed([value()], [Schema.column()], Schema.t()) :: [hashed()]
  def hashed(columns, declared, %Schema{} = schema) do
    Enum.zip_with(columns, declared, fn column, %{type: type} ->
      if id_column?(schema, type), do: {:id, column}, else: column
    end)
  end

  @doc "Whether a column of `type` holds an id: a union value's, a list's, or an `id128`."
  @spec id_column?(Schema.t(), IR.type()) :: boolean()
  def id_column?(%Schema{} = schema, type) do
    case Schema.kind(schema, type) do
      {kind, _name, _} when kind in [:union, :list] -> true
      {:scalar, :id128} -> true
      _other -> false
    end
  end

  defp put_given(nil, _constructor, _row), do: nil

  defp put_given(%{rows: rows} = given, constructor, row) do
    %{given | rows: Map.update(rows, constructor, %{row => true}, &Map.put(&1, row, true))}
  end

  defp tagged(nil), do: nil
  defp tagged({place, width}), do: {:tag, place, width}

  @doc """
  The id a hash of a value's contents makes: the hash as it is; for a
  list of a type that bounds its length, its low byte given to the
  list's `length` (255 for any length past 254, which no list a solve
  builds has); for a value of a union type of several constructors
  (`{:tag, place, width}`, `Herbrand.Values.Schema.tag/2`), its low
  `width` bits given to the constructor's place.
  """
  @spec identify(
          non_neg_integer(),
          non_neg_integer() | nil | {:tag, non_neg_integer(), pos_integer()}
        ) :: non_neg_integer()
  def identify(hash, nil), do: hash
  def identify(hash, {:tag, place, width}), do: id_with(hash, width, place)

  def identify(hash, length) when is_integer(length) and length >= 0,
    do: id_with(hash, 8, min(length, 255))

  @doc "The constructor's place a tagged id carries in its low `width` bits."
  @spec place_of(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def place_of(id, width) when is_integer(id), do: Bitwise.band(id, Bitwise.bsl(1, width) - 1)

  @doc "The length a list's id carries, for a list of a type that bounds its length."
  @spec length_of(non_neg_integer()) :: 0..255
  def length_of(id) when is_integer(id), do: Bitwise.band(id, 255)

  # The part of a constructor's fields a column holds: a field, or a
  # component of the records on the way into it.
  defp at(fields, [index | rest], constructor, context) do
    Enum.reduce(rest, Enum.at(fields, index), fn index, record ->
      if is_tuple(record) and index < tuple_size(record) do
        elem(record, index)
      else
        raise ArgumentError,
              "#{inspect(record)} is no record of a field of `#{tag(constructor)}` " <>
                "(#{inspect(Schema.declared(context.schema))})"
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Decoding
  # ---------------------------------------------------------------------------

  @doc """
  The outputs of the program as written, from the rows a solve of the
  lowered program answered: `rows` holds every output of the lowered
  program by its relation's name, typed, and each id in a column of a
  union or list type is replaced by the value it stands for.

  Answers `{:bound, type}` when a rule of the solve would have built a
  list of `type` longer than the type's `max:`: the solve has no rows,
  as one that reaches a type's `bound:` has none
  (`Herbrand.Lowered.stop/2`).
  """
  @spec decode(%{String.t() => [[value()]]}, Boundary.t()) ::
          {:ok, %{String.t() => [[value()]]}} | {:bound, String.t()}
  def decode(rows, %Boundary{} = boundary) when is_map(rows) do
    with :ok <- refused(rows, boundary) do
      tables = tables(rows, boundary)

      {:ok,
       Map.new(boundary.outputs, fn {name, {relation, types}} ->
         # An output nothing derives is one an engine may not write.
         decoded =
           for row <- Map.get(rows, relation, []) do
             for {value, type} <- Enum.zip(row, types),
                 do: decoded(value, type, tables, boundary)
           end

         {name, Enum.sort(decoded)}
       end)}
    end
  end

  @doc """
  Whether a solve of the lowered program has an answer at all: `:ok`,
  or `{:bound, type}` as `decode/2` answers it, read from the output
  that says so and no other row. For a host that reads a solve's
  outputs one file at a time and must not hand any of them on before it
  knows.
  """
  @spec refused(%{String.t() => [[value()]]}, Boundary.t()) :: :ok | {:bound, String.t()}
  def refused(rows, %Boundary{} = boundary) when is_map(rows) do
    # Of several types the first by name is answered: the order an
    # engine wrote its rows in is its own.
    case boundary.bound && Map.get(rows, boundary.bound, []) do
      [_ | _] = reached -> {:bound, reached |> Enum.map(&hd/1) |> Enum.min()}
      _none -> :ok
    end
  end

  # ---------------------------------------------------------------------------
  # From one program to the next
  # ---------------------------------------------------------------------------

  @doc """
  What a solve of one lowered program hands a solve of another that
  reads its outputs as inputs: for each constructor the reader is given
  rows of (`given`), the output of `from` that holds that constructor's
  rows, by the reader's input's name.

      {:ok, %{"where__at__given" => "where__at"}}

  A relation of ids that `from` writes means nothing to a reader without
  the rows of the values the ids stand for. `from` writes those rows
  too, one output for each constructor its outputs' types reach, with
  the columns the reader's input has: the id, then the constructor's
  fields. An id is computed from the type's name, the constructor's and
  the contents, so the rows serve the reader as they are written, and a
  value the reader builds or is given elsewhere with the same contents
  is the same row. Where the reader is given the same constructor's
  rows from several places (the facts, two earlier programs) its input
  is all of them together.

  A constructor nothing in `from` builds has no output and is left out,
  as is one whose type no output of `from` holds: `from` hands no value
  of it.

  The two programs must declare the type alike:
  `{:error, {:declared, type}}` where the constructor's columns differ
  between the two, or its place among the type's constructors does (an
  id carries it), or the two bound the length of the list type
  differently (a bounded list's id carries its length, and a list
  within one bound may be past the other), so a row of one is no row of
  the other.
  """
  @spec handed(Boundary.t(), Boundary.t()) ::
          {:ok, %{String.t() => String.t()}} | {:error, {:declared, String.t()}}
  def handed(%Boundary{} = from, %Boundary{} = to) do
    written =
      for {_type, constructors} <- from.constructors,
          %{constructor: constructor, relation: relation} <- constructors,
          into: %{},
          do: {constructor_key(constructor), {constructor, relation}}

    Enum.reduce_while(to.given, {:ok, %{}}, fn {constructor, given}, {:ok, handed} ->
      case Map.get(written, constructor_key(constructor)) do
        nil ->
          {:cont, {:ok, handed}}

        {theirs, relation} ->
          cond do
            declared(from.schema, theirs) != declared(to.schema, constructor) ->
              {:halt, {:error, {:declared, constructor.type}}}

            relation == nil ->
              {:cont, {:ok, handed}}

            true ->
              {:cont, {:ok, Map.put(handed, given, relation)}}
          end
      end
    end)
  end

  # By the names as declared: a type's name is hashed into its values'
  # ids as it is written, so a type of another case is another type.
  defp constructor_key(%{type: type, name: name}), do: {type, name}

  # What makes a constructor's row of one program a row of another: how
  # its id says its constructor (the place among the type's, which the
  # order they are declared in gives), the bound of a list type, and
  # what each column holds. A list type that bounds its length keeps the
  # length in the id's low byte, where one that bounds none keeps the
  # hash's bits; and a list within one program's bound may be past the
  # other's, which the reader's solve does not look for in a row it is
  # handed.
  defp declared(schema, constructor) do
    {Schema.tag(schema, constructor), Schema.max(schema, constructor.type),
     column_types(schema, constructor)}
  end

  # What each column of a constructor's relation holds: a scalar's kind,
  # or the name of the union or list type whose ids it holds.
  defp column_types(schema, constructor) do
    for %{type: type} <- Schema.columns(schema, constructor) do
      case Schema.kind(schema, type) do
        {kind, name, _} when kind in [:union, :list] -> {:value, name}
        {:scalar, primitive} -> primitive
        other -> other
      end
    end
  end

  # Each type's rows by id: the constructor and the row's columns.
  defp tables(rows, boundary) do
    Map.new(boundary.constructors, fn {type, constructors} ->
      {type,
       for %{constructor: constructor, relation: relation} <- constructors,
           relation != nil,
           [id | columns] <- Map.get(rows, relation, []),
           into: %{} do
         {id, {constructor, columns}}
       end}
    end)
  end

  defp decoded(value, type, tables, boundary) do
    case Schema.kind(boundary.schema, type) do
      {:list, _name, _element} when value == 0 ->
        []

      {kind, name, _} when kind in [:union, :list] ->
        case tables[name] do
          %{^value => {constructor, held}} ->
            columns = Schema.columns(boundary.schema, constructor)

            leaves =
              for {%{type: type, path: path}, value} <- Enum.zip(columns, held), into: %{} do
                {path, decoded(value, type, tables, boundary)}
              end

            fields =
              for {{_field, type}, index} <- Enum.with_index(constructor.fields) do
                rebuilt(type, [index], leaves, boundary)
              end

            if kind == :list do
              [head, tail] = fields
              [head | tail]
            else
              List.to_tuple([String.to_atom(constructor.name) | fields])
            end

          _missing ->
            raise ArgumentError,
                  "the id #{value} of type `#{name}` has no constructor row: the lowered " <>
                    "program's outputs do not hold the value it stands for"
        end

      _plain ->
        value
    end
  end

  # A field from its columns: a record from its components'.
  defp rebuilt(type, path, leaves, boundary) do
    case Schema.kind(boundary.schema, type) do
      {:tuple, fields} ->
        fields
        |> Enum.with_index()
        |> Enum.map(fn {{_name, type}, index} ->
          rebuilt(type, path ++ [index], leaves, boundary)
        end)
        |> List.to_tuple()

      _leaf ->
        Map.fetch!(leaves, path)
    end
  end

  # ---------------------------------------------------------------------------
  # Encoding
  # ---------------------------------------------------------------------------

  @doc """
  The inputs of the lowered program, from the inputs of the program as
  written: the inverse of `decode/2`. `rows` holds input relations'
  rows by name, typed. An input with a column of a union or list type
  is answered under the lowered relation's name with each value
  replaced by its id (`id/2`), and
  each constructor the inputs' values may be built with is answered
  its input's rows (`type__constructor__given`): one row for each
  different value that stands, at any depth, in a row of those inputs.
  Any other input is answered as given.

  An input that no output depends on is not read by a solve: where it
  holds values its rows are left out, and its values are given no rows.

  Answers `{:bound, type}` for a list longer than its type's `max:`,
  which is the solve's answer for such inputs: no id says such a list's
  length. A type's `bound:` is the solve's to count, given values with
  built ones, except where the program builds no value of the type (the
  boundary's `uncounted`): its solve holds only the values given here
  and counts none, so `{:bound, type}` is answered here when the inputs
  hold more different values of the type than its limit.

  A value's id is computed once for each different value of a type the
  inputs hold, however many rows it stands in: the ids of values met
  before are kept for the length of the call. `memo: false` computes
  every id where the value stands, which answers the same and is what
  the memo is held to.

  Raises `ArgumentError` for a term that is no value of its column's
  type.
  """
  @spec encode(%{String.t() => [[value()]]}, Boundary.t(), memo: boolean()) ::
          {:ok, %{String.t() => [[value()]]}} | {:bound, String.t()}
  def encode(rows, %Boundary{} = boundary, opts \\ []) when is_map(rows) and is_list(opts) do
    context = %{schema: boundary.schema}

    inputs = Map.new(boundary.inputs, fn {name, input} -> {Herbrand.Name.key(name), input} end)
    none = Map.new(boundary.given, fn {constructor, _relation} -> {constructor, %{}} end)

    # The rows of the constructors' inputs so far, and, unless asked
    # not to, the id of each value met.
    none = if Keyword.get(opts, :memo, true), do: %{rows: none, memo: %{}}, else: %{rows: none}

    {encoded, given} =
      Enum.reduce(rows, {%{}, none}, fn {name, rows}, {encoded, given} ->
        case Map.get(inputs, Herbrand.Name.key(name)) do
          nil ->
            {Map.put(encoded, name, rows), given}

          {_relation, _types, false} ->
            {encoded, given}

          {relation, types, true} ->
            {rows, given} = Enum.map_reduce(rows, given, &encode_row(&1, types, context, &2))
            {Map.put(encoded, relation, rows), given}
        end
      end)

    with :ok <- within(given.rows, boundary.uncounted) do
      # A constructor whose rows the solve does not read has no input.
      {:ok,
       for {constructor, held} <- given.rows,
           relation = Map.get(boundary.given, constructor),
           relation != nil,
           reduce: encoded do
         encoded -> Map.put(encoded, relation, held |> Map.keys() |> Enum.sort())
       end}
    end
  catch
    {:herbrand_bound, type} -> {:bound, type}
  end

  # The given values of each type the solve does not count, held to the
  # type's bound: a row of a constructor is a value, and two
  # constructors of one type share none.
  defp within(rows, uncounted) do
    uncounted
    |> Enum.sort()
    |> Enum.find_value(:ok, fn {type, limit} ->
      held = for {%{type: ^type}, held} <- rows, reduce: 0, do: (sum -> sum + map_size(held))
      if held > limit, do: {:bound, type}
    end)
  end

  # A row with each value in a column of a union or list type as its id.
  defp encode_row(row, types, context, given) do
    row
    |> Enum.zip(types)
    |> Enum.map_reduce(given, fn {value, type}, given ->
      if Schema.holds?(context.schema, type),
        do: column(value, type, context, given),
        else: {value, given}
    end)
  end
end
