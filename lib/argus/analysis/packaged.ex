defmodule Argus.Analysis.Packaged do
  @moduledoc false

  # An analysis of a package's own, as a run takes it: a module outside
  # argus that implements `Argus.Analysis` and names its program as a
  # rule module (`c:Argus.Analysis.rules/0`).
  #
  # Wherever a run names its analyses (`Argus.run_analyses/2`'s
  # `:analyses`, a project's `analyses:`), such a module stands beside
  # argus's own names, alone, with rows for its program's inputs, or with
  # its user's options:
  #
  #     MyApp.Analyses.Wide
  #     {MyApp.Analyses.Wide, inputs: %{at_least: [[3]]}}
  #     {MyApp.Analyses.Tensors, options: [backend: :emlx]}
  #
  # `load/2` makes one ready to run: its name and the names it reports
  # under (`declared!/1`), its program written as the query graph reads
  # it (`Argus.Analysis.Catalog.written/2`), and the extractors that are
  # its package's. From there it is solved, built and placed as a
  # built-in is (`key/1` is what the graph knows it by), and each of its
  # findings carries the name it was answered under.
  #
  #   * Its extractors (`c:Argus.Analysis.extractors/0`) that are none of
  #     argus's run over every module beside argus's
  #     (`Argus.Graph.extend/2`); argus's own run whatever is named.
  #   * Its inputs are the rows `c:Argus.Analysis.inputs/0` answers, each
  #     relation's replaced by the rows given with the module
  #     (`inputs:`). A relation given by neither is a missing relation.
  #   * Its options (`options:`) are what `c:Argus.Analysis.analyses/1`
  #     is given: the user's own words, which a package hands each of its
  #     modules with the rows they mean (`Argus.Package`).
  #   * One module is one program, one solve and one build, whatever the
  #     number of names it reports under: a run selects among the names
  #     after the build.
  #
  # The design is `docs/design/package-analyses.md`.

  alias Argus.Analysis
  alias Argus.Analysis.Catalog

  @enforce_keys [:module, :name, :names, :program, :extractors]
  defstruct [:module, :name, :names, :program, :extractors, load_us: 0]

  @typedoc """
  A name a module reports under, with what `mix argus --list` shows
  beside it and whether it runs where the module is named and none of
  its names is.
  """
  @type declared :: %{name: atom(), doc: String.t(), default: boolean()}

  @typedoc """
  A package's analysis ready to run: its module and name, the names it
  reports under, its program as written (`{:dl, path}`), its package's
  own extractors, and the microseconds its program took to write
  (`load_us`: none for one whose program another of the run's had
  written already).
  """
  @type t :: %__MODULE__{
          module: module(),
          name: atom(),
          names: [atom()],
          program: {:dl, Path.t()},
          extractors: [module()],
          load_us: non_neg_integer()
        }

  @typedoc """
  What the query graph knows a package's analysis by: its module, its
  program, and the names it reports under in this run, which its
  options may decide and a build holds each finding to.
  """
  @type key :: {module(), {:dl, Path.t()}, [atom()]}

  @doc """
  Whether `spec` names an analysis of a package's own: a loaded module
  (alone, or with options) that exports `name/0`, `rules/0` and
  `output_relations/0`, and is none of argus's built-ins
  (`Argus.Analysis.Catalog.modules/0`), whose programs are shipped and
  not written.

      iex> Argus.Analysis.Packaged.package?(Argus.Analyses.Mailbox)
      false

      iex> Argus.Analysis.Packaged.package?(:mailbox)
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
  @spec module(Analysis.packaged()) :: module()
  def module({module, _opts}), do: module
  def module(module) when is_atom(module), do: module

  @doc """
  The names the module of `spec` reports under, in the order it
  declares them: what `c:Argus.Analysis.analyses/1` answers for the
  spec's options, and its one `c:Argus.Analysis.name/0` for a module
  without the callback.

  Raises `ArgumentError` for a declaration a run cannot keep: no name,
  a name twice, one that is the module's own `c:Argus.Analysis.name/0`
  (which stands for them all), one of argus's analyses or a set's, or
  anything beside `doc:` (text) and `default:` (a boolean) with a name.

      iex> Argus.Analysis.Packaged.declared!(Argus.Test.Package.Shapes)
      [%{name: :shapes, doc: "functions by their shape", default: true}]

      iex> for name <- Argus.Analysis.Packaged.declared!(Argus.Test.Package.Kinds), do: name.name
      [:wide_shapes, :nullary_shapes]
  """
  @spec declared!(Analysis.packaged()) :: [declared()]
  def declared!(spec) do
    {module, options} = module_options!(spec)
    own = name!(module)

    if function_exported?(module, :analyses, 1) do
      declared = module.analyses(options)

      unless is_list(declared) and declared != [] and Enum.all?(declared, &declaration?/1) do
        raise ArgumentError,
              "#{inspect(module)}.analyses/1 answers the names the module reports under, " <>
                "each `{name, opts}` with `doc:` (text) and `default:` (a boolean) for " <>
                "options, and at least one, got: #{inspect(declared)}"
      end

      names = Enum.map(declared, &elem(&1, 0))

      cond do
        own in names ->
          raise ArgumentError,
                "#{inspect(module)} declares #{inspect(own)}, which is its own name " <>
                  "(`name/0`): that name stands for all the names the module reports " <>
                  "under, and is none of them"

        names != Enum.uniq(names) ->
          raise ArgumentError,
                "#{inspect(module)}.analyses/1 declares a name twice: " <>
                  inspect(Enum.uniq(names -- Enum.uniq(names)))

        true ->
          declared =
            for {name, opts} <- declared do
              %{
                name: free!(module, name, "declares"),
                doc: Keyword.get_lazy(opts, :doc, &module.description/0),
                default: Keyword.get(opts, :default, true)
              }
            end

          # Nothing but the builder says which name a row is reported
          # under: without one every row would be a builder's failure.
          unless function_exported?(module, :finding, 2) do
            raise ArgumentError,
                  "#{inspect(module)} declares the names it reports under (`analyses/1`) " <>
                    "and has no `finding/2`, which is what says the name each row is " <>
                    "reported under: implement `finding/2`, or leave `analyses/1` out and " <>
                    "report under the module's one `name/0`"
          end

          declared
      end
    else
      [%{name: own, doc: module.description(), default: true}]
    end
  end

  defp declaration?({name, opts}) when is_atom(name) and is_list(opts) do
    Keyword.keyword?(opts) and Keyword.keys(opts) -- [:doc, :default] == [] and
      is_binary(Keyword.get(opts, :doc, "")) and is_boolean(Keyword.get(opts, :default, true))
  end

  defp declaration?(_other), do: false

  # A spec's module and its user's options.
  defp module_options!(module) when is_atom(module), do: module_options!({module, []})

  defp module_options!({module, opts}) when is_atom(module) and is_list(opts) do
    unless package?(module) do
      raise ArgumentError,
            "#{inspect(module)} is no analysis of a package's own: it implements " <>
              "`Argus.Analysis` and names its program with `rules/0` (a rule module)"
    end

    opts = Keyword.validate!(opts, [:inputs, :options])
    options = Keyword.get(opts, :options, [])

    unless Keyword.keyword?(options) do
      raise ArgumentError,
            "#{inspect(module)} takes its options as a keyword list, got: #{inspect(options)}"
    end

    {module, options}
  end

  @doc """
  The analysis ready to run: its program written with its inputs.

  `{:error, reason}` when the program cannot be written
  (`Argus.Analysis.Catalog.written/2`), a row that is no row of the
  input it is given to among the reasons (a value that is none of its
  column's): the program is linked to find that out, which a run does
  and reading a configuration does not. Raises `ArgumentError` for a
  module that cannot stand beside argus's analyses (its name is one of
  theirs, or a set's), an option that is not `inputs:`, an extractor
  that is none, rows for a relation argus's facts or a stage give, and
  rows for a relation the program does not declare as an input
  (`own_inputs/1`), which is read from the rule modules without linking
  them and so is found where the module is selected.

  `store:` is the blob store of the run (a `Roux.Blob`, or the root of
  one): the program is written under it, and under the default store
  without one. `project:` is the project the run analyzes, which
  `c:Argus.Analysis.project_inputs/1` is handed (`t:Argus.Analysis.project/0`;
  the current directory without one).
  """
  @spec load(Analysis.packaged(),
          store: Roux.Blob.t() | Path.t(),
          project: Analysis.project()
        ) ::
          {:ok, t()} | {:error, term()}
  def load(spec, run \\ []) when is_list(run) do
    [loaded] = load_each([spec], run)
    loaded
  end

  @doc """
  `load/2` for each of `specs`, in their order, each with its own
  answer: one whose program cannot be written does not cost the others
  theirs.

  A program is written once for the run: modules that name one rule
  module with the same rows share what the first wrote, and only the
  first's `load_us` counts it. (A warm run writes none:
  `Argus.Analysis.Catalog.written/3`.)
  """
  @spec load_each([Analysis.packaged()],
          store: Roux.Blob.t() | Path.t(),
          project: Analysis.project()
        ) :: [{:ok, t()} | {:error, term()}]
  def load_each(specs, run \\ []) when is_list(specs) and is_list(run) do
    {project, run} = Keyword.pop_lazy(run, :project, fn -> %{root: File.cwd!()} end)
    checked = Enum.map(specs, &checked(&1, project))

    {loaded, _written} =
      Enum.map_reduce(checked, %{}, fn {spec, extractors, inputs}, written ->
        module = module(spec)
        key = {module.rules(), inputs}

        {program, load_us, written} =
          case written do
            %{^key => program} ->
              {program, 0, written}

            _ ->
              {load_us, program} = :timer.tc(fn -> written(module.rules(), inputs, run) end)

              {program, load_us, Map.put(written, key, program)}
          end

        with {:ok, program} <- program do
          {{:ok,
            %__MODULE__{
              module: module,
              name: name!(module),
              names: Enum.map(declared!(spec), & &1.name),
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

  # Rows that are no rows of an input of the program's own are found
  # where the program is written, which is in the run, after the
  # configuration was read: the entry's own failure, answered as one,
  # where a raise would take down every analysis beside it.
  defp written(rules, inputs, run) do
    Catalog.written({:rules, rules}, inputs, run)
  rescue
    error in ArgumentError ->
      {:error, {:rules_not_written, rules, {:bad_input, Exception.message(error)}}}
  end

  @doc """
  What a spec gives its module beyond the module's own code: the rows
  of its program's inputs (the module's, each relation's replaced by
  the spec's; nil for a program with none) and its user's options. Two
  specs of one module that agree here are one analysis, and two that do
  not would be two programs under one name, which a selection refuses
  (`Argus.Analysis.Selection`).

  Raises `ArgumentError` as `load/2` does.
  """
  @spec given(Analysis.packaged()) :: {Analysis.inputs() | nil, keyword()}
  def given(spec) do
    {spec, _extractors, inputs} = checked(spec, :given)
    {_module, options} = module_options!(spec)
    {inputs, options}
  end

  # A spec, its package's own extractors and its inputs, each checked:
  # the rows the spec gives (`:given`), or with the module's own under
  # them, read from the run's project.
  defp checked(module, project) when is_atom(module), do: checked({module, []}, project)

  defp checked({module, opts} = spec, project) when is_atom(module) and is_list(opts) do
    {module, _options} = module_options!(spec)
    _name = name!(module)
    extractors = Enum.uniq(module.extractors()) -- Argus.Graph.Extraction.extractors()
    Argus.Run.check_extractors!(extractors)
    inputs = inputs(module, Keyword.get(opts, :inputs), project)
    if inputs, do: Argus.Run.check_inputs!(inputs, extractors)
    if inputs, do: declared_inputs!(module, inputs)
    {spec, extractors, inputs}
  end

  @doc """
  `Argus.Package.declared_inputs/1`: the inputs of the module's program
  that are its own (`Herbrand.Rules.inputs/1`, less what argus's facts,
  a stage or an extractor of the module's gives), or `:unknown` for a
  module whose rules are no rule module, which `load/2` says of it.
  Nothing is linked, so it is asked where a configuration is read.
  """
  @spec own_inputs(module()) :: [String.t()] | :unknown
  def own_inputs(module) when is_atom(module) do
    with {:ok, inputs} <- Argus.FlowLog.declared_inputs(module.rules()) do
      given =
        MapSet.new(
          Enum.map(Argus.Schema.names(), &Atom.to_string/1) ++
            for(
              extractor <- module.extractors(),
              relation <- extractor.relations(),
              do: Atom.to_string(relation)
            )
        )

      for relation <- inputs,
          name = Atom.to_string(relation),
          not MapSet.member?(given, name),
          Argus.Staged.columns(name) == :error,
          do: name
    else
      :error -> :unknown
    end
  end

  @doc """
  The message for rows given to `relation`, which is none of `declared`
  (the inputs a program declares): whose rows they are (`giver`), the
  relation as written, and the declared names nearest it, or all of
  them where none is near.
  """
  @spec undeclared_input(String.t(), String.t(), [String.t()]) :: String.t()
  def undeclared_input(giver, relation, declared) do
    near =
      declared
      |> Enum.map(&{String.jaro_distance(relation, &1), &1})
      |> Enum.filter(fn {distance, _name} -> distance >= 0.8 end)
      |> Enum.sort(:desc)
      |> Enum.map(&elem(&1, 1))

    names = fn names -> Enum.map_join(names, ", ", &"`#{&1}`") end

    hint =
      cond do
        declared == [] -> "which declares no input of its own"
        near == [] -> "whose inputs are #{names.(Enum.sort(declared))}"
        true -> "did you mean #{names.(near)}? (its inputs are #{names.(Enum.sort(declared))})"
      end

    "#{giver} gives rows to `#{relation}`, which is no input of the program: #{hint}"
  end

  # Rows for a relation the module's program does not declare as an
  # input are a name misspelt. Found here, where the entry is known,
  # they are a configuration's error at that entry; left to the run,
  # they were found when the program was linked, as an analysis that
  # reported nothing.
  defp declared_inputs!(module, inputs) do
    case own_inputs(module) do
      :unknown ->
        :ok

      declared ->
        for {relation, _rows} <- Enum.sort(inputs), relation not in declared do
          raise ArgumentError,
                undeclared_input(
                  "#{inspect(module)} (`inputs:`, or its `inputs/0`)",
                  relation,
                  declared
                ) <> " (#{inspect(module.rules())})"
        end

        :ok
    end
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
  def key(%__MODULE__{module: module, program: program, names: names}),
    do: {module, program, names}

  @doc """
  The name of a package's analysis (`c:Argus.Analysis.name/0`), which
  is none of argus's: not a built-in's, and not a set's. Raises
  `ArgumentError` otherwise, since a finding's analysis would then name
  two.
  """
  @spec name!(module()) :: atom()
  def name!(module) when is_atom(module), do: free!(module, module.name(), "is named")

  # A name of the module's that no analysis and no set of argus's has.
  defp free!(module, name, how) do
    cond do
      not is_atom(name) or name in [nil, true, false] ->
        raise ArgumentError, "#{inspect(module)} answers no name: #{inspect(name)}"

      name in Catalog.names() ->
        raise ArgumentError,
              "#{inspect(module)} #{how} #{inspect(name)}, which is one of argus's own " <>
                "analyses: a package's analysis has a name of its own"

      match?({:ok, _}, Analysis.set(name)) ->
        raise ArgumentError,
              "#{inspect(module)} #{how} #{inspect(name)}, which is a set of argus's " <>
                "analyses: a package's analysis has a name of its own"

      true ->
        name
    end
  end

  # The rows the analysis declares, each relation's replaced by the
  # caller's; nil when neither gives any (a program with no input of its
  # own). Where a spec is compared with another (`:given`), only the
  # caller's: a module's own are the same for every spec of it, and may
  # cost a read of the whole project.
  defp inputs(_module, given, :given), do: given && by_name(given)

  defp inputs(module, given, project) do
    declared =
      [
        function_exported?(module, :inputs, 0) && module.inputs(),
        function_exported?(module, :project_inputs, 1) && module.project_inputs(project)
      ]
      |> Enum.filter(& &1)
      |> Enum.map(&by_name/1)
      |> case do
        [] -> nil
        rows -> Enum.reduce(rows, &Map.merge(&2, &1))
      end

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
