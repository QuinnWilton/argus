defmodule Argus.FactsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.{Facts, InstrId, Pipeline, Schema}

  doctest Argus.Facts

  describe "decode/1" do
    test "decodes every Layer-1 relation of a real module against the schema" do
      {:ok, raw} = Pipeline.extract([:lists])
      decoded = Facts.decode(raw)

      # The functions' given relation rides with the rows and is no
      # relation of the schema's.
      for {relation, rows} <- decoded, rows != [], relation != :func_id__mfa__given do
        {:ok, %{fields: fields}} = Schema.fetch(relation)
        names = Enum.map(fields, &elem(&1, 0))

        for row <- rows do
          assert Map.keys(row) |> Enum.sort() == Enum.sort(names),
                 "#{relation} row keys diverge from schema"
        end

        for row <- rows, {name, kind, _doc} <- fields do
          case kind do
            :instr_id -> assert %InstrId{} = row[name]
            :number -> assert is_integer(row[name])
            :label -> assert is_integer(row[name])
            _ -> assert is_binary(row[name])
          end
        end
      end
    end

    test "format: :typed is the raw facts decoded, module by module or merged" do
      modules = [:lists, :maps, Argus.InstrId]
      {:ok, raw} = Pipeline.extract(modules)
      assert Pipeline.extract(modules, format: :typed) == {:ok, Facts.decode(raw)}
    end

    test "extract with format: :typed returns decoded rows" do
      {:ok, typed} = Pipeline.extract([:lists], format: :typed)

      assert [%{id: %InstrId{idx: idx}, op: op} | _] = typed[:instruction]
      assert is_integer(idx) and is_binary(op)

      assert Enum.all?(typed[:jump], fn row -> is_integer(row.target) end)
      assert Enum.all?(typed[:branch], fn row -> is_integer(row.fail) end)
    end

    test "an instruction ID decodes the same in every relation that names it" do
      {:ok, raw} = Pipeline.extract([:lists])
      decoded = Facts.decode(raw)

      # Each relation decoded alone parses its own IDs; together they
      # share the parse, and the rows are the same either way.
      # A function's column is read back from the given rows, which stay
      # with each relation.
      given = Map.take(raw, [:func_id__mfa__given])

      for {relation, rows} <- raw do
        alone = Facts.decode(Map.put(given, relation, rows))
        assert Map.take(alone, [relation]) == %{relation => decoded[relation]}
      end

      assert_raise ArgumentError, ~r/malformed instruction ID "Mod:f\/1#x"/, fn ->
        Facts.decode(%{jump: [["Mod:f/1#0", "3"], ["Mod:f/1#x", "3"]]})
      end
    end

    test "a module is its text whether the rows hold the text or the value's id" do
      # The emitter's rows, which the in-process passes decode, hold what
      # it wrote, its numbers as integers; a fact file holds ids and digits.
      row = ["M:f/0#3", "M:f/0", "Demo.Worker", "init", 1, "spawn", ":erlang:spawn/3", "mfa"]

      handed = %{
        spawn_call: [row ++ [-1, 2], List.replace_at(row, 2, "dynamic") ++ [-1, 2]]
      }

      written = Argus.Values.encode(handed, Argus.Values.declared())

      refute written.spawn_call == handed.spawn_call
      assert [%{mod: "Demo.Worker"}, %{mod: "dynamic"}] = Facts.decode(handed).spawn_call
      assert Facts.decode(written).spawn_call == Facts.decode(handed).spawn_call
    end

    test "an object is its name whether the rows hold the name or the value's id" do
      handed = %{table_allocation: [["M:f/0#3", "M:f/0", "table M:f/0#3"]]}
      written = Argus.Values.encode(handed, Argus.Values.declared())

      refute written.table_allocation == handed.table_allocation
      assert [%{table: "table M:f/0#3"}] = Facts.decode(handed).table_allocation
      assert Facts.decode(written).table_allocation == Facts.decode(handed).table_allocation
    end

    test "unknown relations pass through undecoded" do
      raw = %{custom_relation: [["a", "b"]]}
      assert Facts.decode(raw) == %{custom_relation: [["a", "b"]]}
    end

    test "a row that violates its schema raises loudly" do
      assert_raise ArgumentError, ~r/expects 2 fields/, fn ->
        Facts.decode(%{jump: [["only-one-field"]]})
      end

      assert_raise ArgumentError, ~r/expected label/, fn ->
        Facts.decode(%{jump: [["Mod:f/1#0", "not-a-number"]]})
      end

      assert_raise ArgumentError, ~r/malformed instruction ID/, fn ->
        Facts.decode(%{jump: [["not an id", "3"]]})
      end
    end
  end

  describe "project/3" do
    # Modules whose facts hold values of several types: functions,
    # modules, objects and the values made of them.
    defp extracted do
      {:ok, raw} =
        Pipeline.extract([
          Argus.Test.Fixtures.PidFlow.Hub,
          Argus.Test.Fixtures.PidFlow.Listener,
          Argus.Test.Fixtures.Shutdown.Leaks
        ])

      raw
    end

    defp given?(relation), do: relation |> Atom.to_string() |> String.ends_with?("__given")

    property "a part decodes to the part of the whole, raw or decoded first" do
      raw = extracted()
      whole = Facts.decode(raw)
      relations = raw |> Map.keys() |> Enum.sort()
      # The property holds something only where rows hold ids.
      assert Enum.any?(relations, &given?/1)

      check all(part <- list_of(member_of(relations), max_length: 12)) do
        projected = Facts.project(raw, part)

        assert Facts.decode(projected) == Facts.project(whole, part)
        # The part, and nothing but the given relations beside it.
        assert Enum.all?(part, &is_map_key(projected, &1))
        assert Enum.all?(Map.keys(projected) -- part, &given?/1)
      end
    end

    property "a raw map cut down any other way decodes to the same rows or is refused by name" do
      raw = extracted()
      whole = Facts.decode(raw)
      relations = raw |> Map.keys() |> Enum.sort()

      check all(part <- list_of(member_of(relations), max_length: 12)) do
        cut = Map.take(raw, part)

        try do
          assert Facts.decode(cut) == Map.take(whole, part)
        rescue
          error in ArgumentError ->
            message = Exception.message(error)
            assert message =~ "Argus.Facts.project/3"

            # It names a given relation the part needs and the cut lacks.
            lacking = Map.keys(Facts.project(raw, part)) -- part
            assert Enum.any?(lacking, &(message =~ "`#{&1}`"))
        end
      end
    end

    test "a part without its functions is refused, and says how the part is taken" do
      raw = extracted()

      error = assert_raise ArgumentError, fn -> Facts.decode(Map.take(raw, [:remote_call])) end
      message = Exception.message(error)

      assert message =~ "the relation remote_call holds the id"
      assert message =~ "`func_id__mfa__given`"
      assert message =~ "raw |> Argus.Facts.project(relations) |> Argus.Facts.decode()"

      assert [%{caller: caller} | _] =
               Facts.decode(Facts.project(raw, [:remote_call])).remote_call

      assert {:ok, _function} = InstrId.parse_func(caller)
    end

    test "an id whose row is gone from a given relation the map holds is the facts' fault" do
      raw = extracted()
      emptied = raw |> Facts.project([:remote_call]) |> Map.put(:func_id__mfa__given, [])

      error = assert_raise ArgumentError, fn -> Facts.decode(emptied) end
      assert Exception.message(error) =~ "has no given row"
      refute Exception.message(error) =~ "project"
    end

    test "a relation the facts do not hold is left out" do
      assert Facts.project(%{jump: []}, [:jump, :remote_call]) == %{jump: []}
    end
  end

  describe "instruction-index parity with beam_disasm" do
    test "argus indices are dense and 1:1 with the raw disassembly stream" do
      # Downstream consumers (lowdown) join argus facts onto beam_disasm
      # instruction streams *by index*. That only works because Normalize
      # indexes the same raw stream beam_disasm produces — including label
      # and line pseudo-instructions. This pins the cross-library invariant.
      path = to_string(:code.which(:lists))
      {:ok, typed} = Pipeline.extract([path], format: :typed)

      argus_counts =
        typed[:instruction]
        |> Enum.group_by(&InstrId.fa(&1.id), & &1.id.idx)
        |> Map.new(fn {fa, idxs} -> {fa, Enum.max(idxs) + 1} end)

      {:beam_file, _mod, _exports, _attrs, _info, functions} =
        path |> File.read!() |> :beam_disasm.file()

      disasm_counts =
        Map.new(functions, fn {:function, name, arity, _entry, instructions} ->
          {{to_string(name), arity}, length(instructions)}
        end)

      assert map_size(argus_counts) > 0

      for {fa, count} <- argus_counts do
        assert disasm_counts[fa] == count,
               "index parity broken for #{inspect(fa)}: argus #{count}, disasm #{inspect(disasm_counts[fa])}"
      end
    end
  end

  describe "extraction determinism" do
    # Extraction fans out over Task.async_stream and merges by concatenation,
    # so before `ordered: true` the same modules produced a different value on
    # every run: three runs of six modules disagree.
    @modules [:lists, :maps, :orddict, :sets, :queue, :gb_trees]

    test "extraction is reproducible for a fixed input order" do
      results = for _ <- 1..3, do: elem(Pipeline.extract(@modules), 1)

      assert results |> Enum.uniq() |> length() == 1,
             "extract/2 returned differing values for identical input"
    end
  end
end
