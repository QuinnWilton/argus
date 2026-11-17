defmodule Argus.Graph.Extension do
  @moduledoc """
  What a session runs beyond what argus ships: producers of a caller's
  own, with the relations and union types they declare, and programs of
  a caller's own that run as stages, and analyses of a package's own
  (the `extension` input, `Argus.Graph.extend/2`).

    * A *producer* is an extractor (`Argus.Extractor`) run over every
      module beside argus's own. Its rows are a segment of each module's
      pack like any producer's, and the relations it declares
      (`c:Argus.Extractor.declarations/0`) are relations a program may
      read, as the schema's are.
    * A *stage* is a program (`{:custom, path}`) solved once for the
      programs that read what it publishes: its outputs written to a
      `.facts` file, by that file's name. Stages run in the order
      given, each reading the facts and what the stages before it
      publish; a program that is no stage reads any of them. A file two
      stages publish is read from the later one, and a file one of
      argus's own stages publishes is never an extension's.

    * An *analysis* is a module of a package's own that implements
      `Argus.Analysis` (`Argus.Analysis.Package`). The graph reaches its
      code by name, as it does a built-in's, so the module's digest is
      held here: its findings read it (`analysis_code`,
      `Argus.Graph.Code`), and are built again when its prose or its
      identity rules move.

  Union values run through both (`Argus.Values`,
  `Argus.FlowLog.Values`): a producer hands values, written as ids under
  the session's `value_ids` with each constructor's given rows; a stage
  whose program holds values hands its readers the rows of the
  constructors it wrote; and a program is given, for each constructor,
  the facts' rows together with those of every stage it reads
  (`Argus.Graph.Solve`).

  Nothing argus ships sets an extension, and no shipped program holds a
  value: it is set for a run that names a package's extractors or
  analyses (`Argus.Run`, `Argus.Driver`), and by the tests of that
  machinery.
  """

  alias Roux.Runtime

  @typedoc """
  The `extension` input: each producer with the digest of the code it
  runs, the types and the relations' columns the producers declare,
  the stages' program files, in the order they run, and each analysis
  module with the digest of its code (no key when there is none, as an
  extension kept before there were any has none).
  """
  @type t :: %{
          required(:producers) => %{module() => term()},
          required(:types) => [Argus.Values.type()],
          required(:columns) => %{atom() => [{atom(), Argus.Schema.field_type()}]},
          required(:stages) => [Path.t()],
          optional(:analyses) => %{module() => term()}
        }

  @doc """
  The input's value for `producers:` (extractor modules), `stages:`
  (program files, in the order they run) and `analyses:` (analysis
  modules), each producer by the digest `digest` gives its code and
  each analysis by the one `analysis_digest` gives its own. Raises
  `ArgumentError` for declarations that cannot stand beside the
  schema's (`Argus.Values.declared/1`).
  """
  @spec new(keyword(), (module() -> term()), (module() -> term())) :: t()
  def new(opts, digest, analysis_digest \\ fn _module -> nil end)
      when is_list(opts) and is_function(digest, 1) and is_function(analysis_digest, 1) do
    opts = Keyword.validate!(opts, producers: [], stages: [], analyses: [])
    producers = Enum.uniq(opts[:producers])
    %{types: types, columns: columns} = Argus.Values.declared(producers)
    shipped = Argus.Schema.types()

    extension = %{
      producers: Map.new(producers, &{&1, digest.(&1)}),
      types: types |> Map.values() |> Enum.reject(&(&1 in shipped)) |> Enum.sort_by(& &1.name),
      columns: Map.drop(columns, Map.keys(Argus.Schema.valued())),
      stages: Enum.map(opts[:stages], &Path.expand/1)
    }

    case Enum.uniq(opts[:analyses]) do
      [] -> extension
      analyses -> Map.put(extension, :analyses, Map.new(analyses, &{&1, analysis_digest.(&1)}))
    end
  end

  @doc """
  The digest the session's extension holds for an analysis module of a
  package's own, or `:error` for a module it does not name. Depends on
  the input when called in a query.
  """
  @spec analysis(Roux.Database.t(), module()) :: {:ok, term()} | :error
  def analysis(db, module) when is_atom(module) do
    case get(db) do
      %{analyses: %{^module => digest}} -> {:ok, digest}
      _none -> :error
    end
  end

  @doc "The session's extension, or `nil`. Depends on the input when called in a query."
  @spec get(Roux.Database.t()) :: t() | nil
  def get(db), do: Runtime.input(db, :extension, :all, default: nil)

  @doc """
  How the session's facts hold values (`t:Argus.Values.ids/0`): the
  `value_ids` input, or no salt and every bit.
  """
  @spec value_ids(Roux.Database.t()) :: Argus.Values.ids()
  def value_ids(db), do: Runtime.input(db, :value_ids, :all, default: Argus.Values.default_ids())

  @doc """
  The types and valued relations the session's facts may hold: the
  schema's and the extension's (`t:Argus.Values.declared/0`).
  """
  @spec declared(Roux.Database.t()) :: Argus.Values.declared()
  def declared(db) do
    {types, columns} =
      case get(db) do
        nil -> {[], %{}}
        %{types: types, columns: columns} -> {types, columns}
      end

    %{
      types: Map.new(Argus.Schema.types() ++ types, &{&1.name, &1}),
      columns: Map.merge(Argus.Schema.valued(), columns)
    }
  end

  @doc """
  A relation of the facts that is not the schema's own, by name: one an
  extension's producer declares, or the given relation of a constructor
  of a declared type (the schema's types' too). `:error` for any other
  name.
  """
  @spec relation(Roux.Database.t(), String.t() | atom()) :: {:ok, atom()} | :error
  def relation(db, name) when is_atom(name), do: relation(db, Atom.to_string(name))

  def relation(db, name) when is_binary(name) do
    %{types: types, columns: columns} = declared(db)

    Enum.find_value(Map.keys(columns), fn relation ->
      if Atom.to_string(relation) == name, do: {:ok, relation}
    end) ||
      Enum.find_value(Argus.Values.given(types), :error, fn %{name: relation} ->
        if Atom.to_string(relation) == name, do: {:ok, relation}
      end)
  end

  @doc """
  The extension's stage that publishes `file` for `reader`: the last of
  the stages before `reader` (every stage, for a program that is none)
  whose program writes the file as a published output. `:error` when
  none does, or the session has no extension.
  """
  @spec stage_of(Roux.Database.t(), term(), String.t()) :: {:ok, {:custom, Path.t()}} | :error
  def stage_of(db, reader, file) do
    case Path.extname(file) == ".facts" && get(db) do
      %{stages: [_ | _] = stages} ->
        stages
        |> before(reader)
        |> Enum.reverse()
        |> Enum.find_value(:error, &if(publishes?(db, &1, file), do: {:ok, {:custom, &1}}))

      _none ->
        :error
    end
  end

  @doc """
  The first of the extension's stages before `reader` whose program
  cannot be read, with the reason (`{:error, {{:custom, path},
  reason}}`, as a stage that failed is named to its readers), or `:none`.

  What such a stage publishes is unknown, so `stage_of/3` finds none of
  its files: an input of a later program that nothing else writes may be
  one of them, and whoever would call the input unwritten asks here
  first.
  """
  @spec unreadable_stage(Roux.Database.t(), term()) ::
          {:error, {{:custom, Path.t()}, term()}} | :none
  def unreadable_stage(db, reader) do
    case get(db) do
      %{stages: [_ | _] = stages} ->
        stages
        |> before(reader)
        |> Enum.find_value(:none, fn path ->
          case Runtime.query(db, :program_io, {:custom, path}) do
            {:ok, _io} -> nil
            {:error, reason} -> {:error, {{:custom, path}, reason}}
          end
        end)

      _none ->
        :none
    end
  end

  defp publishes?(db, path, file) do
    case Runtime.query(db, :program_io, {:custom, path}) do
      {:ok, %{outputs: outputs}} -> Enum.any?(outputs, fn {_name, written} -> written == file end)
      {:error, _reason} -> false
    end
  end

  # The stages a program may read: for a stage, those before it.
  defp before(stages, {:custom, path}) do
    expanded = Path.expand(path)
    Enum.take_while(stages, &(&1 != expanded))
  end

  defp before(stages, _program), do: stages
end
