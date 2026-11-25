defmodule Argus.Transcript.FunctionTest do
  use ExUnit.Case, async: true

  alias Argus.Transcript.Function

  doctest Argus.Transcript.Function

  test "compiler numbering is independent of targets, captures, and literal data" do
    make = fn label, index, uniq, target ->
      {:function, :outer, 1, label,
       [
         {:label, label},
         {:make_fun3, {:f, target}, index, uniq, {:x, 0}, {:list, [{:x, 1}]}},
         {:call_fun2, {:f, target}, 0, {:x, 0}},
         {:move, {:literal, [{:f, 900} | 4]}, {:x, 1}},
         {:jump, {:f, label}}
       ]}
    end

    a = Function.canonical(Example, make.(12, 0, 44, 20), %{}, %{20 => {Example, :inner, 1}})
    b = Function.canonical(Example, make.(80, 9, 55, 88), %{}, %{88 => {Example, :inner, 1}})
    c = Function.canonical(Example, make.(80, 9, 55, 88), %{}, %{88 => {Example, :other, 1}})
    # One function, numbered otherwise by its file: alike but for the
    # file's own labels, which each gives back.
    assert %{b | labels: a.labels} == a
    assert Function.to_disassembled(a) == Function.to_disassembled(b)
    assert {a.labels, b.labels} == {%{1 => 12}, %{1 => 80}}
    refute %{c | labels: a.labels} == a
    assert a.entry == 1
    assert {:move, {:literal, [{:f, 900} | 4]}, {:x, 1}} in a.instructions

    assert {:make_fun3, {Example, :inner, 1}, 0, 0, {:x, 0}, {:list, [{:x, 1}]}} in a.instructions
    assert {:call_fun2, {:function, {Example, :inner, 1}}, 0, {:x, 0}} in a.instructions
  end

  @marked {:function, :f, 0, 1,
           [
             {:label, 1},
             {:line, 1},
             {:line, 2},
             {:line, 1},
             {:line, 0},
             {:debug_line, :none, 3, 44, 0}
           ]}

  test "relative locations preserve order, equal lines, and missing locations" do
    canonical = Function.canonical(Example, @marked, %{1 => 30, 2 => 10, 3 => 20}, %{})

    assert canonical.instructions ==
             [
               {:label, 1},
               {:line, 3},
               {:line, 1},
               {:line, 3},
               {:line, 0},
               {:debug_line, :none, 2, 0, 0}
             ]

    assert canonical.lines == %{1 => 10, 2 => 20, 3 => 30}
    assert Function.ranks(canonical) == %{1 => 1, 2 => 2, 3 => 3}
  end

  test "where a function stands in its file moves its lines and nothing else" do
    canonical = Function.canonical(Example, @marked, %{1 => 30, 2 => 10, 3 => 20}, %{})
    moved = Function.canonical(Example, @marked, %{1 => 130, 2 => 110, 3 => 120}, %{})

    assert moved.lines == %{1 => 110, 2 => 120, 3 => 130}
    assert %{moved | lines: canonical.lines} == canonical
    assert Function.ranks(moved) == Function.ranks(canonical)
  end

  test "a line marker reads through its function's lines as the source line it named" do
    canonical = Function.canonical(Example, @marked, %{1 => 30, 2 => 10, 3 => 20}, %{})

    lines =
      for {:line, rank} <- canonical.instructions, do: Function.marker_line(rank, canonical.lines)

    assert lines == [30, 10, 30, nil]
  end

  test "OTP 29's resolved locations rank as OTP 28's references do" do
    function =
      {:function, :f, 0, 1,
       [
         {:label, 1},
         {:line, [{:location, ~c"lib/f.ex", 12}]},
         {:line, []},
         {:line, [{:location, ~c"lib/f.ex", 7}]}
       ]}

    canonical = Function.canonical(Example, function, %{}, %{})

    assert canonical.instructions == [{:label, 1}, {:line, 2}, {:line, 0}, {:line, 1}]
    assert canonical.lines == %{1 => 7, 2 => 12}
  end

  test "unknown label operands preserve compiler numbering and relative lines" do
    function =
      {:function, :f, 0, 10,
       [{:label, 10}, {:line, 20}, {:unknown_hint, {:f, 99}}, {:jump, {:f, 10}}]}

    canonical = Function.canonical(Example, function, %{20 => 100}, %{})

    assert Function.to_disassembled(canonical) ==
             {:function, :f, 0, 10,
              [{:label, 10}, {:line, 1}, {:unknown_hint, {:f, 99}}, {:jump, {:f, 10}}]}

    assert canonical.lines == %{1 => 100}
  end

  test "each label reads back as the file's, and the file's labels as the function's own" do
    file =
      {:function, :f, 1, 31,
       [
         {:label, 30},
         {:func_info, {:atom, Example}, {:atom, :f}, 1},
         {:label, 31},
         {:test, :is_nil, {:f, 33}, [{:x, 0}]},
         {:label, 32},
         {:jump, {:f, 30}},
         {:label, 33},
         :return
       ]}

    canonical = Function.canonical(Example, file, %{}, %{})

    assert canonical.labels == %{1 => 30, 2 => 31, 3 => 32, 4 => 33}
    assert Function.file_label(canonical, canonical.entry) == 31
    assert Function.file_label(canonical, 0) == nil
    assert Function.file_label(canonical, 5) == nil

    # Read through `labels`, the canonical instructions are the file's.
    back = fn
      {kind, label} when kind in [:label, :f] -> {kind, Function.file_label(canonical, label)}
      other -> other
    end

    restored =
      Enum.map(canonical.instructions, fn
        {:test, op, fail, args} -> {:test, op, back.(fail), args}
        {:jump, target} -> {:jump, back.(target)}
        other -> back.(other)
      end)

    assert restored == elem(file, 4)
  end

  test "a function that keeps its compiler numbering reads each label back as itself" do
    function =
      {:function, :f, 0, 10, [{:label, 10}, {:unknown_hint, {:f, 99}}, {:jump, {:f, 10}}]}

    assert Function.canonical(Example, function, %{}, %{}).labels == %{10 => 10}
    assert Function.from_disassembled(Example, function).labels == %{10 => 10}
  end

  test "a function round-trips through the shape the disassembler prints" do
    tuple = {:function, :f, 2, 3, [{:label, 3}, :return]}
    function = Function.from_disassembled(Example, tuple)

    assert %Function{module: Example, name: :f, arity: 2, entry: 3, lines: %{}} = function
    assert Function.to_disassembled(function) == tuple
  end
end
