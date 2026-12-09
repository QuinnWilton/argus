defmodule Argus.Transcript.LayoutTest do
  use ExUnit.Case, async: true

  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript.Layout

  doctest Layout

  describe "operands/1" do
    test "an instruction keeps its operands where its tuple has them" do
      assert Layout.operands({:put_list, {:x, 0}, nil, {:tr, {:x, 1}, :type}}) ==
               [{0, {:x, 0}}, {1, nil}, {2, {:tr, {:x, 1}, :type}}]

      assert Layout.operands({:put_tuple2, {:x, 0}, {:list, [{:atom, :ok}, {:x, 1}]}}) ==
               [{0, {:x, 0}}, {1, {:list, [{:atom, :ok}, {:x, 1}]}}]
    end

    test "every shape of a test has its name, label, live count, arguments and destination in one place" do
      assert Layout.operands({:test, :has_map_fields, {:f, 2}, {:x, 0}, {:list, [{:atom, :a}]}}) ==
               [{0, :has_map_fields}, {1, {:f, 2}}, {3, {:list, [{:x, 0}, {:atom, :a}]}}]

      assert Layout.operands({:test, :test_arity, {:f, 2}, 1, [{:x, 0}, 2]}) ==
               [{0, :test_arity}, {1, {:f, 2}}, {2, 1}, {3, {:list, [{:x, 0}, 2]}}]

      assert Layout.operands({:test, :bs_start_match3, {:f, 2}, 1, [{:x, 0}], {:x, 1}}) ==
               [
                 {0, :bs_start_match3},
                 {1, {:f, 2}},
                 {2, 1},
                 {3, {:list, [{:x, 0}]}},
                 {4, {:x, 1}}
               ]
    end

    test "a BIF with and without a live count is laid out as a test is" do
      assert Layout.operands({:bif, :self, :nofail, [], {:x, 0}}) ==
               [{0, :self}, {1, :nofail}, {3, {:list, []}}, {4, {:x, 0}}]

      assert Layout.operands({:gc_bif, :+, {:f, 0}, 2, [{:x, 0}, {:integer, 1}], {:x, 0}}) ==
               [
                 {0, :+},
                 {1, {:f, 0}},
                 {2, 2},
                 {3, {:list, [{:x, 0}, {:integer, 1}]}},
                 {4, {:x, 0}}
               ]
    end

    test "a native-record test's bare subject is its one argument" do
      assert Layout.operands({:test, :is_record, {:f, 2}, {:x, 0}}) ==
               [{0, :is_record}, {1, {:f, 2}}, {3, {:list, [{:x, 0}]}}]

      assert Layout.operands({:test, :is_record, {:f, 2}, {:x, 0}, {:atom, :m}, {:atom, :r}}) ==
               [
                 {0, :is_record},
                 {1, {:f, 2}},
                 {3, {:list, [{:x, 0}]}},
                 {5, {:atom, :m}},
                 {6, {:atom, :r}}
               ]

      assert Layout.operands({:test, :is_record_accessible, {:f, 2}, {:x, 0}, {:atom, :external}}) ==
               [
                 {0, :is_record_accessible},
                 {1, {:f, 2}},
                 {3, {:list, [{:x, 0}]}},
                 {5, {:atom, :external}}
               ]

      assert Layout.operands(
               {:test, :get_record_field, {:f, 2}, {:x, 0}, {:literal, :id}, {:atom, :f}, {:x, 1}}
             ) ==
               [
                 {0, :get_record_field},
                 {1, {:f, 2}},
                 {3, {:list, [{:x, 0}]}},
                 {4, {:x, 1}},
                 {5, {:literal, :id}},
                 {6, {:atom, :f}}
               ]
    end

    test "a shape it does not know keeps its operands in place" do
      assert Layout.operands({:test, :odd, {:f, 2}, {:x, 0}}) ==
               [{0, :odd}, {1, {:f, 2}}, {2, {:x, 0}}]
    end

    # The shapes are the disassembler's, which differ between OTP
    # releases: every test and BIF this toolchain's own applications
    # compile to is one the layout knows, whichever release runs the
    # suite.
    test "every test and BIF of this toolchain's stdlib, kernel and elixir is a shape it knows" do
      beams =
        for app <- [:stdlib, :kernel, :elixir],
            beam <- Path.wildcard(Path.join([to_string(:code.lib_dir(app)), "ebin", "*.beam"])),
            do: beam

      # The opcodes whose operands do not sit where their tuple has them.
      laid_out = Layout.shapes() |> Enum.map(& &1.op) |> Enum.uniq()

      unknown =
        beams
        |> Task.async_stream(
          fn beam ->
            {:ok, data} = Disassemble.disassemble_path(beam)

            for {:function, _name, _arity, _entry, instrs} <- data.functions,
                instr <- instrs,
                Layout.op(instr) in laid_out,
                not laid_out?(instr),
                uniq: true,
                do: {Layout.op(instr), elem(instr, 1), tuple_size(instr)}
          end,
          ordered: false,
          timeout: :infinity
        )
        |> Enum.flat_map(fn {:ok, found} -> found end)
        |> Enum.uniq()

      assert unknown == []
    end
  end

  # Laid out: the arguments are a list at position 3, which no tuple of
  # these opcodes has there as printed.
  defp laid_out?(instr) do
    case List.keyfind(Layout.operands(instr), 3, 0) do
      {3, {:list, items}} ->
        is_list(items) and List.keyfind(Layout.operands(instr), 0, 0) == {0, elem(instr, 1)}

      _ ->
        false
    end
  end

  describe "shapes/0" do
    test "names the opcodes laid out" do
      assert Layout.shapes() |> Enum.map(& &1.op) |> Enum.uniq() == [:test, :bif, :gc_bif]
    end
  end
end
