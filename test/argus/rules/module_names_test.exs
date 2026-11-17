defmodule Argus.Rules.ModuleNamesTest do
  @moduledoc """
  A module's name is a sealed type (`module_name`, `Argus.Schema.sealed/0`):
  the field of `mod(name)`, of `via_registry(registry)`, of
  `runs_module(mod)` and of a function's `mfa(mod, name, arity)`. A rule
  that wraps a column of text as one does not compile, whatever the text
  holds, so the word a fact writes for none (`"dynamic"`) cannot become
  a module spelled so; text is read as a name through `module_named`
  alone, and a fact's column that holds a module or none is a `module`,
  which a rule matches. What a fact's column of the type holds is checked here over
  fixtures: a name as `inspect/1` spells one.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.IR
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

  describe "a column of text that holds a name beside something that is none" do
    test "is not wrapped as a module, a registry, a callback module or a function's" do
      for source <- [
            # A module or the path of a beam, a module or `generated`, a
            # term's spelling, and a registered name of any spelling.
            "rule pool({:mod, m}), do: extraction_error(mod: m)",
            "rule pool({:mod, m}), do: macro_generated(by: m)",
            "rule pool({:via_registry, m}), do: arg_term(value: m)",
            "rule ran({:runs_module, m}), do: macro_generated(by: m)",
            "rule started({:mfa, m, n, a}), do: spawn_call(func: n, arity: a) and arg_term(value: m)",
            # Through an equality, and through a relation that matches a
            # module, read the other way round.
            "rule pool(p), do: macro_generated(by: m) and (p = {:mod, m})",
            "rule pool(p), do: macro_generated(by: m) and runs_server({:runs_module, m}, p)"
          ] do
        assert codes(source) == ["H028"], source
      end
    end

    test "is not read as a name by a cast, nor is a text a rule builds" do
      for source <- [
            "rule pool({:mod, as(m, module_name)}), do: macro_generated(by: m)",
            ~s|rule pool({:mod, "Elixir." <> m}), do: macro_generated(by: m)|
          ] do
        assert codes(source) == ["H180"], source
      end
    end

    test "is read through the relations that say what the word means" do
      assert codes("""
             rule pool(p), do: arg_term(value: m) and spelled_module(m, p)
             rule pool({:mod, name}), do: arg_term(value: m) and module_named(m, name)
             """) == []
    end
  end

  describe "a column that holds a module or none" do
    # The fault that shipped: a supervisor's column held a name or
    # `dynamic` as text, and a rule wrapped the text as a module. The
    # column is a `module` (`dynamic_child.supervisor`, `spawn_call.mod`).
    test "is no name: a rule matches the module in it" do
      for source <- [
            "rule pool({:mod, sup}), do: dynamic_child(supervisor: sup)",
            "rule pool({:mod, sup}), do: added_child(supervisor: sup)",
            "rule pool({:via_registry, sup}), do: dynamic_child(supervisor: sup)",
            "rule ran({:runs_module, m}), do: spawn_call(mod: m)",
            "rule started({:mfa, m, n, a}), do: spawn_call(mod: m, func: n, arity: a)",
            "rule pool({:mod, sup}), do: dynamic_child(supervisor: sup) and supervisor(mod: sup)"
          ] do
        assert [_fault | _] = codes(source), source
      end

      assert codes("""
             rule pool(sup), do: dynamic_child(supervisor: sup)
             rule pool({:mod, sup}), do: dynamic_child(supervisor: {:mod, sup}) and supervisor(mod: sup)
             rule started({:mfa, m, n, a}), do: spawn_call(mod: {:mod, m}, func: n, arity: a)
             rule ran({:runs_module, m}), do: added_child(supervisor: {:mod, m})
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

  describe "a table that writes modules' names out" do
    # A maker's rules may cast as `module_named`'s does, so a table whose
    # rule cast a text would be a second way from text to a name. Each
    # is held to names written out: facts, and rules that cast nothing.
    test "states facts, and no rule of it casts" do
      statements =
        Argus.Rules.modules()
        |> Enum.flat_map(& &1.__herbrand__(:ir).statements)
        |> Enum.flat_map(&flatten/1)

      # Every maker but the one relation that reads text as a name.
      assert [:module_named | makers] = Argus.Schema.sealed()[:module_name]
      tables = Enum.map(makers, &Atom.to_string/1)
      assert tables != []

      stated = for %IR.Fact{relation: name} <- statements, into: MapSet.new(), do: name

      casting =
        for %IR.Rule{heads: heads} = rule <- statements,
            casts?(rule),
            %IR.Atom{relation: name} <- heads,
            into: MapSet.new(),
            do: name

      for table <- tables do
        assert table in stated, "`#{table}` is a maker of module_name and states no fact"
        refute table in casting, "`#{table}` is a maker of module_name and a rule of it casts"
      end
    end
  end

  # Whether a cast stands anywhere in a piece of the IR.
  defp casts?(%IR.Cast{}), do: true
  defp casts?(%_struct{} = node), do: node |> Map.from_struct() |> Map.values() |> casts?()
  defp casts?(nodes) when is_list(nodes), do: Enum.any?(nodes, &casts?/1)
  defp casts?(nodes) when is_tuple(nodes), do: nodes |> Tuple.to_list() |> casts?()
  defp casts?(_leaf), do: false

  # A module's statements with those of its components.
  defp flatten(%IR.Component{body: body} = component),
    do: [component | Enum.flat_map(body, &flatten/1)]

  defp flatten(statement), do: [statement]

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
