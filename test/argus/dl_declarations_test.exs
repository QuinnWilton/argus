defmodule Argus.DlDeclarationsTest do
  @moduledoc """
  Guards the link between `Argus.Schema` and the Datalog declarations.

  A fact's columns are positional. `relation remote_call(id: symbol, mod:
  symbol, ...)` has to agree with the column order `Argus.Pipeline.Emit`
  writes, and FlowLog cannot check that — two `symbol` columns swapped
  parse fine and silently join the wrong values, producing findings that
  are wrong rather than absent. So the modules that declare the fact
  relations are generated from the schema (`mix argus.gen.rules`), and
  held to it here.

  The other checks read the rules as the tree of FlowLog files argus
  ships (`Argus.Dl.root/0`), which the rule modules are written as.
  """

  use ExUnit.Case, async: true

  alias Argus.{Analysis, Schema}
  alias Argus.Dl.Program
  alias Mix.Tasks.Argus.Gen.Rules

  defp dl_root, do: Argus.Dl.root()

  describe "generated rule modules" do
    # `mix argus.gen.rules --check`, as a test: each layer's committed
    # module is the one the schema prints now.
    for {layer, module} <- Rules.targets() do
      test "#{inspect(module)} matches Argus.Schema's #{layer}" do
        file = Rules.file(unquote(module))

        assert File.read!(file) == Rules.render(unquote(layer)),
               "#{file} is stale — run `mix argus.gen.rules` and commit the result"
      end
    end

    # What a solve reads is the file each module is written as: it
    # declares the schema's relations, each with the schema's columns in
    # the schema's order, and nothing else.
    test "each shipped declaration file holds the schema's declarations" do
      for {layer, module} <- Rules.targets(), layer != :types do
        shipped = File.read!(Argus.Dl.path(Argus.Rules.path(module)))

        assert {:ok, [_ | _] = declarations} = Program.declarations(shipped)
        assert {:ok, ^declarations} = Program.declarations(Schema.datalog_decls(layer))
      end
    end

    # The types are declared once, in the file every layer includes.
    test "the shipped types file holds the schema's types, and every layer includes it" do
      types = fn text -> Regex.scan(~r/^\.type .*$/m, text) end
      shipped = File.read!(Argus.Dl.path(Argus.Rules.path(Rules.targets()[:types])))

      assert [_ | _] = types.(shipped)
      assert types.(shipped) == types.(Schema.datalog_types())
      assert Argus.Rules.path(Rules.targets()[:types]) == Schema.types_file()

      for {layer, module} <- Rules.targets(), layer != :types do
        shipped = File.read!(Argus.Dl.path(Argus.Rules.path(module)))
        assert shipped =~ ~s(.include "#{Schema.types_file()}"\n)
        assert types.(shipped) == []
      end
    end

    test "a column's type is its kind in the schema" do
      declared =
        for layer <- [:layer_1, :layer_2, :layer_3, :layer_4],
            [_, relation, fields] <-
              Regex.scan(~r/^\.decl (\w+)\((.*)\) mutable$/m, Schema.datalog_decls(layer)),
            into: %{} do
          {relation, for(field <- String.split(fields, ", "), do: String.split(field, ": "))}
        end

      for relation <- Schema.all() do
        expected =
          for {name, kind, _doc} <- relation.fields do
            [Atom.to_string(name), Atom.to_string(kind)]
          end

        assert declared[Atom.to_string(relation.name)] == expected
      end
    end

    test "every schema relation is declared exactly once across the generated files" do
      declared =
        [:layer_1, :layer_2, :layer_3, :layer_4]
        |> Enum.flat_map(fn layer ->
          Regex.scan(~r/^\.decl\s+([a-z_0-9]+)\(/m, Schema.datalog_decls(layer))
          |> Enum.map(fn [_, name] -> String.to_atom(name) end)
        end)

      assert Enum.sort(declared) == Enum.sort(Schema.names())
      assert length(Enum.uniq(declared)) == length(declared), "a relation is declared twice"
    end
  end

  describe "the rules' declarations" do
    test "no rules file redeclares a schema relation" do
      generated = ["base.dl", "layer2.dl", "priors.dl", "project.dl"]
      schema_names = MapSet.new(Schema.names(), &to_string/1)

      offenders =
        dl_root()
        |> Path.join("**/*.dl")
        |> Path.wildcard()
        |> Enum.reject(&(Path.basename(&1) in generated))
        |> Enum.flat_map(fn path ->
          path
          |> File.read!()
          |> String.split("\n")
          |> Enum.with_index(1)
          |> Enum.filter(fn {line, _} ->
            case Regex.run(~r/^\.decl\s+([a-z_0-9]+)\s*\(/, line) do
              [_, name] -> MapSet.member?(schema_names, name)
              nil -> false
            end
          end)
          |> Enum.map(fn {line, n} -> "#{Path.relative_to(path, dl_root())}:#{n}  #{line}" end)
        end)

      assert offenders == [],
             "these declarations duplicate the schema and can drift from it:\n" <>
               Enum.join(offenders, "\n") <>
               "\n\nInclude base.dl / layer2.dl instead."
    end

    # Reachability over the call graph is written once, as the components
    # in clientlib/reach.dl. An analysis seeds an instance; it does not
    # write a closure of its own: no rule in an analysis file may recurse
    # through call_edge or closure_def on its own head (closure ownership
    # is clientlib/closures.dl).
    test "no analysis recurses over the call graph itself" do
      offenders =
        dl_root()
        |> Path.join("analyses/**/*.dl")
        |> Path.wildcard()
        |> Enum.flat_map(fn path ->
          path
          |> File.read!()
          |> String.split(~r/\.\s*\n/)
          |> Enum.filter(&recursive_over_call_graph?/1)
          |> Enum.map(fn rule -> "#{Path.relative_to(path, dl_root())}  #{String.trim(rule)}" end)
        end)

      assert offenders == [],
             "these closures belong to a clientlib/reach.dl component:\n" <>
               Enum.join(offenders, "\n")
    end
  end

  defp recursive_over_call_graph?(rule) do
    case Regex.run(~r/^\s*([a-z_0-9]+)\s*\([^)]*\)\s*:-(.*)$/s, rule) do
      [_, head, body] ->
        Regex.match?(~r/\b(call_edge|closure_def)\s*\(/, body) and
          Regex.match?(~r/\b#{head}\s*\(/, body)

      nil ->
        false
    end
  end

  describe "partial functors" do
    # `to_number` and `substr` abort the whole program on input they cannot
    # handle, rather than failing the one rule. A guard in a sibling
    # conjunct does not protect them: a planner promises no conjunct order
    # (FlowLog's pushes filters and semijoins down; Souffle's magic-set
    # transform reordered too) — seven of sixteen
    # analyses aborted with `to_number("mic")` before the forwarding
    # encoding moved out of a string and into its own number column.
    #
    # This is a static check on purpose. Reproducing the abort needs a real
    # corpus, but the property worth keeping is simply that no rule reaches
    # for a partial functor in the first place.
    @partial_functors ~w(to_number substr)

    test "no rule uses a partial string functor" do
      offenders =
        dl_root()
        |> Path.join("**/*.dl")
        |> Path.wildcard()
        |> Enum.flat_map(fn path ->
          path
          |> File.read!()
          |> String.split("\n")
          |> Enum.with_index(1)
          |> Enum.reject(fn {line, _} -> String.starts_with?(String.trim(line), "//") end)
          |> Enum.filter(fn {line, _} ->
            Enum.any?(@partial_functors, &String.contains?(line, &1 <> "("))
          end)
          |> Enum.map(fn {line, n} ->
            "#{Path.relative_to(path, dl_root())}:#{n}  #{String.trim(line)}"
          end)
        end)

      assert offenders == [],
             "these rules call a functor that aborts the program on bad input:\n" <>
               Enum.join(offenders, "\n") <>
               "\n\nEncode the structure as a column instead of parsing it back " <>
               "out of a string. A guard in a sibling conjunct is not a " <>
               "precondition — the planner may schedule the functor first."
    end
  end

  describe "analysis input sets" do
    @describetag :flowlog

    # Resolved from the program's manifest (FlowLog's front end, after it
    # prunes), so this is what each analysis genuinely reads, not what it
    # declares — declaring the whole schema is free precisely because
    # FlowLog prunes input relations no rule touches, and this test is the
    # evidence for that claim.
    #
    # Pinned deliberately. These sets are the unit of incremental work: a
    # consumer re-solves an analysis when any relation here changes, so an
    # accidental widening is a silent latency regression and a deliberate
    # narrowing is the entire point of the work in flight. Either way it
    # should be visible in a diff.
    # `mix argus.pins` writes the file; the diff of that file is the review.
    @pins_file Path.expand("analysis_inputs.exs", __DIR__)
    @expected @pins_file |> Code.eval_file() |> elem(0) |> Map.new()

    test "each built-in analysis reads exactly the relations it is pinned to" do
      for mod <- Analysis.builtin_analysis_modules() do
        name = mod.name()
        assert {:ok, actual} = Analysis.input_relations(name)

        expected = Map.fetch!(@expected, name)

        assert Enum.sort(actual) == Enum.sort(expected),
               "#{name} input set changed\n" <>
                 "  added:   #{inspect(actual -- expected)}\n" <>
                 "  removed: #{inspect(expected -- actual)}\n" <>
                 "Run `mix argus.pins` and review the diff of test/argus/analysis_inputs.exs."
      end
    end

    # A solve writes a file for each relation its program outputs, empty
    # when it has no rows, and nothing for one it does not: a relation an
    # analysis declares and its program never outputs is absent from
    # every solve's results, read as no rows by the finding builders. So
    # each declared output is one the program writes, as its manifest says
    # (what the engine actually writes, includes and all).
    test "every output relation an analysis declares is one its program writes" do
      unwritten =
        Analysis.builtin_analysis_modules()
        |> Task.async_stream(
          fn mod ->
            {:ok, rules} = Analysis.Catalog.rules_path(mod.name())
            {:ok, manifest} = Argus.FlowLog.manifest(rules)
            written = MapSet.new(manifest.outputs, &Path.rootname(&1.file))

            declared = Enum.map(mod.output_relations(), &Atom.to_string(&1.name))
            {mod.name(), Enum.reject(declared, &MapSet.member?(written, &1))}
          end,
          max_concurrency: 4,
          timeout: :infinity
        )
        |> Enum.flat_map(fn {:ok, {name, missing}} ->
          if missing == [], do: [], else: [{name, missing}]
        end)

      assert unwritten == []
    end

    test "the pin covers every built-in analysis" do
      names = Enum.map(Analysis.builtin_analysis_modules(), & &1.name())
      assert Enum.sort(names) == Enum.sort(Map.keys(@expected))
    end

    test "no analysis reads the instruction relation" do
      # `instruction` is the largest relation by far — 343k rows on a
      # 531-module project — and every row of it moves whenever any function
      # body changes, because an instruction's ID is a raw per-function
      # offset. Any analysis reading it re-solves on every body edit
      # anywhere in the project, and serializes tens of megabytes to do so.
      #
      # `instruction` is still emitted and still used — Argus.Cfg,
      # Argus.Dataflow and gloss all need it — but no Datalog rule does, so
      # it no longer gates any analysis's incrementality.
      readers =
        for mod <- Analysis.builtin_analysis_modules(),
            {:ok, rels} = Analysis.input_relations(mod.name()),
            "instruction" in rels,
            do: mod.name()

      assert readers == []
    end
  end
end
