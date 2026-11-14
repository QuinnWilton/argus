defmodule Argus.Graph.Identity.DeclaredDigestTest do
  @moduledoc """
  A solve is keyed on the program as it reads it (`Argus.Graph.Programs`,
  through `Argus.Dl.Program.declared_digest/2`): of the declarations of
  its file's input relations (`Argus.Dl.Program.inputs/1`), only those
  of the relations FlowLog loads for it. The same digest names the
  engine built for it, so a program whose digest holds runs an engine
  built from another version of its file. This checks that claim
  against FlowLog, for every shipped program: in a copy of the program's
  file with every other input's declaration changed — fields renamed,
  prose rewritten, and where no rule names it retyped and widened; a
  relation added — the program loads the same relations, FlowLog
  generates the same dataflow for it, byte for byte (so the engine built
  for either is the other's), and its digest does not move.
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

  # A shipped program is one file, its rules and every declaration:
  # what the digest sets apart is each input's declaration, and FlowLog
  # loads none that is not one of them. Some it does not load, or the
  # tests below would change nothing.
  test "each program's file declares the inputs it loads, and more that it does not",
       %{programs: programs} do
    for program <- programs do
      content = File.read!(program)
      assert Program.declarations(content) == :error, program
      assert {_text, [_ | _] = blocks} = Program.inputs(content)

      {:ok, kept} = Argus.FlowLog.input_relations(program)
      declared = Enum.map(blocks, &elem(&1, 0))

      assert kept -- declared == [], program
      assert [_ | _] = declared -- kept, program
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

        {text, blocks} = Program.inputs(File.read!(program))

        text
        |> named()
        |> Enum.filter(&(&1 not in kept and List.keymember?(blocks, &1, 0)))
        |> Enum.sort()
        |> Enum.find_value(fn relation ->
          root = Path.join([tmp, Path.basename(program, ".dl"), relation])

          broken =
            Path.join(
              perturb(root, dl, program, &(&1 == relation), fn _, d, types -> retype(d, types) end),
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
    {text, blocks} = Program.inputs(File.read!(program))

    # Every declaration it does not load renamed and reworded — retyped
    # and widened too where no rule names it — and one relation added:
    # the program is the same program.
    named = named(text)

    change = fn relation, decl, types ->
      if relation in named, do: rename(decl), else: decl |> rename() |> retype(types)
    end

    root = perturb(Path.join([tmp, name, "perturbed"]), dl, program, &(&1 not in kept), change)
    perturbed = Path.join(root, relative)

    # The check has teeth: each declaration the program does not load is
    # another in the copy, and each it loads is the one it was.
    {_text, changed} = Program.inputs(File.read!(perturbed))
    assert [_ | _] = for({relation, _block} <- blocks, relation not in kept, do: relation), name

    for {relation, block} <- blocks do
      assert {^relation, now} = List.keyfind(changed, relation, 0)
      assert now == block == relation in kept, "#{name}: #{relation}"
    end

    assert Program.declared_digest(perturbed, kept) == digest, name
    refute Program.declared_digest(perturbed, :all) == Program.declared_digest(program, :all)
    assert {:ok, ^kept} = Argus.FlowLog.input_relations(perturbed)
    assert generated(perturbed) == original, name

    # A declaration it loads moves its key.
    assert loaded = Enum.find(kept, &List.keymember?(blocks, &1, 0)), name
    root = perturb(Path.join([tmp, name, "loaded"]), dl, program, &(&1 == loaded), &rename/3)
    refute Program.declared_digest(Path.join(root, relative), kept) == digest, name

    :ok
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

  # The relations a program's own rules name: what its text names apart
  # from the declarations of its inputs (`Program.inputs/1`'s text, which
  # has no comment).
  defp named(text) do
    for [_, relation] <- Regex.scan(~r/\b([a-z_][a-z0-9_]*)\s*\(/, text),
        into: MapSet.new(),
        do: relation
  end

  # Copy the program's files (its own, and its sidecar where it has
  # one), not every other program's too. The file declares every input
  # its entry module includes, the ones the program never loads among
  # them: those are what this test changes.
  defp perturb(root, dl, program, change?, change) do
    sidecar = Argus.FlowLog.Values.sidecar(program)

    files =
      Enum.map(Program.program_files(program), &elem(&1, 1)) ++
        if(File.regular?(sidecar), do: [sidecar], else: [])

    for file <- Enum.uniq(files) do
      target = Path.join(root, Path.relative_to(file, dl))
      File.mkdir_p!(Path.dirname(target))
      File.cp!(file, target)
    end

    rewrite_declarations(Path.join(root, Path.relative_to(program, dl)), change?, change)
    root
  end

  # The program's file with another header, prose above each input's
  # declaration, the declarations `change?` picks changed where they
  # stand, and one more input declared.
  defp rewrite_declarations(path, change?, change) do
    content = File.read!(path)
    {_text, blocks} = Program.inputs(content)
    inputs = MapSet.new(blocks, &elem(&1, 0))

    types =
      for [_, type, parent] <- Regex.scan(~r/^\.type (\w+) <: (\w+)$/m, content),
          into: %{},
          do: {type, parent}

    body =
      content
      |> String.split("\n")
      |> Enum.drop_while(&String.starts_with?(&1, "//"))
      |> Enum.map_join("\n", fn line ->
        with [_, relation] <- Regex.run(~r/^\.decl (\w+)\(/, line),
             true <- MapSet.member?(inputs, relation) do
          decl = if change?.(relation), do: change.(relation, line, types), else: line
          "// Perturbed prose for #{relation}.\n//\n#{decl}"
        else
          _not_an_input -> line
        end
      end)

    probe = "probe_#{Path.basename(path, ".dl")}"

    File.write!(
      path,
      "// Perturbed header.\n#{body}\n// A relation no program reads.\n" <>
        ".decl #{probe}(x: symbol) mutable\n.input #{probe}\n"
    )
  end

  defp rename(_relation, decl, _types), do: rename(decl)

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

  # Each column given a type of the other kind: `types` is each
  # subtype's parent, as the program's file declares them. A column of
  # any other type (a record's) is a number's.
  defp retype(decl, types) do
    [_, name, fields, qualifier] =
      Enum.take(Regex.run(~r/^\.decl (\w+)\((.*)\)( mutable)?$/, decl) ++ [""], 4)

    fields =
      fields
      |> String.split(", ", trim: true)
      |> Enum.map(fn field ->
        [f, type] = String.split(field, ": ")

        case primitive(type, types) do
          "number" -> "#{f}: symbol"
          "int64" -> "#{f}: symbol"
          _symbol_or_record -> "#{f}: number"
        end
      end)

    ".decl #{name}(#{Enum.join(fields ++ ["widened: number"], ", ")})#{qualifier}"
  end

  defp primitive(type, types) when is_map_key(types, type), do: primitive(types[type], types)
  defp primitive(type, _types), do: type
end
