defmodule Herbrand.Values.Schema do
  @moduledoc """
  The union and list types of a program, as everything that works with
  values reads them: the checker, the reference engine, the lowering
  pass and the boundary (`Herbrand.Values`), and a host that spells or
  reads a value itself.

  A union or list type is declared at the top level and is known by its
  name: two list types of one element type are two types. An alias of
  one (`type ctx :: context`) is the same type, and resolves to it here.

  ## How a value is laid out

  An engine that holds a value as an id holds each constructor as a
  relation: the id, then the constructor's fields. A field that is a
  record is laid flat, its own fields in order, and so on inwards, so
  the relation's columns are numbers, strings, booleans and ids alone
  (`columns/2`). A list's one constructor is the cell, `cons`: the
  element (a record element's fields laid flat) and the tail. The order
  of those columns is the order an id is computed over.

  ## Stability

  Documented, not promised: the schema follows the language's types
  (`Herbrand.Values`, "Stability").
  """

  import Herbrand.Name, only: [key: 1]

  alias Herbrand.IR

  @typedoc "A constructor: its type's name, its own name, and its fields in order."
  @type constructor :: %{
          type: String.t(),
          name: String.t(),
          fields: [{String.t(), IR.type()}]
        }

  @typedoc """
  What a type is, with every alias followed: a union or a list by its
  declared name, a record by its fields, or a primitive (a subtype of a
  primitive is that primitive here).
  """
  @type kind ::
          {:union, String.t(), [constructor()]}
          | {:list, String.t(), IR.type()}
          | {:tuple, [{String.t(), IR.type()}]}
          | {:scalar, IR.primitive()}
          | :unknown

  @typedoc """
  One column of a constructor's relation: its name, the type of what it
  holds (never a record), and where in the constructor's fields it is
  found: the field's index, then the index into each record on the way
  down.
  """
  @type column :: %{name: String.t(), type: IR.type(), path: [non_neg_integer(), ...]}

  @enforce_keys [:types, :constructors]
  defstruct [:types, :constructors]

  @type t :: %__MODULE__{
          types: %{String.t() => IR.TypeDecl.t()},
          constructors: %{String.t() => [constructor(), ...]}
        }

  @cell "cons"

  @doc "The name of a list type's one constructor, the cell."
  @spec cell() :: String.t()
  def cell, do: @cell

  @doc """
  The schema of a program whose components are instantiated, or of its
  type declarations. Names are matched without regard to case; of two
  declarations of one name, or two constructors of one name in one
  union, the first stands (`Herbrand.Check` refuses the program). Two
  unions may each declare a constructor of one name: a term is of the
  union its place asks for (`Herbrand.Values.Resolve`).
  """
  @spec new(IR.Program.t() | [IR.TypeDecl.t()]) :: t()
  def new(%IR.Program{statements: statements}),
    do: new(for(%IR.TypeDecl{} = decl <- statements, do: decl))

  def new(decls) when is_list(decls) do
    types =
      Enum.reduce(decls, %{}, fn %IR.TypeDecl{name: name} = decl, types ->
        Map.put_new(types, key(name), decl)
      end)

    constructors =
      for %IR.TypeDecl{name: type, kind: :alias, type: {:union, constructors}} <- decls,
          {name, fields} <- constructors,
          # A type declared twice is its first declaration.
          types[key(type)].type == {:union, constructors},
          reduce: %{} do
        acc ->
          Map.update(acc, key(name), [%{type: type, name: name, fields: fields}], fn declared ->
            if Enum.any?(declared, &(key(&1.type) == key(type))),
              do: declared,
              else: declared ++ [%{type: type, name: name, fields: fields}]
          end)
      end

    %__MODULE__{types: types, constructors: constructors}
  end

  @doc "Whether the program declares a union or a list type."
  @spec any?(t()) :: boolean()
  def any?(%__MODULE__{types: types}),
    do: Enum.any?(types, fn {_key, decl} -> declares?(decl) end)

  @doc "Whether a declaration is of a union or a list type."
  @spec declares?(IR.TypeDecl.t()) :: boolean()
  def declares?(%IR.TypeDecl{kind: :alias, type: {:union, _}}), do: true
  def declares?(%IR.TypeDecl{kind: :alias, type: {:list, _, _}}), do: true
  def declares?(%IR.TypeDecl{}), do: false

  @doc "The union and list types declared, by their names as declared, in order of name."
  @spec declared(t()) :: [String.t()]
  def declared(%__MODULE__{types: types}) do
    for {_key, %IR.TypeDecl{name: name} = decl} <- Enum.sort(types), declares?(decl), do: name
  end

  @doc "What a type is (`t:kind/0`)."
  @spec kind(t(), IR.column_type()) :: kind()
  def kind(schema, type), do: kind(schema, type, [])

  defp kind(schema, {lattice, type}, seen) when lattice in [:min, :max, :witness],
    do: kind(schema, type, seen)

  defp kind(_schema, {:tuple, fields}, _seen), do: {:tuple, fields}

  defp kind(schema, {:named, name}, seen) do
    key = key(name)

    case schema.types do
      %{^key => %IR.TypeDecl{name: declared, kind: :alias, type: {:union, constructors}}} ->
        {:union, declared,
         for({name, fields} <- constructors, do: %{type: declared, name: name, fields: fields})}

      %{^key => %IR.TypeDecl{name: declared, kind: :alias, type: {:list, element, _max}}} ->
        {:list, declared, element}

      %{^key => %IR.TypeDecl{type: type}} ->
        if key in seen, do: :unknown, else: kind(schema, type, [key | seen])

      _undeclared ->
        :unknown
    end
  end

  # A union or a list written in place has no name to be known by.
  defp kind(_schema, {:union, _constructors}, _seen), do: :unknown
  defp kind(_schema, {:list, _element, _max}, _seen), do: :unknown
  defp kind(_schema, primitive, _seen) when is_atom(primitive), do: {:scalar, primitive}

  @doc "Whether a type is a nominal subtype: a name for a string or a number that is a type of its own."
  @spec subtype?(t(), IR.column_type()) :: boolean()
  def subtype?(%__MODULE__{types: types}, {:named, name}),
    do: match?(%{kind: :subtype}, types[key(name)])

  def subtype?(_schema, _type), do: false

  @doc "The declared name of the union or list type a type is, or `nil` for any other."
  @spec value(t(), IR.column_type()) :: String.t() | nil
  def value(schema, type) do
    case kind(schema, type) do
      {:union, name, _constructors} -> name
      {:list, name, _element} -> name
      _other -> nil
    end
  end

  @doc "Whether a type is a union or a list, or a record that holds one at any depth."
  @spec holds?(t(), IR.column_type()) :: boolean()
  def holds?(schema, type) do
    case kind(schema, type) do
      {:union, _name, _constructors} -> true
      {:list, _name, _element} -> true
      {:tuple, fields} -> Enum.any?(fields, fn {_name, type} -> holds?(schema, type) end)
      _other -> false
    end
  end

  @doc """
  The greatest length of a list of this type, by its name, or `nil` for
  a list type that bounds none and for any other type.
  """
  @spec max(t(), String.t()) :: integer() | nil
  def max(%__MODULE__{types: types} = schema, name) do
    with declared when is_binary(declared) <- value(schema, {:named, name}),
         %IR.TypeDecl{type: {:list, _element, max}} <- Map.get(types, key(declared)) do
      max
    else
      _other -> nil
    end
  end

  @doc """
  How many distinct values of a union or list type a solve may build,
  by the type's name, or `nil` for a type that limits none and for any
  other type.
  """
  @spec bound(t(), String.t()) :: integer() | nil
  def bound(%__MODULE__{types: types} = schema, name) do
    with declared when is_binary(declared) <- value(schema, {:named, name}),
         %IR.TypeDecl{bound: limit} = decl <- Map.get(types, key(declared)),
         true <- declares?(decl) do
      limit
    else
      _other -> nil
    end
  end

  @doc """
  The constructor a term names. A term that says its union
  (`Herbrand.Values.Resolve` writes it where two unions declare the
  name) is that union's; any other is the constructor of the one union
  that declares the name. `:error` for a name no union declares, for a
  union that does not declare it, and for a name several unions declare
  that the term does not say the union of.
  """
  @spec constructor(t(), IR.Construct.t() | String.t()) :: {:ok, constructor()} | :error
  def constructor(%__MODULE__{} = schema, %IR.Construct{constructor: name, type: type}),
    do: constructor(schema, name, type)

  def constructor(%__MODULE__{} = schema, name) when is_binary(name),
    do: constructor(schema, name, nil)

  @doc "The constructor of this name of a union, by the union's name, or of the one union that declares it (`nil`)."
  @spec constructor(t(), String.t(), String.t() | nil) :: {:ok, constructor()} | :error
  def constructor(%__MODULE__{constructors: constructors}, name, nil) do
    case constructors do
      %{^name => [only]} -> {:ok, only}
      _none_or_several -> lowered(constructors, name)
    end
  end

  def constructor(%__MODULE__{} = schema, name, type) when is_binary(type) do
    with declared when is_binary(declared) <- value(schema, {:named, type}),
         %{} = found <-
           Enum.find(declaring(schema, name), &(key(&1.type) == key(declared))) do
      {:ok, found}
    else
      _other -> :error
    end
  end

  defp lowered(constructors, name) do
    case Map.get(constructors, key(name)) do
      [only] -> {:ok, only}
      _none_or_several -> :error
    end
  end

  @doc "The constructors of this name, one for each union that declares it, in the order the unions are declared."
  @spec declaring(t(), String.t()) :: [constructor()]
  def declaring(%__MODULE__{constructors: constructors}, name),
    do: Map.get(constructors, key(name), [])

  @doc "Whether two unions declare a constructor of one name."
  @spec shared?(t()) :: boolean()
  def shared?(%__MODULE__{constructors: constructors}),
    do: Enum.any?(constructors, fn {_key, declared} -> match?([_, _ | _], declared) end)

  @doc """
  The constructors of a union or list type, by its name: a union's as
  declared, a list's one cell (`head`, then `tail`). None for any other
  type.
  """
  @spec constructors(t(), String.t()) :: [constructor()]
  def constructors(schema, name) do
    case kind(schema, {:named, name}) do
      {:union, _name, constructors} ->
        constructors

      {:list, declared, element} ->
        [
          %{
            type: declared,
            name: @cell,
            fields: [{"head", element}, {"tail", {:named, declared}}]
          }
        ]

      _other ->
        []
    end
  end

  @doc """
  What a value's id says of its constructor: the constructor's place
  among its type's, as declared and counted from 0, and how many of the
  id's low bits hold it (enough to tell the type's constructors apart).
  `nil` for a constructor that is its type's only one, a list's cell
  among them: such an id says nothing a reader does not know.
  """
  @spec tag(t(), constructor()) :: {non_neg_integer(), pos_integer()} | nil
  def tag(schema, %{type: type, name: name}) do
    case constructors(schema, type) do
      [_only] ->
        nil

      several ->
        index = Enum.find_index(several, &(key(&1.name) == key(name)))
        {index, width(length(several))}
    end
  end

  # The bits that tell `count` constructors apart.
  defp width(count) when count > 1 do
    Enum.find(1..64, &(Bitwise.bsl(1, &1) >= count))
  end

  @doc """
  The columns of a constructor's relation after its id: its fields in
  order, each record laid flat (see the module's documentation). A
  cell's element that is a record gives its fields their own names; any
  other record's are named for the field and theirs. A name met twice
  is numbered.
  """
  @spec columns(t(), constructor()) :: [column()]
  def columns(schema, %{name: name, fields: fields}) do
    fields
    |> Enum.with_index()
    |> Enum.flat_map(fn {{field, type}, index} ->
      prefix = if name == @cell and field == "head", do: nil, else: field
      leaves(schema, type, prefix, [index])
    end)
    |> distinct()
  end

  defp leaves(schema, type, prefix, path) do
    case kind(schema, type) do
      {:tuple, fields} ->
        fields
        |> Enum.with_index()
        |> Enum.flat_map(fn {{field, type}, index} ->
          name = if prefix, do: prefix <> "__" <> field, else: field
          leaves(schema, type, name, path ++ [index])
        end)

      _leaf ->
        [%{name: prefix || "head", type: type, path: path}]
    end
  end

  defp distinct(columns) do
    {columns, _taken} =
      Enum.map_reduce(columns, %{"id" => true}, fn column, taken ->
        name =
          Stream.iterate(1, &(&1 + 1))
          |> Stream.map(fn
            1 -> column.name
            n -> "#{column.name}_#{n}"
          end)
          |> Enum.find(&(not is_map_key(taken, Herbrand.Name.key(&1))))

        {%{column | name: name}, Map.put(taken, Herbrand.Name.key(name), true)}
      end)

    columns
  end

  @doc """
  The union and list types a type holds, itself included, through
  fields, elements and records, each once, by name, in the order they
  are first met.
  """
  @spec reached(t(), IR.column_type()) :: [String.t()]
  def reached(schema, type), do: schema |> reach([type], []) |> Enum.reverse()

  defp reach(_schema, [], found), do: found

  defp reach(schema, [type | rest], found) do
    case kind(schema, type) do
      {:tuple, fields} ->
        reach(schema, Enum.map(fields, &elem(&1, 1)) ++ rest, found)

      {kind, name, _} when kind in [:union, :list] ->
        if name in found do
          reach(schema, rest, found)
        else
          inner = for %{fields: fields} <- constructors(schema, name), {_f, t} <- fields, do: t
          reach(schema, inner ++ rest, [name | found])
        end

      _scalar ->
        reach(schema, rest, found)
    end
  end
end
