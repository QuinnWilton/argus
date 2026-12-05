defmodule Argus.SourceValuesTest.Sources do
  @moduledoc """
  A caller's program that reads the first shipped union value: the
  points-to stage's `var_process` by pattern, beside the facts'
  `call_arg_var`, and a `source` passed to an output whole.
  """
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.PointsTo

  relation process_load(func: func_id, load: symbol, process: object)
  output process_load
  relation handed_process(caller: func_id, source: source, process: object)
  output handed_process

  rule process_load(f, l, p), do: var_process(func: f, source: {:load, l}, process: p)

  rule handed_process(f, s, p) do
    call_arg_var(caller: f, source: s)
    var_process(func: f, source: s, process: p)
  end
end

defmodule Argus.SourceValuesTest do
  @moduledoc """
  `source`, the first union value argus ships, through the host: what a
  stage publishes with one, a facts directory, the readers and tools
  that show or compare rows, and a caller's program that reads one.

  The modules are the pid-flow fixtures, over which the points-to stage
  publishes `var_process` and builds values no fact gives.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis
  alias Argus.Facts.Diff
  alias Argus.FlowLog.Bench
  alias Argus.Test.Files

  @moduletag :flowlog
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  @fixtures "_build/test/lib/argus_beam/ebin/Elixir.Argus.Test.Fixtures.PidFlow.*.beam"

  defp modules do
    for file <- Path.wildcard(@fixtures), do: file |> Path.basename(".beam") |> String.to_atom()
  end

  defp given, do: for(%{name: name} <- Argus.Values.given(Argus.Schema.types()), do: name)

  defp read(dir, relation),
    do: dir |> Path.join("#{relation}.facts") |> File.read!() |> Argus.Tsv.decode()

  defp facts!(analyses, opts \\ []) do
    {:ok, dir} = Argus.FactsDir.extract(modules(), analyses, opts)
    on_exit(fn -> Files.rm_rf!(Path.dirname(dir)) end)
    dir
  end

  # A relation of a directory decoded with the directory's given rows.
  defp decoded(dir, relation) do
    raw = Map.new([relation | given()], &{&1, read(dir, &1)})
    Argus.Facts.decode(raw)[relation]
  end

  setup_all do
    {:ok, dir} = Argus.FactsDir.extract(modules(), [:shutdown])
    on_exit(fn -> Files.rm_rf!(Path.dirname(dir)) end)
    %{dir: dir}
  end

  test "a stage's published relation says which of its columns holds a value" do
    assert Argus.Staged.columns("var_process") ==
             {:ok, [func: :func_id, source: {:value, :source}, process: {:value, :object}]}

    assert Argus.Staged.columns(:var_table) ==
             {:ok, [func: :func_id, source: {:value, :source}, table: {:value, :object}]}

    # A relation with none is as it was.
    assert {:ok, columns} = Argus.Staged.columns("call_edge")
    refute Enum.any?(columns, &match?({_name, {:value, _type}}, &1))

    assert Argus.FactsDir.valued?("var_process") and Argus.FactsDir.valued?("call_arg_var")
    assert Argus.FactsDir.valued?("source__param__given")
    # A function is a value too: a relation with a function's column
    # holds one, and one with neither holds none.
    assert Argus.FactsDir.valued?("call_edge") and Argus.FactsDir.valued?("function_def")
    refute Argus.FactsDir.valued?("block_flow") or Argus.FactsDir.valued?("implements_behaviour")
  end

  describe "a facts directory" do
    test "holds the given relations, and the values the points-to stage built with them",
         %{dir: dir} do
      # A facts directory holds the modules as the analyses read them.
      {:ok, extracted} =
        Argus.Pipeline.extract(modules(),
          extractors: Argus.Graph.Extraction.extractors(),
          inline_helpers: true
        )

      # The directory is one analysis's: it holds the facts that
      # analysis's programs read. A type none of those relations holds
      # (a `func_or_none`, which the shared-store and term-validation
      # extractors hand and shutdown reads no relation of) has no given
      # row there, though a run of every extractor gives some.
      held =
        for {relation, columns} <- Argus.Schema.valued(),
            path = Path.join(dir, "#{relation}.facts"),
            File.exists?(path) and File.read!(path) != "",
            {_column, {:value, type}} <- columns,
            uniq: true,
            do: type

      assert :source in held and :func_or_none not in held

      handed =
        for %{name: relation, type: type} <- Argus.Values.given(Argus.Schema.types()),
            type in held,
            into: %{} do
          in_dir = MapSet.new(read(dir, relation))
          facts = MapSet.new(Map.get(extracted, relation, []))
          # Every row the facts give is there.
          assert MapSet.subset?(facts, in_dir), "#{relation} lost a row of the facts'"
          {relation, MapSet.size(MapSet.difference(in_dir, facts))}
        end

      # The stage builds terms no fact gives, and hands their rows on.
      assert handed[:source__term__given] > 0
    end

    test "decodes: a stage's relation and a fact relation hold the value", %{dir: dir} do
      assert [_ | _] = processes = decoded(dir, :var_process)

      for row <- processes do
        assert %{func: func, process: process, source: source} = row
        assert is_binary(func) and is_binary(process)
        assert is_tuple(source) and is_atom(elem(source, 0))
      end

      assert Enum.any?(processes, &match?(%{source: {:load, _}}, &1))
      assert Enum.any?(decoded(dir, :call_arg_var), &match?(%{source: {:term, _}}, &1))

      # Without the given rows an id is no value, and says so.
      assert_raise ArgumentError, fn ->
        Argus.Facts.decode(%{var_process: read(dir, :var_process)})
      end
    end

    test "derived over the directory hands the same values on as the graph does", %{dir: dir} do
      deferred = facts!([:shutdown], points_to: :deferred)
      refute File.exists?(Path.join(deferred, "var_process.facts"))
      :ok = Argus.FactsDir.derive_points_to(deferred)
      :ok = Argus.FactsDir.derive_values(deferred)

      for relation <- [:var_process, :var_table | given()] do
        assert Enum.sort(read(deferred, relation)) == Enum.sort(read(dir, relation)),
               "#{relation} differs between the two directories"
      end
    end

    test "is solved as the graph solves the modules", %{dir: dir} do
      assert {:ok, over_dir} = Argus.FactsDir.run_rules(dir, :shutdown)
      assert {:ok, on_graph} = Argus.analyze(modules(), :shutdown)
      sorted = &Map.new(&1, fn {name, rows} -> {name, Enum.sort(rows)} end)

      assert sorted.(Argus.Analysis.Catalog.filter_to_outputs(over_dir, :shutdown)) ==
               sorted.(on_graph)
    end
  end

  describe "a caller's program" do
    @rules {:rules, Argus.SourceValuesTest.Sources}

    test "as a rule module reads a source by pattern, given the facts' and the stage's values",
         %{dir: dir} do
      assert {:ok, %{"process_load" => by_load, "handed_process" => handed}} =
               Argus.analyze(modules(), @rules)

      expected =
        for %{func: f, source: {:load, l}, process: p} <- decoded(dir, :var_process),
            uniq: true,
            do: [f, l, p]

      assert expected != []
      assert Enum.sort(by_load) == Enum.sort(expected)

      # A source an output holds is answered as the value.
      sources = MapSet.new(decoded(dir, :var_process), &{&1.func, &1.source, &1.process})
      for [f, source, p] <- handed, do: assert({f, source, p} in sources)

      # Over the directory it answers the same.
      assert {:ok, over_dir} = Argus.FactsDir.run_rules(dir, @rules)
      assert Enum.sort(over_dir["process_load"]) == Enum.sort(by_load)
      assert Enum.sort(over_dir["handed_process"]) == Enum.sort(handed)

      # Its given rows are routed from the facts and from the stage.
      {:ok, {:dl, path}} = Analysis.Catalog.written(@rules)
      {:ok, plan} = Argus.FlowLog.Values.read(path)
      assert plan.reads == ["func_id", "object", "source"]
      assert is_map_key(plan.given, "source__load__given")
    end

    test "as `.dl` text is refused a relation that holds a value, and told what to write",
         %{dir: dir, tmp_dir: tmp} do
      text = fn name, body ->
        path = Path.join(tmp, name)
        File.write!(path, body)
        path
      end

      staged =
        text.("staged.dl", """
        .decl var_process(func: symbol, source: number, process: symbol) mutable
        .input var_process
        .decl found(func: symbol)
        .output found
        found(f) :- var_process(f, _, _).
        """)

      fact =
        text.("fact.dl", """
        .decl return_var(func: symbol, source: number) mutable
        .input return_var
        .decl returns(func: symbol)
        .output returns
        returns(f) :- return_var(f, _).
        """)

      for {path, relation} <- [{staged, "var_process"}, {fact, "return_var"}] do
        assert {:error, {:valued_relation, ^relation, ^path} = reason} =
                 Argus.Run.analyze(modules(), {:dl, path})

        assert {:error, ^reason} = Argus.FactsDir.run_program(dir, {:dl, path})
        message = Argus.FlowLog.describe_error(reason)
        assert message =~ "reads `#{relation}`"
        assert message =~ "{:rules, Module}"
      end

      # Text that declares what it reads, and reads no value, is a
      # program as it was.
      plain =
        text.("plain.dl", """
        .decl block_flow(from: symbol, to: symbol) mutable
        .input block_flow
        .decl followed(id: symbol)
        .output followed
        followed(i) :- block_flow(i, _).
        """)

      assert {:ok, %{"followed" => [_ | _] = rows}} = Argus.Run.analyze(modules(), {:dl, plain})
      assert Argus.FactsDir.run_program(dir, {:dl, plain}) == {:ok, %{"followed" => rows}}
    end
  end

  describe "the tools" do
    test "the facts diff compares a stage's relation as its values spell", %{
      dir: dir,
      tmp_dir: tmp
    } do
      other = facts!([:shutdown])
      assert {:ok, same} = Diff.compare(dir, other)
      assert same.differing == []
      assert "var_process" in same.compared
      assert "source__param__given" in same.given

      # One row's source swapped for another the directory holds: the
      # relation is named, and the rows as the values spell.
      seeded = Path.join(tmp, "seeded")
      File.cp_r!(other, seeded)
      [[func, id, process] | rest] = read(seeded, :var_process)
      [[another | _] | _] = Enum.reject(read(seeded, :source__literal__given), &(hd(&1) == id))

      # A directory's file may be a link into the store: replaced, not edited.
      File.rm!(Path.join(seeded, "var_process.facts"))

      File.write!(
        Path.join(seeded, "var_process.facts"),
        Argus.Tsv.encode([[func, another, process] | rest])
      )

      assert {:ok, %{differing: [%{relation: "var_process"} = difference]}} =
               Diff.compare(dir, seeded)

      assert inspect(difference) =~ "literal("
      refute inspect(difference) =~ another
    end

    test "the bench measures a program over a stage's values as it was written", %{dir: dir} do
      {:ok, program} = Analysis.Catalog.rules_path(:shutdown)
      measure = fn -> Bench.measure(dir, program, edits: 0, engine: :generic) end
      assert {:ok, %{outcome: "ok"} = one} = measure.()
      assert {:ok, other} = measure.()
      assert [%{outputs: :same}] = Bench.compare([one], [other])

      # The outputs are the written program's: none of the lowering's.
      refute Enum.any?(Map.keys(one.outputs), &(&1 =~ "__"))
    end

    @tag timeout: 600_000
    test "a debug bundle shows a value as its constructor's term", %{tmp_dir: tmp} do
      root = Argus.Debug.capture!(modules(), :shutdown, Path.join(tmp, "bundle"))

      # A stage's relation, among the bundle's facts.
      assert %{fields: ["func", "source", "process"], rows: [_ | _] = rows} =
               Argus.Debug.rows!(root, "var_process", limit: 100)

      shown = MapSet.new(rows, &Enum.at(&1, 1))
      for source <- shown, do: assert(source =~ ~r/^[a-z]+\(.*\)$/, "#{source} is no term")

      facts = Path.join([root, Argus.Debug.snapshot!(root)["directory"], "facts"])
      assert shown == MapSet.new(decoded(facts, :var_process), &Argus.Values.spell(&1.source))

      assert %{fields: fields} = Argus.Debug.describe!(root, "var_process")
      assert %{"name" => "source", "type" => "source", "value" => "source"} = Enum.at(fields, 1)

      # A filter compares with the value as it is shown.
      [one | _] = Enum.sort(shown)

      assert %{rows: [_ | _] = filtered} =
               Argus.Debug.rows!(root, "var_process", where: [{"source", one}], limit: 100)

      assert Enum.all?(filtered, &(Enum.at(&1, 1) == one))

      # A fact relation.
      assert %{rows: [_ | _] = args} = Argus.Debug.rows!(root, "call_arg_var", limit: 50)
      assert Enum.all?(args, &(List.last(&1) =~ ~r/^[a-z]+\(.*\)$/))

      # An intermediate relation a probe exposes.
      Argus.Debug.solve!(root, probes: ["init_arg_var"])
      assert %{fields: ["func", "source"], rows: probed} = Argus.Debug.rows!(root, "init_arg_var")
      assert Enum.all?(probed, &(Enum.at(&1, 1) =~ ~r/^[a-z]+\(.*\)$/))
    end
  end
end
