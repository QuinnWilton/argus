defmodule Mix.Tasks.Argus.DesignTest do
  # The task over a real project, solved: the report, and the ratchet's
  # baseline and check.
  use ExUnit.Case, async: false

  alias Mix.Tasks.Argus.Design, as: ReviewTask

  @moduletag :flowlog
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  setup %{tmp_dir: tmp} do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    dir = Path.join(tmp, "app")

    files = %{
      "mix.exs" => """
      defmodule DesignTask.MixProject do
        use Mix.Project
        def project, do: [app: :design_task, version: "0.1.0"]
        def application, do: [mod: {DesignTask.A, []}]
      end
      """,
      "lib/a.ex" => """
      defmodule DesignTask.A do
        def start(_type, _args), do: {:ok, self()}
        def statuses, do: [:draft, :sent]
      end
      """,
      "lib/b.ex" => """
      defmodule DesignTask.B do
        def labels, do: %{draft: "Draft", sent: "Sent"}
      end
      """
    }

    for {path, text} <- files do
      File.mkdir_p!(Path.dirname(Path.join(dir, path)))
      File.write!(Path.join(dir, path), text)
    end

    compile!(dir)
    %{root: dir, out: Path.join(tmp, "out")}
  end

  defp compile!(dir) do
    ebin = Path.join([dir, "_build", "dev", "lib", "design_task", "ebin"])
    File.mkdir_p!(ebin)
    Code.put_compiler_option(:ignore_module_conflict, true)
    paths = Path.wildcard(Path.join(dir, "lib/*.ex"))
    {:ok, _, _} = Kernel.ParallelCompiler.compile_to_path(paths, ebin, return_diagnostics: true)
  end

  defp output do
    Stream.repeatedly(fn ->
      receive do
        {:mix_shell, _, [line]} -> line
      after
        0 -> nil
      end
    end)
    |> Enum.take_while(& &1)
    |> Enum.join("\n")
  end

  test "writes a baseline, holds to it, and fails on a finding it does not list", %{
    root: root,
    out: out
  } do
    baseline = Path.join(root, ".argus/design.baseline")

    ReviewTask.run([root, "--out", out, "--update-baseline"])

    assert File.read!(Path.join(out, "report.md")) =~
             "# Design review of app\n\napplication, design_task."

    held = File.read!(baseline)
    assert held =~ "unused_export DesignTask.A.statuses/0"

    # A reason written after the key stays through the next update.
    File.write!(
      baseline,
      String.replace(held, "A.statuses/0", "A.statuses/0  # the console lists them")
    )

    ReviewTask.run([root, "--out", out, "--update-baseline"])
    assert File.read!(baseline) =~ "A.statuses/0  # the console lists them"

    output()
    ReviewTask.run([root, "--out", out, "--check"])
    assert output() =~ "no design finding beyond"

    # A function nothing calls, which the baseline does not hold.
    File.write!(Path.join(root, "lib/b.ex"), """
    defmodule DesignTask.B do
      def labels, do: %{draft: "Draft", sent: "Sent"}
      def forgotten, do: :ok
    end
    """)

    compile!(root)

    error =
      assert_raise Mix.Error, fn ->
        ReviewTask.run([root, "--out", out, "--check"])
      end

    assert error.message =~ "unused_export DesignTask.B.forgotten/0"
  end

  test "refuses a check and an update at once, and an unknown kind", %{root: root, out: out} do
    assert_raise Mix.Error, ~r/opposite/, fn ->
      ReviewTask.run([root, "--out", out, "--check", "--update-baseline"])
    end

    assert_raise Mix.Error, ~r/--kind is application or library/, fn ->
      ReviewTask.run([root, "--kind", "service"])
    end
  end
end
