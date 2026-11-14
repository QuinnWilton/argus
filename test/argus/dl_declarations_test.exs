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
  ships (`Argus.Dl.root/0`): one file for each program, which declares
  the layers its entry module includes itself.

  What used to be read here from the tree's text with regular
  expressions (no hand-written declaration of a schema relation, no
  analysis recursing over the call graph, no partial functor) is checked
  on every build over the linked programs: `Argus.Lints`.
  """

  use ExUnit.Case, async: true

  alias Argus.{Analysis, Schema}
  alias Argus.Dl.Program
  alias Mix.Tasks.Argus.Gen.Rules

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

    # What a solve reads of a generated module is what the module is
    # written as: it declares the schema's relations, each with the
    # schema's columns in the schema's order, and nothing else but the
    # types it includes.
    test "each generated module is written as the schema's declarations" do
      for {layer, module} <- Rules.targets(), layer != :types do
        assert {:ok, [_ | _] = declarations} = Program.declarations(Schema.datalog_decls(layer))
        assert {rest, ^declarations} = Program.inputs(written(module))
        assert rest == written(Rules.targets()[:types])
      end
    end

    # A shipped program's file is the program whole, so each declares
    # the layers its entry includes itself: every relation of each, as
    # the schema has it and in the schema's order, and no schema
    # relation of another layer.
    test "each shipped program declares the layers it includes as the schema has them" do
      schema = MapSet.new(Schema.names(), &Atom.to_string/1)

      for entry <- Argus.Rules.entries() do
        {_text, inputs} =
          entry |> Argus.Rules.path() |> Argus.Dl.path() |> File.read!() |> Program.inputs()

        inputs =
          Enum.filter(inputs, fn {relation, _lines} -> MapSet.member?(schema, relation) end)

        included = closure(entry)

        layers =
          for {layer, module} <- Rules.targets(),
              layer != :types,
              MapSet.member?(included, module) do
            {:ok, declarations} = Program.declarations(Schema.datalog_decls(layer))
            names = MapSet.new(declarations, &elem(&1, 0))

            assert Enum.filter(inputs, fn {relation, _lines} -> relation in names end) ==
                     declarations,
                   "#{inspect(entry)}'s file does not declare #{layer} as the schema has it"

            declarations
          end

        assert [_ | _] = layers
        assert length(inputs) == length(Enum.concat(layers))
      end
    end

    # The types are declared once, in the module every layer includes,
    # and so once in each shipped program's file. FlowLog's text spells
    # no union: the schema's text declares the nominal types alone, and a
    # written program each union after them as the 64-bit id its values
    # are lowered to.
    test "the types module holds the schema's types, and every layer includes it" do
      types = fn text -> Regex.scan(~r/^\.type .*$/m, text) end
      module = Rules.targets()[:types]

      unions = for %{name: name} <- Schema.types(), do: [".type #{name} <: uint64"]

      assert unions == [
               [".type source <: uint64"],
               [".type where <: uint64"],
               [".type span_end <: uint64"],
               [".type some_func <: uint64"],
               [".type via <: uint64"]
             ]

      schema_types = types.(Schema.datalog_types()) ++ unions

      assert [_ | _] = types.(Schema.datalog_types())
      assert Enum.filter(types.(Schema.datalog_types()), &(hd(&1) =~ "uint64")) == []
      assert types.(written(module)) == schema_types
      assert Argus.Rules.path(module) == Schema.types_file()

      for {layer, generated} <- Rules.targets(), layer != :types do
        assert generated.__herbrand__(:includes) == [module]

        assert for(
                 %Herbrand.IR.TypeDecl{} = type <- generated.__herbrand__(:ir).statements,
                 do: type
               ) ==
                 []
      end

      for entry <- Argus.Rules.entries() do
        shipped = types.(File.read!(Argus.Dl.path(Argus.Rules.path(entry))))

        for type <- schema_types do
          assert Enum.count(shipped, &(&1 == type)) == 1,
                 "#{inspect(entry)}'s file does not declare #{inspect(type)} once"
        end
      end
    end

    # A column of a union type is declared by the type's name, which is
    # one of the schema's.
    test "a column's type is its kind in the schema" do
      unions = MapSet.new(Schema.types(), & &1.name)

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
            case kind do
              {:value, type} ->
                assert MapSet.member?(unions, type)
                [Atom.to_string(name), Atom.to_string(type)]

              kind ->
                refute MapSet.member?(unions, kind)
                [Atom.to_string(name), Atom.to_string(kind)]
            end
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

  # A rule module as FlowLog writes it: linked with what it includes and
  # lowered as the shipped programs are, as one text.
  defp written(module) do
    module
    |> Herbrand.Link.trace!()
    |> Herbrand.Pass.lower(:flowlog, given: :checked)
    |> then(&Herbrand.FlowLog.Emit.emit(&1.program))
    |> String.trim_trailing("\n")
  end

  # A rule module and what it includes, transitively.
  defp closure(module, seen \\ MapSet.new()) do
    if MapSet.member?(seen, module) do
      seen
    else
      Enum.reduce(module.__herbrand__(:includes), MapSet.put(seen, module), &closure/2)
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
  end
end
