defmodule Argus.Analysis.Selection do
  @moduledoc """
  What a run's `analyses:` names, expanded once for every entry that
  takes one: a project's configuration (`Argus.Config`), the command
  line, and `Argus.run_analyses/2`.

  A selection is a set's name, or a list in which each entry is

    * the name of one of argus's analyses (`:mailbox`);
    * a set's name, which stands for its members (`:default`);
    * an analysis module of a package's own, alone or with rows for its
      inputs (`Argus.Analysis.Packaged`);
    * a package, alone or with its user's options (`Argus.Package`),
      which stands for the analyses it runs by default;
    * the name of an analysis a package in the list offers, whether or
      not the package runs it by default.

  `resolve/2` answers the names to run, each once, in the order first
  asked for, and every analysis of a package's own the selection knows
  by its name: those it runs and those its packages offer besides.

      iex> {:ok, selection} = Argus.Analysis.Selection.resolve([:security, :mailbox, :exposure])
      iex> selection.analyses
      [:unsafe_input, :exposure, :mailbox]

      iex> Argus.Analysis.Selection.resolve([:mailbox, :supervision, :nope])
      {:error, {:unknown, [:supervision, :nope], Argus.Analysis.builtin_analyses()}}

      iex> Argus.Analysis.Selection.resolve("mailbox")
      {:error, {:invalid, "mailbox"}}
  """

  alias Argus.Analysis
  alias Argus.Analysis.Packaged

  @enforce_keys [:analyses, :packaged]
  defstruct [:analyses, :packaged]

  @typedoc """
  The names a selection runs, and the analyses of a package's own it
  knows, by the name each reports under.
  """
  @type t :: %__MODULE__{
          analyses: [atom()],
          packaged: %{optional(atom()) => Packaged.spec()}
        }

  @typedoc """
  Why a selection names no run:

    * `{:invalid, selection}`: it is neither a set's name nor a list;
    * `{:unknown, entries, known}`: entries that name no analysis and
      no set, with the names that do name an analysis;
    * `{:refused, entry, message}`: an analysis module or a package
      (`entry`; several entries when they are refused together) that
      cannot stand there, and why. For a package, `message` names it.
  """
  @type fault ::
          {:invalid, term()}
          | {:unknown, [term()], [atom()]}
          | {:refused, term(), String.t()}

  @doc """
  The selection, expanded. `packaged` is analyses of a package's own
  known already (a configuration's, for a selection made apart from it:
  the command line's), each selectable by its name.
  """
  @spec resolve(term(), %{optional(atom()) => Packaged.spec()}) :: {:ok, t()} | {:error, fault()}
  def resolve(selection, packaged \\ %{})

  def resolve(set, packaged) when is_atom(set) and set not in [nil, true, false] do
    case Analysis.set(set) do
      {:ok, _members} -> resolve([set], packaged)
      :error -> {:error, {:invalid, set}}
    end
  end

  def resolve(entries, packaged) when is_list(entries) and is_map(packaged) do
    with {:ok, entries, offered} <- expand(entries),
         specs = Enum.filter(entries ++ offered, &Packaged.package?/1),
         {:ok, packaged} <- packaged(specs, packaged),
         :ok <- same_rows(Enum.uniq(specs ++ Map.values(packaged))) do
      names(entries, packaged)
    end
  end

  def resolve(other, _packaged), do: {:error, {:invalid, other}}

  @doc """
  A fault as `Argus.run_analyses/2` answers it: `{:error,
  {:invalid_analyses, selection}}`, `{:error, {:unknown_analysis,
  entry}}` for the first entry that names nothing, and for an entry
  that is refused an `ArgumentError` raised with why.
  """
  @spec error(fault()) :: {:error, {:invalid_analyses | :unknown_analysis, term()}}
  def error({:invalid, selection}), do: {:error, {:invalid_analyses, selection}}
  def error({:unknown, [entry | _], _known}), do: {:error, {:unknown_analysis, entry}}
  def error({:refused, _entry, message}), do: raise(ArgumentError, message)

  # Each package replaced, where it stands, by the analyses it runs when
  # none is named; beside the entries, everything the packages offer.
  defp expand(entries) do
    Enum.reduce_while(entries, {:ok, [], []}, fn entry, {:ok, expanded, offered} ->
      if Argus.Package.package?(entry) do
        case offered(entry) do
          {:ok, default, all} -> {:cont, {:ok, expanded ++ default, offered ++ all}}
          {:error, _} = error -> {:halt, error}
        end
      else
        {:cont, {:ok, expanded ++ [entry], offered}}
      end
    end)
  end

  # What a package refuses says whose refusal it is: a user reads it
  # under `analyses:`, which may name several.
  defp offered(entry) do
    {:ok, Argus.Package.default(entry), Argus.Package.analyses(entry)}
  rescue
    error in ArgumentError ->
      module = Packaged.module(entry)
      message = Exception.message(error)

      if String.contains?(message, inspect(module)),
        do: {:error, {:refused, entry, message}},
        else: {:error, {:refused, entry, "#{inspect(module)}: #{message}"}}
  end

  # The analyses of a package's own among `specs`, by name, with those
  # known already.
  defp packaged(specs, known) do
    Enum.reduce_while(specs, {:ok, known}, fn spec, {:ok, packaged} ->
      module = Packaged.module(spec)

      case name(module) do
        {:ok, name} when is_map_key(packaged, name) and :erlang.map_get(name, packaged) != spec ->
          other = Packaged.module(Map.fetch!(packaged, name))

          {:halt,
           {:error,
            {:refused, spec,
             "#{inspect(module)} and #{inspect(other)} both report as #{inspect(name)} " <>
               "(or one is named twice): each analysis has a name of its own"}}}

        {:ok, name} ->
          {:cont, {:ok, Map.put(packaged, name, spec)}}

        {:error, message} ->
          {:halt, {:error, {:refused, spec, message}}}
      end
    end)
  end

  defp name(module) do
    {:ok, Packaged.name!(module)}
  rescue
    error in ArgumentError -> {:error, Exception.message(error)}
  end

  # Analyses over one program are given the same rows
  # (`Argus.Analysis.Packaged.same_rows!/1`).
  defp same_rows(specs) do
    Packaged.same_rows!(specs)
  rescue
    error in ArgumentError -> {:error, {:refused, specs, Exception.message(error)}}
  end

  # The names to run: a package's analysis by the name it reports under,
  # a set by its members, anything else a name of argus's own or of an
  # analysis the selection knows.
  defp names(entries, packaged) do
    known = Analysis.builtin_analyses() ++ Enum.sort(Map.keys(packaged))

    named =
      Enum.map(entries, fn entry ->
        if Packaged.package?(entry),
          do: [Packaged.name!(Packaged.module(entry))],
          else: named(entry)
      end)

    unknown =
      for {entry, names} <- Enum.zip(entries, named),
          not Enum.all?(names, &(&1 in known)),
          do: entry

    case unknown do
      [] ->
        {:ok, %__MODULE__{analyses: named |> List.flatten() |> Enum.uniq(), packaged: packaged}}

      unknown ->
        {:error, {:unknown, unknown, known}}
    end
  end

  defp named(name) when is_atom(name) do
    case Analysis.set(name) do
      {:ok, members} -> members
      :error -> [name]
    end
  end

  defp named(other), do: [other]
end
