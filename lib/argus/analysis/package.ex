defmodule Argus.Analysis.Package do
  @moduledoc """
  An analysis of a package's own, as a run takes it: a module outside
  argus that implements `Argus.Analysis` and names its program as a
  rule module (`c:Argus.Analysis.rules/0`).

  Wherever a run names its analyses (`Argus.run_analyses/2`'s
  `:analyses`, a project's `analyses:`), such a module stands beside
  argus's own names, alone or with rows for its program's inputs:

      MyApp.Analyses.Wide
      {MyApp.Analyses.Wide, inputs: %{at_least: [[3]]}}

  `load/2` makes one ready to run: its name, its program written as the
  query graph reads it (`Argus.Analysis.Catalog.written/2`), and the
  extractors that are its package's. From there it is solved, built and
  placed as a built-in is (`key/1` is what the graph knows it by), and
  its findings carry its name.

    * Its extractors (`c:Argus.Analysis.extractors/0`) that are none of
      argus's run over every module beside argus's
      (`Argus.Graph.extend/2`); argus's own run whatever is named.
    * Its inputs are the rows `c:Argus.Analysis.inputs/0` answers, each
      relation's replaced by the rows given with the module
      (`inputs:`). A relation given by neither is a missing relation.
    * Analyses that name one rule module are one program, written once
      and solved once, and are given the same rows (`same_rows!/1`). A
      package of several is named once, with its user's options
      (`Argus.Package`), and is these specs where a run reads them.
    * Analyses that share an output relation each report the rows that
      are their own and skip the rest; `unclaimed/2` answers the rows
      every one of them skips.

  The design is `docs/design/package-analyses.md`.
  """

  alias Argus.Analysis
  alias Argus.Analysis.Catalog

  @enforce_keys [:module, :name, :program, :extractors]
  defstruct [:module, :name, :program, :extractors, load_us: 0]

  @typedoc "An analysis module, or one with rows for its program's inputs."
  @type spec :: module() | {module(), [inputs: Analysis.inputs()]}

  @typedoc """
  A package's analysis ready to run: its module and name, its program
  as written (`{:custom, path}`), its package's own extractors, and the
  microseconds its program took to write (`load_us`: none for an
  analysis whose program another of the run's had written already).
  """
  @type t :: %__MODULE__{
          module: module(),
          name: atom(),
          program: {:custom, Path.t()},
          extractors: [module()],
          load_us: non_neg_integer()
        }

  @typedoc "What the query graph knows a package's analysis by: its module and its program."
  @type key :: {module(), {:custom, Path.t()}}

  @doc """
  Whether `spec` names an analysis of a package's own: a loaded module
  (alone, or with options) that exports `name/0`, `rules/0` and
  `output_relations/0`, and is none of argus's built-ins
  (`Argus.Analysis.Catalog.modules/0`), whose programs are shipped and
  not written.

      iex> Argus.Analysis.Package.package?(Argus.Analyses.Mailbox)
      false

      iex> Argus.Analysis.Package.package?(:mailbox)
      false
  """
  @spec package?(term()) :: boolean()
  def package?({module, opts}) when is_atom(module) and is_list(opts), do: package?(module)

  def package?(module) when is_atom(module) and module not in [nil, true, false] do
    Code.ensure_loaded?(module) and function_exported?(module, :rules, 0) and
      function_exported?(module, :name, 0) and function_exported?(module, :output_relations, 0) and
      module not in Argus.Analysis.Catalog.modules()
  end

  def package?(_other), do: false

  @doc "The module a spec names."
  @spec module(spec()) :: module()
  def module({module, _opts}), do: module
  def module(module) when is_atom(module), do: module

  @doc """
  A selection's package analyses and the rest of it: a list is split,
  and a named set (which holds argus's own alone) is left as it is.
  """
  @spec split(term()) :: {[spec()], term()}
  def split(selection) when is_list(selection), do: Enum.split_with(selection, &package?/1)
  def split(selection), do: {[], selection}

  @doc """
  The analysis ready to run: its program written with its inputs.

  `{:error, reason}` when the program cannot be written
  (`Argus.Analysis.Catalog.written/2`). Raises `ArgumentError` for a
  module that cannot stand beside argus's analyses (its name is one of
  theirs, or a set's), an option that is not `inputs:`, an extractor
  that is none, or rows that are no rows of an input of the program's
  own.

  `store:` is the blob store of the run (a `Roux.Blob`, or the root of
  one): the program is written under it, and under the default store
  without one.
  """
  @spec load(spec(), store: Roux.Blob.t() | Path.t()) :: {:ok, t()} | {:error, term()}
  def load(spec, run \\ []) when is_list(run) do
    [loaded] = load_each([spec], run)
    loaded
  end

  @doc """
  `load/2` for each of `specs`, in their order, each with its own
  answer: one whose program cannot be written does not cost the others
  theirs.

  A program is written once for the run: analyses that name one rule
  module with the same rows share what the first wrote, as they share
  its solve, and only the first's `load_us` counts it. (A warm run
  writes none: `Argus.Analysis.Catalog.written/3`.)

  Analyses that name one rule module are given the same rows
  (`same_rows!/1`), or the call raises `ArgumentError`.
  """
  @spec load_each([spec()], store: Roux.Blob.t() | Path.t()) :: [{:ok, t()} | {:error, term()}]
  def load_each(specs, run \\ []) when is_list(specs) and is_list(run) do
    checked = Enum.map(specs, &checked/1)
    same_rows!(checked)

    {loaded, _written} =
      Enum.map_reduce(checked, %{}, fn {module, extractors, inputs}, written ->
        key = {module.rules(), inputs}

        {program, load_us, written} =
          case written do
            %{^key => program} ->
              {program, 0, written}

            _ ->
              {load_us, program} =
                :timer.tc(fn -> Catalog.written({:rules, module.rules()}, inputs, run) end)

              {program, load_us, Map.put(written, key, program)}
          end

        with {:ok, program} <- program do
          {{:ok,
            %__MODULE__{
              module: module,
              name: name!(module),
              program: program,
              extractors: extractors,
              load_us: load_us
            }}, written}
        else
          {:error, _} = error -> {error, written}
        end
      end)

    loaded
  end

  @doc """
  Holds the analyses of a run that name one rule module to the same
  rows for its inputs, raising `ArgumentError` otherwise.

  Two analyses over one program are solved together. Given different
  rows they would be two programs and two solves, with nothing to say
  so: the options of one package written twice, differently. A package
  named once with its options (`Argus.Package`) cannot differ.
  """
  @spec same_rows!([spec()]) :: :ok
  def same_rows!(specs) when is_list(specs) do
    specs
    |> Enum.map(fn
      {_module, _extractors, _inputs} = checked -> checked
      spec -> checked(spec)
    end)
    |> Enum.group_by(fn {module, _extractors, _inputs} -> module.rules() end)
    |> Enum.each(fn {rules, [{first, _, rows} | rest]} ->
      case Enum.find(rest, fn {_module, _extractors, other} -> other != rows end) do
        nil ->
          :ok

        {second, _extractors, other} ->
          raise ArgumentError,
                "#{inspect(first)} and #{inspect(second)} name one program " <>
                  "(#{inspect(rules)}) and are given different rows for " <>
                  "#{differing(rows, other)}: analyses over one program are solved " <>
                  "together, over the same rows. Give each the same `inputs:`, or name " <>
                  "their package once with its options (`Argus.Package`)"
      end
    end)
  end

  defp differing(rows, other) do
    relations =
      for relation <- Enum.uniq(Map.keys(rows || %{}) ++ Map.keys(other || %{})),
          (rows || %{})[relation] != (other || %{})[relation],
          do: "`#{relation}`"

    Enum.join(Enum.sort(relations), ", ")
  end

  # A spec as a module, its package's own extractors and its inputs,
  # each checked.
  defp checked(module) when is_atom(module), do: checked({module, []})

  defp checked({module, opts}) when is_atom(module) and is_list(opts) do
    unless package?(module) do
      raise ArgumentError,
            "#{inspect(module)} is no analysis of a package's own: it implements " <>
              "`Argus.Analysis` and names its program with `rules/0` (a rule module)"
    end

    opts = Keyword.validate!(opts, [:inputs])
    _name = name!(module)
    extractors = Enum.uniq(module.extractors()) -- Argus.Graph.Extraction.extractors()
    Argus.Run.check_extractors!(extractors)
    inputs = inputs(module, Keyword.get(opts, :inputs))
    if inputs, do: Argus.Run.check_inputs!(inputs, extractors)
    {module, extractors, inputs}
  end

  @doc "`load/2` for each of `specs`, or the first one's error."
  @spec load_all([spec()], store: Roux.Blob.t() | Path.t()) :: {:ok, [t()]} | {:error, term()}
  def load_all(specs, run \\ []) when is_list(specs) and is_list(run) do
    loaded = load_each(specs, run)

    case Enum.find(loaded, &match?({:error, _}, &1)) do
      nil -> {:ok, same_names!(for {:ok, package} <- loaded, do: package)}
      error -> error
    end
  end

  @typedoc """
  A row no analysis reports: its relation, the row, and the analyses
  that declare the relation and each skip it.
  """
  @type unclaimed :: %{relation: atom(), row: [term()], analyses: [atom()]}

  @doc """
  The rows of `results` that nobody claims: each row of a relation
  that every one of `modules` declaring it answers `:skip` for
  (`c:Argus.Analysis.finding/2`).

  Analyses that share an output relation each take the rows of their
  own kinds, and nothing in a run says when a row is no one's: a kind
  the rules gained and no category lists is reported by none. Given
  every analysis a package offers over one program and that program's
  rows (`Argus.analyze/3`'s answer for any of them), this is the check;
  `Argus.Package.unclaimed/3` solves and asks for a whole package.

  A relation's rows are deduplicated by its key first, as a build does
  (`Argus.Findings.Rows`), evidence and tooling relations are no
  findings and are left out, and a builder that raises on a row or
  answers anything but `:skip` has not skipped it.

      iex> rows = %{"shape" => [["Mod:run/3", "wide", "3"], ["Mod:stop/0", "nullary", "0"]]}
      iex> Argus.Analysis.Package.unclaimed([Argus.Test.Package.Wide], rows)
      [%{relation: :shape, row: ["Mod:stop/0", "nullary", "0"], analyses: [:wide_shapes]}]
      iex> both = [Argus.Test.Package.Wide, Argus.Test.Package.Nullary]
      iex> Argus.Analysis.Package.unclaimed(both, rows)
      []
  """
  @spec unclaimed([module()], Analysis.result()) :: [unclaimed()]
  def unclaimed(modules, results) when is_list(modules) and is_map(results) do
    declaring =
      for module <- modules,
          relation <- module.output_relations(),
          not Map.has_key?(relation, :evidence),
          not Map.has_key?(relation, :retier),
          reduce: %{} do
        declaring ->
          Map.update(declaring, relation.name, {relation, [module]}, fn {first, modules} ->
            {first, modules ++ [module]}
          end)
      end

    for {name, {relation, modules}} <- Enum.sort(declaring),
        row <- Argus.Findings.Rows.dedupe(relation, Map.get(results, Atom.to_string(name), [])),
        Enum.all?(modules, &skips?(&1, name, row)) do
      %{relation: name, row: row, analyses: Enum.map(modules, & &1.name())}
    end
  end

  defp skips?(module, relation, row) do
    function_exported?(module, :finding, 2) and module.finding(relation, row) == :skip
  rescue
    _raised -> false
  end

  @doc """
  What a run of `packages` has beyond argus's own: the extractors they
  name, each once, and their modules (`Argus.Graph.run_extension/3`).
  """
  @spec extension([t()]) :: {[module()], [module()]}
  def extension(packages) when is_list(packages) do
    {packages |> Enum.flat_map(& &1.extractors) |> Enum.uniq(), Enum.map(packages, & &1.module)}
  end

  @doc "What the query graph knows the analysis by (`t:key/0`)."
  @spec key(t()) :: key()
  def key(%__MODULE__{module: module, program: program}), do: {module, program}

  @doc """
  The name a package's analysis reports under, which is none of
  argus's: not a built-in's, and not a set's. Raises `ArgumentError`
  otherwise, since a finding's analysis would then name two.
  """
  @spec name!(module()) :: atom()
  def name!(module) when is_atom(module) do
    name = module.name()

    cond do
      not is_atom(name) or name in [nil, true, false] ->
        raise ArgumentError, "#{inspect(module)}.name/0 answers no name: #{inspect(name)}"

      name in Catalog.names() ->
        raise ArgumentError,
              "#{inspect(module)} is named #{inspect(name)}, which is one of argus's own " <>
                "analyses: a package's analysis has a name of its own"

      match?({:ok, _}, Analysis.set(name)) ->
        raise ArgumentError,
              "#{inspect(module)} is named #{inspect(name)}, which is a set of argus's " <>
                "analyses: a package's analysis has a name of its own"

      true ->
        name
    end
  end

  # Two analyses of one name would report under one code, and one's
  # findings be taken for the other's.
  defp same_names!(packages) do
    case packages |> Enum.uniq_by(& &1.module) |> Enum.group_by(& &1.name, & &1.module) do
      groups when map_size(groups) == length(packages) ->
        packages

      groups ->
        case Enum.find(groups, fn {_name, modules} -> length(modules) > 1 end) do
          {name, modules} ->
            raise ArgumentError,
                  "the analyses #{Enum.map_join(modules, " and ", &inspect/1)} are both " <>
                    "named #{inspect(name)}: each analysis of a run has a name of its own"

          nil ->
            raise ArgumentError,
                  "an analysis is named more than once: " <>
                    Enum.map_join(packages, ", ", &inspect(&1.module))
        end
    end
  end

  # The rows the analysis declares, each relation's replaced by the
  # caller's; nil when neither gives any (a program with no input of its
  # own).
  defp inputs(module, given) do
    declared = if function_exported?(module, :inputs, 0), do: module.inputs()

    case {declared, given} do
      {nil, nil} -> nil
      {declared, given} -> Map.merge(by_name(declared || %{}), by_name(given || %{}))
    end
  end

  defp by_name(inputs) when is_map(inputs) or is_list(inputs),
    do: Map.new(inputs, fn {relation, rows} -> {to_string(relation), rows} end)

  defp by_name(other) do
    raise ArgumentError,
          "inputs are rows by relation (a map, `Argus.Analysis.inputs/0`), got: #{inspect(other)}"
  end
end
