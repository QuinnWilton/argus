defmodule Argus.Analysis.Selection do
  @moduledoc false

  # What a run's `analyses:` names, expanded once for every entry that
  # takes one: a project's configuration (`Argus.Config`), the command
  # line, and `Argus.run_analyses/2`.
  #
  # A selection is a set's name, or a list in which each entry is
  #
  #   * the name of one of argus's analyses (`:mailbox`);
  #   * a set's name, which stands for its members (`:default`), and for
  #     the analysis modules of argus's own it brings
  #     (`Argus.Analysis.Sets.modules/1`) as such a module does;
  #   * an analysis module of a package's own, alone or with rows for its
  #     inputs and its user's options (`Argus.Analysis.Packaged`), which
  #     stands for the names it reports under that are default;
  #   * a package, alone or with its user's options (`Argus.Package`),
  #     which stands for its analysis modules;
  #   * a name such a module in the list reports under, whether or not
  #     it is default, or the module's own name, which stands for its
  #     default names as the module does.
  #
  # `resolve/2` answers the names to run, each once, in the order first
  # asked for, and every analysis module of a package's own the selection
  # knows, with the names it reports under: those it runs and those it
  # offers besides.

  alias Argus.Analysis
  alias Argus.Analysis.Packaged
  alias Argus.Analysis.Sets

  @enforce_keys [:analyses, :packaged]
  defstruct [:analyses, :packaged]

  @typedoc """
  An analysis module of a package's own, as a selection knows it: how a
  run takes it, and the names it reports under.
  """
  @type program :: %{spec: Argus.Analysis.packaged(), names: [Packaged.declared()]}

  @typedoc """
  The analysis modules of packages' own a selection knows, each by its
  own name (`c:Argus.Analysis.name/0`).
  """
  @type packaged :: %{optional(atom()) => program()}

  @typedoc "The names a selection runs, and the modules of packages' own it knows."
  @type t :: %__MODULE__{analyses: [atom()], packaged: packaged()}

  @typedoc """
  Why a selection names no run:

    * `{:invalid, selection}`: it is neither a set's name nor a list;
    * `{:unknown, entries, known}`: entries that name no analysis and
      no set, with the names that do name an analysis;
    * `{:refused, entry, message}`: an analysis module or a package
      (`entry`) that cannot stand there, and why. For a package,
      `message` names it.
  """
  @type fault ::
          {:invalid, term()}
          | {:unknown, [term()], [atom()]}
          | {:refused, term(), String.t()}

  @doc """
  The selection, expanded. `packaged` is the modules of packages' own
  known already (a configuration's, for a selection made apart from it:
  the command line's), each selectable by its names.

      iex> {:ok, selection} = Argus.Analysis.Selection.resolve([:security, :mailbox, :exposure])
      iex> selection.analyses
      [:unsafe_input, :exposure, :mailbox]

      iex> Argus.Analysis.Selection.resolve([:mailbox, :supervision, :nope])
      {:error, {:unknown, [:supervision, :nope], Argus.Analysis.builtin_analyses()}}

      iex> Argus.Analysis.Selection.resolve("mailbox")
      {:error, {:invalid, "mailbox"}}
  """
  @spec resolve(term(), packaged()) :: {:ok, t()} | {:error, fault()}
  def resolve(selection, packaged \\ %{})

  def resolve(set, packaged) when is_atom(set) and set not in [nil, true, false] do
    case Analysis.set(set) do
      {:ok, _members} -> resolve([set], packaged)
      :error -> {:error, {:invalid, set}}
    end
  end

  def resolve(entries, packaged) when is_list(entries) and is_map(packaged) do
    with {:ok, entries} <- expand(entries),
         specs = for({:modules, specs} <- entries, spec <- specs, do: spec),
         {:ok, packaged} <- known(specs, packaged),
         :ok <- distinct(packaged) do
      run(entries, packaged)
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

  @doc """
  Every name the modules of `packaged` report under, sorted: what
  `--all` adds to argus's own.
  """
  @spec names(packaged()) :: [atom()]
  def names(packaged) when is_map(packaged) do
    Enum.sort(for {_own, %{names: names}} <- packaged, %{name: name} <- names, do: name)
  end

  @doc """
  What a name of a package's own stands for where a severity or an
  ignore is written: itself for a name a module reports under, and for
  a module's own name every name the module reports under and the name
  itself, which a row its builder gave no name is reported under.
  `:error` for a name `packaged` does not know.
  """
  @spec members(packaged(), atom()) :: {:ok, [atom()]} | :error
  def members(packaged, name) when is_map(packaged) and is_atom(name) do
    case packaged do
      %{^name => %{names: names}} ->
        {:ok, Enum.uniq(Enum.map(names, & &1.name) ++ [name])}

      _ ->
        if name in names(packaged), do: {:ok, [name]}, else: :error
    end
  end

  @doc """
  The analyses a run makes of `analyses` (names, as `resolve/2` answers
  them), as `Argus.Run.Core.run/4` takes them: argus's own by name, and
  each module of a package's own once, where its first name stands,
  with the names of its own the run wants.
  """
  @spec entries([atom()], packaged()) :: [Argus.Run.Core.entry()]
  def entries(analyses, packaged) when is_list(analyses) and is_map(packaged) do
    owner =
      for {own, %{names: names}} <- packaged, %{name: name} <- names, into: %{}, do: {name, own}

    wanted = Enum.group_by(Enum.filter(analyses, &is_map_key(owner, &1)), &Map.fetch!(owner, &1))

    analyses
    |> Enum.map(fn name ->
      case owner do
        %{^name => own} -> {Map.fetch!(packaged, own).spec, Map.fetch!(wanted, own)}
        _ -> name
      end
    end)
    |> Enum.uniq()
  end

  # Each entry as the modules of a package's own it brings (a package's,
  # or the one it is) or as the name it is.
  defp expand(entries) do
    Enum.reduce_while(entries, {:ok, []}, fn entry, {:ok, expanded} ->
      cond do
        Argus.Package.package?(entry) ->
          case offered(entry) do
            {:ok, specs} -> {:cont, {:ok, [{:modules, specs} | expanded]}}
            {:error, _} = error -> {:halt, error}
          end

        Packaged.package?(entry) ->
          {:cont, {:ok, [{:modules, [entry]} | expanded]}}

        is_atom(entry) ->
          case Sets.modules(entry) do
            [] -> {:cont, {:ok, [{:name, entry} | expanded]}}
            modules -> {:cont, {:ok, [{:modules, modules}, {:name, entry} | expanded]}}
          end

        true ->
          {:cont, {:ok, [{:name, entry} | expanded]}}
      end
    end)
    |> case do
      {:ok, expanded} -> {:ok, Enum.reverse(expanded)}
      error -> error
    end
  end

  # What a package refuses says whose refusal it is: a user reads it
  # under `analyses:`, which may name several.
  defp offered(entry) do
    {:ok, Argus.Package.analyses(entry)}
  rescue
    error in ArgumentError -> {:error, {:refused, entry, named(entry, error)}}
  end

  defp named(entry, error) do
    module = Packaged.module(entry)
    message = Exception.message(error)

    if String.contains?(message, inspect(module)),
      do: message,
      else: "#{inspect(module)}: #{message}"
  end

  # The modules `specs` name, by their own names, with those known
  # already. One module is one program in a run: named twice, it is
  # given the same rows and the same options both times.
  defp known(specs, known) do
    Enum.reduce_while(specs, {:ok, known}, fn spec, {:ok, packaged} ->
      module = Packaged.module(spec)

      with {:ok, own, program} <- program(spec),
           :ok <- same(packaged, own, spec) do
        {:cont, {:ok, Map.put_new(packaged, own, program)}}
      else
        {:error, message} -> {:halt, {:error, {:refused, spec, message}}}
        {:other, other} -> {:halt, {:error, {:refused, spec, twice(module, other, own!(module))}}}
      end
    end)
  end

  # A spec that cannot run is refused here, where its entry is known,
  # and not when the run loads it.
  defp program(spec) do
    _given = Packaged.given(spec)
    {:ok, Packaged.name!(Packaged.module(spec)), %{spec: spec, names: Packaged.declared!(spec)}}
  rescue
    error in ArgumentError -> {:error, named(spec, error)}
  end

  defp own!(module), do: Packaged.name!(module)

  defp same(packaged, own, spec) do
    case packaged do
      %{^own => %{spec: other}} ->
        if Packaged.module(other) == Packaged.module(spec) and
             Packaged.given(other) == Packaged.given(spec),
           do: :ok,
           else: {:other, Packaged.module(other)}

      _ ->
        :ok
    end
  end

  defp twice(module, module, _own) do
    "#{inspect(module)} is named twice, with different rows or options: one module is " <>
      "one program in a run. Name it once, or name its package once with its options " <>
      "(`Argus.Package`)"
  end

  defp twice(module, other, own) do
    "#{inspect(module)} and #{inspect(other)} are both named #{inspect(own)}: each " <>
      "analysis has a name of its own"
  end

  # No name stands for two things: each name a module reports under,
  # and each module's own, is one module's.
  defp distinct(packaged) do
    claims =
      for {own, %{spec: spec, names: names}} <- packaged,
          name <- Enum.uniq([own | Enum.map(names, & &1.name)]),
          do: {name, Packaged.module(spec)}

    case Enum.find(
           Enum.group_by(claims, &elem(&1, 0), &elem(&1, 1)),
           &match?({_, [_, _ | _]}, &1)
         ) do
      nil ->
        :ok

      {name, [first, second | _]} ->
        spec =
          Enum.find_value(packaged, fn {_own, %{spec: spec}} ->
            if Packaged.module(spec) == second, do: spec
          end)

        {:error,
         {:refused, spec,
          "#{inspect(first)} and #{inspect(second)} both report under #{inspect(name)}: " <>
            "each name is one module's"}}
    end
  end

  # The names to run: a module of a package's own by the names it
  # reports under that are default, a set by its members, a module's
  # own name as the module, anything else a name of argus's own or one
  # a module the selection knows reports under.
  defp run(entries, packaged) do
    offered = names(packaged)
    known = Enum.uniq(Analysis.builtin_analyses() ++ offered ++ Enum.sort(Map.keys(packaged)))

    stood =
      Enum.map(entries, fn
        {:modules, specs} ->
          {:ok, Enum.flat_map(specs, &default(packaged, Packaged.name!(Packaged.module(&1))))}

        {:name, name} when is_atom(name) ->
          cond do
            match?({:ok, _}, Analysis.set(name)) -> Analysis.set(name)
            name in offered -> {:ok, [name]}
            is_map_key(packaged, name) -> {:ok, default(packaged, name)}
            name in known -> {:ok, [name]}
            true -> {:unknown, name}
          end

        {:name, other} ->
          {:unknown, other}
      end)

    case for({:unknown, entry} <- stood, do: entry) do
      [] ->
        analyses = stood |> Enum.flat_map(fn {:ok, names} -> names end) |> Enum.uniq()
        {:ok, %__MODULE__{analyses: analyses, packaged: packaged}}

      unknown ->
        {:error, {:unknown, unknown, known}}
    end
  end

  defp default(packaged, own),
    do: for(%{name: name, default: true} <- Map.fetch!(packaged, own).names, do: name)
end
