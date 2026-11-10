defmodule Herbrand.SurfaceGateTest do
  @moduledoc """
  The gate for writing argus's rules as rule modules: every `.dl` file
  printed as an Elixir module, compiled, and linked back from each
  program's entry module, is the program FlowLog was given.

    * **Printed.** Every file prints, and the formatter leaves each module
      as printed.
    * **Compiled.** Every module compiles before any module it includes
      exists, so none depends on another at compile time.
    * **Linked.** Each program's entry module links to the IR its `.dl`
      file parses to, less the components nothing instantiates (the linker
      leaves those out), and FlowLog plans the linked program exactly as
      it plans the original.
    * **Stable.** A module printed again from its own IR is the same text.

  Nothing generated is kept: the modules live in a temporary directory
  and in this VM.
  """

  use ExUnit.Case, async: true

  import Herbrand.Test.Plan, only: [plan: 3, differing_keys: 2]

  alias Herbrand.Dl.Parser
  alias Herbrand.Dl.Printer
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link

  @root Path.expand("../../priv/dl", __DIR__)
  @prefix Argus.Rules
  @stages ~w[stage0 points_to points_to_selective points_to_field_insensitive values values_unknown]

  # The entry points, as `Herbrand.GateTest` lists them.
  defp programs do
    analyses = Path.wildcard(Path.join(@root, "analyses/*.dl"))
    stages = Enum.map(@stages, &Path.join(@root, &1 <> ".dl"))
    for path <- analyses ++ stages, do: {Path.relative_to(path, @root), path}
  end

  defp entry_module(relative), do: Printer.module_name(@prefix, relative)

  setup_all do
    dir = Path.join(System.tmp_dir!(), "herbrand-surface-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)

    printed =
      Printer.print_tree(@root, prefix: @prefix, programs: Enum.map(programs(), &elem(&1, 0)))

    files =
      for unit <- printed, into: %{} do
        path = Path.join(dir, Path.rootname(Path.relative_to(unit.file, @root)) <> ".ex")
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, unit.source)
        {unit.module, path}
      end

    %{printed: printed, compiled: compile(printed, files)}
  end

  # Each module compiled alone, an includer before what it includes: a
  # module that needed one it names would find it missing. Returns, per
  # module, which of its includes existed as it compiled, and what the
  # compiler said.
  defp compile(printed, files) do
    includes =
      for unit <- printed, into: %{} do
        {unit.module, for(%IR.Include{unit: included} <- unit.unit.statements, do: included)}
      end

    for module <- includers_first(includes) do
      present = Enum.filter(Map.fetch!(includes, module), &Code.ensure_loaded?/1)

      {compiled, diagnostics} =
        Code.with_diagnostics(fn -> Code.compile_file(Map.fetch!(files, module)) end)

      %{
        module: module,
        defined: Enum.map(compiled, &elem(&1, 0)),
        present: present,
        diagnostics: diagnostics
      }
    end
  end

  defp includers_first(includes) when includes == %{}, do: []

  defp includers_first(includes) do
    included = includes |> Map.values() |> Enum.concat() |> MapSet.new()
    free = includes |> Map.keys() |> Enum.reject(&MapSet.member?(included, &1)) |> Enum.sort()
    assert free != [], "the files include one another in a circle"
    free ++ includers_first(Map.drop(includes, free))
  end

  # A component in use: one an instance is made of, and what those inherit
  # and instantiate in turn. FlowLog reads the rest and makes nothing of
  # it; the linker leaves it out.
  defp without_unused_components(%IR.Program{statements: statements} = program) do
    components =
      for %IR.Component{} = component <- statements, into: %{}, do: {component.name, component}

    used = used(for(%IR.Init{component: name} <- statements, do: name), components, [])

    kept =
      Enum.reject(statements, fn
        %IR.Component{name: name} -> name not in used
        _other -> false
      end)

    %{program | statements: kept}
  end

  defp used([], _components, used), do: used

  defp used([name | rest], components, used) do
    if name in used do
      used(rest, components, used)
    else
      %IR.Component{parent: parent, body: body} = Map.fetch!(components, name)
      inner = for %IR.Init{component: inner} <- body, do: inner
      used(List.wrap(parent) ++ inner ++ rest, components, [name | used])
    end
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

  test "every module compiles before any module it includes exists, without a warning",
       %{printed: printed, compiled: compiled} do
    assert Enum.sort(Enum.map(compiled, & &1.module)) == Enum.sort(Enum.map(printed, & &1.module))

    assert for(%{module: module, defined: defined} <- compiled, defined != [module], do: module) ==
             []

    assert for(%{module: module, present: [_ | _] = present} <- compiled, do: {module, present}) ==
             []

    assert for(%{module: module, diagnostics: [_ | _] = said} <- compiled, do: {module, said}) ==
             []

    # The check has teeth: every module but a program's own is one that
    # another includes.
    included =
      for unit <- printed, %IR.Include{unit: included} <- unit.unit.statements, do: included

    entries = for {name, _path} <- programs(), do: entry_module(name)
    assert (Enum.map(printed, & &1.module) -- entries) -- included == []
  end

  test "a compiled module holds the IR and the docs it was printed with", %{printed: printed} do
    differing =
      for unit <- printed,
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
    {:ok, toolchain} = Argus.FlowLog.toolchain()
    tool = Argus.FlowLog.Toolchain.tool(toolchain)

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
