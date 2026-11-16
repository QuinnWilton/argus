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

      Argus.run_analyses(modules, analyses: [MyPkg])

  and is there what `expand/1` makes of it: each module `c:analyses/1`
  answers, with the rows `c:inputs/1` answers (each relation's replacing
  the analysis's own `c:Argus.Analysis.inputs/0`). So every analysis of
  the package is given the same rows, and those that name one rule
  module share one written program and one solve. The analyses report,
  and are selected, overridden and ignored, under their own names
  (`mix argus shapes`, `severity: [types: :error]`).

  A `mix.exs` is read before the project's dependencies are loaded, and
  names the package's module without calling it: the entry is expanded
  when the configuration is loaded (`Argus.Config`), by which time the
  dependencies are.

  Both callbacks raise `ArgumentError` for options the package does not
  take, which a configuration reports at the entry (`Argus.ConfigError`).
  """

  alias Argus.Analysis.Package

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

  @optional_callbacks inputs: 1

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
  A selection with each package in it replaced by its analyses, as
  `t:Argus.Analysis.Package.spec/0`s, in its place. Anything else (a
  name, a set, an analysis module) is left as it is, and so is a
  selection that is no list.

  Raises `ArgumentError` for options that are no keyword list, and for a
  package whose `analyses/1` answers anything but analysis modules of a
  package's own.
  """
  @spec expand(term()) :: term()
  def expand(selection) when is_list(selection) do
    Enum.flat_map(selection, fn entry ->
      if package?(entry), do: analyses(entry), else: [entry]
    end)
  end

  def expand(selection), do: selection

  @doc "The analyses of one package, each with the rows its options give (`expand/1`)."
  @spec analyses(spec()) :: [Package.spec()]
  def analyses(module) when is_atom(module), do: analyses({module, []})

  def analyses({module, options}) when is_atom(module) do
    unless Keyword.keyword?(options) do
      raise ArgumentError,
            "#{inspect(module)} takes its options as a keyword list, got: #{inspect(options)}"
    end

    analyses = module.analyses(options)

    unless is_list(analyses) and analyses != [] and Enum.all?(analyses, &Package.package?/1) and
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
end
