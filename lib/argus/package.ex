defmodule Argus.Package do
  @moduledoc """
  A package of analyses, named once with its user's options.

  A package that brings several analyses (`Argus.Analysis`, "An
  analysis of a package's own") gives its user one module to name, and
  takes its options as its user writes them, not as rows of its rules'
  relations:

      defmodule MyPkg do
        @behaviour Argus.Package

        @impl true
        def analyses(_options), do: [MyPkg.Analyses.Shapes, MyPkg.Analyses.Types]

        @impl true
        def inputs(options) do
          options = Keyword.validate!(options, unsupported_types: [])
          %{unsupported_type: for(type <- options[:unsupported_types], do: [Atom.to_string(type)])}
        end
      end

  It stands wherever a run names its analyses, alone or with options:

      # mix.exs
      argus: [analyses: [:default, {MyPkg, unsupported_types: [:c128]}]]

      Argus.run_analyses(modules, analyses: [:default, {MyPkg, unsupported_types: [:c128]}])

  and is there what `expand/1` makes of it: each module `c:analyses/1`
  answers, with the rows `c:inputs/1` answers (each relation's replacing
  the analysis's own `c:Argus.Analysis.inputs/0`). So every analysis of
  the package is given the same rows, and those that name one rule
  module share one written program and one solve. The analyses report,
  and are selected, overridden and ignored, under their own names
  (`mix argus shapes`, `severity: [types: :error]`).

  ## Analyses that run only when asked for

  A package may offer an analysis it does not run by default, as argus
  does (`:ets`, `:blocking`): `c:analyses/1` answers every analysis the
  package has, and the optional `c:default/1` those that run where the
  package is named and none of its analyses is:

      @impl true
      def analyses(_options), do: [Shapes, Types, Backend]

      @impl true
      def default(_options), do: [Shapes, Types]

  A plain `mix argus` and the `:argus` compiler then run `shapes` and
  `types`. `backend` is run by its name (`mix argus backend`, or beside
  the package where the analyses are named, in a configuration or in
  `Argus.run_analyses/2`: `analyses: [:default, MyPkg, :backend]`) and
  by `mix argus --all`; `mix argus --list` shows
  all three and marks the two; `severity:` and `ignore:` take all
  three names. Without `c:default/1` every analysis runs.

  A `mix.exs` is read before the project's dependencies are loaded, and
  names the package's module without calling it: the entry is expanded
  when the configuration is loaded (`Argus.Config`), by which time the
  dependencies are.

  The callbacks raise `ArgumentError` for options the package does not
  take, which a configuration reports at the entry (`Argus.ConfigError`:
  `at: :argus → :analyses → MyPkg`), under the package's name: a message
  that does not name the module (`Keyword.validate!/2`'s) is given it.

  ## Rows nobody claims

  Categories that share a report relation each skip the rows of the
  others' kinds (`c:Argus.Analysis.finding/2` answers `:skip`), and a
  row every category skips is reported by none: a kind added to the
  rules and to no category's list goes missing without a word. No run
  can say so, since a run that leaves out an analysis the package
  offers would say it of that analysis's rows. A package's tests can:

      test "every row the rules report is some analysis's" do
        assert {:ok, []} = Argus.Package.unclaimed(MyPkg, fixture_modules, store: tmp_dir)
      end

  `unclaimed/3` solves the package's programs over the modules and
  answers each row that every analysis the package offers skips, with
  its relation and the analyses that declare it.
  """

  alias Argus.Analysis.Packaged

  @typedoc "A package where a run names its analyses: its module, or its module and options."
  @type spec :: module() | {module(), keyword()}

  @doc """
  The package's analysis modules, for the options its user gave: all of
  them, or those the options select.
  """
  @callback analyses(options :: keyword()) :: [module()]

  @doc """
  The rows of the package's programs' own inputs, for the options its
  user gave (`t:Argus.Analysis.inputs/0`): the same for every analysis
  `c:analyses/1` answers. Optional: without it each analysis has the
  rows it declares.
  """
  @callback inputs(options :: keyword()) :: Argus.Analysis.inputs()

  @doc """
  The analyses that run where the package is named and none of its
  analyses is: some of those `c:analyses/1` answers for the same
  options, or none. Optional: without it every analysis runs.
  """
  @callback default(options :: keyword()) :: [module()]

  @optional_callbacks inputs: 1, default: 1

  @doc """
  Whether `spec` names a package: a loaded module (alone, or with
  options) that exports `analyses/1` and is no analysis itself.

      iex> Argus.Package.package?(:mailbox)
      false
  """
  @spec package?(term()) :: boolean()
  def package?({module, options}) when is_atom(module) and is_list(options),
    do: package?(module)

  def package?(module) when is_atom(module) and module not in [nil, true, false] do
    Code.ensure_loaded?(module) and function_exported?(module, :analyses, 1) and
      not function_exported?(module, :output_relations, 0)
  end

  def package?(_other), do: false

  @doc """
  A selection with each package in it replaced by the analyses it runs
  by default (`default/1`), as `t:Argus.Analysis.Packaged.spec/0`s, in
  its place. Anything else (a name, a set, an analysis module) is left
  as it is, and so is a selection that is no list.

  Raises `ArgumentError` for options that are no keyword list, and for a
  package whose `analyses/1` answers anything but analysis modules of a
  package's own, or whose `default/1` answers any that `analyses/1`
  does not.
  """
  @spec expand(term()) :: term()
  def expand(selection) when is_list(selection) do
    Enum.flat_map(selection, fn entry ->
      if package?(entry), do: default(entry), else: [entry]
    end)
  end

  def expand(selection), do: selection

  @doc """
  The analyses one package runs where none of its own is named, each
  with the rows its options give: what `c:default/1` answers, and every
  one of `analyses/1` for a package without it.
  """
  @spec default(spec()) :: [Packaged.spec()]
  def default(module) when is_atom(module), do: default({module, []})

  def default({module, options} = spec) when is_atom(module) do
    offered = analyses(spec)

    if function_exported?(module, :default, 1) do
      default = module.default(options)

      unless is_list(default) and Enum.all?(default, &is_atom/1) and
               default -- Enum.map(offered, &Packaged.module/1) == [] do
        raise ArgumentError,
              "#{inspect(module)}.default/1 answers the analyses that run when none is " <>
                "named, each one of those analyses/1 answers " <>
                "(#{inspect(Enum.map(offered, &Packaged.module/1))}), got: #{inspect(default)}"
      end

      Enum.filter(offered, &(Packaged.module(&1) in default))
    else
      offered
    end
  end

  @doc """
  Every analysis one package offers, each with the rows its options
  give: those it runs by default (`default/1`) and those a run names.
  """
  @spec analyses(spec()) :: [Packaged.spec()]
  def analyses(module) when is_atom(module), do: analyses({module, []})

  def analyses({module, options}) when is_atom(module) do
    unless Keyword.keyword?(options) do
      raise ArgumentError,
            "#{inspect(module)} takes its options as a keyword list, got: #{inspect(options)}"
    end

    analyses = module.analyses(options)

    unless is_list(analyses) and analyses != [] and Enum.all?(analyses, &Packaged.package?/1) and
             Enum.all?(analyses, &is_atom/1) do
      raise ArgumentError,
            "#{inspect(module)}.analyses/1 answers the package's analysis modules (each " <>
              "implements `Argus.Analysis` with `rules/0`), got: #{inspect(analyses)}"
    end

    if function_exported?(module, :inputs, 1) do
      inputs = module.inputs(options)
      for analysis <- analyses, do: {analysis, inputs: inputs}
    else
      analyses
    end
  end

  @doc """
  The rows nobody claims: the package's programs solved over `modules`
  (`Argus.analyze/3`, with its `opts`: `store:` among them), and each
  row of an output relation that every analysis the package offers
  (`analyses/1`, whether or not it runs by default) skips
  (`Argus.Analysis.Packaged.unclaimed/2`). `{:ok, []}` when each row is
  some analysis's; `{:error, reason}` when a program could not be
  solved.
  """
  @spec unclaimed(spec(), [atom() | String.t()], keyword()) ::
          {:ok, [Packaged.unclaimed()]} | {:error, term()}
  def unclaimed(package, modules, opts \\ []) when is_list(modules) and is_list(opts) do
    package
    |> analyses()
    |> Enum.group_by(&Packaged.module(&1).rules())
    |> Enum.sort()
    |> Enum.reduce_while({:ok, []}, fn {_rules, [first | _] = specs}, {:ok, unclaimed} ->
      # One solve answers every output of the program, whichever of
      # its analyses asks.
      case Argus.analyze(modules, first, opts) do
        {:ok, rows} ->
          skipped = Packaged.unclaimed(Enum.map(specs, &Packaged.module/1), rows)
          {:cont, {:ok, unclaimed ++ skipped}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
  end
end
