defmodule Herbrand.SurfaceGateTest do
  @moduledoc """
  The gate for writing argus's rules as rule modules: the modules argus
  commits under `Argus.Rules`, the tree of FlowLog files they are written
  as, one file for each module (`Herbrand.FlowLog.Emit.files/2`, written
  to a temporary root: `Herbrand.Test.Surface`), and that tree printed
  back as rule modules are one set of programs. The files argus ships,
  each a program whole, are held to the same programs.

    * **Linked.** Each program's committed entry module links, and is
      lowered for FlowLog (`Herbrand.Pass`), to the IR its file of the
      tree parses to (its instances made, since the rules read inline
      relations), and to the IR the file argus ships for it parses to;
      and FlowLog plans the program so linked and lowered, written as
      one file, as it plans the file argus ships.
    * **Printed.** Every file of the tree prints as a rule module, and
      the formatter leaves each as printed.
    * **Compiled.** Every printed module compiles before any module it
      includes exists, so none depends on another at compile time.
    * **Printed back.** Each printed entry module links to the program
      its committed entry module links and is lowered to: writing the
      modules as files and printing the files as modules loses nothing
      a program holds once it is lowered. A preference or a witness is
      a rule module's to say and no file's.
    * **Stable.** A module printed again from its own IR is the same text.

  Nothing printed is kept: those modules live in a temporary directory
  and in this VM (`Herbrand.Test.Surface`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.Dl.Printer
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Oracle
  alias Herbrand.Test.Plan
  alias Herbrand.Test.Surface

  defp programs, do: Surface.programs()
  defp entry_module(relative), do: Surface.entry_module(relative)
  defp printed_module(relative), do: Surface.printed_module(relative)
  defp without_unused_components(program), do: Surface.without_unused_components(program)

  # A committed module's program as its file holds it: lowered for
  # FlowLog as the tree is (`Surface.lower/1`), with each statement where
  # it came from (a linked program keeps that order, `Herbrand.Pass`),
  # and without what only a rule module says.
  defp unmarked(module) do
    with {:ok, linked} <- Link.trace(module),
         do: {:ok, Surface.unmarked(Surface.lower(linked).program)}
  end

  setup_all do
    Surface.compiled()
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
    assert length(printed) == length(Path.wildcard(Path.join(Surface.root(), "**/*.dl")))
    # A file for each module, and one more for each further way a
    # module links (a shared relation's declaration).
    assert length(printed) == length(Surface.tree())
    assert length(printed) >= length(Argus.Rules.modules())
    assert for(unit <- printed, unit.renamed != [], do: {unit.file, unit.renamed}) == []

    {formatter, _binding} = Code.eval_file(".formatter.exs")
    opts = Keyword.take(formatter, [:locals_without_parens, :line_length])

    unclean =
      for unit <- printed,
          IO.iodata_to_binary([Code.format_string!(unit.source, opts), "\n"]) != unit.source,
          do: unit.file

    assert unclean == []
  end

  test "every printed module compiles before any module it includes exists, without a warning",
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

    entries = for {name, _path} <- programs(), do: printed_module(name)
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

             # A file holds what FlowLog reads, which a module's marks are not.
             case unmarked(entry_module(name)) do
               {:ok, ^expected} -> :ok
               {:ok, linked} -> {:differs, first_difference(linked, expected)}
               {:error, error} -> {:error, Exception.message(error)}
             end
           end) == []
  end

  # What argus ships for a program is one file, the program whole: it
  # parses to the same program, with nothing to include.
  test "each program links to the IR the file argus ships for it parses to" do
    assert failures(fn name, _path ->
             parsed = Parser.parse_file!(Argus.Dl.path(name), includes: :keep).program
             expected = without_unused_components(parsed)

             case unmarked(entry_module(name)) do
               {:ok, ^expected} -> :ok
               {:ok, linked} -> {:differs, first_difference(linked, expected)}
               {:error, error} -> {:error, Exception.message(error)}
             end
           end) == []
  end

  test "each program printed back links to the program its committed modules link to" do
    assert failures(fn name, _path ->
             {:ok, expected} = unmarked(entry_module(name))

             case Link.link(printed_module(name)) do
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

  # The rules read inline relations (the edges of clientlib/reach.dl),
  # which are lowered in a program with its instances made: the tree
  # holds every instance's relations where the instance is made, and no
  # component is left for a file to hold.
  test "no file of the tree holds a component or an instance" do
    held =
      for {name, path} <- programs(),
          statement <- Parser.parse_file!(path).program.statements,
          is_struct(statement, IR.Component) or is_struct(statement, IR.Init),
          uniq: true,
          do: name

    assert held == []
  end

  @tag :flowlog
  @tag :tmp_dir
  test "FlowLog plans each linked program, written as one file, as the shipped one", %{
    tmp_dir: dir
  } do
    root = Path.join(dir, "dl")

    for {name, _path} <- programs() do
      file = Path.join(root, name)
      File.mkdir_p!(Path.dirname(file))
      # Lowered with each statement where it came from, as the tree is
      # written: a pass that makes the instances declares what they hold
      # ahead of the rules otherwise, and FlowLog plans that order apart.
      lowered = Surface.lower(Link.trace!(entry_module(name)))
      File.write!(file, Emit.emit(lowered.program))
    end

    names = Enum.map(programs(), &elem(&1, 0))
    shipped = Path.expand(Argus.Dl.root())

    assert Plan.digests(Oracle.tool(), root, names, Path.join(dir, "plans")) ==
             Plan.digests(Oracle.tool(), shipped, names, Path.join(dir, "shipped-plans"))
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
