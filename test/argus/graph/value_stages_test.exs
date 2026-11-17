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

  defp write!(dir, module, values \\ []) do
    name = module |> Module.split() |> List.last() |> Macro.underscore()

    {:ok, path} =
      Argus.FlowLog.write(Herbrand.Link.trace!(module), Path.join(dir, name <> ".dl"),
        values: values
      )

    path
  end

  # A database of its own store, the producer and the two stages set.
  # Its engines stop with the test's process, which opened it.
  defp world(dir, values \\ []) do
    programs = Map.new([StageA, StageB, Reader, Direct], &{&1, write!(dir, &1, values)})
    db = Graph.new_db(paths(), store: :temporary)

    assert Argus.Graph.extend(db,
             producers: [Extractor],
             stages: [programs[StageA], programs[StageB]]
           )

    ids = Keyword.take(values, [:salt, :bits])
    if ids != [], do: Argus.Graph.set_value_ids(db, ids)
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
        {relation, Relations.rows(db, :test, relation)}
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

    assert "func_id" in plan.checked
    assert Solve.stage_values(db, {:test, :stage0}) == {:ok, stage.values}
  end

  test "under another salt the ids are others and the answer the same", %{tmp_dir: dir} do
    {plain, programs} = world(Path.join(dir, "plain"))
    {salted, salted_programs} = world(Path.join(dir, "salted"), salt: 11)

    assert Relations.rows(plain, :test, :value_call) != Relations.rows(salted, :test, :value_call)

    {:ok, answer} = Findings.results(plain, :test, {:custom, programs[Reader]})
    {:ok, salted_answer} = Findings.results(salted, :test, {:custom, salted_programs[Reader]})
    assert sorted(answer) == sorted(salted_answer)
  end

  test "a collision in a stage fails it and every program that reads it", %{tmp_dir: dir} do
    # One bit: the facts' values share ids, and so do the stage's.
    {db, programs} = world(dir, bits: 1)
    a = {:custom, programs[StageA]}

    assert {:error, {:value_collision, type, {0, 1}}} = Solve.stage(db, {:test, a})
    assert type in ["callee", "target", "hop"]

    assert {:error, {^a, {:value_collision, _type, {0, 1}}}} =
             Findings.results(db, :test, {:custom, programs[Reader]})

    assert {:error, {:value_collision, _type, {0, 1}}} =
             Findings.results(db, :test, {:custom, programs[Direct]})
  end

  describe "programs that take their given values as checked" do
    test "answer as the reference engine does", %{tmp_dir: dir} do
      {db, programs} = world(dir, given: :checked)
      inputs = expected()

      assert {:ok, answer} = Findings.results(db, :test, {:custom, programs[Reader]})
      assert sorted(answer) == sorted(reference(inputs))

      assert {:ok, direct} = Findings.results(db, :test, {:custom, programs[Direct]})
      {:ok, reference} = solve(Direct, inputs)
      assert sorted(direct) == sorted(reference)
    end

    test "are refused over facts that hold two values under one id, reading neither",
         %{tmp_dir: dir} do
      # One bit: every `at` target of the facts shares its id.
      {db, _programs} = world(dir, bits: 1, given: :checked)
      joined = write!(dir, Joined, bits: 1, given: :checked)

      # The program reads no constructor's rows, so its solve cannot
      # find the two values: the facts' check answers for them.
      {:ok, io} = Programs.program_io(db, {:custom, joined})
      # (But the functions': its output names two, and a function is
      # a value.)
      assert io.values.given == %{
               "func_id__mfa__given" => {"func_id", "mfa", [:symbol, :symbol, :int32]}
             }

      assert io.values.collision == nil
      assert io.values.checked == ["callee", "func_id", "target"]

      assert {:error, {:value_collision, type, {0, 1}}} =
               Findings.results(db, :test, {:custom, joined})

      assert type in ["callee", "target"]
      assert {:error, {:value_collision, ^type, {0, 1}}} = Solve.values_checked(db, {:test, type})

      # At full width the facts' values are apart, and it answers.
      {wide, _programs} = world(Path.join(dir, "wide"), given: :checked)
      joined = write!(Path.join(dir, "wide"), Joined, given: :checked)
      assert Solve.values_checked(wide, {:test, "target"}) == :ok
      assert {:ok, answer} = Findings.results(wide, :test, {:custom, joined})
      {:ok, reference} = solve(Joined, expected())
      assert sorted(answer) == sorted(reference)
    end

    test "that build no value of a limited type have the facts' values of it counted for them",
         %{tmp_dir: dir} do
      {db, _programs} = world(dir, given: :checked)

      callees =
        for [_caller, {:aimed, _site, callee}] <- expected()["value_call"], uniq: true, do: callee

      assert length(callees) > 1

      few = write!(dir, World.FewCallees, given: :checked)
      {:ok, io} = Programs.program_io(db, {:custom, few})
      # The program reads no row of the type, and counts none.
      refute Enum.any?(Map.keys(io.values.given), &String.starts_with?(&1, "callee__"))
      assert io.values.limited == %{}
      assert io.values.uncounted == %{"callee" => 1}

      assert Findings.results(db, :test, {:custom, few}) ==
               {:error, {:value_limit, "callee", length(callees), 1}}

      many = write!(dir, World.ManyCallees, given: :checked)
      assert {:ok, %{"same_target" => _rows}} = Findings.results(db, :test, {:custom, many})

      # Lowered to answer for its given values itself, it counts them.
      unchecked = write!(Path.join(dir, "unchecked"), World.FewCallees)
      {:ok, io} = Programs.program_io(db, {:custom, unchecked})
      assert io.values.uncounted == %{}

      assert {:error, {:value_limit, "callee", _rows, 1}} =
               Findings.results(db, :test, {:custom, unchecked})
    end

    test "that build no value of a limited type have a stage's values of it counted for them",
         %{tmp_dir: dir} do
      {db, _programs} = world(dir, given: :checked)
      {:ok, %{"reach" => reach}} = solve(StageA, expected())
      hops = for [_caller, hop] <- reach, uniq: true, do: hop
      assert length(hops) > 1

      few = write!(dir, World.FewHops, given: :checked)
      {:ok, io} = Programs.program_io(db, {:custom, few})
      assert io.values.uncounted == %{"hop" => 1}

      assert Findings.results(db, :test, {:custom, few}) ==
               {:error, {:value_limit, "hop", length(hops), 1}}

      many = write!(dir, World.ManyHops, given: :checked)
      assert {:ok, %{"same_hop" => _rows}} = Findings.results(db, :test, {:custom, many})
    end

    test "are given the rows of a value a stage handed on whole", %{tmp_dir: dir} do
      values = [given: :checked]
      [a, passed, reader] = Enum.map([StageA, Passed, PassedReader], &write!(dir, &1, values))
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

    test "are refused where two stages each built a value under one id", %{tmp_dir: dir} do
      mint = fn dir, values ->
        [a, b, reader] = Enum.map([MintA, MintB, MintReader], &write!(dir, &1, values))
        db = Graph.new_db(paths(), store: :temporary)
        assert Argus.Graph.extend(db, stages: [a, b])
        ids = Keyword.take(values, [:salt, :bits])
        if ids != [], do: Argus.Graph.set_value_ids(db, ids)
        {db, {:custom, a}, {:custom, b}, {:custom, reader}}
      end

      # Each stage holds one value, so neither finds a collision; the
      # reader takes neither apart, and would join the two as one.
      {db, a, b, reader} = mint.(dir, bits: 1, given: :checked)
      assert {:ok, _} = Solve.stage(db, {:test, a})
      assert {:ok, _} = Solve.stage(db, {:test, b})
      assert {:error, {:value_collision, "mint", {0, 1}}} = Findings.results(db, :test, reader)

      # At full width the two are two values.
      {db, _a, _b, reader} = mint.(Path.join(dir, "wide"), given: :checked)
      assert {:ok, %{"shared" => []}} = Findings.results(db, :test, reader)
    end
  end

  test "a program lowered otherwise than what it reads is refused, naming both", %{tmp_dir: dir} do
    {db, programs} = world(dir)
    a = {:custom, programs[StageA]}
    other = Path.join(dir, "other")

    # Against the facts.
    direct = write!(other, Direct, salt: 7)

    assert {:error, {:value_ids, {7, 64}, {:facts, {0, 64}}} = reason} =
             Findings.results(db, :test, {:custom, direct})

    assert Argus.FlowLog.describe_error(reason) =~ "the facts' values were written with salt 0"

    # Against a stage.
    reader = write!(other, Reader, bits: 32)

    assert {:error, {:value_ids, {0, 32}, {^a, {0, 64}}} = reason} =
             Findings.results(db, :test, {:custom, reader})

    assert Argus.FlowLog.describe_error(reason) =~ "the values of the stage"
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
