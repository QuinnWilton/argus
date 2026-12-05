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

  test "the schema's types are read by every producer" do
    beam = World.modules() |> hd() |> :code.which() |> List.to_string()
    producers = [:base, Argus.Extractors.ETS, Extractor]

    {:ok, extracted} = Argus.Pipeline.extract_module(beam, producers: producers)

    # An extractor that declares types of its own reads them.
    assert "types" in extracted.reads[Extractor]

    # So does every other producer: each hands a function, which is a
    # value, and its rows are held to the declared types.
    assert "types" in extracted.reads[:base]
    assert "types" in extracted.reads[Argus.Extractors.ETS]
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

  test "an extractor that writes a constructor its type does not declare raises out of the run",
       %{tmp_dir: dir} do
    defmodule Misspelt do
      @moduledoc false
      @behaviour Argus.Extractor
      def relations, do: [:value_call]
      def declarations, do: Extractor.declarations()

      # `aimed`, misspelt: no content of the module read makes the name.
      def extract(%{module: module}) do
        func = inspect(module) <> ":f/0"
        %{value_call: [[func, {:aimd, func <> "#1", {:known, "M", "g", 1}}]]}
      end
    end

    beam = World.modules() |> hd() |> :code.which() |> List.to_string()

    # Every way in: the files, the rows in memory, one module.
    for run <- [
          fn -> Argus.Pipeline.run(World.modules(), dir, extractors: [Misspelt]) end,
          fn -> Argus.Pipeline.extract(World.modules(), extractors: [Misspelt]) end,
          fn -> Argus.Pipeline.extract_module(beam, producers: [Misspelt]) end
        ] do
      error = assert_raise Argus.Values.ConstructorError, run

      assert %{relation: :value_call, column: :target, type: :target} = error
      assert {:aimd, _site, {:known, "M", "g", 1}} = error.value
      assert [_func, {:aimd, _, _}] = error.row
    end

    # The run goes on past the same extractor's failure on a module's
    # content: a raise of its own is that module's extraction error.
    defmodule Raises do
      @moduledoc false
      @behaviour Argus.Extractor
      def relations, do: [:value_call]
      def declarations, do: Extractor.declarations()
      def extract(%{module: module}), do: raise("no rows for #{inspect(module)}")
    end

    assert {:ok, facts} = Argus.Pipeline.extract(World.modules(), extractors: [Raises])
    assert Enum.any?(facts.extraction_error, fn [_m, step, _reason] -> step =~ "Raises" end)
  end

  @tag :flowlog
  test "a lowered program over the fact files answers as the reference engine over the values",
       %{tmp_dir: dir} do
    facts = Path.join(dir, "facts")
    {:ok, _} = Argus.Pipeline.run(World.modules(), facts, extractors: [Extractor])

    {:ok, path} = Argus.FlowLog.write(Herbrand.Link.trace!(Direct), Path.join(dir, "direct.dl"))

    assert {:ok, answer} = Argus.FactsDir.run_program(facts, {:dl, path})

    {:ok, expected} = World.solve(Direct, to_reference(expected(raw(facts))))
    expected = from_reference(expected)
    for {_name, rows} <- expected, do: assert(rows != [])

    assert Map.new(answer, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
             Map.new(expected, fn {name, rows} -> {name, Enum.sort(rows)} end)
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
      Argus.FlowLog.write(Herbrand.Link.trace!(World.FewCallees), Path.join(dir, "few.dl"))

    # The program reads no row of the type and counts none: the
    # directory's rows are counted before it is solved, each value once.
    {:ok, plan} = Plan.read(few)
    assert Plan.uncounted(plan) == %{"callee" => 1}
    assert plan.limited == %{}

    assert Argus.FactsDir.run_program(facts, {:dl, few}) ==
             {:refused, {:value_limit, "callee", length(callees), 1}}

    {:ok, many} =
      Argus.FlowLog.write(Herbrand.Link.trace!(World.ManyCallees), Path.join(dir, "many.dl"))

    assert {:ok, %{"same_target" => _rows}} = Argus.FactsDir.run_program(facts, {:dl, many})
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

    assert {:ok, answer} = Argus.FactsDir.run_program(facts, {:dl, reader})

    assert Map.new(answer, fn {name, rows} -> {name, Enum.sort(rows)} end) ==
             Map.new(from_reference(World.reference(inputs)), fn {name, rows} ->
               {name, Enum.sort(rows)}
             end)
  end

  @tag :flowlog
  test "a program that takes no value apart reads the functions' rows alone, and answers as it is written",
       %{tmp_dir: dir} do
    facts = Path.join(dir, "facts")
    {:ok, _} = Argus.Pipeline.run(World.modules(), facts, extractors: [Extractor])
    {:ok, joined} = Argus.FlowLog.write(World.Joined, Path.join(dir, "joined.dl"))
    {:ok, plan} = Plan.read(joined)

    # Its output holds functions, which are values: the rows of the
    # function's constructor are read to answer them, and no other's.
    assert plan.given == %{
             "func_id__mfa__given" => {"func_id", "mfa", [:symbol, :symbol, :int32]}
           }

    assert Plan.check_dir(plan, facts) == :ok
    assert {:ok, answer} = Argus.FlowLog.run(facts, joined)
    {:ok, expected} = World.solve(World.Joined, to_reference(expected(raw(facts))))
    expected = from_reference(expected)
    assert Enum.sort(answer["same_target"]) == Enum.sort(expected["same_target"])
  end
end
