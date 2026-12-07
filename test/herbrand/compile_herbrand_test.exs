defmodule Herbrand.CompileHerbrandTest do
  @moduledoc """
  What the `:herbrand` compiler checks a program again for: `mix
  compile` in a project written to a temporary directory, the Elixir
  compiler building its rule modules and `:herbrand` checking the
  program they make.

  The Mix project stack and the working directory are the VM's, so this
  module is not async: it runs when no other test does. It runs in the
  VM of whatever suite holds it, a host's too, so it leaves that VM as
  it found it: the project consolidates no protocol (consolidating
  purges every protocol the VM has loaded), only the project's own
  tasks are run again, and the code path is put back.
  """

  use ExUnit.Case, async: false

  alias Mix.Tasks.Compile.Herbrand, as: Compiler

  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  # `loose` is read and nothing derives it or gives it: an error of a
  # complete program (`H0312`), and none of one that is not.
  @rules """
  defmodule HerbrandCompiled.Reach do
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    relation loose(node: symbol)

    relation reaches(from: symbol, to: symbol)
    output reaches

    rule reaches(f, t) do
      edge(f, t)
      loose(f)
    end
  end
  """

  @program """
  defmodule HerbrandCompiled.Reachability do
    use Herbrand.Program, entry: HerbrandCompiled.Reach, complete: true
  end
  """

  # A project of its own for each test: Mix keeps a project by its app,
  # and the VM keeps the modules it compiled.
  setup %{tmp_dir: dir, test: test} do
    tag = :erlang.phash2(test)
    app = :"herbrand_compiled_#{tag}"
    rename = &String.replace(&1, "HerbrandCompiled", "HerbrandCompiled#{tag}")

    File.mkdir_p!(Path.join(dir, "lib"))

    File.write!(Path.join(dir, "mix.exs"), """
    defmodule HerbrandCompiled#{tag}.MixProject do
      use Mix.Project

      def project do
        [
          app: #{inspect(app)},
          version: "0.1.0",
          elixir: "~> 1.18",
          compilers: Mix.compilers() ++ [:herbrand],
          consolidate_protocols: false,
          deps: []
        ]
      end
    end
    """)

    File.write!(Path.join(dir, "lib/reach.ex"), rename.(@rules))
    File.write!(Path.join(dir, "lib/program.ex"), rename.(@program))

    %{
      project: {app, dir},
      rename: rename,
      program: Module.concat(["HerbrandCompiled#{tag}", "Reachability"]),
      declared: Path.join(dir, "lib/program.ex")
    }
  end

  defp in_project({app, dir}, fun) do
    paths = :code.get_path()

    try do
      Mix.Project.in_project(app, dir, fn _module -> fun.() end)
    after
      Enum.each(:code.get_path() -- paths, &:code.del_path/1)
    end
  end

  # `mix compile`, with what the `:herbrand` compiler said. The tasks a
  # compile runs are let run again for this project alone:
  # `Mix.Task.clear/0` would forget what the suite's own project ran.
  defp compile!(args \\ []) do
    compilers = for compiler <- Mix.Project.config()[:compilers], do: "compile.#{compiler}"
    Enum.each(["compile", "compile.all" | compilers], &Mix.Task.reenable/1)

    {{{status, diagnostics}, _stdout}, _stderr} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        ExUnit.CaptureIO.with_io(fn ->
          Mix.Task.run("compile", ["--return-errors", "--no-prune-code-paths" | args])
        end)
      end)

    {status,
     for(%{compiler_name: "herbrand"} = diagnostic <- diagnostics, do: diagnostic.message)}
  end

  defp checks(program), do: Compiler.entries()[program].checks

  test "a program whose own options change is checked again", ctx do
    %{project: project, program: program, declared: declared, rename: rename} = ctx

    in_project(project, fn ->
      assert {:error, [message]} = compile!()
      assert message =~ "[H0312]"
      assert checks(program) == 1

      # The rule modules are the ones checked before: only the program's
      # own declaration moved, and what the last check found is no
      # longer what a check finds.
      File.write!(
        declared,
        rename.(String.replace(@program, "complete: true", "complete: false"))
      )

      assert {:ok, []} = compile!()
      assert checks(program) == 2

      assert {:noop, []} = compile!()
      assert checks(program) == 2
    end)
  end

  # A build is not made to pass by being run again: an error stands on
  # every run, whether or not the run was asked for the warnings of
  # programs it did not check.
  test "a standing error fails every run, with --no-all-warnings too", ctx do
    %{project: project, program: program, rename: rename} = ctx
    {_app, dir} = project

    in_project(project, fn ->
      assert {:error, [message]} = compile!()
      assert message =~ "[H0312]"

      # Nothing compiled: the error is what stands.
      assert {:error, [^message]} = compile!(["--no-all-warnings"])
      assert checks(program) == 1

      # Another program is added and checked, and the first is not: its
      # error is still the build's.
      File.write!(
        Path.join(dir, "lib/other.ex"),
        rename.("""
        defmodule HerbrandCompiled.Other do
          use Herbrand.Rules
          input seen(node: symbol)
          relation kept(node: symbol)
          output kept
          rule kept(n), do: seen(n)
        end

        defmodule HerbrandCompiled.OtherProgram do
          use Herbrand.Program, entry: HerbrandCompiled.Other
        end
        """)
      )

      assert {:error, [^message]} = compile!(["--no-all-warnings"])
      assert checks(program) == 1
    end)
  end

  # A rule module of another application is compiled again without a
  # module of this project being: an include is no compile-time
  # dependency. The Elixir compiler's manifest stands, and the program
  # is another program.
  test "a program whose rule module moved under a standing manifest is checked again", ctx do
    %{project: project, program: program, rename: rename} = ctx

    in_project(project, fn ->
      assert {:error, [_message]} = compile!()
      assert checks(program) == 1
      assert {:error, [_message]} = compile!()
      assert checks(program) == 1

      # The module as its own application's compile would leave it: in
      # the VM, with another digest, and no file of this project touched.
      fixed =
        rename.(@rules)
        |> String.replace("    loose(f)\n", "")
        |> String.replace("  relation loose(node: symbol)\n", "")

      refute fixed =~ "loose"

      {_modules, _warnings} =
        Code.with_diagnostics(fn ->
          ExUnit.CaptureIO.with_io(:stderr, fn -> Code.compile_string(fixed) end)
        end)

      assert {:ok, []} = compile!()
      assert checks(program) == 2
    end)
  end

  test "a program checked by another checker is checked again", ctx do
    %{project: project, program: program, declared: declared, rename: rename} = ctx

    in_project(project, fn ->
      assert {:error, [_message]} = compile!()
      assert %{checked_with: %{checker: checker}} = Compiler.entries()[program]
      assert checker == Compiler.checker()

      # The manifest of a build made with another Herbrand: what it kept
      # is what that checker found, whatever the rule modules' digests.
      [manifest] = Compiler.manifests()
      {vsn, stamp, entries, together} = manifest |> File.read!() |> :erlang.binary_to_term()

      entries =
        Map.new(entries, fn {module, entry} ->
          {module, put_in(entry.checked_with.checker, "another checker")}
        end)

      File.write!(manifest, :erlang.term_to_binary({vsn, stamp, entries, together}))

      # A module compiled again, as every module is after an upgrade.
      File.write!(declared, rename.(@program) <> "\n")

      assert {:error, [_message]} = compile!()
      assert checks(program) == 2
      assert Compiler.entries()[program].checked_with.checker == Compiler.checker()
    end)
  end

  test "a dependency's rule module is found from the project that includes it", %{tmp_dir: dir} do
    tag = :erlang.phash2(dir)
    host = Path.join(dir, "host")
    dependency = Path.join(host, "deps/shared")
    File.mkdir_p!(Path.join(host, "lib"))
    File.mkdir_p!(Path.join(dependency, "lib"))

    # Two files of one relative name: the dependency's rule module, with
    # a rule at fault, and an unrelated file of the project's.
    File.write!(Path.join(dependency, "lib/shared.ex"), """
    defmodule HerbrandShared#{tag} do
      use Herbrand.Rules

      input edge(from: symbol, to: number)
      relation out(node: symbol)
      output out
      rule out(n), do: edge(m, n) and edge(n, m)
    end
    """)

    File.write!(
      Path.join(host, "lib/shared.ex"),
      String.duplicate("# The project's own file.\n", 12)
    )

    # Mix compiles a dependency from the dependency's own directory.
    [{module, _binary}] =
      File.cd!(dependency, fn -> Code.compile_file("lib/shared.ex") end)

    assert module.__herbrand__(:file) == "lib/shared.ex"

    File.cd!(host, fn ->
      linked = Herbrand.Link.trace!(module)

      assert [%Herbrand.Diagnostic{span: span} = diagnostic | _] =
               Enum.filter(Herbrand.Check.diagnostics(linked), &Herbrand.Diagnostic.error?/1)

      assert span.file == "deps/shared/lib/shared.ex"

      shown = Herbrand.Diagnostic.format(diagnostic, colors: false)
      assert shown =~ "deps/shared/lib/shared.ex:7"
      assert shown =~ "rule out(n), do: edge(m, n) and edge(n, m)"
      refute shown =~ "The project's own file"
    end)
  end

  test "the checker's identity stands while Herbrand's modules do" do
    assert is_binary(Compiler.checker())
    assert Compiler.checker() == Compiler.checker()
  end
end
