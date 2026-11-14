defmodule Argus.Clientlib.BehavioursTest.Rules do
  @moduledoc "The canonical behaviour names, over the staged imports."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Clientlib.Behaviours
  output behaves_as
end

defmodule Argus.Clientlib.BehavioursTest do
  @moduledoc """
  Guards the canonicalisation of behaviour names across the two languages.

  `implements_behaviour` stores what the module declared, rendered with
  `inspect/1`: `@behaviour GenServer` becomes `"GenServer"` and
  `-behaviour(gen_server)` becomes `":gen_server"`, colon and all. A rule
  matching the Elixir spelling sees only the Elixir half, and returns fewer
  findings rather than an error — which is indistinguishable from cleaner
  code, and is why this went unnoticed until a Datalog result was compared
  against the extractor output feeding it.
  """

  use ExUnit.Case, async: true

  alias Argus.Rules.Clientlib.Behaviours
  alias Herbrand.IR

  # Every rule module but the one that defines `behaves_as`, each with
  # the atoms its own statements hold: which module asks what is said by
  # the modules, where a shipped program's file is every module's rules
  # at once.
  defp asking do
    for module <- Argus.Rules.modules(), module != Behaviours do
      {module, atoms(module.__herbrand__(:ir).statements)}
    end
  end

  defp atoms(%IR.Atom{} = atom), do: [atom | atoms(atom.args)]
  defp atoms(%_{} = node), do: node |> Map.from_struct() |> Map.values() |> atoms()
  defp atoms(nodes) when is_list(nodes), do: Enum.flat_map(nodes, &atoms/1)
  defp atoms(node) when is_tuple(node), do: node |> Tuple.to_list() |> atoms()
  defp atoms(_leaf), do: []

  # An atom's argument for one column, by position or by field; `nil`
  # for a field left out.
  defp argument(%IR.Atom{args: {:named, named}}, _index, field) do
    case List.keyfind(named, field, 0) do
      {^field, expr} -> expr
      nil -> nil
    end
  end

  defp argument(%IR.Atom{args: args}, index, _field), do: Enum.at(args, index)

  # A rule module and what it includes, transitively.
  defp closure(module, seen \\ MapSet.new()) do
    if MapSet.member?(seen, module) do
      seen
    else
      Enum.reduce(module.__herbrand__(:includes), MapSet.put(seen, module), &closure/2)
    end
  end

  describe "every rule asks the canonical question" do
    # Static, so it holds without an engine and without a corpus.
    test "no rule matches a declared behaviour string directly" do
      declared = fn atoms ->
        for %IR.Atom{relation: "implements_behaviour"} = atom <- atoms,
            do: argument(atom, 1, "behaviour")
      end

      # The check has teeth: the one module that may read the relation
      # is seen to, and only by a variable it canonicalises.
      assert [_ | _] = canonical = declared.(atoms(Behaviours.__herbrand__(:ir).statements))
      assert Enum.all?(canonical, &match?(%IR.Var{}, &1))

      offenders =
        for {module, atoms} <- asking(),
            %IR.Str{value: name} <- declared.(atoms),
            do: "#{inspect(module)}: implements_behaviour(_, #{inspect(name)})"

      assert offenders == [],
             "these rules match a declared behaviour name and so see only " <>
               "Elixir modules:\n" <>
               Enum.join(offenders, "\n") <>
               "\n\nUse behaves_as/2 from #{inspect(Behaviours)} instead."
    end

    test "no rule asks behaves_as for a name the alias table rewrites" do
      # The subtle half. `behaves_as` passes unaliased names through
      # unchanged, so asking for a name nobody listed still works — but
      # asking for one that IS aliased silently derives nothing, because
      # the alias maps it away. Two rules matched ":gen_statem" this way
      # and stopped matching anything the moment the indirection landed.
      aliased =
        for %IR.Fact{
              relation: "behaviour_alias",
              args: [%IR.Str{value: declared}, %IR.Str{value: canonical}]
            } <- Behaviours.__herbrand__(:ir).statements,
            declared != canonical,
            into: MapSet.new(),
            do: declared

      assert MapSet.member?(aliased, ":gen_statem")

      asked =
        for {module, atoms} <- asking(),
            %IR.Atom{relation: "behaves_as"} = atom <- atoms,
            %IR.Str{value: name} <- [argument(atom, 1, "canonical")],
            do: {module, name}

      # The check has teeth: rules that ask for a name are seen.
      assert {Argus.Rules.Clientlib.Concurrency, "GenServer"} in asked

      offenders =
        for {module, name} <- asked,
            MapSet.member?(aliased, name),
            do: "#{inspect(module)}: behaves_as(_, #{inspect(name)})"

      assert offenders == [],
             "these ask for a spelling the alias table rewrites, so they " <>
               "derive nothing:\n" <>
               Enum.join(offenders, "\n") <>
               "\n\nAsk for the canonical name instead."
    end

    test "every analysis using behaves_as includes the module defining it" do
      asks? = fn atoms -> Enum.any?(atoms, &match?(%IR.Atom{relation: "behaves_as"}, &1)) end
      asking = for {module, atoms} <- asking(), asks?.(atoms), do: module

      # An analysis whose own rules ask says so itself: it includes the
      # module, or the one that gathers the OTP library around it.
      analyses = Enum.filter(Argus.Rules.analyses(), &(&1 in asking))
      assert [_ | _] = analyses

      offenders =
        Enum.reject(analyses, fn module ->
          includes = module.__herbrand__(:includes)
          Behaviours in includes or Argus.Rules.Clientlib.Otp in includes
        end)

      assert offenders == [], "missing the Behaviours include: #{inspect(offenders)}"
      assert Behaviours in Argus.Rules.Clientlib.Otp.__herbrand__(:includes)

      # And every program a module that asks is linked into holds the
      # definition, whichever of its modules includes it.
      unlinked =
        for entry <- Argus.Rules.entries(),
            included = closure(entry),
            Enum.any?(asking, &MapSet.member?(included, &1)),
            not MapSet.member?(included, Behaviours),
            do: entry

      assert unlinked == []
    end
  end

  describe "canonicalisation" do
    @tag :flowlog
    @tag :tmp_dir
    test "both spellings of gen_server reach the same canonical name", %{tmp_dir: tmp_dir} do
      facts_dir = Path.join(tmp_dir, "facts")
      File.mkdir_p!(facts_dir)

      File.write!(
        Path.join(facts_dir, "implements_behaviour.facts"),
        """
        Elixir.A\tGenServer
        :b\t:gen_server
        :c\tsupervisor
        Elixir.D\tSome.Unlisted.Behaviour
        Elixir.E\tPostgrex.SimpleConnection
        Elixir.F\tConnection
        """
      )

      # A start is a witness as a declaration is: the same spellings.
      File.write!(
        Path.join(facts_dir, "started_as.facts"),
        """
        :g\t:gen_statem
        :h\t:supervisor
        Elixir.I\tDynamicSupervisor
        """
      )

      assert {:ok, results} = Argus.Test.Rules.run(__MODULE__.Rules, facts_dir)
      rows = Map.get(results, "behaves_as", [])

      assert ["Elixir.A", "GenServer"] in rows
      assert [":b", "GenServer"] in rows, "the Erlang spelling must canonicalise"
      assert [":c", "Supervisor"] in rows, "the bare Erlang spelling too"

      assert ["Elixir.E", "GenServer"] in rows,
             "a GenServer-shaped wrapper canonicalises to GenServer"

      assert ["Elixir.F", "GenServer"] in rows

      assert ["Elixir.D", "Some.Unlisted.Behaviour"] in rows,
             "a behaviour nobody listed must pass through, or the " <>
               "indirection turns into a fresh source of under-reporting"

      assert [":g", "GenStateMachine"] in rows, "a start's behaviour canonicalises"
      assert [":h", "Supervisor"] in rows
      assert ["Elixir.I", "DynamicSupervisor"] in rows, "and an unlisted one passes through"
    end
  end
end
