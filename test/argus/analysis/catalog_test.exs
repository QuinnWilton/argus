defmodule Argus.Analysis.CatalogTest do
  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Analysis.Catalog

  # A column of a union type the schema declares.
  @values for(%{name: name} <- Argus.Schema.types(), do: {:value, name})

  test "the names are the modules' names, in the same order" do
    assert Catalog.names() == Enum.map(Catalog.modules(), & &1.name())
    assert Catalog.names() == Enum.sort(Catalog.names())
    assert Catalog.names() == Enum.uniq(Catalog.names())
  end

  test "Argus.Analysis's lookups are the catalog's" do
    assert Analysis.builtin_analyses() == Catalog.names()
    assert Analysis.builtin_analysis_modules() == Catalog.modules()
    assert Analysis.fetch_module(:startup) == Catalog.fetch(:startup)
    assert Analysis.output_relations(:mailbox) == Catalog.output_relations(:mailbox)
  end

  test "finding relations leave out the evidence relations and the tooling re-tier" do
    {:ok, all} = Catalog.output_relations(:blocking)
    {:ok, findings} = Catalog.finding_relations(:blocking)

    assert Enum.any?(all, &Map.has_key?(&1, :evidence))
    assert Argus.Findings.Tooling.relation() in all

    assert findings ==
             Enum.reject(all, &(Map.has_key?(&1, :evidence) or Map.has_key?(&1, :retier)))
  end

  test "every built-in but coverage declares the tooling re-tier and runs its extractor" do
    for mod <- Catalog.modules(), mod.name() != :coverage do
      assert Argus.Findings.Tooling.relation() in mod.output_relations(), inspect(mod)
      assert Argus.Extractors.Tooling in mod.extractors(), inspect(mod)
    end
  end

  test "every built-in declares its outputs' fields with a type and a doc" do
    for mod <- Catalog.modules(), rel <- mod.output_relations() do
      assert is_atom(rel.name) and is_binary(rel.doc), inspect({mod, rel.name})

      for field <- rel.fields do
        assert match?(
                 {name, type, doc}
                 when is_atom(name) and is_binary(doc) and
                        (type in [:symbol, :number] or type in @values),
                 field
               ),
               inspect({mod, rel.name, field})
      end
    end
  end

  test "Argus.analyze/2 says why a selection, a module or a program cannot run" do
    assert {:error, {:unknown_analysis, :nonexistent}} = Argus.analyze([:lists], :nonexistent)

    assert {:error, {:not_found, :fake_module_xyz}} =
             Argus.analyze([:fake_module_xyz], :startup)

    assert {:error, {:rules_not_found, "/nonexistent/rules.dl"}} =
             Argus.Run.analyze([:lists], {:dl, "/nonexistent/rules.dl"})
  end

  test "a program's file names no analysis to a caller: a rule module does" do
    program = {:dl, "/nonexistent/rules.dl"}

    for call <- [
          fn -> Argus.analyze([:lists], program) end,
          fn -> Argus.FactsDir.extract([:lists], [:startup, program]) end,
          fn -> Argus.FactsDir.run_rules("/nonexistent/facts", program) end,
          fn -> Argus.FactsDir.input_relations(program) end
        ] do
      error = assert_raise ArgumentError, call
      assert error.message =~ "{:rules, module}"
    end
  end

  # The spelling the release before had, and the "before" of the
  # changelog's own example: the first call an upgrade makes.
  test "0.25's {:custom, path} is answered with what to write instead" do
    program = {:custom, "rules/wide.dl"}

    for call <- [
          fn -> Argus.analyze([:lists], program) end,
          fn -> Argus.FactsDir.extract([:lists], [:startup, program]) end,
          fn -> Argus.FactsDir.run_rules("/nonexistent/facts", program) end,
          fn -> Argus.FactsDir.input_relations(program) end
        ] do
      error = assert_raise ArgumentError, call
      assert error.message =~ ~s|`{:custom, "rules/wide.dl"}` is gone|
      assert error.message =~ "{:rules, module}"
      assert error.message =~ "use Herbrand.Rules"
    end
  end

  # Whatever names no analysis is refused by name, never by a clause
  # that does not match somewhere below.
  test "a term that names no analysis is refused where it is given" do
    for program <- [{:souffle, "x.dl"}, "startup", 7, {:rules, "Mod"}, nil] do
      error = assert_raise ArgumentError, fn -> Argus.analyze([:lists], program) end
      assert error.message =~ "Argus.analyze/3 takes an analysis by its name"
      assert error.message =~ inspect(program)
    end
  end

  describe "rules_path/1" do
    test "a built-in's program is its rules file under the shipped tree" do
      {:ok, mod} = Catalog.fetch(:startup)
      assert {:ok, path} = Catalog.rules_path(:startup)
      assert path == Argus.RuleTree.path(Argus.Rules.path(mod.rules()))
      assert File.exists?(path)
    end

    test "an unknown name and a missing custom program are errors" do
      assert {:error, {:unknown_analysis, :nope}} = Catalog.rules_path(:nope)

      assert {:error, {:rules_not_found, "/nonexistent/rules.dl"}} =
               Catalog.rules_path({:dl, "/nonexistent/rules.dl"})
    end
  end
end
