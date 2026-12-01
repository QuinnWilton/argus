defmodule Argus.RulesTest do
  @moduledoc """
  `Argus.Rules`: which rule modules there are, which of them a program is
  linked from, and the tree of FlowLog files the programs are written as.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Argus.Analysis

  doctest Argus.Rules

  # Every module the application compiles under `Argus.Rules`.
  defp compiled do
    for module <- Application.spec(:argus_beam, :modules),
        String.starts_with?(Atom.to_string(module), "Elixir.Argus.Rules."),
        do: module
  end

  describe "the entries" do
    test "are the built-in analyses' programs and the stages'" do
      analyses =
        for mod <- Analysis.builtin_analysis_modules(), do: Argus.Rules.path(mod.rules())

      assert Enum.sort(for(mod <- Analysis.builtin_analysis_modules(), do: mod.rules())) ==
               Enum.sort(Argus.Rules.analyses())

      stages = Enum.flat_map(Argus.Staged.stages(), &Argus.Staged.program_files/1)

      assert Enum.sort(Enum.map(Argus.Rules.entries(), &Argus.Rules.path/1)) ==
               Enum.sort(analyses ++ stages)
    end

    test "each have a program module the build checks" do
      programs = Argus.Programs.modules()
      assert Enum.map(programs, & &1.__herbrand_program__().entry) == Argus.Rules.entries()
      assert Enum.uniq(programs) == programs

      for program <- programs do
        assert Herbrand.Program.program?(program)
        assert program.module_info(:attributes)[:herbrand_program] == [true]
      end
    end
  end

  describe "the rule modules" do
    test "are every module under Argus.Rules: none is one no program includes" do
      assert Argus.Rules.modules() == Enum.sort(compiled())
      assert Enum.all?(Argus.Rules.modules(), &Herbrand.Rules.rules?/1)
    end

    test "each have a path of their own, which names them back" do
      modules = Argus.Rules.modules()
      paths = Enum.map(modules, &Argus.Rules.path/1)

      assert Enum.uniq(paths) == paths
      assert Enum.map(paths, &Argus.Rules.module/1) == modules
    end

    test "are each written in the file their path names" do
      misplaced =
        for module <- Argus.Rules.modules(),
            expected = "lib/argus/rules/" <> Path.rootname(Argus.Rules.path(module)) <> ".ex",
            module.__herbrand__(:file) != expected,
            do: {module, module.__herbrand__(:file)}

      assert misplaced == []
    end

    # An `include` names a module and reads nothing of it, so a rule
    # edited recompiles its own module and no other rule module. A
    # module that called into another as it compiled would recompile
    # with it, and a circle of includes could not compile at all.
    test "depend on nothing of argus's as they compile" do
      graph =
        capture_io(fn ->
          Mix.Task.rerun("xref", ~w[graph --label compile --format dot --output -])
        end)

      edges =
        for [_, from, to] <- Regex.scan(~r/^\s*"([^"]+)" -> "([^"]+)"/m, graph), do: {from, to}

      rules = for {"lib/argus/rules/" <> _ = from, to} <- edges, do: {from, to}

      # The check has teeth: every rule module's one edge is seen.
      assert length(rules) == length(Argus.Rules.modules())
      assert Enum.reject(rules, fn {_from, to} -> to == "lib/herbrand/rules.ex" end) == []
    end
  end

  describe "the tree" do
    # One checking path: the build's check of a program and the check
    # its file is written under are asked the same.
    test "is written from programs checked as the `:herbrand` compiler checks them" do
      options = Argus.Rules.check_options()
      assert Keyword.keys(options) == [:interface, :complete]

      for program <- Argus.Programs.modules() do
        declared = program.__herbrand_program__()
        assert Map.take(declared, [:interface, :complete]) == Map.new(options)
        assert declared.entry in Argus.Rules.entries()
      end
    end

    test "holds one file for each program, each whole and naming where it was written from" do
      programs = for {relative, text} <- Argus.Rules.tree(), dl?(relative), do: {relative, text}

      assert Enum.map(programs, &elem(&1, 0)) ==
               Enum.sort(Enum.map(Argus.Rules.entries(), &Argus.Rules.path/1))

      for {relative, text} <- programs do
        module = Argus.Rules.module(relative)
        assert module in Argus.Rules.entries()

        assert String.starts_with?(
                 text,
                 "// Written from #{inspect(module)} (#{module.__herbrand__(:file)}) and the modules it\n"
               )

        # The program is in the file whole: FlowLog reads no other.
        refute text =~ ~r/^\s*\.include\b/m, "#{relative} includes a file"
      end
    end

    # The tree is the engine's input: a library module is written into
    # each program that includes it and has no file of its own.
    test "holds nothing else: no library module's file, a second file only as a sidecar" do
      tree = Argus.Rules.tree()
      paths = MapSet.new(tree, &elem(&1, 0))

      libraries = Argus.Rules.modules() -- Argus.Rules.entries()
      assert [_ | _] = libraries
      assert for(module <- libraries, Argus.Rules.path(module) in paths, do: module) == []

      for {relative, _text} <- tree, not dl?(relative) do
        program = Path.rootname(relative) <> ".dl"
        assert relative == Argus.FlowLog.Values.sidecar(program)
        assert program in paths, "#{relative} is beside no program"
      end
    end

    # What a library module's rule is written as depends on the program
    # it is linked into, so no one text of the module would do for both.
    # `passes` is stepped through a callee by one rule that reads an
    # inline relation each stage gives its own rule (handed_parameter), so
    # the rule is written out once for each stage, each with that
    # stage's in it.
    test "writes a library module's rule as each program that includes it links it" do
      tree = Map.new(Argus.Rules.tree())
      passes = fn file -> rules_of(tree[file], "passes") end

      for file <- ["points_to.dl", "values.dl"] do
        assert Argus.Rules.Clientlib.Passes in closure(Argus.Rules.module(file))
        assert [_base, _step] = passes.(file)
      end

      assert passes.("points_to.dl") != passes.("values.dl")
      assert Enum.at(passes.("points_to.dl"), 1) =~ "\n  call_arg_var("
      assert Enum.at(passes.("values.dl"), 1) =~ "\n  hands("
      refute Enum.at(passes.("values.dl"), 1) =~ "call_arg_var("
    end

    # The relations a stage publishes are declared once, shared, in the
    # modules under `Argus.Rules.Staged`: a derived relation's in the
    # programs of its stage, an input's in every other. Nothing else
    # declares a relation two ways.
    test "declares a stage's relations in shared declarations, in the staged modules alone" do
      shared =
        for module <- Argus.Rules.modules(),
            Enum.any?(module.__herbrand__(:ir).statements, &match?(%{shared: true}, &1)),
            do: module

      assert [_ | _] = shared

      for module <- shared do
        assert ["Argus", "Rules", "Staged", _] = Module.split(module)

        # A type a published column holds is declared beside it.
        for %Herbrand.IR.Relation{} = relation <- module.__herbrand__(:ir).statements do
          assert relation.shared, "#{inspect(module)}: #{relation.name}"
        end
      end

      declared =
        for module <- shared,
            %Herbrand.IR.Relation{name: name} <- module.__herbrand__(:ir).statements,
            do: name

      published = Enum.flat_map(Argus.Staged.stages(), &Argus.Staged.relations/1)
      assert published -- declared == []
    end

    test "writes a stage's declarations plainly for the stage, and as inputs for a reader" do
      tree = Map.new(Argus.Rules.tree())

      assert tree["stage0.dl"] =~ ".decl call_edge(caller: func_id, callee: func_id)\n"
      refute tree["stage0.dl"] =~ ".input call_edge\n"

      assert tree["points_to.dl"] =~
               ".decl call_edge(caller: func_id, callee: func_id) mutable\n.input call_edge\n"

      # Every relation a stage publishes, in every program: declared
      # once where it is declared at all, never as an input of the stage
      # that derives it, always as one of a program that only reads it.
      for stage <- Argus.Staged.stages(),
          own = Argus.Staged.program_files(stage),
          relation <- Argus.Staged.relations(stage),
          {relative, text} <- tree,
          dl?(relative),
          declarations = Regex.scan(~r/^\.decl #{relation}\(.*$/m, text),
          declarations != [] do
        assert [[declaration]] = declarations, "#{relative} declares #{relation} twice"
        input? = text =~ ~r/^\.input #{relation}$/m

        if relative in own do
          refute input?, "#{relative} derives #{relation} and reads it as an input"
          refute String.ends_with?(declaration, " mutable")
        else
          assert input?, "#{relative} reads #{relation} and does not load it"
          assert String.ends_with?(declaration, " mutable")
        end
      end

      # Each stage's programs do declare what the stage publishes.
      for stage <- Argus.Staged.stages(),
          file <- Argus.Staged.program_files(stage),
          relation <- Argus.Staged.relations(stage) do
        assert tree[file] =~ ~r/^\.decl #{relation}\(/m, "#{file} does not declare #{relation}"
      end

      # A module of rules for a stage's relations declares none of them.
      refute "call_edge" in declared(Argus.Rules.Stage0)
      assert declared(Argus.Rules.Clientlib.CallgraphRules) == []
      refute "server_process" in declared(Argus.Rules.Clientlib.Processes)
    end
  end

  defp dl?(relative), do: Path.extname(relative) == ".dl"

  # The relations a rule module declares itself.
  defp declared(module) do
    for %Herbrand.IR.Relation{name: name} <- module.__herbrand__(:ir).statements, do: name
  end

  # A module and what it includes, transitively.
  defp closure(module, seen \\ MapSet.new()) do
    if MapSet.member?(seen, module) do
      seen
    else
      Enum.reduce(module.__herbrand__(:includes), MapSet.put(seen, module), &closure/2)
    end
  end

  # The rules of a program's text whose head is `relation`, each as
  # written: from its head to the period that ends it.
  defp rules_of(text, relation) do
    for [rule] <- Regex.scan(~r/^#{relation}\([^\n]*\) :-\n(?:  [^\n]*\n)+/m, text), do: rule
  end
end
