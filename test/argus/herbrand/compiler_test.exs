defmodule Mix.Tasks.Compile.HerbrandTest do
  @moduledoc """
  The `:herbrand` compiler through the real chain: `mix compile` in a
  project written to a temporary directory, `:elixir` building its rule
  modules and `:herbrand` checking the program they make.

  The Mix project stack and the working directory are VM-wide, so the
  project is compiled in this module's peer (`Argus.Test.Peer`), which
  finds the compiler on the code path it was started with, as a project
  depending on Herbrand would.
  """

  use ExUnit.Case, async: true
  use Argus.Test.Peer

  alias Argus.Test.Fixture
  alias Argus.Test.Peer
  alias Mix.Tasks.Compile.Herbrand, as: Compiler

  @moduletag :project
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @edges """
  defmodule HerbrandFixture.Edges do
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    input weight(from: symbol, rows: number)
  end
  """

  @reach """
  defmodule HerbrandFixture.Reach do
    use Herbrand.Rules

    include HerbrandFixture.Edges

    relation reaches(from: symbol, to: symbol)
    output reaches

    rule reaches(f, t), do: edge(f, t)

    rule reaches(f, t) do
      reaches(f, m)
      edge(m, t)
    end
  end
  """

  @program """
  defmodule HerbrandFixture.Reachability do
    use Herbrand.Program, entry: HerbrandFixture.Reach
  end
  """

  setup_all do
    %{peer: Peer.start!()}
  end

  # A project of its own for each test: `Mix.Project.in_project/3` keeps
  # a project by its app, and a peer keeps the modules it compiled.
  setup %{tmp_dir: dir, test: test} do
    tag = :erlang.phash2(test)
    app = :"herbrand_fixture_#{tag}"
    rename = &String.replace(&1, "HerbrandFixture", "HerbrandFixture#{tag}")

    File.mkdir_p!(Path.join(dir, "lib"))

    File.write!(Path.join(dir, "mix.exs"), """
    defmodule HerbrandFixture#{tag}.MixProject do
      use Mix.Project

      def project do
        [
          app: #{inspect(app)},
          version: "0.1.0",
          elixir: "~> 1.18",
          compilers: Mix.compilers() ++ [:herbrand],
          deps: []
        ]
      end
    end
    """)

    File.write!(Path.join(dir, "lib/edges.ex"), rename.(@edges))
    File.write!(Path.join(dir, "lib/reach.ex"), rename.(@reach))
    File.write!(Path.join(dir, "lib/program.ex"), rename.(@program))

    %{
      project: {app, dir},
      rename: rename,
      program: Module.concat(["HerbrandFixture#{tag}", "Reachability"]),
      reach: Path.join(dir, "lib/reach.ex")
    }
  end

  defp in_project(peer, {app, dir}, fun) do
    Peer.run(peer, fn -> Mix.Project.in_project(app, dir, fn _module -> fun.() end) end)
  end

  # `mix compile`, with what the `:herbrand` compiler said and printed.
  defp compile! do
    {{status, diagnostics}, stderr} = Fixture.compile_io!()
    {status, Enum.filter(diagnostics, &(&1.compiler_name == "herbrand")), stderr}
  end

  # The Elixir compiler alone, so that the `:herbrand` compiler can be
  # run after it with options of its own.
  defp elixir! do
    Mix.Task.clear()

    assert {{:ok, []}, _printed} =
             ExUnit.CaptureIO.with_io(fn -> Mix.Task.run("compile.elixir") end)
  end

  # The `:herbrand` compiler alone, with what it printed.
  defp run(args), do: ExUnit.CaptureIO.with_io(:stderr, fn -> Compiler.run(args) end)

  # Every edit here changes the file's size, which the Elixir compiler
  # reads as a change whatever the file's time says.
  defp edit!(path, content), do: File.write!(path, content)

  defp checks(program), do: Compiler.entries()[program].checks

  test "a clean compile reports nothing, and a second does no checking", ctx do
    %{peer: peer, project: project, program: program} = ctx

    in_project(peer, project, fn ->
      assert {:ok, [], ""} = compile!()
      assert %{^program => %{checks: 1, diagnostics: [], digests: digests}} = Compiler.entries()
      assert map_size(digests) == 2

      assert [manifest] = Compiler.manifests()
      assert File.regular?(manifest)
      written = File.stat!(manifest).mtime

      assert {:noop, [], ""} = compile!()
      assert checks(program) == 1
      assert File.stat!(manifest).mtime == written
    end)
  end

  test "a rule's error is a compiler diagnostic at its file and line, and fails the build", ctx do
    %{peer: peer, project: project, program: program, reach: reach, rename: rename} = ctx

    in_project(peer, project, fn ->
      assert {:ok, [], ""} = compile!()

      broken = String.replace(rename.(@reach), "edge(m, t)", "edge(m, t)\n    weight(t, m)")
      edit!(reach, broken)

      assert {:error, [diagnostic], printed} = compile!()

      assert %Mix.Task.Compiler.Diagnostic{
               severity: :error,
               compiler_name: "herbrand",
               position: {14, 15},
               span: {14, 16}
             } = diagnostic

      assert diagnostic.file == Path.join(File.cwd!(), "lib/reach.ex")
      assert diagnostic.message =~ "[H0401] field types disagree: `m` is a `number` here"

      assert printed =~ "error[H0401]: field types disagree"
      assert printed =~ "lib/reach.ex:14:15"
      assert printed =~ "`m` is a `symbol` here (`reaches.to`)"
      assert checks(program) == 2

      # The error stands until the rule changes: the build fails again
      # and says why again, and nothing is checked again.
      assert {:error, [^diagnostic], ^printed} = compile!()
      assert checks(program) == 2

      edit!(reach, rename.(@reach))
      assert {:ok, [], ""} = compile!()
      assert checks(program) == 3
    end)
  end

  test "editing a rule module rechecks, and an edit that changes no statement does not", ctx do
    %{peer: peer, project: project, program: program, reach: reach, rename: rename} = ctx

    in_project(peer, project, fn ->
      assert {:ok, [], ""} = compile!()
      before = Compiler.entries()[program].digests

      # A comment where a blank line was: the module is compiled again
      # and is the same statements on the same lines.
      edit!(
        reach,
        String.replace(
          rename.(@reach),
          "\n\n  rule reaches(f, t), do",
          "\n  # Base.\n  rule reaches(f, t), do"
        )
      )

      assert {_compiled, [], ""} = compile!()
      assert checks(program) == 1
      assert Compiler.entries()[program].digests == before

      edit!(reach, String.replace(rename.(@reach), "edge(m, t)", "edge(m, t)\n    edge(t, m)"))
      assert {:ok, [], ""} = compile!()
      assert checks(program) == 2
      refute Compiler.entries()[program].digests == before
    end)
  end

  test "an included module compiled again is the program's next link, with no build of it", ctx do
    %{peer: peer, project: {_app, dir} = project, program: program, rename: rename} = ctx

    # The program reads `hop`, which the module its entry includes
    # derives: an edit there is an edit of no file the program module
    # is written in or depends on.
    edges = fn rule ->
      rename.("""
      defmodule HerbrandFixture.Edges do
        use Herbrand.Rules

        input edge(from: symbol, to: symbol)
        relation hop(from: symbol, to: symbol)

        #{rule}
      end
      """)
    end

    File.write!(Path.join(dir, "lib/edges.ex"), edges.("rule hop(f, t), do: edge(f, t)"))

    File.write!(
      Path.join(dir, "lib/reach.ex"),
      rename.("""
      defmodule HerbrandFixture.Reach do
        use Herbrand.Rules

        include HerbrandFixture.Edges

        relation reaches(from: symbol, to: symbol)
        output reaches

        rule reaches(f, t), do: hop(f, t)
      end
      """)
    )

    in_project(peer, project, fn ->
      inputs = %{edge: [["a", "b"]]}
      beam = Path.join(Mix.Project.compile_path(), "#{program}.beam")
      built = fn -> :beam_lib.md5(String.to_charlist(beam)) end

      assert {:ok, [], ""} = compile!()
      assert {:ok, before} = Herbrand.Program.digest(program)
      assert {:ok, %{"reaches" => [["a", "b"]]}} = Herbrand.solve(program, inputs)
      assert {:ok, {^program, md5}} = built.()
      assert program.module_info(:md5) == md5

      edit!(Path.join(dir, "lib/edges.ex"), edges.("rule hop(to, from), do: edge(from, to)"))
      assert {:ok, [], ""} = compile!()

      # The rules solved are the rules as edited, and the digest says
      # they are other rules. The program module is the file it was:
      # it holds its options, and its own digest moves with those alone.
      assert {:ok, %{"reaches" => [["b", "a"]]}} = Herbrand.solve(program, inputs)
      assert {:ok, prepared} = Herbrand.FlowLog.prepare(program)
      assert prepared.text =~ "hop(to, from)"
      assert {:ok, moved} = Herbrand.Program.digest(program)
      assert moved != before
      assert {:ok, {^program, ^md5}} = built.()
      assert program.module_info(:md5) == md5
      assert checks(program) == 2

      # An edit that changes no statement compiles the module again and
      # leaves the program the one it was.
      edit!(
        Path.join(dir, "lib/edges.ex"),
        edges.("# Backwards.\n  rule hop(to, from), do: edge(from, to)")
      )

      assert {_compiled, [], ""} = compile!()
      assert {:ok, ^moved} = Herbrand.Program.digest(program)
    end)
  end

  test "a warning is reported on every run and fails nothing", ctx do
    %{peer: peer, project: project, program: program, reach: reach, rename: rename} = ctx

    in_project(peer, project, fn ->
      edit!(
        reach,
        String.replace(
          rename.(@reach),
          "  rule reaches(f, t), do: edge(f, t)\n",
          "  rule reaches(f, t), do: edge(f, t)\n  rule edge(t, f), do: reaches(f, t)\n"
        )
      )

      assert {:ok, [warning], printed} = compile!()
      assert %{severity: :warning, position: {10, 8}} = warning
      assert warning.message =~ "[H0310] this rule derives `edge`, which is an input"
      assert printed =~ "warning[H0310]"

      # A warning that stands is printed again, as Mix prints a
      # module's while the module stands.
      assert {:noop, [^warning], ^printed} = compile!()
      assert checks(program) == 1
    end)
  end

  test "--warnings-as-errors fails on a warning, found now or standing", ctx do
    %{peer: peer, project: project, program: program, reach: reach, rename: rename} = ctx

    derived = fn rule ->
      String.replace(
        rename.(@reach),
        "  rule reaches(f, t), do: edge(f, t)\n",
        "  rule reaches(f, t), do: edge(f, t)\n  #{rule}\n"
      )
    end

    in_project(peer, project, fn ->
      edit!(reach, derived.("rule edge(t, f), do: reaches(f, t)"))
      assert {:ok, [warning], _printed} = compile!()

      assert {{:error, [^warning]}, printed} = run(["--warnings-as-errors"])
      assert printed =~ "warning[H0310]"
      assert printed =~ "--warnings-as-errors"
      assert checks(program) == 1

      assert {{:error, [^warning]}, printed} = run(["--force", "--warnings-as-errors"])
      assert printed =~ "warning[H0310]"
      assert checks(program) == 2

      # Without the flag a standing warning fails nothing, and
      # `--no-all-warnings` returns it without printing it again.
      assert {{:noop, [^warning]}, ""} = run(["--no-all-warnings"])

      # A rule that says it extends the input is no warning.
      edit!(reach, derived.("rule edge(t, f), derives_input: true, do: reaches(f, t)"))
      assert {:ok, [], ""} = compile!()
      assert {{:noop, []}, ""} = run(["--warnings-as-errors"])
    end)
  end

  test "--no-all-warnings reports only the programs a run checks", ctx do
    %{peer: peer, project: project, rename: rename, tmp_dir: dir} = ctx

    # A second program, of a module of its own, with a warning.
    File.write!(
      Path.join(dir, "lib/echo.ex"),
      rename.("""
      defmodule HerbrandFixture.Echo do
        use Herbrand.Rules

        input said(word: symbol)
        relation heard(word: symbol)
        output heard
        rule heard(w), do: said(w)
        rule said(w), do: heard(w)
      end

      defmodule HerbrandFixture.Echoing do
        use Herbrand.Program, entry: HerbrandFixture.Echo
      end
      """)
    )

    in_project(peer, project, fn ->
      assert {:ok, [warning], _printed} = compile!()
      assert warning.message =~ "[H0310] this rule derives `said`"

      # The first program's rule changes: it is checked again, and the
      # second's warning stands.
      reach = Path.join(dir, "lib/reach.ex")
      edited = String.replace(rename.(@reach), "edge(m, t)", "edge(m, t)\n    edge(t, m)")

      edit!(reach, edited)
      elixir!()
      assert {{:ok, []}, ""} = run(["--no-all-warnings", "--warnings-as-errors"])

      edit!(reach, rename.(@reach))
      elixir!()
      assert {{:error, [^warning]}, printed} = run(["--warnings-as-errors"])
      assert printed =~ "warning[H0310]"
    end)
  end

  test "--force checks again, and clean forgets", ctx do
    %{peer: peer, project: project, program: program} = ctx

    in_project(peer, project, fn ->
      assert {:ok, [], ""} = compile!()
      assert {:ok, []} = Compiler.run(["--force"])
      assert checks(program) == 2

      assert :ok = Compiler.clean()
      assert Compiler.entries() == %{}
      refute File.exists?(hd(Compiler.manifests()))

      assert {:ok, []} = Compiler.run([])
      assert checks(program) == 1
    end)
  end

  test "modules that do not link are an error at the include", ctx do
    %{peer: peer, project: project, program: program, reach: reach, rename: rename} = ctx

    in_project(peer, project, fn ->
      edit!(reach, String.replace(rename.(@reach), "Edges", "Nowhere"))

      assert {:error, [diagnostic], printed} = compile!()
      assert diagnostic.message =~ "[H0106]"
      assert diagnostic.message =~ "which is not a rule module"
      assert printed =~ "error[H0106]"
      assert %{digests: nil, checks: 1} = Compiler.entries()[program]
    end)
  end

  test "a relation one program reads is not reported as unread in another", ctx do
    %{peer: peer, project: project, rename: rename, tmp_dir: dir} = ctx

    # The library gains two relations: one a second program reads, one
    # that nothing does.
    library =
      String.replace(
        rename.(@edges),
        "  input weight(from: symbol, rows: number)\n",
        """
          input weight(from: symbol, rows: number)
          relation heavy(from: symbol)
          rule heavy(f), do: weight(f, _)
          relation light(from: symbol)
          rule light(f), do: weight(f, _)
        """
      )

    File.write!(Path.join(dir, "lib/edges.ex"), library)

    File.write!(
      Path.join(dir, "lib/weights.ex"),
      rename.("""
      defmodule HerbrandFixture.Weights do
        use Herbrand.Rules

        include HerbrandFixture.Edges

        relation out(from: symbol)
        output out
        rule out(f), do: heavy(f)
      end

      defmodule HerbrandFixture.Weighing do
        use Herbrand.Program, entry: HerbrandFixture.Weights
      end
      """)
    )

    in_project(peer, project, fn ->
      # Both programs include the library, and each alone would warn of
      # what the other reads; `light` is reported, and once.
      assert {:ok, [warning], printed} = compile!()
      assert warning.message =~ "[H0311] no output depends on relation `light`"
      assert warning.file == Path.join(File.cwd!(), "lib/edges.ex")
      assert length(String.split(printed, "warning[H0311]")) == 2
      refute printed =~ "relation `heavy`"
    end)
  end

  test "a relation no output depends on is reported only where the project declares it", ctx do
    %{peer: peer, project: {_app, dir} = project, program: program, rename: rename} = ctx

    # The project includes a rule module of another application and
    # reads one of its two relations, and leaves one of its own unread.
    consumer = fn own ->
      rename.("""
      defmodule HerbrandFixture.Reach do
        use Herbrand.Rules

        include Herbrand.Test.ForeignRules

        relation reaches(x: symbol)
        output reaches
        #{own}
        rule reaches(x), do: known(x)
      end
      """)
    end

    idle = "relation idle(x: symbol)\n  rule idle(x), do: known(x)"
    File.write!(Path.join(dir, "lib/reach.ex"), consumer.(idle))

    in_project(peer, project, fn ->
      assert {:ok, [warning], printed} = compile!()
      assert warning.message =~ "[H0311] no output depends on relation `idle`"
      assert warning.file == Path.join(File.cwd!(), "lib/reach.ex")
      refute printed =~ "relation `spare`"

      # The check found both: only the report leaves the other
      # application's out.
      unreached =
        for %{code: "H0311", span: span} <- Compiler.entries()[program].diagnostics,
            do: span.module

      assert Herbrand.Test.ForeignRules in unreached
      assert length(unreached) == 2

      # With its own relation gone the project has no warning, so
      # another application's source cannot fail its build.
      edit!("lib/reach.ex", consumer.(""))
      elixir!()
      assert {{:ok, []}, ""} = run(["--warnings-as-errors"])

      assert [Herbrand.Test.ForeignRules] =
               for(
                 %{code: "H0311", span: span} <- Compiler.entries()[program].diagnostics,
                 do: span.module
               )
    end)
  end

  # A lint of one program (a rule may not read `weight`) and of the
  # programs together (there may be no more than `@limit` of them).
  @lint """
  defmodule HerbrandFixture.Lint do
    @behaviour Herbrand.Lint

    alias Herbrand.Diagnostic
    alias Herbrand.IR
    alias Herbrand.Lint

    @limit 1

    @impl true
    def program(%{linked: linked}) do
      for {%IR.Rule{} = rule, index} <- Enum.with_index(linked.program.statements),
          "weight" in Lint.reads(rule) do
        %Diagnostic{
          severity: :error,
          code: "F001",
          message: "this rule reads `weight`",
          span: Lint.span(linked, [index], "weight"),
          help: "read `edge`"
        }
      end
    end

    @impl true
    def project(programs) when length(programs) > @limit do
      [%Diagnostic{severity: :warning, code: "F002", message: "too many programs"}]
    end

    def project(_programs), do: []
  end
  """

  test "a program's lints run with its check, and again when the lint changes", ctx do
    %{peer: peer, project: project, program: program, reach: reach, rename: rename, tmp_dir: dir} =
      ctx

    lint = Path.join(dir, "lib/lint.ex")
    File.write!(lint, rename.(@lint))

    File.write!(
      Path.join(dir, "lib/program.ex"),
      rename.("""
      defmodule HerbrandFixture.Reachability do
        use Herbrand.Program, entry: HerbrandFixture.Reach, lints: [HerbrandFixture.Lint]
      end

      defmodule HerbrandFixture.Again do
        use Herbrand.Program, entry: HerbrandFixture.Reach, lints: [HerbrandFixture.Lint]
      end
      """)
    )

    in_project(peer, project, fn ->
      # Two programs, where the lint of them together allows one.
      assert {:ok, [together], printed} = compile!()
      assert together.message == "[F002] too many programs"
      assert together.severity == :warning
      assert printed =~ "warning[F002]: too many programs"
      assert %{lints: lints, checks: 1} = Compiler.entries()[program]
      assert [{_lint, {md5, nil}}] = Map.to_list(lints)
      assert is_binary(md5)

      # It stands, as a program's own warning does, and nothing runs again.
      assert {:noop, [^together], ^printed} = compile!()
      assert checks(program) == 1

      # A rule the lint refuses: an error at the rule, which fails the build.
      edit!(
        reach,
        String.replace(rename.(@reach), "edge(m, t)\n", "edge(m, t)\n    weight(m, _)\n")
      )

      assert {:error, [diagnostic], printed} = compile!()
      assert diagnostic.message == "[F001] this rule reads `weight` (read `edge`)"
      assert diagnostic.severity == :error
      assert diagnostic.file == Path.join(File.cwd!(), "lib/reach.ex")
      assert {11, _column} = diagnostic.position
      assert printed =~ "error[F001]: this rule reads `weight`"
      assert checks(program) == 2

      # The lint edited, the rules as they were: every program that
      # names it is checked again, and the lints of the programs
      # together run again.
      edit!(reach, rename.(@reach))
      assert {:ok, [^together], _printed} = compile!()
      assert checks(program) == 3

      edit!(lint, String.replace(rename.(@lint), "@limit 1", "@limit 20"))
      assert {:ok, [], ""} = compile!()
      assert checks(program) == 4
    end)
  end
end
