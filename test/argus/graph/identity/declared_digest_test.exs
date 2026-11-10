defmodule Argus.Graph.Identity.DeclaredDigestTest do
  @moduledoc """
  A solve is keyed on the program as it reads it (`Argus.Graph.Programs`,
  through `Argus.Dl.Program.declared_digest/2`): of the generated
  declaration files, only the declarations of the relations FlowLog
  loads for it. The same digest names the engine built for it, so a
  program whose digest holds runs an engine built from another version
  of its files. This checks that claim against FlowLog, for every
  shipped program: in a copy of the shipped tree whose generated files have
  every other declaration changed — fields renamed, prose rewritten, and
  where no rule names it retyped and widened; a relation added — the
  program loads the same relations, FlowLog generates the same dataflow
  for it, byte for byte (so the engine built for either is the other's),
  and its digest does not move.
  A declaration a pruned rule names, retyped, no longer compiles, and
  resolving the program's inputs says so before any solve is keyed (so
  no kept solve stands in for the failure). And a change to a
  declaration it loads moves its digest.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.Dl.Program

  @moduletag :tmp_dir
  @moduletag :identity_verify
  # Minutes under a full suite's load.
  @moduletag timeout: 600_000

  @generated ~w(base.dl layer2.dl priors.dl project.dl)

  setup_all do
    {:ok, analyses} = Argus.Analysis.set(:all)

    {:ok, facts} =
      Argus.Analysis.extract_facts(Argus.Test.FixtureSpread.all(), analyses ++ [:coverage])

    on_exit(fn -> File.rm_rf!(Path.dirname(facts)) end)

    dl = Argus.Dl.root()

    programs =
      [
        Path.join(dl, "stage0.dl"),
        Path.join(dl, "points_to.dl"),
        Path.join(dl, "points_to_selective.dl")
      ] ++
        Enum.sort(Path.wildcard(Path.join(dl, "analyses/*.dl")))

    %{facts: facts, dl: dl, programs: programs}
  end

  test "the generated files hold declarations alone", %{dl: dl} do
    for file <- @generated do
      assert {:ok, [_ | _]} = Program.declarations(File.read!(Path.join(dl, file))), file
    end
  end

  test "a declaration a program does not load moves neither its outputs nor its key",
       %{tmp_dir: tmp, facts: facts, dl: dl, programs: programs} do
    programs
    |> Task.async_stream(&check(&1, facts, dl, tmp), timeout: :infinity, max_concurrency: 4)
    |> Enum.each(fn {:ok, :ok} -> :ok end)
  end

  test "a declaration read as text is any other file: a comment that splices is not skipped" do
    assert {:ok, [{"a", ".decl a(x: symbol)\n.input a"}]} =
             Program.declarations("// A.\n\n.decl a(x: symbol)\n.input a\n")

    for text <- [
          "// ends in a splice \\\n.decl a(x: symbol)\n.input a\n",
          "// trigraph ??/\n.decl a(x: symbol)\n.input a\n",
          ".decl a(x: symbol) brie\n.input a\n",
          ".decl a(x: symbol)\n.input a(IO=file)\n",
          ".decl a(x: symbol)\n",
          ".decl a(x: symbol)\n.input b\n",
          "a(1).\n",
          "/* block */\n.decl a(x: symbol)\n.input a\n"
        ] do
      assert Program.declarations(text) == :error, inspect(text)
    end
  end

  test "a program a changed declaration no longer compiles fails before a solve is keyed",
       %{tmp_dir: tmp, facts: facts, dl: dl, programs: programs} do
    # A relation a rule of the program names that it does not load: a
    # rule FlowLog prunes, but only after checking it (unless it lies in
    # a component the program never instantiates: those are tried in
    # turn until one breaks).
    broken =
      Enum.find_value(programs, fn program ->
        {:ok, kept} = Argus.FlowLog.input_relations(program)
        relative = Path.relative_to(program, dl)

        program
        |> named()
        |> Enum.filter(&(&1 not in kept and generated?(dl, &1)))
        |> Enum.sort()
        |> Enum.find_value(fn relation ->
          root = Path.join([tmp, Path.basename(program, ".dl"), relation])

          broken =
            Path.join(
              perturb(root, dl, program, &(&1 == relation), fn _, d -> retype(d) end),
              relative
            )

          if match?({:error, _}, Argus.FlowLog.input_relations(broken)), do: broken
        end)
      end)

    assert broken, "no declaration a program does not load breaks it: nothing to check"
    assert {:error, _} = Argus.FlowLog.run(facts, broken)
  end

  defp check(program, _facts, dl, tmp) do
    name = Path.basename(program, ".dl")
    relative = Path.relative_to(program, dl)
    {:ok, kept} = Argus.FlowLog.input_relations(program)
    original = generated(program)
    digest = Program.declared_digest(program, kept)

    # Every declaration it does not load renamed and reworded — retyped
    # and widened too where no rule names it — and one relation added:
    # the program is the same program.
    named = named(program)

    change = fn relation, decl ->
      if relation in named, do: rename(decl), else: decl |> rename() |> retype()
    end

    root = perturb(Path.join([tmp, name, "perturbed"]), dl, program, &(&1 not in kept), change)
    perturbed = Path.join(root, relative)

    assert Program.declared_digest(perturbed, kept) == digest, name
    refute Program.declared_digest(perturbed, :all) == Program.declared_digest(program, :all)
    assert {:ok, ^kept} = Argus.FlowLog.input_relations(perturbed)
    assert generated(perturbed) == original, name

    # A declaration it loads moves its key.
    if loaded = Enum.find(kept, &generated?(dl, &1)) do
      rewrite_declarations(root, dl, &(&1 == loaded), &rename/2)
      refute Program.declared_digest(perturbed, kept) == digest, name
    end

    :ok
  end

  defp generated?(dl, relation) do
    Enum.any?(@generated, fn file ->
      {:ok, blocks} = Program.declarations(File.read!(Path.join(dl, file)))
      List.keymember?(blocks, relation, 0)
    end)
  end

  # The dataflow FlowLog generates for the program: what its engine is
  # compiled from.
  defp generated(program) do
    {:ok, toolchain} = Argus.FlowLog.toolchain(progress: false)
    out = Path.join(System.tmp_dir!(), "argus_generated_#{System.unique_integer([:positive])}")
    File.mkdir_p!(out)

    try do
      {output, status} =
        System.cmd(Argus.FlowLog.Toolchain.tool(toolchain), ["generate", program, out, "digest"])

      assert status == 0, "#{program} failed to compile:\n#{output}"
      File.read!(Path.join(out, "program.rs"))
    after
      File.rm_rf!(out)
    end
  end

  # The relations a program's own rules name (its files other than the
  # generated ones, without their comments).
  defp named(program) do
    for {_spelled, file} <- Program.program_files(program),
        Path.basename(file) not in @generated,
        code = file |> File.read!() |> String.replace(~r{/\*.*?\*/|//[^\n]*}s, ""),
        [_, relation] <- Regex.scan(~r/\b([a-z_][a-z0-9_]*)\s*\(/, code),
        into: MapSet.new(),
        do: relation
  end

  # Copy the program's complete include tree, not every other analysis's
  # rules too. The generated files retain all declarations, including
  # the ones the program never loads: those are what this test changes.
  defp perturb(root, dl, program, change?, change) do
    files =
      Enum.map(Program.program_files(program), &elem(&1, 1)) ++
        Enum.map(@generated, &Path.join(dl, &1))

    for file <- Enum.uniq(files) do
      target = Path.join(root, Path.relative_to(file, dl))
      File.mkdir_p!(Path.dirname(target))
      File.cp!(file, target)
    end

    rewrite_declarations(root, dl, change?, change)
    root
  end

  defp rewrite_declarations(root, dl, change?, change) do
    for file <- @generated do
      path = Path.join(root, file)
      {:ok, blocks} = Program.declarations(File.read!(Path.join(dl, file)))

      body =
        Enum.map_join(blocks, "\n", fn {relation, block} ->
          [decl, input] = String.split(block, "\n")
          decl = if change?.(relation), do: change.(relation, decl), else: decl
          "// Perturbed prose for #{relation}.\n//\n#{decl}\n#{input}\n"
        end)

      probe = "probe_#{Path.rootname(file)}"

      File.write!(
        path,
        "// Perturbed header.\n\n.include \"types.dl\"\n#{body}\n// A relation no program reads.\n" <>
          ".decl #{probe}(x: symbol) mutable\n.input #{probe}\n"
      )
    end
  end

  defp rename(_relation, decl), do: rename(decl)

  defp rename(decl) do
    [_, name, fields, qualifier] =
      Enum.take(Regex.run(~r/^\.decl (\w+)\((.*)\)( mutable)?$/, decl) ++ [""], 4)

    fields =
      fields
      |> String.split(", ", trim: true)
      |> Enum.map_join(", ", fn field ->
        [field, type] = String.split(field, ": ")
        "#{field}_p: #{type}"
      end)

    ".decl #{name}(#{fields})#{qualifier}"
  end

  defp retype(decl) do
    [_, name, fields, qualifier] =
      Enum.take(Regex.run(~r/^\.decl (\w+)\((.*)\)( mutable)?$/, decl) ++ [""], 4)

    fields =
      fields
      |> String.split(", ", trim: true)
      |> Enum.map(fn field ->
        case String.split(field, ": ") do
          [f, symbol] when symbol in ~w(symbol func_id instr_id) -> "#{f}: number"
          [f, number] when number in ~w(number label) -> "#{f}: symbol"
          [f, "int64"] -> "#{f}: symbol"
        end
      end)

    ".decl #{name}(#{Enum.join(fields ++ ["widened: number"], ", ")})#{qualifier}"
  end
end
