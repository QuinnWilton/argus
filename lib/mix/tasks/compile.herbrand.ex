defmodule Mix.Tasks.Compile.Herbrand do
  @shortdoc "Checks the project's Herbrand programs"

  @moduledoc """
  A `Mix.Task.Compiler` that links and checks every Herbrand program the
  project defines. List it after the compiler that builds the modules:

      def project do
        [compilers: Mix.compilers() ++ [:herbrand], ...]
      end

  A program is a module that does `use Herbrand.Program, entry: ...`.
  Each is linked from its entry module (`Herbrand.Link`) and checked
  (`Herbrand.Check`). What is found comes back as compiler diagnostics,
  each at the file and line of the rule module it is in, and is printed
  as source frames. An error fails the build; a warning does not, unless
  the build is run with `--warnings-as-errors`.

  The programs are read as one project (`Herbrand.Check.project/1`): a
  relation of a module several programs include is reported as one no
  output depends on only when that is so in every one of them. A
  diagnostic several programs share is reported, and printed, once.

  ## What a run costs

  The task keeps a manifest: for each program, the digest of every rule
  module it was linked from, and what its check found. A run before which
  the project's modules were not compiled again does nothing. Otherwise
  each program's modules are asked their digests, and only a program one
  of whose modules changed (a statement, or the line of one) is linked
  and checked again. What an unchanged program's last check found is
  returned again, as the Elixir compiler returns a module's warnings
  while the module stands.

  ## Options

    * `--force` — check every program, whatever the manifest says.
    * `--warnings-as-errors` — fail the build when a program has a
      warning, as Mix's own compilers do: one found in this run, or one
      an earlier run found that still stands.
    * `--all-warnings` (`--no-all-warnings`) — print, and return, the
      warnings of programs this run did not check again as well as
      those it did (the default). Without it a run that checks some
      programs reports those alone, and so fails on those alone.
  """

  use Mix.Task.Compiler

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Link
  alias Herbrand.Program

  # Each child of an umbrella checks its own programs.
  @recursive true

  @switches [force: :boolean, warnings_as_errors: :boolean, all_warnings: :boolean]

  @manifest "compile.herbrand"
  @manifest_vsn 1

  @typedoc """
  What the manifest keeps of one program: its rule modules' digests, what
  its last check found, and how many times it has been checked.
  """
  @type entry :: %{
          digests: %{module() => binary()} | nil,
          diagnostics: [Diagnostic.t()],
          checks: non_neg_integer()
        }

  @impl Mix.Task.Compiler
  def run(args) do
    {opts, _rest, _invalid} = OptionParser.parse(args, switches: @switches)
    force? = Keyword.get(opts, :force, false)
    stamp = stamp()

    case read_manifest() do
      {^stamp, kept} when not force? ->
        # Nothing was compiled, so nothing is checked: what stands is
        # returned, and printed again as Mix prints a standing warning.
        print = if Keyword.get(opts, :all_warnings, true), do: Map.keys(kept), else: []
        status(diagnostics(kept, Map.keys(kept), print), [], opts)

      read ->
        kept = if read, do: elem(read, 1), else: %{}

        entries =
          for module <- programs(), into: %{} do
            {module, entry(module, kept[module], force?)}
          end

        checked = for {module, entry} <- entries, entry != kept[module], do: module
        write_manifest(stamp, entries)

        reported = if Keyword.get(opts, :all_warnings, true), do: Map.keys(entries), else: checked
        status(diagnostics(entries, reported, reported), checked, opts)
    end
  end

  # An error fails the build on every run, as a module that does not
  # compile does; a warning fails it when the build was asked to treat
  # warnings as errors; and a run that checked nothing did nothing.
  defp status(diagnostics, checked, opts) do
    cond do
      Enum.any?(diagnostics, &(&1.severity == :error)) ->
        {:error, diagnostics}

      diagnostics != [] and Keyword.get(opts, :warnings_as_errors, false) ->
        Mix.shell().error(
          "Herbrand's check failed due to warnings while using the --warnings-as-errors option"
        )

        {:error, diagnostics}

      checked == [] ->
        {:noop, diagnostics}

      true ->
        {:ok, diagnostics}
    end
  end

  @impl Mix.Task.Compiler
  def manifests, do: [manifest()]

  @impl Mix.Task.Compiler
  def clean do
    File.rm(manifest())
    :ok
  end

  @doc """
  What the manifest keeps of each program, by program module: `%{}`
  before the first run.
  """
  @spec entries() :: %{module() => entry()}
  def entries do
    case read_manifest() do
      {_stamp, entries} -> entries
      nil -> %{}
    end
  end

  # ---------------------------------------------------------------------------
  # Programs
  # ---------------------------------------------------------------------------

  # A program's entry: the kept one while every rule module's digest is
  # the one it was checked at, else a new check's.
  defp entry(module, kept, force?) do
    %{entry: entry} = module.__herbrand_program__()
    checks = if kept, do: kept.checks, else: 0

    case Link.digests(entry) do
      {:ok, digests} when not force? and kept != nil and kept.digests == digests ->
        kept

      {:ok, digests} ->
        %{digests: digests, diagnostics: Program.check(module), checks: checks + 1}

      # The modules do not even reach one another: the check says why,
      # and with no digests the next run checks again.
      {:error, _error} ->
        %{digests: nil, diagnostics: Program.check(module), checks: checks + 1}
    end
  end

  # The project's program modules, read from its compiled files: a
  # program module keeps an attribute that says it is one.
  defp programs do
    Mix.Project.compile_path()
    |> Path.join("*.beam")
    |> Path.wildcard()
    |> Enum.flat_map(fn beam ->
      case :beam_lib.chunks(String.to_charlist(beam), [:attributes]) do
        {:ok, {module, [attributes: attributes]}} ->
          if Keyword.has_key?(attributes, :herbrand_program), do: [module], else: []

        {:error, :beam_lib, _reason} ->
          []
      end
    end)
    |> Enum.filter(&loaded_from_project?/1)
    |> Enum.sort()
  end

  defp loaded_from_project?(module) do
    Code.ensure_loaded?(module) and function_exported?(module, :__herbrand_program__, 0)
  end

  # ---------------------------------------------------------------------------
  # The manifest
  # ---------------------------------------------------------------------------

  defp manifest, do: Path.join(Mix.Project.manifest_path(), @manifest)

  defp read_manifest do
    with {:ok, binary} <- File.read(manifest()),
         {@manifest_vsn, stamp, entries} when is_map(entries) <- decode(binary) do
      {stamp, entries}
    else
      _missing_or_other_version -> nil
    end
  end

  defp decode(binary) do
    :erlang.binary_to_term(binary)
  rescue
    ArgumentError -> nil
  end

  defp write_manifest(stamp, entries) do
    File.mkdir_p!(Path.dirname(manifest()))
    binary = :erlang.term_to_binary({@manifest_vsn, stamp, entries}, [:compressed])
    File.write!(manifest(), binary)
  end

  # What the Elixir compiler last wrote, as a digest of its manifest: it
  # writes one whenever it compiles a module, so while the digest stands
  # no module is another module than the one checked. A digest, not the
  # file's time: two compiles within one second are two compiles.
  defp stamp do
    Mix.Tasks.Compile.Elixir.manifests()
    |> Enum.map(fn path ->
      case File.read(path) do
        {:ok, binary} -> :erlang.md5(binary)
        {:error, _reason} -> nil
      end
    end)
    |> :erlang.term_to_binary()
    |> :erlang.md5()
  end

  # ---------------------------------------------------------------------------
  # Diagnostics
  # ---------------------------------------------------------------------------

  # The diagnostics of the programs in `reported` as Mix's, each once,
  # with every program read as one of the project's; those of the
  # programs in `printed` are printed.
  defp diagnostics(entries, reported, printed) do
    cwd = File.cwd!()

    found =
      entries
      |> Map.new(fn {module, %{digests: digests, diagnostics: found}} ->
        {module, {Map.keys(digests || %{}), found}}
      end)
      |> Check.project()

    of = fn modules ->
      for module <- Enum.sort(modules), diagnostic <- found[module], uniq: true, do: diagnostic
    end

    case of.(printed) do
      [] -> :ok
      printed -> print(printed, sources(printed, cwd))
    end

    all = of.(reported)
    sources = sources(all, cwd)
    all |> Enum.map(&mix_diagnostic(&1, sources, cwd)) |> Enum.uniq()
  end

  defp sources(diagnostics, cwd) do
    files =
      for %Diagnostic{span: span, labels: labels} <- diagnostics,
          %Diagnostic.Span{file: file} <- [span | Enum.map(labels, & &1.span)],
          uniq: true,
          do: file

    for file <- files,
        {:ok, text} <- [File.read(Path.expand(file, cwd))],
        into: %{},
        do: {file, text}
  end

  defp print(diagnostics, sources) do
    colors? = IO.ANSI.enabled?()

    for diagnostic <- diagnostics do
      text = Diagnostic.format(diagnostic, sources: sources, colors: colors?)
      Mix.shell().error([text, "\n"])
    end
  end

  defp mix_diagnostic(%Diagnostic{span: nil} = diagnostic, _sources, cwd) do
    %Mix.Task.Compiler.Diagnostic{
      file: Path.join(cwd, "mix.exs"),
      severity: diagnostic.severity,
      message: message(diagnostic),
      position: 0,
      compiler_name: "herbrand"
    }
  end

  defp mix_diagnostic(%Diagnostic{span: span} = diagnostic, sources, cwd) do
    {line, column, stop} = Diagnostic.locate(span, sources[span.file])

    %Mix.Task.Compiler.Diagnostic{
      file: Path.expand(span.file, cwd),
      severity: diagnostic.severity,
      message: message(diagnostic),
      position: {line, column},
      span: {line, stop},
      compiler_name: "herbrand"
    }
  end

  defp message(%Diagnostic{} = diagnostic) do
    label = if diagnostic.label, do: ": " <> diagnostic.label, else: ""
    help = if diagnostic.help, do: " (" <> diagnostic.help <> ")", else: ""
    "[#{diagnostic.code}] #{diagnostic.message}#{label}#{help}"
  end
end
