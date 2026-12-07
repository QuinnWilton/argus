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

  A relation no output depends on (`H0311`) is reported only where the
  project declares it. A program may include rule modules of another
  application (a dependency's), and reads the relations it needs of
  them; the others are dead to this project and not to their own, whose
  build is the one that reads all of its programs and can say. Without
  this a project built with `--warnings-as-errors` would fail on source
  it cannot edit.

  A program's lints (`Herbrand.Lint`, named by `use Herbrand.Program,
  lints: [...]`) run with its check. Once the programs have no error
  they are checked together (`Herbrand.Program.check_project/1`): a
  relation name that two rule modules declare is an error (`H1401`) even
  where no program includes both, and the lints that check the programs
  together run.

  ## What a run costs

  The task keeps a manifest: for each program, the digest of every rule
  module it was linked from, and what its check found. A run before which
  the project's modules were not compiled again, and every rule module a
  program reaches is still the one it was checked at (one of another
  application's is compiled without this project's knowing), does
  nothing. Otherwise each program's modules are asked their digests, and only a program one
  of whose modules changed (a statement, or the line of one) is linked
  and checked again. What an unchanged program's last check found is
  returned again, as the Elixir compiler returns a module's warnings
  while the module stands. A lint's module is part of what a program
  was checked with (`Herbrand.Lint.identity/1`): a lint compiled again,
  or whose fingerprint moved, checks its programs again, and the lints
  of the programs together run again when any program or lint changed.
  So are the program's own declaration (`use Herbrand.Program`'s
  options) and the checker itself (`checker/0`): a program whose
  `complete:` changed, and every program after Herbrand is upgraded or
  edited, is checked again.

  ## Options

    * `--force` — check every program, whatever the manifest says.
    * `--warnings-as-errors` — fail the build when a program has a
      warning, as Mix's own compilers do: one found in this run, or one
      an earlier run found that still stands.
    * `--all-warnings` (`--no-all-warnings`) — print, and return, the
      warnings of programs this run did not check again as well as
      those it did (the default). Without it a run that checks some
      programs reports the warnings of those alone, and one that checks
      none returns what stands without printing it. An error is
      reported, printed, and fails the build on every run whichever is
      given: a program that does not check is not made to by the next
      run's leaving it alone.
  """

  use Mix.Task.Compiler

  alias Herbrand.Check
  alias Herbrand.Diagnostic

  @unreached Herbrand.Diagnostic.Codes.code(:unreached_relation)
  alias Herbrand.Link
  alias Herbrand.Program

  # Each child of an umbrella checks its own programs.
  @recursive true

  @switches [force: :boolean, warnings_as_errors: :boolean, all_warnings: :boolean]

  @manifest "compile.herbrand"
  @manifest_vsn 3

  @typedoc """
  What the manifest keeps of one program: its rule modules' digests, its
  lints' identities, what else it was checked with (its own declaration
  and the checker's identity), what its last check found, and how many
  times it has been checked.
  """
  @type entry :: %{
          digests: %{module() => binary()} | nil,
          lints: %{module() => term()},
          checked_with: %{program: Program.declaration(), checker: binary()},
          diagnostics: [Diagnostic.t()],
          checks: non_neg_integer()
        }

  # What the manifest keeps of the lints of the programs together: what
  # they were run over (`nil` when they were not run), and what they found.
  @typep project :: %{key: term(), diagnostics: [Diagnostic.t()]}

  @impl Mix.Task.Compiler
  def run(args) do
    {opts, _rest, _invalid} = OptionParser.parse(args, switches: @switches)
    force? = Keyword.get(opts, :force, false)
    stamp = stamp()

    all? = Keyword.get(opts, :all_warnings, true)

    case current(read_manifest(), stamp, force?) do
      {:current, kept, project} ->
        # Nothing was compiled, so nothing is checked: what stands is
        # returned, and printed again as Mix prints a standing warning.
        print = if all?, do: Map.keys(kept), else: []
        together = if all?, do: project.diagnostics, else: errors(project.diagnostics)
        status(diagnostics(kept, Map.keys(kept), print) ++ together(together), [], opts)

      read ->
        {kept, kept_project} =
          case read do
            {_stamp, kept, project} -> {kept, project}
            nil -> {%{}, %{key: nil, diagnostics: []}}
          end

        checker = checker()

        entries =
          for module <- programs(), into: %{} do
            {module, entry(module, kept[module], checker, force?)}
          end

        checked = for {module, entry} <- entries, entry != kept[module], do: module
        project = project(entries, kept_project, force?)
        write_manifest(stamp, entries, project)

        reported = if all?, do: Map.keys(entries), else: checked

        together =
          if all? or project != kept_project,
            do: project.diagnostics,
            else: errors(project.diagnostics)

        status(diagnostics(entries, reported, reported) ++ together(together), checked, opts)
    end
  end

  # The manifest as one that needs no check: the project's modules are
  # the ones it was written after, and every rule module its programs
  # reached is the one they were checked at. The second is asked of the
  # modules themselves: one of another application's (a path dependency,
  # an umbrella sibling) is compiled again without a module of this
  # project being, since an include is no compile-time dependency, and
  # the Elixir compiler's manifest then stands while the program moved.
  defp current({stamp, kept, project}, stamp, false) do
    if Enum.all?(kept, fn {_program, entry} -> reached_stand?(entry) end),
      do: {:current, kept, project},
      else: {stamp, kept, project}
  end

  defp current(read, _stamp, _force?), do: read

  # A program that did not link has no digests, and is checked again.
  defp reached_stand?(%{digests: nil}), do: false

  defp reached_stand?(%{digests: digests}) do
    Enum.all?(digests, fn {module, digest} ->
      Herbrand.Rules.rules?(module) and module.__herbrand__(:digest) == digest
    end)
  end

  defp errors(diagnostics), do: Enum.filter(diagnostics, &Diagnostic.error?/1)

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
      {_stamp, entries, _project} -> entries
      nil -> %{}
    end
  end

  # ---------------------------------------------------------------------------
  # Programs
  # ---------------------------------------------------------------------------

  # A program's entry: the kept one while every rule module's digest is
  # the one it was checked at, and its declaration, its lints and the
  # checker are the ones it was checked with, else a new check's.
  defp entry(module, kept, checker, force?) do
    %{entry: entry, lints: lints} = declared = module.__herbrand_program__()
    checks = if kept, do: kept.checks, else: 0
    lints = Map.new(lints, &{&1, Herbrand.Lint.identity(&1)})
    checked_with = %{program: declared, checker: checker}

    case Link.digests(entry) do
      {:ok, digests}
      when not force? and kept != nil and kept.digests == digests and kept.lints == lints and
             kept.checked_with == checked_with ->
        kept

      {:ok, digests} ->
        %{
          digests: digests,
          lints: lints,
          checked_with: checked_with,
          diagnostics: Program.check(module),
          checks: checks + 1
        }

      # The modules do not even reach one another: the check says why,
      # and with no digests the next run checks again.
      {:error, _error} ->
        %{
          digests: nil,
          lints: lints,
          checked_with: checked_with,
          diagnostics: Program.check(module),
          checks: checks + 1
        }
    end
  end

  @doc """
  The identity of the checker a program is checked with: a digest of
  every module of Herbrand as it is compiled, so that it moves when
  Herbrand is upgraded or edited and stands while it is not. A rule
  module's digest is of its statements and says nothing of what reads
  them, so without this a program kept its last check's findings after
  the checker that made them had changed.
  """
  @spec checker() :: binary()
  def checker do
    digests =
      case :code.which(Check) do
        path when is_list(path) and path != [] ->
          dir = Path.dirname(List.to_string(path))

          for beam <- Path.wildcard(Path.join(dir, "Elixir.Herbrand{,.*}.beam")),
              {:ok, {module, digest}} <- [:beam_lib.md5(String.to_charlist(beam))],
              do: {module, digest}

        # Loaded from no file (cover-compiled, or defined in memory):
        # the checker's entry module stands for the rest.
        _no_file ->
          [{Check, Check.module_info(:md5)}]
      end

    digests |> Enum.sort() |> :erlang.term_to_binary() |> :erlang.md5()
  end

  # The lints of the programs together: what the last run found while
  # every program and every lint is the one it ran over, else a new
  # run's. They are not run over a program with an error, which the
  # program's own check reports: the next run tries again.
  @spec project(%{module() => entry()}, project(), boolean()) :: project()
  defp project(entries, kept, force?) do
    key =
      Map.new(entries, fn {module, entry} ->
        {module, {entry.digests, entry.lints, entry.checked_with}}
      end)

    broken? =
      Enum.any?(entries, fn {_module, entry} ->
        entry.digests == nil or Check.errors?(entry.diagnostics)
      end)

    cond do
      broken? -> %{key: nil, diagnostics: []}
      not force? and kept.key == key -> kept
      true -> %{key: key, diagnostics: Program.check_project(Enum.sort(Map.keys(entries)))}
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
         {@manifest_vsn, stamp, entries, %{key: _, diagnostics: _} = project}
         when is_map(entries) <- decode(binary) do
      {stamp, entries, project}
    else
      _missing_or_other_version -> nil
    end
  end

  defp decode(binary) do
    :erlang.binary_to_term(binary)
  rescue
    ArgumentError -> nil
  end

  defp write_manifest(stamp, entries, project) do
    File.mkdir_p!(Path.dirname(manifest()))
    binary = :erlang.term_to_binary({@manifest_vsn, stamp, entries, project}, [:compressed])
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
  # programs in `printed` are printed. An error of any program is
  # reported and printed whichever lists name it: it fails the build,
  # and a build does not fail without saying why.
  defp diagnostics(entries, reported, printed) do
    cwd = File.cwd!()

    found =
      entries
      |> Map.new(fn {module, %{digests: digests, diagnostics: found}} ->
        {module, {Map.keys(digests || %{}), found}}
      end)
      |> Check.project()

    own = own_modules()

    of = fn modules ->
      for module <- Enum.sort(Map.keys(entries)),
          diagnostic <- found[module],
          module in modules or Diagnostic.error?(diagnostic),
          not foreign_unreached?(diagnostic, own),
          uniq: true,
          do: diagnostic
    end

    case of.(printed) do
      [] -> :ok
      printed -> print(printed, sources(printed, cwd))
    end

    all = of.(reported)
    sources = sources(all, cwd)
    all |> Enum.map(&mix_diagnostic(&1, sources, cwd)) |> Enum.uniq()
  end

  # A relation no output depends on, declared in a rule module that is
  # not the project's: the project that declares it is the one to tell.
  defp foreign_unreached?(
         %Diagnostic{code: @unreached, span: %Diagnostic.Span{module: module}},
         own
       )
       when is_atom(module) and module != nil,
       do: not MapSet.member?(own, Atom.to_string(module))

  defp foreign_unreached?(%Diagnostic{}, _own), do: false

  # The modules the project compiles, by name, read from its compiled
  # files as the programs are: a dependency's modules are on the code
  # path too, and only the directory says whose a module is.
  defp own_modules do
    Mix.Project.compile_path()
    |> Path.join("*.beam")
    |> Path.wildcard()
    |> MapSet.new(&Path.basename(&1, ".beam"))
  end

  # What the lints of the programs together found, printed and as Mix's.
  defp together([]), do: []

  defp together(diagnostics) do
    cwd = File.cwd!()
    diagnostics = Enum.uniq(diagnostics)
    sources = sources(diagnostics, cwd)
    print(diagnostics, sources)
    diagnostics |> Enum.map(&mix_diagnostic(&1, sources, cwd)) |> Enum.uniq()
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
