defmodule Argus.RulesTest do
  @moduledoc """
  `Argus.Rules`: which rule modules there are, which of them a program is
  linked from, and where each is written in the tree of FlowLog files.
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
      analyses = for mod <- Analysis.builtin_analysis_modules(), do: mod.rules_file()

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

  describe "the relations" do
    # Programs link apart, so the linker never sees two modules of two
    # programs declare one name. A name that means two things, or has two
    # shapes, is a fault all the same: a reader has to know which file a
    # rule is in to know what its atoms say, and a module that later
    # includes both does not link.
    test "are each declared by one module, whatever programs it links into" do
      declared =
        for module <- Argus.Rules.modules(),
            %Herbrand.IR.Relation{name: name} <- module.__herbrand__(:ir).statements do
          {String.downcase(name), module}
        end

      twice =
        declared
        |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
        |> Enum.filter(fn {_name, modules} -> length(modules) > 1 end)

      assert twice == []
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
    test "holds one file for each rule module, each naming where it was written from" do
      tree = Argus.Rules.tree()
      paths = Enum.map(tree, &elem(&1, 0))
      own = Enum.map(Argus.Rules.modules(), &Argus.Rules.path/1)

      assert own -- paths == []
      assert Enum.uniq(paths) == paths

      for {relative, text} <- tree do
        module = Argus.Rules.module(relative)
        assert module in Argus.Rules.modules()
        assert String.starts_with?(text, "// Written from #{inspect(module)} (lib/argus/rules/")
      end
    end

    test "holds a second file only for shared declarations and a rule written out a stage" do
      own = MapSet.new(Argus.Rules.modules(), &Argus.Rules.path/1)

      twice =
        for {relative, _text} <- Argus.Rules.tree(),
            not MapSet.member?(own, relative),
            uniq: true,
            do: Argus.Rules.module(relative)

      # A declaration module is a derived relation's in its stage's
      # programs and an input's in every other: two texts. Nothing that
      # includes one is included by both kinds of program, so no other
      # module has two for that reason.
      assert [_ | _] = twice

      # `passes` is stepped through a callee by one rule that reads an
      # inline relation each stage gives its own rule (handed_parameter),
      # so the rule is written out once for each stage.
      assert Argus.Rules.Clientlib.Passes in twice

      for module <- twice -- [Argus.Rules.Clientlib.Passes] do
        assert ["Argus", "Rules", "Staged", _] = Module.split(module)
        assert Enum.all?(module.__herbrand__(:ir).statements, &match?(%{shared: true}, &1))
      end
    end

    test "writes a stage's declarations plainly for the stage, and as inputs for a reader" do
      tree = Map.new(Argus.Rules.tree())

      assert tree["staged/stage0.dl"] =~
               ".decl call_edge(caller: func_id, callee: symbol) mutable\n.input call_edge\n"

      assert tree["staged/stage0.for_stage0.dl"] =~
               ".decl call_edge(caller: func_id, callee: symbol)\n"

      refute tree["staged/stage0.for_stage0.dl"] =~ ".input"
      assert tree["stage0.dl"] =~ ~s(.include "staged/stage0.for_stage0.dl"\n)
      assert tree["clientlib/imports.dl"] =~ ~s(.include "../staged/stage0.dl"\n)

      # A module of rules for a stage's relations declares none of them.
      refute tree["stage0.dl"] =~ ".decl call_edge"
      refute tree["clientlib/callgraph_rules.dl"] =~ ".decl"
      refute tree["clientlib/processes.dl"] =~ ".decl server_process"
    end

    test "spells each include relative to the file that holds it" do
      tree = Map.new(Argus.Rules.tree())

      assert tree["analyses/blocking.dl"] =~ ~s(.include "../clientlib/imports.dl"\n)
      assert tree["clientlib/imports.dl"] =~ ~s(.include "../base.dl"\n)
      assert tree["stage0.dl"] =~ ~s(.include "base.dl"\n)

      for {relative, text} <- tree,
          [_, spelled] <- Regex.scan(~r/^\.include "([^"]+)"$/m, text) do
        included = relative |> Path.dirname() |> Path.join(spelled) |> Path.expand("/")

        assert is_map_key(tree, Path.relative_to(included, "/")),
               "#{relative} includes #{spelled}"
      end
    end
  end
end
