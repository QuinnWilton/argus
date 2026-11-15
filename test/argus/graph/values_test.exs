defmodule Argus.Graph.ValuesTest do
  @moduledoc """
  A program that holds union values, through the query graph: its ids
  read back as values, and a solve that found two values under one id
  failed before a row of it is read (`Argus.FlowLog.Values`).
  """

  use ExUnit.Case, async: true

  alias Argus.FlowLog.Values

  @moduletag :flowlog
  @moduletag :tmp_dir
  @modules [Argus.Test.Fixtures.PidFlow.Hub, Argus.Test.Fixtures.PidFlow.Listener]

  defmodule Callees do
    use Herbrand.Rules

    include Argus.Rules.Base

    type callee :: known(mod: symbol, name: symbol, arity: number) | erlang(name: symbol)

    relation named_callee(caller: func_id, callee: callee)
    output named_callee

    rule named_callee(f, {:erlang, n}), do: remote_call(caller: f, mod: ":erlang", func: n)

    rule named_callee(f, {:known, m, n, a}) do
      remote_call(caller: f, mod: m, func: n, arity: a)
      m != ":erlang"
    end

    relation erlang_caller(caller: func_id)
    output erlang_caller

    rule erlang_caller(f), do: named_callee(f, {:erlang, _})
  end

  setup %{tmp_dir: dir} do
    # A store of its own: the solves run, never found from another test.
    %{dir: dir, store: Path.join(dir, "store")}
  end

  defp write!(dir, name, opts \\ []) do
    {:ok, path} =
      Argus.FlowLog.write(Herbrand.Link.trace!(Callees), Path.join(dir, name <> ".dl"), opts)

    path
  end

  defp remote_calls do
    {:ok, facts} = Argus.Pipeline.extract(@modules, extractors: [])
    facts = Argus.Test.Facts.decode(facts)
    Map.get(facts, :remote_call, [])
  end

  test "an output's ids are read back as values, and the lowering's relations are not answered",
       %{dir: dir, store: store} do
    path = write!(dir, "callees")
    assert File.regular?(Values.sidecar(path))

    assert {:ok, results} = Argus.analyze(@modules, {:custom, path}, store: store)

    expected =
      for [_id, caller, mod, func, arity] <- remote_calls(), uniq: true do
        if mod == ":erlang",
          do: [caller, {:erlang, func}],
          else: [caller, {:known, mod, func, String.to_integer(arity)}]
      end

    assert expected != []
    assert Enum.sort(results["named_callee"]) == Enum.sort(expected)

    assert Enum.sort(results["erlang_caller"]) ==
             Enum.sort(for [caller, {:erlang, _}] <- expected, uniq: true, do: [caller])

    assert Map.keys(results) |> Enum.sort() == ["erlang_caller", "named_callee"]
  end

  test "a facts directory's solve answers the same values, and refuses the same collision",
       %{dir: dir, store: store} do
    path = write!(dir, "callees")
    {:ok, on_graph} = Argus.analyze(@modules, {:custom, path}, store: store)
    {:ok, facts} = Argus.Analysis.extract_facts(@modules, [{:custom, path}], store: store)

    try do
      assert {:ok, over_facts} = Argus.Analysis.run_rules(facts, {:custom, path})

      assert Map.new(over_facts, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
               Map.new(on_graph, fn {name, rows} -> {name, Enum.sort(rows)} end)

      narrow = write!(dir, "narrow", values: [bits: 1])

      assert {:error, {:value_collision, "callee", {0, 1}}} =
               Argus.Analysis.run_rules(facts, {:custom, narrow})
    after
      Argus.Test.Files.rm_rf!(Path.dirname(facts))
    end
  end

  # The program reads a function (`remote_call.caller`), which the facts
  # hold under their own ids: lowered otherwise it would find no row for
  # any of them, and is refused before it solves. Its collision is what
  # a facts directory's solve answers (the test above).
  test "a program lowered otherwise than the facts' ids is refused, naming both",
       %{dir: dir, store: store} do
    path = write!(dir, "narrow", values: [bits: 1])

    assert {:error, {:value_ids, {0, 1}, {:facts, {0, 64}}} = reason} =
             Argus.analyze(@modules, {:custom, path}, store: store)

    assert Argus.FlowLog.describe_error(reason) =~ "lower the two alike"
  end

  defmodule Plain do
    @moduledoc "A program that declares no union: it includes none of argus's layers."
    use Herbrand.Rules

    relation edge(from: symbol, to: symbol)
    input edge
    relation reached(from: symbol, to: symbol)
    output reached

    rule reached(a, b), do: edge(a, b)
  end

  test "a program with no union has no sidecar, and one written over a program that had one removes it",
       %{dir: dir} do
    path = write!(dir, "callees")
    sidecar = Values.sidecar(path)

    assert {:ok, %{collision: "herbrand__collision", salt: 0, bits: 64}} = Values.read(path)

    # Not a shipped program: each includes the schema's types, and so
    # declares a union (`source`) whether or not it holds a value.
    {:ok, ^path} = Argus.FlowLog.write(Herbrand.Link.trace!(Plain), path)
    refute File.exists?(sidecar)
    assert Values.read(path) == :none

    File.write!(sidecar, "not a boundary")
    assert {:error, {:unreadable_values, ^sidecar, :malformed}} = Values.read(path)
  end

  # The programs of the shipped tree that read no relation with a column
  # of a union type, and so hold no value: none, since a function is a
  # value and every program reads a relation that names one.
  @valueless []

  # The programs that publish a relation with such a column.
  @publishing ~w(points_to.dl points_to_field_insensitive.dl points_to_selective.dl)

  test "a shipped program has a sidecar when it reads a relation that holds a value, and only then" do
    tree = Map.new(Argus.Rules.tree())
    {sidecars, programs} = tree |> Map.keys() |> Enum.split_with(&(Path.extname(&1) == ".values"))

    assert Enum.all?(programs, &(Path.extname(&1) == ".dl"))

    assert Enum.sort(programs) ==
             Argus.Rules.entries() |> Enum.map(&Argus.Rules.path/1) |> Enum.sort()

    assert Enum.sort(programs -- Enum.map(sidecars, &(Path.rootname(&1) <> ".dl"))) == @valueless

    # Every program declares the one union, since every layer includes
    # the types; a relation with a column of it is one of the schema's
    # valued relations or one the points-to stage publishes.
    published =
      for stage <- Argus.Staged.stages(),
          relation <- Argus.Staged.relations(stage),
          {:ok, columns} = Argus.Staged.columns(relation),
          Enum.any?(columns, &match?({_name, {:value, :source}}, &1)),
          do: {stage, relation}

    assert published == [points_to: "var_process", points_to: "var_table"]

    sourced =
      MapSet.new(
        Enum.map(Map.keys(Argus.Schema.valued()), &Atom.to_string/1) ++
          Enum.map(published, &elem(&1, 1))
      )

    given = MapSet.new(Argus.Values.given(Argus.Schema.types()), &Atom.to_string(&1.name))

    types = Enum.map(Argus.Schema.types(), &Atom.to_string(&1.name))

    for program <- programs do
      path = Argus.Dl.path(program)
      assert tree[program] =~ ".type source <: uint64"

      # What the engine loads, after FlowLog prunes what no output reaches.
      {:ok, manifest} = Argus.FlowLog.manifest(path)
      read = MapSet.new(manifest.inputs, &Path.rootname(&1.file))
      read_given = MapSet.intersection(read, given)

      if MapSet.disjoint?(read, sourced) do
        assert program in @valueless
        assert Values.read(path) == :none
        refute Map.has_key?(tree, Values.sidecar(program))
        assert MapSet.size(read_given) == 0
      else
        refute program in @valueless
        assert {:ok, plan} = Values.read(path)
        assert tree[Values.sidecar(program)] == Values.pack(plan)

        # Lowered as the facts' ids are computed, and its given values
        # taken as checked: all of the types it holds.
        assert Values.ids(plan) == Argus.Values.default_ids()

        assert Values.checked(plan) != [] and
                 Values.checked(plan) -- types == []

        # One type limits its values, the points-to stage's `object`. A
        # program that builds one counts them, and answers the bound; any
        # other that holds one leaves the objects it is given to be
        # counted ahead of its solve, and has no bound to answer.
        holds? = "object" in Values.checked(plan)
        builds? = holds? and plan.limited != %{}
        assert builds? == program in @publishing
        assert plan.bound != nil == builds?

        assert Map.keys(Values.uncounted(plan)) ==
                 if(holds? and not builds?, do: ["object"], else: [])

        # It is given the rows of the constructors it reads, and of no other.
        assert plan.given |> Map.keys() |> MapSet.new() == read_given

        assert MapSet.size(read_given) > 0

        for {relation, {type, constructor, _columns}} <- plan.given do
          assert type in types
          assert relation == "#{type}__#{constructor}__given"
        end

        # A solve's answer holds a source or an object only where the
        # program publishes one, the points-to stage's relations, and no
        # other value but a `where`: the site an analysis's row points
        # at. A function is a value in any answer that names one, and is
        # apart here.
        function = {:value, "func_id"}

        valued =
          for {name, {_relation, columns}} <- plan.outputs,
              Enum.any?(columns, &(&1 not in [:text, function])),
              do: {name, columns}

        if program in @publishing do
          # The stage's published relations as `Argus.Staged` declares
          # them, and beside them the hub objects a notice names.
          staged =
            for relation <- Argus.Staged.relations(:points_to),
                {:ok, columns} = Argus.Staged.columns(relation),
                kinds =
                  Enum.map(columns, fn {_name, kind} ->
                    case Argus.Values.type_of(kind) do
                      nil -> :text
                      type -> {:value, Atom.to_string(type)}
                    end
                  end),
                Enum.any?(kinds, &(&1 not in [:text, function])),
                do: {relation, kinds}

          assert Enum.sort(valued) == Enum.sort([{"hub_object", [{:value, "object"}]} | staged])

          assert {"server_process", [{:value, "object"}, {:value, "module"}]} in valued
          assert {"var_process", [function, {:value, "source"}, {:value, "object"}]} in valued
          assert {"var_table", [function, {:value, "source"}, {:value, "object"}]} in valued

          assert for({name, columns} <- valued, {:value, "source"} in columns, do: name)
                 |> Enum.sort() == ["var_process", "var_table"]

          assert Map.keys(plan.types) == ["func_id", "module", "object", "source"]

          held =
            MapSet.filter(
              given,
              &String.starts_with?(&1, ["func_id__", "source__", "object__"])
            )

          assert MapSet.subset?(held, read_given)

          # Beside them, what a start runs, where a rule reads it.
          assert Enum.all?(
                   MapSet.difference(read_given, held),
                   &String.starts_with?(&1, "runs__")
                 )
        else
          for {_name, columns} <- valued, column <- columns, column not in [:text, function] do
            assert {:value, type} = column
            assert type in types and type not in ["source", "object"]
          end

          assert Map.keys(plan.types) -- (types -- ["source", "object"]) == []
        end
      end
    end
  end
end
