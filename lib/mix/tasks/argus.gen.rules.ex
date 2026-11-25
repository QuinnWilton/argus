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
    text = if layer == :types, do: Schema.datalog_types(), else: Schema.datalog_decls(layer)

    print(text,
      module: Keyword.fetch!(@targets, layer),
      types: Keyword.fetch!(@targets, :types),
      declare: if(layer == :types, do: Schema.types(), else: []),
      closed: if(layer == :types, do: Schema.closed(), else: []),
      sealed: if(layer == :types, do: Schema.sealed(), else: [])
    )
  end

  @doc """
  FlowLog text of declarations printed as a rule module's source:
  `render/1`, of any text.

    * `:module` — the module written;
    * `:file` — the file the module is written to (default `file/1`'s);
    * `:types` — the module the text's include of the types' file
      (`Argus.Schema.types_file/0`) names;
    * `:declare` — union types (`t:Argus.Values.type/0`) the module
      declares after what the text does. FlowLog's text spells no
      union, so a column of one is written in the text by the type's
      name alone, and the type is declared here, in the rules' own
      words: `type where :: at(site: instr_id) | nowhere()`;
    * `:closed` — closed types (`t:Argus.Schema.closed/0`) the module
      declares before the unions, for the same reason: `type try_kind
      :: one_of("try", "catch")`;
    * `:sealed` — the subtypes of the text that are sealed, each with
      the relations that make its values (`Argus.Schema.sealed/0`).
      FlowLog's text has no word for that either, so the printed
      declaration is given it: `type module_name :: subtype(symbol),
      made_by: [module_named]`.
  """
  @spec print(String.t(), keyword()) :: String.t()
  def print(text, opts) do
    module = Keyword.fetch!(opts, :module)
    types = Schema.types_file()

    # A layer includes the types by their file, which is the types' module.
    include = fn ^types, _line -> Keyword.fetch!(opts, :types) end
    file = Keyword.get_lazy(opts, :file, fn -> file(module) end)
    source = Printer.print_string(text, module: module, file: file, include: include).source
    source = Enum.reduce(Keyword.get(opts, :sealed, []), source, &seal/2)

    case {Keyword.get(opts, :closed, []), Keyword.get(opts, :declare, [])} do
      {[], []} -> source
      {closed, declared} -> declare(source, closed, declared)
    end
  end

  # A subtype's declaration with the relations that make its values.
  defp seal({type, makers}, source) do
    declared = "  type #{type} :: subtype("

    with [before, rest] <- String.split(source, declared, parts: 2),
         [parent, rest] <- String.split(rest, ")\n", parts: 2) do
      made_by = Enum.map_join(makers, ", ", &Atom.to_string/1)
      before <> declared <> parent <> "), made_by: [#{made_by}]\n" <> rest
    else
      _unprinted ->
        Mix.raise(
          "argus.gen.rules: `Argus.Schema.sealed/0` seals the type #{type}, and the types' " <>
            "printed module declares no `type #{type} :: subtype(...)` to seal"
        )
    end
  end

  # The closed types and then the union types, written before the
  # module's `end`.
  defp declare(source, closed, types) do
    body =
      case source |> String.split("\n") |> Enum.split(-2) do
        {body, ["end", ""]} ->
          body

        {_body, ending} ->
          Mix.raise(
            "argus.gen.rules: the types' printed module ends with #{inspect(ending)}, not " <>
              "with its `end` and a newline: the union types have nowhere to be written"
          )
      end

    commented = fn type ->
      doc = type |> Map.get(:doc, "") |> String.trim()
      if doc == "", do: [], else: Enum.map(String.split(doc, "\n"), &("# " <> &1))
    end

    closed =
      Enum.flat_map(closed, fn %{name: name, members: members} = type ->
        spelled = Enum.map_join(members, ", ", &inspect/1)
        [""] ++ commented.(type) ++ ["type #{name} :: one_of(#{spelled})"]
      end)

    declarations =
      closed ++
        Enum.flat_map(types, fn %{name: name, constructors: constructors} = type ->
          spelled = Enum.map_join(constructors, " | ", &constructor/1)
          [""] ++ commented.(type) ++ ["type #{name} :: #{spelled}#{limit(type)}"]
        end)

    # Twice: a union with an option after it (`bound:`) is laid out from
    # one line as `mix format` does not leave it, and from that as it does.
    (body ++ declarations ++ ["end", ""])
    |> Enum.join("\n")
    |> format()
    |> format()
    |> Kernel.<>("\n")
  end

  defp format(source) do
    source
    |> Code.format_string!(
      locals_without_parens: Herbrand.Rules.locals_without_parens(),
      line_length: 98
    )
    |> IO.iodata_to_binary()
  end

  # A type whose values a rule may build from others of it says how many
  # a program may hold (`Herbrand.Rules.type/2`).
  defp limit(%{limit: limit}) when is_integer(limit), do: ", bound: #{limit}"
  defp limit(_unbounded), do: ""

  defp constructor(%{name: name, fields: fields}) do
    spelled =
      Enum.map_join(fields, ", ", fn
        {field, {:value, type}} -> "#{field}: #{type}"
        {field, kind} -> "#{field}: #{kind}"
      end)

    "#{name}(#{spelled})"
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
