defmodule Argus.Rules.ModuleNamesTest do
  @moduledoc """
  A module's name is a sealed type (`module_name`, `Argus.Schema.sealed/0`):
  the field of `mod(name)`, of `via_registry(registry)`, of
  `runs_module(mod)` and of a function's `mfa(mod, name, arity)`. A rule
  that wraps a column of text as one does not compile, whatever the text
  holds, so the word a fact writes for none (`"dynamic"`) cannot become
  a module spelled so; text is read as a name through `module_named`
  alone. What a fact's column of the type holds is checked here over
  fixtures: a name as `inspect/1` spells one.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Link

  # A rule module over argus's own relations, and the codes of its faults.
  defp codes(source) do
    name = Module.concat(__MODULE__, "Case#{System.unique_integer([:positive])}")

    [{module, _binary}] =
      Code.compile_string("""
      defmodule #{inspect(name)} do
        use Herbrand.Rules
        include Argus.Rules.Base
        include Argus.Rules.Layer2
        include Argus.Rules.Clientlib.Functions

        relation pool(pool: module)
        relation started(func: func_id)
        relation ran(runs: runs)
        output pool
        output started
        output ran

        #{source}
      end
      """)

    codes =
      module
      |> Link.link!()
      |> Check.check()
      |> Enum.filter(&Diagnostic.error?/1)
      |> Enum.map(& &1.code)
      |> Enum.uniq()

    # A program whose one rule is at fault derives no output (`H023`).
    codes -- ["H023"]
  end

  describe "a column of text that may hold the word for none" do
    test "is not wrapped as a module, a registry, a callback module or a function's" do
      for source <- [
            # The four of the kind that shipped: a supervisor's column
            # holds a name or `dynamic`.
            "rule pool({:mod, sup}), do: dynamic_child(supervisor: sup)",
            "rule pool({:mod, sup}), do: added_child(supervisor: sup)",
            "rule pool({:via_registry, sup}), do: dynamic_child(supervisor: sup)",
            "rule ran({:runs_module, m}), do: spawn_call(mod: m)",
            "rule started({:mfa, m, n, a}), do: spawn_call(mod: m, func: n, arity: a)",
            # Through an equality, and through a relation that matches a
            # module, read the other way round.
            "rule pool(p), do: dynamic_child(supervisor: sup) and (p = {:mod, sup})",
            "rule pool(p), do: dynamic_child(supervisor: sup) and runs_server({:runs_module, sup}, p)"
          ] do
        assert codes(source) == ["H028"], source
      end
    end

    test "is not read as a name by a cast, nor is a text a rule builds" do
      for source <- [
            "rule pool({:mod, as(sup, module_name)}), do: dynamic_child(supervisor: sup)",
            ~s|rule pool({:mod, "Elixir." <> sup}), do: dynamic_child(supervisor: sup)|
          ] do
        assert codes(source) == ["H180"], source
      end
    end

    test "is read through the relations that say what the word means" do
      assert codes("""
             rule pool(p), do: dynamic_child(supervisor: sup) and spelled_module(sup, p)
             rule pool({:mod, name}), do: dynamic_child(supervisor: sup) and module_named(sup, name)
             """) == []
    end
  end

  describe "a column that holds only names" do
    test "is wrapped as it is, and a function's module is a name" do
      assert codes("""
             rule pool({:mod, sup}), do: supervisor_child(supervisor: sup)
             rule pool({:mod, m}), do: function_def(func: {:mfa, m, _, _})
             rule started({:mfa, m, "init", 1}), do: implements_behaviour(mod: m)
             rule ran({:runs_module, m}), do: remote_call(mod: m)
             """) == []
    end

    test "spells a module in every row a spread of fixtures gives" do
      extractors =
        Argus.Analysis.builtin_analysis_modules()
        |> Enum.flat_map(& &1.extractors())
        |> Enum.uniq()

      {:ok, facts} =
        Argus.Pipeline.extract(Argus.Test.FixtureSpread.spread(), extractors: extractors)

      named =
        for relation <- Argus.Schema.all(),
            {{column, :module_name, _doc}, index} <- Enum.with_index(relation.fields),
            do: {relation.name, column, index}

      assert named != []

      spelled = fn text -> text == inspect(module_of(text)) end

      checked =
        for {relation, column, index} <- named, row <- Map.get(facts, relation, []) do
          text = Enum.at(row, index)

          assert spelled.(text),
                 "#{relation}.#{column} holds #{inspect(text)}, which is no module"

          relation
        end

      # The spread fills enough of them for the check to mean something.
      assert length(Enum.uniq(checked)) > 10
    end
  end

  # The atom a text spells as `inspect/1` would, or the text itself where
  # it spells none.
  defp module_of(":" <> _ = text) do
    case Code.string_to_quoted(text) do
      {:ok, atom} when is_atom(atom) -> atom
      _other -> text
    end
  end

  defp module_of(text) do
    if text =~ ~r/^[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*$/,
      do: Module.concat([text]),
      else: text
  end
end
