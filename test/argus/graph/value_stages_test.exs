defmodule Argus.Graph.ValueStagesTest do
  @moduledoc """
  Union values through the stage graph: a producer of the session's own
  that hands values, a stage that reads them and publishes values, a
  second stage that reads the first's, and a program that reads all
  three (`Argus.Test.Values`). Every solve is a real engine's, and the
  program's answer is the reference engine's over the values themselves,
  each program solved as it is written.

  Nothing argus ships hands a value, so the producer and the stages are
  an extension of the session's (`Argus.Graph.Extension`): the routing,
  the solves and the reading back are the graph's own.
  """

  use ExUnit.Case, async: true

  alias Argus.Graph.{Findings, Programs, Relations, Solve}
  alias Argus.Test.Graph
  alias Argus.Test.Values, as: World
  alias Argus.Test.Values.{Direct, Extractor, Joined, Reader, StageA, StageB}
  alias Argus.Test.Values.{MintA, MintB, MintReader, Passed, PassedReader}

  @moduletag :flowlog
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  defp paths, do: Map.new(World.modules(), &{&1, &1 |> :code.which() |> List.to_string()})

  defp write!(dir, module) do
    name = module |> Module.split() |> List.last() |> Macro.underscore()
    {:ok, path} = Argus.FlowLog.write(Herbrand.Link.trace!(module), Path.join(dir, name <> ".dl"))
    path
  end

  # A database of its own store, the producer and the two stages set.
  # Its engines stop with the test's process, which opened it.
  defp world(dir) do
    programs = Map.new([StageA, StageB, Reader, Direct], &{&1, write!(dir, &1)})
    db = Graph.new_db(paths(), store: :temporary)

    assert Argus.Graph.extend(db,
             producers: [Extractor],
             stages: [programs[StageA], programs[StageB]]
           )

    {db, programs}
  end

  defp expected do
    {:ok, facts} = Argus.Pipeline.extract(World.modules(), extractors: [])
    World.expected(Argus.Test.Facts.decode(facts))
  end

  # The reference engine holds a function as the value
  # `mfa(mod, name, arity)`, and the host as its ID: rows handed to the
  # one, and its answer as the other reads it.
  defp to_reference(inputs) do
    Map.new(inputs, fn {name, rows} ->
      {name, for([func | rest] <- rows, do: [Argus.Values.function(func) | rest])}
    end)
  end

  defp from_reference(answer) do
    Map.new(answer, fn {name, rows} -> {name, for(row <- rows, do: Enum.map(row, &id/1))} end)
  end

  defp id({:mfa, _mod, _name, _arity} = function), do: Argus.Values.function_id(function)

  defp id(value) when is_tuple(value),
    do: value |> Tuple.to_list() |> Enum.map(&id/1) |> List.to_tuple()

  defp id(text), do: text

  defp reference(inputs), do: inputs |> to_reference() |> World.reference() |> from_reference()

  defp solve(module, inputs) do
    {:ok, answer} = World.solve(module, to_reference(inputs))
    {:ok, from_reference(answer)}
  end

  defp sorted(rows), do: Map.new(rows, fn {name, rows} -> {name, Enum.sort(rows)} end)

  test "a program over the facts and two stages answers as the reference engine", %{tmp_dir: dir} do
    {db, programs} = world(dir)
    inputs = expected()

    assert {:ok, answer} = Findings.results(db, :test, {:custom, programs[Reader]})

    reference = reference(inputs)
    for {name, rows} <- reference, do: assert(rows != [], "#{name} has no rows to compare")
    assert sorted(answer) == sorted(reference)

    # The facts' values alone, read by pattern and whole.
    assert {:ok, direct} = Findings.results(db, :test, {:custom, programs[Direct]})
    {:ok, reference} = solve(Direct, inputs)
    assert sorted(direct) == sorted(reference)
  end

  test "the producer's rows are in the graph's facts, as ids with their given rows",
       %{tmp_dir: dir} do
    {db, _programs} = world(dir)

    raw =
      for relation <- [:value_call, :value_idle | Enum.map(given(), & &1.name)], into: %{} do
        {relation, Relations.raw_rows(db, :test, relation)}
      end

    decoded = Argus.Facts.decode(raw, [Extractor])
    inputs = expected()

    assert decoded.value_call |> Enum.map(&[&1.caller, &1.target]) |> Enum.sort() ==
             inputs["value_call"]

    assert decoded.value_idle |> Enum.map(&[&1.func, &1.target]) |> Enum.sort() ==
             inputs["value_idle"]
  end

  # The given relations of the extractor's types, and of the functions
  # its relations name.
  defp given do
    function = Enum.filter(Argus.Schema.types(), &(&1.name == :func_id))
    Argus.Values.given(function ++ Extractor.declarations().types)
  end

  test "a stage hands its readers the rows of the constructors it wrote", %{tmp_dir: dir} do
    {db, programs} = world(dir)
    a = {:custom, programs[StageA]}
    b = {:custom, programs[StageB]}

    assert {:ok, %{outputs: outputs, mode: nil, values: %{plan: plan, files: files}}} =
             Solve.stage(db, {:test, a})

    # What it publishes, and each constructor's rows beside it.
    assert is_map_key(outputs, "reach.facts") and is_map_key(outputs, "hop__direct.csv")
    assert files["hop__direct"] == "hop__direct.csv"
    assert {:ok, %{plan: ^plan}} = Solve.stage_values(db, {:test, a})

    # The second stage reads the first's published relations from it,
    # and is given each constructor's rows from where they are: `hop`'s
    # from the first stage alone, `callee`'s from the facts and the
    # first stage together, `target`'s from the facts alone.
    {:ok, io} = Programs.program_io(db, b)
    {:ok, digest} = Programs.program_digest(db, b)
    assert is_binary(digest)
    assert {"reach", "reach.facts"} in io.inputs

    assert {:ok, %{outputs: _}} = Solve.stage(db, {:test, b})
    {:ok, inputs} = Solve.analysis_inputs(db, {:test, {:custom, programs[Reader]}})
    sources = Map.new(inputs, fn {relation, _file, source} -> {relation, source} end)

    assert {:stage, ^a, _} = sources["reach"]
    assert {:stage, ^b, _} = sources["erlang_reach"]
    assert {:relation, :value_call, _} = sources["value_call"]

    assert {:union, [{:stage, ^a, _}, {:stage, ^b, _}]} = sources["hop__direct__given"]

    assert {:union, [{:relation, :callee__erlang__given, _}, {:stage, ^a, _}, {:stage, ^b, _}]} =
             sources["callee__erlang__given"]

    assert {:union, [{:relation, :target__idle__given, _}, {:stage, ^b, _}]} =
             sources["target__idle__given"]
  end

  # Stage 0 publishes the call graph, whose columns are functions: it
  # hands their values on as any stage that holds a value does.
  test "a stage of argus's own hands the functions it publishes", %{tmp_dir: dir} do
    {db, _programs} = world(dir)

    assert {:ok, %{outputs: _, mode: nil, values: %{plan: plan}} = stage} =
             Solve.stage(db, {:test, :stage0})

    assert "func_id" in plan.reads
    assert Solve.stage_values(db, {:test, :stage0}) == {:ok, stage.values}
  end

  describe "programs that hold values" do
    test "that read no constructor's rows answer as the reference engine does", %{tmp_dir: dir} do
      {db, _programs} = world(dir)
      joined = write!(dir, Joined)

      # The program joins two relations on a value and takes none
      # apart: it reads no constructor's rows but the functions' (its
      # output names two, and a function is a value).
      {:ok, io} = Programs.program_io(db, {:custom, joined})

      assert io.values.given == %{
               "func_id__mfa__given" => {"func_id", "mfa", [:symbol, :symbol, :int32]}
             }

      assert {:ok, answer} = Findings.results(db, :test, {:custom, joined})
      {:ok, reference} = solve(Joined, expected())
      assert sorted(answer) == sorted(reference)
    end

    test "that build no value of a limited type have the facts' values of it counted for them",
         %{tmp_dir: dir} do
      {db, _programs} = world(dir)

      callees =
        for [_caller, {:aimed, _site, callee}] <- expected()["value_call"], uniq: true, do: callee

      assert length(callees) > 1

      few = write!(dir, World.FewCallees)
      {:ok, io} = Programs.program_io(db, {:custom, few})
      # The program reads no row of the type, and counts none.
      refute Enum.any?(Map.keys(io.values.given), &String.starts_with?(&1, "callee__"))
      assert io.values.limited == %{}
      assert io.values.uncounted == %{"callee" => 1}

      assert Findings.results(db, :test, {:custom, few}) ==
               {:error, {:value_limit, "callee", length(callees), 1}}

      many = write!(dir, World.ManyCallees)
      assert {:ok, %{"same_target" => _rows}} = Findings.results(db, :test, {:custom, many})
    end

    test "that build no value of a limited type have a stage's values of it counted for them",
         %{tmp_dir: dir} do
      {db, _programs} = world(dir)
      {:ok, %{"reach" => reach}} = solve(StageA, expected())
      hops = for [_caller, hop] <- reach, uniq: true, do: hop
      assert length(hops) > 1

      few = write!(dir, World.FewHops)
      {:ok, io} = Programs.program_io(db, {:custom, few})
      assert io.values.uncounted == %{"hop" => 1}

      assert Findings.results(db, :test, {:custom, few}) ==
               {:error, {:value_limit, "hop", length(hops), 1}}

      many = write!(dir, World.ManyHops)
      assert {:ok, %{"same_hop" => _rows}} = Findings.results(db, :test, {:custom, many})
    end

    test "are given the rows of a value a stage handed on whole", %{tmp_dir: dir} do
      [a, passed, reader] = Enum.map([StageA, Passed, PassedReader], &write!(dir, &1))
      db = Graph.new_db(paths(), store: :temporary)
      assert Argus.Graph.extend(db, producers: [Extractor], stages: [a, passed])

      # The reader reads `Passed` alone, which built no value: it wrote
      # the rows of the `hop`s it publishes out with them, as it was
      # given them by the stage before it.
      {:ok, inputs} = Solve.analysis_inputs(db, {:test, {:custom, reader}})
      sources = Map.new(inputs, fn {relation, _file, source} -> {relation, source} end)
      assert {:stage, {:custom, ^passed}, _} = sources["kept"]
      assert {:stage, {:custom, ^passed}, rows} = sources["hop__direct__given"]

      {:ok, %{values: %{files: files}}} = Solve.stage(db, {:test, {:custom, a}})
      assert Solve.stage_output(db, {:test, {:custom, a}, files["hop__direct"]}) == {:ok, rows}

      assert {:ok, answer} = Findings.results(db, :test, {:custom, reader})

      facts = to_reference(expected())
      {:ok, from_a} = World.solve(StageA, facts)
      {:ok, from_passed} = World.solve(Passed, from_a)
      {:ok, reference} = World.solve(PassedReader, from_passed)
      reference = from_reference(reference)
      assert reference["via"] != []
      assert sorted(answer) == sorted(reference)
    end

    test "tell two stages' values of one type apart without taking either apart",
         %{tmp_dir: dir} do
      [a, b, reader] = Enum.map([MintA, MintB, MintReader], &write!(dir, &1))
      db = Graph.new_db(paths(), store: :temporary)
      assert Argus.Graph.extend(db, stages: [a, b])

      # Each stage holds one value, and the reader joins the two on it.
      assert {:ok, _} = Solve.stage(db, {:test, {:custom, a}})
      assert {:ok, _} = Solve.stage(db, {:test, {:custom, b}})
      assert {:ok, %{"shared" => []}} = Findings.results(db, :test, {:custom, reader})
    end
  end

  test "a stage whose program cannot be read fails its reader with the stage's reason",
       %{tmp_dir: dir} do
    broken = Path.join(dir, "stage_a.dl")
    File.write!(broken, ".decl unfinished(")
    reader = write!(dir, Reader)
    db = Graph.new_db(paths(), store: :temporary)
    assert Argus.Graph.extend(db, producers: [Extractor], stages: [broken])

    # What the stage would publish is unknown, so the reader's input is
    # not called a relation nobody writes: the stage is named, with why
    # it has no program.
    assert {:error, {{:custom, ^broken}, reason}} =
             Findings.results(db, :test, {:custom, reader})

    refute match?(%Argus.MissingRelationError{}, reason)
  end

  test "without the extension the producer's relations are nobody's to write", %{tmp_dir: dir} do
    direct = write!(dir, Direct)
    db = Graph.new_db(paths(), store: :temporary)

    assert {:error, %Argus.MissingRelationError{reason: :unwritten}} =
             Findings.results(db, :test, {:custom, direct})
  end
end
