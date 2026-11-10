defmodule Mix.Tasks.Argus.Gen.Rules do
  @shortdoc "Regenerates the fact relations' rule modules from Argus.Schema"

  @moduledoc """
  Writes the rule modules that declare argus's fact relations
  (`Argus.Rules.Base`, `Argus.Rules.Layer2`, `Argus.Rules.Priors` and
  `Argus.Rules.Project`, under `lib/argus/rules/`) and the types of
  their columns (`Argus.Rules.Types`) from `Argus.Schema`.

  A fact relation's declaration has to agree with the column order
  `Argus.Pipeline.Emit` writes. FlowLog cannot check that: a field
  swapped between two `symbol` columns parses and silently joins the
  wrong values. So the declarations are not written by hand. Each
  layer's are rendered from the schema as FlowLog text
  (`Argus.Schema.datalog_decls/1`), read into Herbrand's IR, and printed
  as a rule module (`Herbrand.Dl.Printer`), the schema's prose as each
  relation's `@doc`. A column the schema says holds a function's ID, an
  instruction's or a label is declared with that type
  (`Argus.Schema.datalog_types/0`, printed as `Argus.Rules.Types`, which
  every layer includes), so the rules cannot join one against another.

      mix argus.gen.rules           # rewrite the generated modules
      mix argus.gen.rules --check   # verify they match; exit 1 if not

  `--check` is what CI runs, and the test suite holds the same. Editing
  a relation in `Argus.Schema` and forgetting to regenerate fails the
  build rather than producing facts that decode wrongly.
  """

  use Mix.Task

  alias Argus.Schema
  alias Herbrand.Dl.Printer

  @targets [
    types: Argus.Rules.Types,
    layer_1: Argus.Rules.Base,
    layer_2: Argus.Rules.Layer2,
    layer_3: Argus.Rules.Priors,
    layer_4: Argus.Rules.Project
  ]

  @typedoc "A part of the schema that has a generated rule module: a layer, or the types."
  @type layer :: :types | :layer_1 | :layer_2 | :layer_3 | :layer_4

  @doc "The generated rule module of the schema's types and of each of its layers."
  @spec targets() :: [{layer(), module()}]
  def targets, do: @targets

  @doc "The file a generated rule module is written to, relative to argus's root."
  @spec file(module()) :: Path.t()
  def file(module) do
    Path.join("lib/argus/rules", Path.rootname(Argus.Rules.path(module)) <> ".ex")
  end

  @doc "The source of a layer's rule module, as the schema has it now."
  @spec render(layer()) :: String.t()
  def render(layer) do
    module = Keyword.fetch!(@targets, layer)
    types = Schema.types_file()

    text = if layer == :types, do: Schema.datalog_types(), else: Schema.datalog_decls(layer)

    # A layer includes the types by their file, which is this module's.
    include = fn ^types, _line -> Keyword.fetch!(@targets, :types) end
    Printer.print_string(text, module: module, file: file(module), include: include).source
  end

  @impl Mix.Task
  def run(args) do
    {opts, _, _} = OptionParser.parse(args, strict: [check: :boolean])
    check? = Keyword.get(opts, :check, false)

    results = Enum.map(@targets, &process(&1, check?))

    if check? do
      case Enum.reject(results, &match?({:ok, _}, &1)) do
        [] ->
          Mix.shell().info("the generated rule modules are up to date")

        stale ->
          Mix.raise("""
          Generated rule modules are stale:

          #{Enum.map_join(stale, "\n", fn {_, path, why} -> "  #{path} — #{why}" end)}

          Run `mix argus.gen.rules` and commit the result.
          """)
      end
    end
  end

  defp process({layer, module}, check?) do
    path = target_path(module)
    expected = render(layer)

    cond do
      not check? ->
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, expected)
        Mix.shell().info("wrote #{Path.relative_to_cwd(path)}")
        {:ok, path}

      not File.exists?(path) ->
        {:stale, path, "missing"}

      File.read!(path) != expected ->
        {:stale, path, "does not match Argus.Schema"}

      true ->
        {:ok, path}
    end
  end

  # The source tree of argus itself: regenerating a checked-in module
  # only makes sense there, never in a project that depends on argus.
  defp target_path(module) do
    unless Mix.Project.config()[:app] == :argus_beam do
      Mix.raise(
        "mix argus.gen.rules regenerates argus's own checked-in rule modules and " <>
          "must be run from the argus project, not from a project that depends on it."
      )
    end

    Path.join(File.cwd!(), file(module))
  end
end
