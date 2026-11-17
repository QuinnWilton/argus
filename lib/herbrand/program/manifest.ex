defmodule Herbrand.Program.Manifest do
  @moduledoc """
  What a solve of a program reads, writes and keeps, as FlowLog resolves
  it.

    * `inputs` — the `.input` relations some output depends on, each with
      the file it is read from and its columns' types. An input nothing
      reaches is not here: FlowLog prunes it before planning.
    * `outputs` — the `.output` relations, each with the file it is
      written to and its columns' types.
    * `limits` — the relations held to a number of rows (`.limitsize`).
    * `relations` — every relation the solve keeps, component instances'
      included (`instance.relation`), with its columns' names and types.

  A relation is kept when an output depends on it, through any atom of a
  rule's body, negated and aggregated ones included. One thing FlowLog
  does that this does not: it evaluates comparisons of constants, and a
  rule with one that is false derives nothing and demands nothing. Such
  a rule counts here as any other, so an input reached only through it
  is listed where FlowLog would prune it.

  Each list is in FlowLog's order: top-level declarations as written, then
  each instance's relations, instances in the order they are made.

  `published/1` names the outputs another program can read as inputs.

  An input's or output's column type is named as a FlowLog engine's host
  names it (`"symbol"`, `"number"`, `"int64"`); a relation's as FlowLog
  prints it (`"string"`, `"int32"`, `"(string, int32)"` for a tuple).
  """

  alias Herbrand.IR
  alias Herbrand.Program.Error
  alias Herbrand.Program.Flat

  @enforce_keys [:inputs, :outputs, :limits, :relations]
  defstruct [:inputs, :outputs, :limits, :relations]

  @type io :: %{name: String.t(), file: String.t(), columns: [String.t()]}

  @typedoc """
  An output another program can read as an input: `name` is the name
  that program's relation has (the file's name without its extension),
  `output` the relation written here, which is usually the same.
  """
  @type published :: %{
          name: String.t(),
          output: String.t(),
          file: String.t(),
          columns: [String.t()]
        }

  # The extension of the file an input is read from when it names none.
  @input_extension ".facts"

  @doc """
  The program's published relations: the outputs it writes to a file an
  input is read from (`name.facts`), which is how one program hands a
  relation to the programs that run after it. An input relation `name`
  of such a program reads the file, whatever the relation that wrote it
  is called here.
  """
  @spec published(t()) :: [published()]
  def published(%__MODULE__{outputs: outputs}) do
    for %{name: output, file: file, columns: columns} <- outputs,
        Path.extname(file) == @input_extension do
      %{name: Path.rootname(file), output: output, file: file, columns: columns}
    end
  end

  @type t :: %__MODULE__{
          inputs: [io()],
          outputs: [io()],
          limits: [{String.t(), non_neg_integer()}],
          relations: [%{name: String.t(), columns: [%{name: String.t(), type: String.t()}]}]
        }

  @doc "The program's manifest, or why its names do not resolve."
  @spec build(IR.Program.t()) :: {:ok, t()} | {:error, Error.t()}
  def build(%IR.Program{} = program) do
    {:ok, build!(program)}
  rescue
    error in Error -> {:error, error}
  end

  @doc "The program's manifest (`build/1`), raising `Herbrand.Program.Error`."
  @spec build!(IR.Program.t()) :: t()
  def build!(%IR.Program{} = program) do
    linked = Flat.linked(program)

    # Every column's type must resolve, kept or not.
    for relation <- linked.relations,
        field <- relation.fields,
        do: data_type(field.type, linked.types)

    needed = needed(linked)
    kept = Enum.filter(linked.relations, &MapSet.member?(needed, &1.key))

    %__MODULE__{
      inputs:
        for relation <- kept, params = linked.inputs[relation.key] do
          io(relation, params, ".facts", linked.types)
        end,
      outputs:
        for relation <- kept, params = linked.outputs[relation.key] do
          io(relation, params, ".csv", linked.types)
        end,
      limits:
        for(relation <- kept, rows = linked.limits[relation.key], do: {relation.name, rows}),
      relations:
        for relation <- kept do
          columns =
            for field <- relation.fields do
              %{name: field.name, type: field.type |> data_type(linked.types) |> printed()}
            end

          %{name: relation.name, columns: columns}
        end
    }
  end

  defp io(relation, params, extension, types) do
    file =
      case List.keyfind(params, "filename", 0) do
        {"filename", file} -> file
        nil -> relation.name <> extension
      end

    columns = Enum.map(relation.fields, &(&1.type |> data_type(types) |> hosted()))
    %{name: relation.name, file: file, columns: columns}
  end

  # ---------------------------------------------------------------------------
  # Types
  # ---------------------------------------------------------------------------

  # A column's type with every name resolved: a primitive or a tuple of
  # them. A lattice column holds values of the type it merges.
  defp data_type({lattice, type}, types) when lattice in [:min, :max, :witness],
    do: data_type(type, types)

  defp data_type(type, types), do: data_type(type, types, [])

  defp data_type({:tuple, fields}, types, seen),
    do: {:tuple, for({_name, type} <- fields, do: data_type(type, types, seen))}

  defp data_type({:named, name}, types, seen) do
    cond do
      name in seen ->
        raise Error,
          kind: :recursive_type,
          name: name,
          message: "type `#{name}` is defined by itself"

      type = types[name] ->
        data_type(type, types, [name | seen])

      true ->
        raise Error, kind: :unknown_type, name: name, message: "no type is named `#{name}`"
    end
  end

  # An engine holds a union value or a list as an id
  # (`Herbrand.Pass.Constructors`).
  defp data_type({:union, _constructors}, _types, _seen), do: :uint64
  defp data_type({:list, _element, _max}, _types, _seen), do: :uint64
  defp data_type(primitive, _types, _seen) when is_atom(primitive), do: primitive

  # A type as FlowLog prints it.
  defp printed({:tuple, types}), do: "(" <> Enum.map_join(types, ", ", &printed/1) <> ")"
  defp printed(:symbol), do: "string"
  defp printed(primitive), do: Atom.to_string(primitive)

  # A type as a FlowLog engine's host names it in a manifest.
  defp hosted(:int32), do: "number"
  defp hosted(:symbol), do: "symbol"
  defp hosted({:tuple, _} = tuple), do: printed(tuple)
  defp hosted(primitive), do: Atom.to_string(primitive)

  # ---------------------------------------------------------------------------
  # Pruning: what an output depends on
  # ---------------------------------------------------------------------------

  # The relations FlowLog keeps. An output with no rule, fact or input
  # behind it is empty and dropped, unless a kept rule reads it.
  defp needed(linked) do
    deriving =
      linked.rules
      |> Enum.with_index()
      |> Enum.reduce(%{}, fn {rule, index}, acc ->
        Enum.reduce(rule.heads, acc, fn head, acc ->
          Map.update(acc, head, [index], &[index | &1])
        end)
      end)

    seeds =
      for {output, _params} <- linked.outputs,
          Map.has_key?(deriving, output) or MapSet.member?(linked.facts, output) or
            Map.has_key?(linked.inputs, output),
          do: output

    # One graph of both: a relation reads the rules that derive it, and
    # a rule the relations of its body.
    edges =
      for {rule, index} <- Enum.with_index(linked.rules),
          into:
            Map.new(deriving, fn {head, indexes} -> {head, Enum.map(indexes, &{:rule, &1})} end),
          do: {{:rule, index}, rule.body}

    for {relation, true} <- Herbrand.Graph.reachable(seeds, edges),
        is_binary(relation),
        into: MapSet.new(),
        do: relation
  end
end
