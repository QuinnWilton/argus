defmodule Herbrand.Values.Type do
  @moduledoc """
  A type of a program made ready to compute ids of its values
  (`Herbrand.Values.type/3`): the type, the program's schema, and how
  ids are computed (`t:Herbrand.Values.id_option/0`).

  Documented, not promised, as `Herbrand.Values` is.
  """

  @enforce_keys [:type, :schema]
  defstruct [:type, :schema, salt: 0, bits: 64]

  @type t :: %__MODULE__{
          type: Herbrand.IR.type(),
          schema: Herbrand.Values.Schema.t(),
          salt: non_neg_integer(),
          bits: 1..64
        }
end

defmodule Herbrand.Values.Boundary do
  @moduledoc """
  What stands between a program with union and list values and an
  engine that holds each value as an id
  (`Herbrand.Pass.lower/3`, in its `Herbrand.Lowered`): which relations of the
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
    * `collision` — the lowered output that holds the name of a type in
      which two values were given one id, or `nil` for a program that
      holds no constructor's rows to one for each id itself (it builds
      no value, and its given ones are checked ahead of it);
    * `bound` — the lowered output that holds the name of a list type a
      rule would have built a list of past its `max:`, or `nil` when the
      program builds no list of a bounded type;
    * `limited` — for each relation of the lowered program that is held
      to a type's `limit:` (it counts the type's values), by its name,
      the type: an engine that stops at one names the relation, and the
      stop is the type's (`Herbrand.Lowered.stop/2`);
    * `uncounted` — for a program lowered to take its given values as
      checked, each type with a `limit:` that an input's values may be
      of and the program builds no value of, with the limit: every value
      of it the solve holds is a given one, the solve counts none, and
      whoever gives the rows answers for their number
      (`Herbrand.Values.encode/2` does);
    * `inputs` — for each input of the program as written that has a
      column of a union or list type, by its relation's name, the
      lowered relation that holds its rows, the type of each column, and
      whether any output depends on it;
    * `given` — for each constructor the inputs' values may be built
      with, the lowered input that is given its rows
      (`Herbrand.Values.encode/2`);
    * `salt`, `bits` — how the lowered program computes ids
      (`t:Herbrand.Values.id_option/0`), which is how a given value's id
      is computed too;
    * `checked` — whether the program was lowered to take its given
      values as checked (`t:Herbrand.Values.given_option/0`): `given`
      then names only the constructors whose rows the solve reads, and
      whoever gives the rows answers for two given values under one id
      (`Herbrand.Values.encode/2` does);
    * `schema` — the program's types.

  ## Stability

  Documented, not promised: its fields are what the constructor pass
  makes. While Herbrand is 0.x a minor release may change it; a caller
  pins `~> 0.1.0` (see `Herbrand`, "What is promised").
  """

  @enforce_keys [:schema, :outputs, :constructors, :collision]
  defstruct [
    :schema,
    :outputs,
    :constructors,
    :collision,
    bound: nil,
    limited: %{},
    uncounted: %{},
    inputs: %{},
    given: %{},
    salt: 0,
    bits: 64,
    checked: false
  ]

  @type t :: %__MODULE__{
          schema: Herbrand.Values.Schema.t(),
          inputs: %{String.t() => {String.t(), [Herbrand.IR.type()], boolean()}},
          given: %{Herbrand.Values.Schema.constructor() => String.t()},
          salt: non_neg_integer(),
          bits: 1..64,
          outputs: %{String.t() => {String.t(), [Herbrand.IR.type()]}},
          constructors: %{
            String.t() => [
              %{constructor: Herbrand.Values.Schema.constructor(), relation: String.t() | nil}
            ]
          },
          collision: String.t() | nil,
          bound: String.t() | nil,
          limited: %{String.t() => String.t()},
          uncounted: %{String.t() => non_neg_integer()},
          checked: boolean()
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

  FlowLog holds a value as a 64-bit id computed from its contents
  (`Herbrand.Pass.Constructors`). `id/2` computes the same id here:

      id = hash(salt?, tag, columns...)

  where `hash/1` is FlowLog's `hash`; `tag` is `"Type.constructor"` for
  a union value and `"Type"` for a list cell, the type named as it is
  declared; the columns are the constructor's fields in order, a field
  that is itself a union value or a list by its id, and a record by its
  fields in order (`Herbrand.Values.Schema.columns/2`). The empty list
  of every list type is the id 0. The salt is left out when it is 0.

  A value of a union type with more than one constructor carries its
  constructor in its id's low bits: the constructor's place among its
  type's as declared, counted from 0, in as many bits as tell them
  apart (`Herbrand.Values.Schema.tag/2`), with the hash's bits above
  them:

      id = (hash(salt?, tag, columns...) band mask) bor place

  So what constructor a value is of is read from its id with no
  relation (`Herbrand.Pass.Constructors`, "Held apart"), and two values
  of two constructors never share an id.

  A list of a type that bounds its length (`max:`) carries its length in
  its id's low byte, so that a rule can tell how long a list it is about
  to build would be from its tail's id alone, with no relation read:

      id = (hash(salt?, tag, columns...) band 0xFFFFFFFFFFFFFF00) bor length

  The length of a list is at most its bound, which is at most 254, and
  the empty list's id, 0, says its length too. Lists of two lengths
  never share an id, and two of one length share one as two values of
  56-bit ids do.

  Two different values of one constructor may share an id. A solve that
  builds both, or is given them, answers so (`decode/2` answers
  `{:collision, type}`), and the program is lowered again with another
  salt, which gives every value another id.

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
  values of a type than its `limit:`, answers `{:bound, type}` and no
  rows (`docs/herbrand/semantics.md`, "Bounds"). The lowered program
  says the first in an output of its own, which `decode/2` reads, and
  the second by stopping at a limit on a relation that counts the
  type's values, which `Herbrand.Lowered.stop/2` reads back as the
  type. A solve in which two values share an id answers the collision
  and never a bound: an engine's stop is read so by
  `Herbrand.FlowLog.answer/2`, from the collisions the engine wrote as
  it stopped.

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

  @cell Schema.cell()

  @typedoc "A value as Elixir holds it (see the module's documentation)."
  @type value :: integer() | String.t() | boolean() | tuple() | [value()]

  @typedoc """
  How ids are computed:

    * `:salt` — a number hashed before each value's own contents
      (default 0, which is left out);
    * `:bits` — how many of an id's low bits are kept (default 64, all
      of them). Fewer make two values share an id often, which is what
      a test of collisions needs and nothing else does.
  """
  @type id_option :: {:salt, non_neg_integer()} | {:bits, 1..64}

  @typedoc """
  Who answers for two *given* values under one id:

    * `given: :unchecked` (the default) — the solve: it reads every
      constructor's given rows and holds them, with the rows it builds,
      to one row for each id;
    * `given: :checked` — whoever gives the rows, ahead of the solve.
      The lowered program then reads a constructor's given rows only
      where it needs the rows themselves, and holds to one row for each
      id only the constructors it builds values of
      (`Herbrand.Pass.Constructors`, "Given values checked ahead of the
      solve"). `encode/2` checks the values it encodes for such a
      program and answers `{:collision, type}` itself. A caller that
      writes the given rows another way checks them with `collided/2`,
      or hands on rows that a solve has held to one for each id (a
      solve of a program that had them all and answered no collision).
  """
  @type given_option :: {:given, :checked | :unchecked}

  # ---------------------------------------------------------------------------
  # FlowLog's hash
  # ---------------------------------------------------------------------------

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
  @spec hash([
          integer() | String.t() | boolean() | float() | :infinity | :neg_infinity | :nan,
          ...
        ]) ::
          non_neg_integer()
  def hash([_ | _] = values) do
    <<id::unsigned-big-64, _rest::binary>> = :crypto.hash(:sha256, Enum.map(values, &encode/1))
    id
  end

  defp encode(value) when is_float(value) or value in [:infinity, :neg_infinity, :nan],
    do: [?f, <<Value.float_bits(value)::unsigned-big-64>>]

  defp encode(value) when is_boolean(value), do: [?b, if(value, do: 1, else: 0)]
  defp encode(value) when is_integer(value), do: [?i, <<value::signed-big-128>>]
  defp encode(value) when is_binary(value), do: [?s, <<byte_size(value)::unsigned-big-64>>, value]

  @doc """
  The words an id is computed from before its columns: the salt, unless
  it is 0, and the tag of the constructor.
  """
  @spec prefix(Schema.constructor(), non_neg_integer()) :: [integer() | String.t(), ...]
  def prefix(constructor, salt) do
    tag = tag(constructor)
    if salt == 0, do: [tag], else: [salt, tag]
  end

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
  @spec type(IR.Program.t() | Schema.t(), String.t() | IR.type(), [id_option()]) :: Type.t()
  def type(program, type, opts \\ [])
  def type(%IR.Program{} = program, type, opts), do: type(Schema.new(program), type, opts)

  def type(%Schema{} = schema, name, opts) when is_binary(name),
    do: type(schema, {:named, name}, opts)

  def type(%Schema{} = schema, type, opts) do
    if Schema.kind(schema, type) == :unknown do
      raise ArgumentError, "the program declares no type #{inspect(type)}"
    end

    {salt, bits} = id_options!(opts)
    %Type{type: type, schema: schema, salt: salt, bits: bits}
  end

  # How ids are computed, as `opts` say (`t:id_option/0`): the salt and
  # the bits kept. Whoever reads the options reads them here, so a value
  # an option does not take is refused before any id is computed with it:
  # no 64-bit engine reads the mask of more bits, and none is kept by 0.
  @doc false
  @spec id_options!(keyword()) :: {salt :: non_neg_integer(), bits :: 1..64}
  def id_options!(opts) when is_list(opts) do
    salt = Keyword.get(opts, :salt, 0)
    bits = Keyword.get(opts, :bits, 64)

    if not (is_integer(salt) and salt >= 0) do
      raise ArgumentError, "`salt:` is a number that is not negative, not #{inspect(salt)}"
    end

    if not (is_integer(bits) and bits in 1..64) do
      raise ArgumentError, "`bits:` is a number from 1 to 64, not #{inspect(bits)}"
    end

    {salt, bits}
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

      {{:scalar, primitive}, number}
      when is_integer(number) and primitive not in [:symbol, :bool, :f32, :f64] ->
        {number, given}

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
    {columns, given} =
      context.schema
      |> Schema.columns(constructor)
      |> Enum.map_reduce(given, fn %{type: type, path: path}, given ->
        column(at(fields, path, constructor, context), type, context, given)
      end)

    hashed = hash(prefix(constructor, context.salt) ++ columns)

    id =
      case Schema.max(context.schema, constructor.type) do
        nil ->
          identify(hashed, context.bits, tagged(Schema.tag(context.schema, constructor)))

        max ->
          length = length_of(List.last(columns)) + 1
          if length > max, do: throw({:herbrand_bound, constructor.type})
          identify(hashed, context.bits, length)
      end

    {id, put_given(given, constructor, [id | columns])}
  end

  defp put_given(nil, _constructor, _row), do: nil

  defp put_given(%{rows: rows} = given, constructor, row) do
    %{given | rows: Map.update(rows, constructor, %{row => true}, &Map.put(&1, row, true))}
  end

  defp tagged(nil), do: nil
  defp tagged({place, width}), do: {:tag, place, width}

  @doc """
  The id a hash of a value's contents makes: the hash held to its low
  `bits` bits; for a list of a type that bounds its length, its low
  byte given to the list's `length` (255 for any length past 254, which
  no list a solve builds has); for a value of a union type of several
  constructors (`{:tag, place, width}`, `Herbrand.Values.Schema.tag/2`),
  its low `width` bits given to the constructor's place, and `bits`
  bits of the hash kept above them (`tag_mask/2`).
  """
  @spec identify(
          non_neg_integer(),
          1..64,
          non_neg_integer() | nil | {:tag, non_neg_integer(), pos_integer()}
        ) :: non_neg_integer()
  def identify(hash, bits, nil), do: truncate(hash, bits)

  def identify(hash, bits, {:tag, place, width}),
    do: Bitwise.bor(Bitwise.band(hash, tag_mask(bits, width)), place)

  def identify(hash, bits, length) when is_integer(length) and length >= 0,
    do: Bitwise.bor(Bitwise.band(truncate(hash, bits), length_mask()), min(length, 255))

  @doc """
  The bits of a tagged id that are its hash's: `bits` of them above the
  `width` that hold the constructor's place, or as many as 64 bits
  leave room for.
  """
  @spec tag_mask(1..64, pos_integer()) :: non_neg_integer()
  def tag_mask(bits, width) when bits in 1..64 and width in 1..63 do
    kept = min(bits, 64 - width)
    Bitwise.bsl(Bitwise.bsl(1, kept) - 1, width)
  end

  @doc "The constructor's place a tagged id carries in its low `width` bits."
  @spec place_of(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def place_of(id, width) when is_integer(id), do: Bitwise.band(id, Bitwise.bsl(1, width) - 1)

  @doc "The length a list's id carries, for a list of a type that bounds its length."
  @spec length_of(non_neg_integer()) :: 0..255
  def length_of(id) when is_integer(id), do: Bitwise.band(id, 255)

  @doc "The bits of a bounded list's id that are its hash's: all but the low byte."
  @spec length_mask() :: non_neg_integer()
  def length_mask, do: 0xFFFFFFFFFFFFFF00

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

  @doc "An id held to its low `bits` bits (`t:id_option/0`)."
  @spec truncate(non_neg_integer(), 1..64) :: non_neg_integer()
  def truncate(id, 64), do: id
  def truncate(id, bits) when bits in 1..63, do: Bitwise.band(id, Bitwise.bsl(1, bits) - 1)

  # ---------------------------------------------------------------------------
  # Decoding
  # ---------------------------------------------------------------------------

  @doc """
  The outputs of the program as written, from the rows a solve of the
  lowered program answered: `rows` holds every output of the lowered
  program by its relation's name, typed, and each id in a column of a
  union or list type is replaced by the value it stands for.

  Answers `{:collision, type}` when the solve found two values of
  `type` under one id: no row of such a solve means anything. Answers
  `{:bound, type}` when a rule of the solve would have built a list of
  `type` longer than the type's `max:`: the solve has no rows, as one
  that reaches a type's `limit:` has none (`Herbrand.Lowered.stop/2`).
  """
  @spec decode(%{String.t() => [[value()]]}, Boundary.t()) ::
          {:ok, %{String.t() => [[value()]]}}
          | {:collision, String.t()}
          | {:bound, String.t()}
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
  or `{:collision, type}` or `{:bound, type}` as `decode/2` answers
  them, read from the two outputs that say so and no other row. For a
  host that reads a solve's outputs one file at a time and must not
  hand any of them on before it knows.
  """
  @spec refused(%{String.t() => [[value()]]}, Boundary.t()) ::
          :ok | {:collision, String.t()} | {:bound, String.t()}
  def refused(rows, %Boundary{} = boundary) when is_map(rows) do
    collided = boundary.collision && Map.get(rows, boundary.collision, [])
    reached = boundary.bound && Map.get(rows, boundary.bound, [])

    # Of several types the first by name is answered, as `collided/1`
    # answers it: the order an engine wrote its rows in is its own.
    case {first_type(collided), first_type(reached)} do
      {type, _reached} when is_binary(type) -> {:collision, type}
      {nil, type} when is_binary(type) -> {:bound, type}
      {nil, nil} -> :ok
    end
  end

  defp first_type(nil), do: nil
  defp first_type([]), do: nil
  defp first_type(rows), do: rows |> Enum.map(&hd/1) |> Enum.min()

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

  The two programs must compute ids alike and declare the type alike:

    * `{:error, {:ids, from, to}}` — they were lowered with another
      salt or another number of bits (`t:id_option/0`), each given as
      `{salt, bits}`: an id of one is no id of the other;
    * `{:error, {:declared, type}}` — the constructor's columns differ
      between the two, or its place among the type's constructors does
      (an id carries it), or the two bound the length of the list type
      differently (a bounded list's id carries its length, and a list
      within one bound may be past the other), so a row of one is no
      row of the other.
  """
  @spec handed(Boundary.t(), Boundary.t()) ::
          {:ok, %{String.t() => String.t()}}
          | {:error,
             {:ids, {non_neg_integer(), 1..64}, {non_neg_integer(), 1..64}}
             | {:declared, String.t()}}
  def handed(%Boundary{} = from, %Boundary{} = to) do
    if {from.salt, from.bits} == {to.salt, to.bits} do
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
    else
      {:error, {:ids, {from.salt, from.bits}, {to.salt, to.bits}}}
    end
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
  replaced by its id (`id/2`, with the boundary's salt and bits), and
  each constructor the inputs' values may be built with is answered
  its input's rows (`type__constructor__given`): one row for each
  different value that stands, at any depth, in a row of those inputs.
  Any other input is answered as given.

  An input that no output depends on is not read by a solve: where it
  holds values its rows are left out, and its values are given no rows.

  Two given values that share an id are two rows here, as they are two
  rows a solve builds, and the solve answers the collision
  (`decode/2`). For a program lowered to take its given values as
  checked (`t:given_option/0`) the solve does not look, so the answer
  is given here: `{:collision, type}` when two values the inputs hold,
  at any depth, share an id, whether or not the solve reads their
  constructor's rows. Answers `{:bound, type}` for a list longer than its
  type's `max:`, which is the solve's answer for such inputs: no id
  says such a list's length. A type's `limit:` is left to the solve,
  which counts given values with built ones, except where a program
  lowered to take its given values as checked builds no value of the
  type (the boundary's `uncounted`): its solve holds only the values
  given here and counts none, so `{:bound, type}` is answered here when
  the inputs hold more different values of the type than its limit. A
  collision is answered before a bound, as a solve answers them.

  A value's id is computed once for each different value of a type the
  inputs hold, however many rows it stands in: the ids of values met
  before are kept for the length of the call. `memo: false` computes
  every id where the value stands, which answers the same and is what
  the memo is held to.

  Raises `ArgumentError` for a term that is no value of its column's
  type.
  """
  @spec encode(%{String.t() => [[value()]]}, Boundary.t(), memo: boolean()) ::
          {:ok, %{String.t() => [[value()]]}} | {:bound, String.t()} | {:collision, String.t()}
  def encode(rows, %Boundary{} = boundary, opts \\ []) when is_map(rows) and is_list(opts) do
    context = %{schema: boundary.schema, salt: boundary.salt, bits: boundary.bits}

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

    collided = if boundary.checked, do: collided(given.rows), else: :ok

    with :ok <- collided,
         :ok <- within(given.rows, boundary.uncounted) do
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

  @doc """
  Whether given rows hold two values of one type under one id: `:ok`, or
  `{:collision, type}` for the first such type by name. `rows` holds
  each constructor's given rows (the id, then its columns), by
  constructor: every one the giver holds, not only those a program
  reads. Two rows of one constructor under one id are two values, and
  so is a list's cell under the empty list's id, 0.

  What a caller that gives a program lowered with `given: :checked` its
  rows runs over them, where `encode/2` did not make them
  (`t:given_option/0`).
  """
  @spec collided(%{Schema.constructor() => [[value()]] | %{[value()] => true}}) ::
          :ok | {:collision, String.t()}
  def collided(rows) when is_map(rows) do
    rows
    |> Enum.sort_by(fn {constructor, _rows} -> {constructor.type, constructor.name} end)
    |> Enum.find_value(:ok, fn {constructor, rows} ->
      rows = if is_map(rows), do: Map.keys(rows), else: rows

      shared? =
        Enum.reduce_while(rows, %{}, fn [id | _columns] = row, seen ->
          case seen do
            %{^id => ^row} -> {:cont, seen}
            %{^id => _other} -> {:halt, true}
            _new when id == 0 and constructor.name == @cell -> {:halt, true}
            _new -> {:cont, Map.put(seen, id, row)}
          end
        end)

      if shared? == true, do: {:collision, constructor.type}
    end)
  end

  # The given values of each type the solve does not count, held to the
  # type's limit: a row of a constructor is a value, and two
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

  # ---------------------------------------------------------------------------
  # Soufflé's spelling
  # ---------------------------------------------------------------------------

  @doc ~S"""
  A value as Soufflé prints it in an output: `$Called(s, $Canonical(f))`
  for a union value, the constructor named in camel case; `nil` for the
  empty list and `[head, tail]` for a cell, a record element's fields
  laid in the cell (`[size, name, tail]`); `[a, b]` for a record; a
  string bare and a number in decimal.
  """
  @spec souffle(value()) :: String.t()
  def souffle([]), do: "nil"

  def souffle([head | tail]) when is_tuple(head) and not is_atom(elem(head, 0)),
    do: "[" <> Enum.map_join(Tuple.to_list(head) ++ [tail], ", ", &souffle/1) <> "]"

  def souffle([head | tail]), do: "[" <> souffle(head) <> ", " <> souffle(tail) <> "]"
  def souffle(value) when is_binary(value), do: value
  def souffle(value) when is_integer(value), do: Integer.to_string(value)
  def souffle(value) when is_boolean(value), do: Atom.to_string(value)

  def souffle(value) when is_tuple(value) do
    case Tuple.to_list(value) do
      [tag] when is_atom(tag) and not is_boolean(tag) ->
        "$" <> Macro.camelize(Atom.to_string(tag))

      [tag | fields] when is_atom(tag) and not is_boolean(tag) ->
        "$" <>
          Macro.camelize(Atom.to_string(tag)) <>
          "(" <> Enum.map_join(fields, ", ", &souffle/1) <> ")"

      fields ->
        "[" <> Enum.map_join(fields, ", ", &souffle/1) <> "]"
    end
  end

  @doc ~S"""
  A value of `type` as Soufflé prints it, read by the program's own
  declarations. `souffle/1` reads a value alone, and a value alone does
  not say two things Soufflé's text does:

    * whether a list's cell holds its element's fields or the element.
      A list whose element is a record written in the list's
      declaration, `list(record(size: size, name: symbol))`, is
      Soufflé's `[size: Size, name: symbol, rest: Axes]`, and prints a
      cell as `[size, name, rest]`. A list of a record type that has a
      name, `list(tensor)`, is Soufflé's `[tensor: Tensor, rest:
      Tensors]`, and prints a cell as `[[vectorized, axes], rest]`.
      `souffle/1` prints both the first way;
    * what Soufflé calls a constructor that a rule module had to name
      otherwise (`:plain_number` for `$Number`, since no constructor
      takes a primitive type's name). `names` gives those, by the
      constructor's name here; any other is its name in camel case.
  """
  @spec souffle(value(), IR.type(), Schema.t(), %{optional(String.t()) => String.t()}) ::
          String.t()
  def souffle(value, type, %Schema{} = schema, names \\ %{}) do
    case Schema.kind(schema, type) do
      {:union, _name, constructors} ->
        [tag | fields] = Tuple.to_list(value)
        tag = Atom.to_string(tag)
        %{fields: declared} = Enum.find(constructors, &(Herbrand.Name.key(&1.name) == tag))
        spelled = "$" <> Map.get_lazy(names, tag, fn -> Macro.camelize(tag) end)

        case fields do
          [] -> spelled
          fields -> spelled <> "(" <> souffle_fields(fields, declared, schema, names) <> ")"
        end

      {:list, _name, _element} when value == [] ->
        "nil"

      {:list, _name, element} ->
        [head | tail] = value

        cell =
          case element do
            {:tuple, declared} -> souffle_fields(Tuple.to_list(head), declared, schema, names)
            named -> souffle(head, named, schema, names)
          end

        "[" <> cell <> ", " <> souffle(tail, type, schema, names) <> "]"

      {:tuple, declared} ->
        "[" <> souffle_fields(Tuple.to_list(value), declared, schema, names) <> "]"

      {:scalar, _primitive} ->
        souffle(value)
    end
  end

  defp souffle_fields(values, declared, schema, names) do
    values
    |> Enum.zip(declared)
    |> Enum.map_join(", ", fn {value, {_field, type}} -> souffle(value, type, schema, names) end)
  end
end
