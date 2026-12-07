defmodule Argus.Package do
  @moduledoc """
  A package of analyses, named once with its user's options.

  A package (`Argus.Analysis`, "An analysis of a package's own") gives
  its user one module to name, and takes its options as its user writes
  them, not as rows of its rules' relations:

      defmodule MyPkg do
        @behaviour Argus.Package

        @impl true
        def analyses(options) do
          _ = Keyword.validate!(options, unsupported_types: [])
          [MyPkg.Tensors]
        end

        @impl true
        def inputs(options) do
          %{unsupported_type: for(type <- options[:unsupported_types] || [], do: [Atom.to_string(type)])}
        end
      end

  It stands wherever a run names its analyses, alone or with options:

      # mix.exs
      argus: [analyses: [:default, {MyPkg, unsupported_types: [:c128]}]]

      Argus.run_analyses(modules, analyses: [:default, {MyPkg, unsupported_types: [:c128]}])

  and is there what `analyses/1` makes of it: each analysis module
  `c:analyses/1` answers, one for each program the package has, with
  the rows `c:inputs/1` answers (each relation's replacing the module's
  own `c:Argus.Analysis.inputs/0`) and the options themselves, which
  each module's `c:Argus.Analysis.analyses/1` is given. The names those
  modules report under are selected, overridden and ignored as argus's
  own are (`mix argus shapes`, `severity: [types: :error]`).

  ## Names that run only when asked for

  A package may offer a name it does not run by default, as argus does
  (`:ets`, `:blocking`). Its analysis module says so where it declares
  the name (`c:Argus.Analysis.analyses/1`, `default: false`), and may
  read the user's options to decide:

      @impl Argus.Analysis
      def analyses(options) do
        [
          shapes: [doc: "operands whose shapes do not meet"],
          types: [doc: "types a backend lacks"],
          backend: [doc: "what one backend computes differently", default: options[:backend] != nil]
        ]
      end

  A plain `mix argus` and the `:argus` compiler then run `shapes` and
  `types`. `backend` is run by its name (`mix argus backend`, or beside
  the package where the analyses are named, in a configuration or in
  `Argus.run_analyses/2`: `analyses: [:default, MyPkg, :backend]`) and
  by `mix argus --all`; `mix argus --list` shows all three and marks
  the two; `severity:` and `ignore:` take all three names.

  A `mix.exs` is read before the project's dependencies are loaded, and
  names the package's module without calling it: the entry is expanded
  when the configuration is loaded (`Argus.Config`), by which time the
  dependencies are.

  The callbacks raise `ArgumentError` for options the package does not
  take, which a configuration reports at the entry (`Argus.ConfigError`:
  `at: :argus → :analyses → MyPkg`), under the package's name: a message
  that does not name the module (`Keyword.validate!/2`'s) is given it.
  """

  alias Argus.Analysis.Packaged

  @typedoc "A package where a run names its analyses: its module, or its module and options."
  @type spec :: module() | {module(), keyword()}

  @doc """
  The package's analysis modules, for the options its user gave: one
  for each program it has, or those the options select. Where the
  package refuses an option is here.
  """
  @callback analyses(options :: keyword()) :: [module()]

  @doc """
  The rows of the package's programs' own inputs, for the options its
  user gave (`t:Argus.Analysis.inputs/0`): the same for every module
  `c:analyses/1` answers, so each module's program declares every
  relation named here as an input (one that does not reports nothing,
  and says which relation it lacks). Optional: without it each module
  has the rows it declares.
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
  The analysis modules one package stands for, each as a run takes it
  (`t:Argus.Analysis.packaged/0`): with the rows its options mean
  (`c:inputs/1`) and the options themselves.

  Raises `ArgumentError` for options that are no keyword list, and for
  a package whose `c:analyses/1` answers anything but analysis modules
  of a package's own.

      iex> Argus.Package.analyses({Argus.Test.Package, wide_from: 2})
      [{Argus.Test.Package.Kinds, inputs: %{at_least: [[2]]}, options: [wide_from: 2]}]
  """
  @spec analyses(spec()) :: [Argus.Analysis.packaged()]
  def analyses(module) when is_atom(module), do: analyses({module, []})

  def analyses({module, options}) when is_atom(module) do
    unless Keyword.keyword?(options) do
      raise ArgumentError,
            "#{inspect(module)} takes its options as a keyword list, got: #{inspect(options)}"
    end

    analyses = module.analyses(options)

    unless is_list(analyses) and analyses != [] and Enum.all?(analyses, &is_atom/1) and
             Enum.all?(analyses, &Packaged.package?/1) do
      raise ArgumentError,
            "#{inspect(module)}.analyses/1 answers the package's analysis modules (each " <>
              "implements `Argus.Analysis` with `rules/0`), got: #{inspect(analyses)}"
    end

    given =
      if(function_exported?(module, :inputs, 1), do: [inputs: module.inputs(options)], else: []) ++
        if(options == [], do: [], else: [options: options])

    for analysis <- analyses do
      if given == [], do: analysis, else: {analysis, given}
    end
  end
end
