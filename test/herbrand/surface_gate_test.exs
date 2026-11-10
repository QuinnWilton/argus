defmodule Herbrand.SurfaceGateTest do
  @moduledoc """
  The gate for writing argus's rules as rule modules: the modules argus
  commits under `Argus.Rules` are its `.dl` files, and link back into the
  programs FlowLog was given.

    * **Printed.** Every file prints, and the formatter leaves each module
      as printed.
    * **Committed.** Each committed module is its file printed: the same
      source, and so the same IR and docs.
    * **Linked.** Each program's entry module links to the IR its `.dl`
      file parses to, less the components nothing instantiates (the linker
      leaves those out), and FlowLog plans the linked program exactly as
      it plans the original.
    * **Written.** The tree of files the modules are written as
      (`Argus.Rules.tree/0`) plans, program by program, as pinned.
    * **Stable.** A module printed again from its own IR is the same text.
  """

  use ExUnit.Case, async: true

  import Herbrand.Test.Plan, only: [plan: 3, differing_keys: 2]

  alias Herbrand.Dl.Parser
  alias Herbrand.Dl.Printer
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Oracle
  alias Herbrand.Test.Plan
  alias Herbrand.Test.Surface

  @root Surface.root()

  defp programs, do: Surface.programs()
  defp entry_module(relative), do: Surface.entry_module(relative)
  defp without_unused_components(program), do: Surface.without_unused_components(program)

  setup_all do
    %{printed: Surface.printed()}
  end

  defp failures(check) do
    programs()
    |> Task.async_stream(fn {name, path} -> {name, check.(name, path)} end,
      timeout: 120_000,
      ordered: true
    )
    |> Enum.flat_map(fn
      {:ok, {_name, :ok}} -> []
      {:ok, {name, failure}} -> [{name, failure}]
    end)
  end

  test "every rule file prints, renames nothing, and is left alone by the formatter", %{
    printed: printed
  } do
    assert length(printed) == length(Path.wildcard(Path.join(@root, "**/*.dl")))
    assert for(unit <- printed, unit.renamed != [], do: {unit.file, unit.renamed}) == []

    {formatter, _binding} = Code.eval_file(".formatter.exs")
    opts = Keyword.take(formatter, [:locals_without_parens, :line_length])

    unclean =
      for unit <- printed,
          IO.iodata_to_binary([Code.format_string!(unit.source, opts), "\n"]) != unit.source,
          do: unit.file

    assert unclean == []
  end

  test "each committed module is its file printed", %{printed: printed} do
    assert Enum.sort(Enum.map(printed, & &1.module)) == Argus.Rules.modules()

    differing =
      for unit <- printed,
          File.read!(unit.module.__herbrand__(:file)) != unit.source or
            unit.module.__herbrand__(:ir) != unit.unit or
            unit.module.__herbrand__(:docs) != unit.docs,
          do: unit.module

    assert differing == []
  end

  test "each program links to the IR its file parses to" do
    assert failures(fn name, path ->
             expected = without_unused_components(Parser.parse_file!(path).program)

             case Link.link(entry_module(name)) do
               {:ok, ^expected} -> :ok
               {:ok, linked} -> {:differs, first_difference(linked, expected)}
               {:error, error} -> {:error, Exception.message(error)}
             end
           end) == []
  end

  defp first_difference(%IR.Program{statements: linked}, %IR.Program{statements: expected}) do
    linked
    |> Enum.zip(expected)
    |> Enum.find({length(linked), length(expected)}, fn {one, other} -> one != other end)
  end

  test "leaving out unused components is the only difference, and is one for most programs" do
    pruned =
      for {_name, path} <- programs() do
        program = Parser.parse_file!(path).program
        length(program.statements) - length(without_unused_components(program).statements)
      end

    assert Enum.count(pruned, &(&1 > 0)) > div(length(pruned), 2)
  end

  @tag :flowlog
  @tag :tmp_dir
  test "FlowLog plans each linked program as it plans the original", %{tmp_dir: dir} do
    tool = Oracle.tool()

    assert failures(fn name, path ->
             base = Path.join(dir, Path.basename(path, ".dl"))
             written = base <> ".dl"
             File.write!(written, Emit.emit(Link.link!(entry_module(name))))

             original = plan(tool, path, base <> ".original.plan")
             linked = plan(tool, written, base <> ".linked.plan")

             if original == linked,
               do: :ok,
               else: {:plans_differ, differing_keys(original, linked)}
           end) == []
  end

  @tag :flowlog
  @tag :tmp_dir
  test "FlowLog plans each program of the written tree as pinned", %{tmp_dir: dir} do
    tool = Oracle.tool()
    root = Path.join(dir, "dl")

    for {relative, text} <- Argus.Rules.tree() do
      file = Path.join(root, relative)
      File.mkdir_p!(Path.dirname(file))
      File.write!(file, text)
    end

    programs = Enum.map(programs(), &elem(&1, 0))
    assert Enum.sort(programs) == Enum.sort(Enum.map(Argus.Rules.entries(), &Argus.Rules.path/1))
    assert Plan.digests(tool, root, programs, Path.join(dir, "plans")) == Plan.pins()
  end

  test "a module printed again from its own IR is the same text", %{printed: printed} do
    unstable =
      for unit <- printed do
        parsed = Parser.parse_file!(unit.file, includes: :keep)

        own = %{
          parsed
          | program: unit.module.__herbrand__(:ir),
            docs: unit.module.__herbrand__(:docs)
        }

        if Printer.print(own, module: unit.module).source != unit.source, do: unit.module
      end

    assert Enum.reject(unstable, &is_nil/1) == []
  end
end
