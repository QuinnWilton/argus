defmodule Argus.Pipeline.ValuesTest do
  @moduledoc """
  A producer that hands union values: its rows written to fact files as
  ids with each constructor's given rows beside them, read back as the
  values (`Argus.Facts.decode/2`), and read by a program lowered for
  FlowLog, whose answer is the reference engine's over the values
  themselves.
  """

  use ExUnit.Case, async: true

  alias Argus.FlowLog.Values, as: Plan
  alias Argus.Test.Values, as: World
  alias Argus.Test.Values.{Direct, Extractor}

  @moduletag :tmp_dir

  defp raw(dir) do
    for file <- File.ls!(dir), Path.extname(file) == ".facts", into: %{} do
      rows = dir |> Path.join(file) |> File.read!() |> Argus.Tsv.decode()
      {file |> Path.rootname() |> String.to_atom(), rows}
    end
  end

  # What the extractor hands, worked out from the directory's own
  # rows with each function read back as its ID.
  defp expected(raw), do: World.expected(Argus.Test.Facts.decode(raw))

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

  defp values(decoded, relation, fields),
    do: decoded |> Map.fetch!(relation) |> Enum.map(&for(f <- fields, do: Map.fetch!(&1, f)))

  test "the fact files hold ids and the constructors' given rows, and decode to the values",
       %{tmp_dir: dir} do
    assert {:ok, ^dir} = Argus.Pipeline.run(World.modules(), dir, extractors: [Extractor])

    raw = raw(dir)
    expected = expected(raw)
    assert expected["value_call"] != [] and expected["value_idle"] != []

    # A value's column holds a number, and nothing else changed shape.
    for [_caller, id] <- raw.value_call, do: assert(id =~ ~r/^\d+$/)

    # A file for every constructor, the one no value was built with too.
    for name <- ~w[target__aimed__given target__idle__given callee__known__given
                   callee__erlang__given]a,
        do: assert(is_map_key(raw, name))

    assert [[_id]] = Enum.uniq(raw.target__idle__given)

    decoded = Argus.Facts.decode(raw, [Extractor])

    assert Enum.sort(values(decoded, :value_call, [:caller, :target])) == expected["value_call"]
    assert Enum.sort(values(decoded, :value_idle, [:func, :target])) == expected["value_idle"]

    # A given relation's row decodes to the value and its fields.
    for %{id: id, site: site, callee: callee} <- decoded.target__aimed__given,
        do: assert(id == {:aimed, Argus.InstrId.format(site), callee})

    # The schema's own relations decode as they did.
    assert [%{id: %Argus.InstrId{}} | _] = decoded.remote_call
  end

  test "in memory the rows are the files' rows", %{tmp_dir: dir} do
    {:ok, _} = Argus.Pipeline.run(World.modules(), dir, extractors: [Extractor])
    {:ok, facts} = Argus.Pipeline.extract(World.modules(), extractors: [Extractor])
    raw = raw(dir)

    for relation <- [:value_call, :value_idle, :target__aimed__given, :callee__known__given] do
      assert Enum.sort(Enum.uniq(Map.fetch!(facts, relation))) ==
               Enum.sort(Enum.uniq(Map.fetch!(raw, relation)))
    end
  end

  test "another salt and another width give other ids, in the files and in the given rows",
       %{tmp_dir: dir} do
    plain = Path.join(dir, "plain")
    salted = Path.join(dir, "salted")
    {:ok, _} = Argus.Pipeline.run(World.modules(), plain, extractors: [Extractor])

    {:ok, _} =
      Argus.Pipeline.run(World.modules(), salted, extractors: [Extractor], values: [salt: 5])

    {plain, salted} = {raw(plain), raw(salted)}
    refute Enum.sort(plain.value_call) == Enum.sort(salted.value_call)

    # The same values under both.
    assert plain
           |> Argus.Facts.decode([Extractor])
           |> values(:value_call, [:caller, :target])
           |> Enum.sort() ==
             salted
             |> Argus.Facts.decode([Extractor])
             |> values(:value_call, [:caller, :target])
             |> Enum.sort()
  end

  test "the schema's types are read by every producer, asked for or not" do
    beam = World.modules() |> hd() |> :code.which() |> List.to_string()
    producers = [:base, Argus.Extractors.ETS, Extractor]

    {:ok, plain} = Argus.Pipeline.extract_module(beam, producers: producers)
    {:ok, asked} = Argus.Pipeline.extract_module(beam, producers: producers, values: [])

    # An extractor that declares types of its own reads them either way.
    assert "types" in plain.reads[Extractor] and "types" in asked.reads[Extractor]

    # So does every other producer: each hands a function, which is a
    # value, and its rows are held to the declared types whether or not
    # the run says how ids are made.
    assert "types" in plain.reads[:base] and "types" in plain.reads[Argus.Extractors.ETS]
    assert "types" in asked.reads[:base] and "types" in asked.reads[Argus.Extractors.ETS]

    assert plain.facts == asked.facts
  end

  test "an extractor that hands a term that is no value loses its own rows, and says so",
       %{tmp_dir: dir} do
    defmodule Wrong do
      @moduledoc false
      @behaviour Argus.Extractor
      def relations, do: [:value_call]
      def declarations, do: Extractor.declarations()

      def extract(%{module: module}),
        do: %{value_call: [[inspect(module) <> ":f/0", "not a value"]]}
    end

    {:ok, _} = Argus.Pipeline.run(World.modules(), dir, extractors: [Wrong])
    raw = raw(dir)

    refute is_map_key(raw, :value_call) and raw.value_call != []

    assert Enum.any?(raw.extraction_error, fn [_m, step, reason] ->
             step =~ "Wrong" and reason =~ "is no value of the type target"
           end)
  end

  @tag :flowlog
  test "a lowered program over the fact files answers as the reference engine over the values",
       %{tmp_dir: dir} do
    facts = Path.join(dir, "facts")
    {:ok, _} = Argus.Pipeline.run(World.modules(), facts, extractors: [Extractor])

    {:ok, path} = Argus.FlowLog.write(Herbrand.Link.trace!(Direct), Path.join(dir, "direct.dl"))

    assert {:ok, answer} = Argus.Analysis.run_rules(facts, {:custom, path})

    {:ok, expected} = World.solve(Direct, to_reference(expected(raw(facts))))
    expected = from_reference(expected)
    for {_name, rows} <- expected, do: assert(rows != [])

    assert Map.new(answer, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
             Map.new(expected, fn {name, rows} -> {name, Enum.sort(rows)} end)

    # Lowered at a width of two bits the program gives two of the values
    # it builds one id, and its solve has no answer.
    {:ok, narrow} =
      Argus.FlowLog.write(Herbrand.Link.trace!(Direct), Path.join(dir, "narrow.dl"),
        values: [bits: 2]
      )

    assert {:error, {:value_collision, _type, {0, 2}}} =
             Argus.Analysis.run_rules(facts, {:custom, narrow})
  end

  @tag :flowlog
  test "a program that builds no value of a limited type has the directory's values of it counted",
       %{tmp_dir: dir} do
    facts = Path.join(dir, "facts")
    {:ok, _} = Argus.Pipeline.run(World.modules(), facts, extractors: [Extractor])

    callees =
      for [_caller, {:aimed, _site, callee}] <- expected(raw(facts))["value_call"],
          uniq: true,
          do: callee

    assert length(callees) > 1

    {:ok, few} =
      Argus.FlowLog.write(Herbrand.Link.trace!(World.FewCallees), Path.join(dir, "few.dl"),
        values: [given: :checked]
      )

    # The program reads no row of the type and counts none: the
    # directory's rows are counted before it is solved, each value once.
    {:ok, plan} = Plan.read(few)
    assert Plan.uncounted(plan) == %{"callee" => 1}
    assert plan.limited == %{}

    assert Argus.Analysis.run_rules(facts, {:custom, few}) ==
             {:error, {:value_limit, "callee", length(callees), 1}}

    {:ok, many} =
      Argus.FlowLog.write(Herbrand.Link.trace!(World.ManyCallees), Path.join(dir, "many.dl"),
        values: [given: :checked]
      )

    assert {:ok, %{"same_target" => _rows}} = Argus.Analysis.run_rules(facts, {:custom, many})
  end

  @tag :flowlog
  test "a chain of programs over one directory, each handing its values on, answers as the reference engine",
       %{tmp_dir: dir} do
    facts = Path.join(dir, "facts")
    {:ok, _} = Argus.Pipeline.run(World.modules(), facts, extractors: [Extractor])
    inputs = to_reference(expected(raw(facts)))

    # Each stage solved aside, its published relations moved in and its
    # constructors' rows put with the given rows the directory holds.
    for stage <- [World.StageA, World.StageB] do
      name = stage |> Module.split() |> List.last() |> Macro.underscore()

      {:ok, path} =
        Argus.FlowLog.write(Herbrand.Link.trace!(stage), Path.join(dir, name <> ".dl"))

      aside = Path.join(dir, name <> "-out")
      File.mkdir_p!(aside)

      assert {:ok, _csv} = Argus.FlowLog.run(facts, path, output_dir: aside)

      for file <- File.ls!(aside), Path.extname(file) == ".facts" do
        File.cp!(Path.join(aside, file), Path.join(facts, file))
      end

      {:ok, plan} = Plan.read(path)
      assert :ok = Plan.hand_on(plan, aside, facts)
      # Twice is once: a row is there once.
      before = File.read!(Path.join(facts, "callee__erlang__given.facts"))
      assert :ok = Plan.hand_on(plan, aside, facts)
      assert File.read!(Path.join(facts, "callee__erlang__given.facts")) == before
    end

    # A constructor only a stage builds has a given file now.
    assert File.read!(Path.join(facts, "hop__direct__given.facts")) != ""

    {:ok, reader} =
      Argus.FlowLog.write(Herbrand.Link.trace!(World.Reader), Path.join(dir, "reader.dl"))

    assert {:ok, answer} = Argus.Analysis.run_rules(facts, {:custom, reader})

    assert Map.new(answer, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
             Map.new(from_reference(World.reference(inputs)), fn {name, rows} ->
               {name, Enum.sort(rows)}
             end)
  end

  @tag :flowlog
  test "a program that takes its given values as checked is solved only over a directory whose values are apart",
       %{tmp_dir: dir} do
    checked = fn name, values ->
      {:ok, path} =
        Argus.FlowLog.write(World.Joined, Path.join(dir, name <> ".dl"),
          values: [given: :checked] ++ values
        )

      path
    end

    # At full width the directory's values are apart, and the program,
    # which takes no value apart, answers as it is written.
    facts = Path.join(dir, "facts")
    {:ok, _} = Argus.Pipeline.run(World.modules(), facts, extractors: [Extractor])
    wide = checked.("wide", [])
    {:ok, plan} = Plan.read(wide)
    # Its output holds functions, which are values: the rows of the
    # function's constructor are read to answer them, and no other's.
    assert plan.given == %{
             "func_id__mfa__given" => {"func_id", "mfa", [:symbol, :symbol, :int32]}
           }

    assert Plan.check_dir(plan, facts) == :ok
    assert {:ok, answer} = Argus.FlowLog.run(facts, wide)
    {:ok, expected} = World.solve(World.Joined, to_reference(expected(raw(facts))))
    expected = from_reference(expected)
    assert Enum.sort(answer["same_target"]) == Enum.sort(expected["same_target"])

    # At one bit every `at` target shares its id. The solve would join
    # them as one value; the directory's check refuses before it runs.
    narrow_facts = Path.join(dir, "narrow")

    {:ok, _} =
      Argus.Pipeline.run(World.modules(), narrow_facts,
        extractors: [Extractor],
        values: [bits: 1]
      )

    narrow = checked.("narrow", bits: 1)
    {:ok, narrow_plan} = Plan.read(narrow)
    assert {:error, {:value_collision, type, {0, 1}}} = Plan.check_dir(narrow_plan, narrow_facts)
    assert type in ["callee", "target"]
    assert {:error, {:value_collision, ^type, {0, 1}}} = Argus.FlowLog.run(narrow_facts, narrow)

    # A directory made by hand is held to it too: a second row under an
    # id the full-width facts hold.
    file = Path.join(facts, "callee__erlang__given.facts")
    [[id | _fields] | _rows] = file |> File.read!() |> Argus.Tsv.decode()
    File.write!(file, Argus.Tsv.encode([[id, "another_name"]]), [:append])
    assert {:error, {:value_collision, "callee", {0, 64}}} = Argus.FlowLog.run(facts, wide)

    # A program that looks for itself is not checked for.
    {:ok, unchecked} = Argus.FlowLog.write(World.Joined, Path.join(dir, "unchecked.dl"))
    {:ok, unchecked_plan} = Plan.read(unchecked)
    assert unchecked_plan.checked == []
    assert Plan.check_dir(unchecked_plan, facts) == :ok
  end
end
