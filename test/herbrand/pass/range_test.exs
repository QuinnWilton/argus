defmodule Herbrand.Pass.RangeTest do
  @moduledoc """
  What `Herbrand.Pass.Range` writes for each shape of range: the
  numbers as facts, ends an atom holds, ends that are computed, and a
  value that is only tested.
  """

  use ExUnit.Case, async: true

  alias Herbrand.FlowLog.Emit
  alias Herbrand.Pass.Range
  alias Herbrand.Test.Engines

  @inputs """
  .decl n(x: number, y: number) mutable
  .input n
  .decl s(t: symbol) mutable
  .input s
  """

  defp lowered(text) do
    {lowered, nil} = Range.lower(Engines.parse(@inputs <> text))
    refute Range.used?(lowered)
    Emit.emit(lowered)
  end

  test "a range of two constants is its numbers, as facts" do
    text =
      lowered("""
      .decl o(v: number)
      .output o
      o(v) :- n(v, _), v = range(2, -1).
      """)

    assert text =~ """
           .decl herbrand__range0(value: number)
           herbrand__range0(2).
           herbrand__range0(1).
           herbrand__range0(0).
           """

    assert text =~ """
           o(v) :-
             n(v, _),
             herbrand__range0(v).
           """

    refute text =~ "herbrand__pow2"
  end

  test "ends an atom holds are asked for by the least of the rule that binds them" do
    text =
      lowered("""
      .decl o(x: number, v: number)
      .output o
      o(x, v) :- n(x, y), s(t), v = range(x, y), x < y, strlen(t) > v.
      """)

    # The demand reads the atom that binds the ends and the test of what
    # it binds, and neither the other atom nor the test of the number.
    assert text =~ """
           herbrand__range0__demand(x, y) :-
             n(x, y),
             x < y.
           """

    assert text =~ """
           o(x, v) :-
             n(x, y),
             s(t),
             herbrand__range0(x, y, v),
             x < y,
             strlen(t) > v.
           """

    assert text =~ """
           herbrand__range0(l, u, x + p) :-
             herbrand__range0(l, u, x),
             herbrand__pow2__int32(p),
             l < u,
             x - l < p,
             x + p < u.
           """

    assert text =~ "herbrand__pow2__int32(1073741824)."
    refute text =~ "herbrand__pow2__int32(2147483648)."
  end

  test "computed ends are derived beside every variable they are computed from" do
    text =
      lowered("""
      .decl o(t: symbol, v: number)
      .output o
      o(t, v) :- s(t), n(x, y), v = range(min(x, 1), strlen(t) - y).
      """)

    assert text =~
             ".decl herbrand__range0__site(x: number, t: symbol, y: number, low: number, high: number)"

    assert text =~ """
           herbrand__range0__site(x, t, y, min(x, 1), strlen(t) - y) :-
             s(t),
             n(x, y).
           """

    assert text =~ """
           herbrand__range0__demand(low, high) :-
             herbrand__range0__site(_, _, _, low, high).
           """

    assert text =~ """
           o(t, v) :-
             s(t),
             n(x, y),
             herbrand__range0__site(x, t, y, low, high),
             herbrand__range0(low, high, v).
           """
  end

  test "a value that is no variable is held equal to the range's number" do
    text =
      lowered("""
      .decl o(x: number)
      .output o
      o(x) :- n(x, y), y + 1 = range(0, x).
      """)

    assert text =~ """
           o(x) :-
             n(x, y),
             herbrand__range0(0, x, number),
             number = y + 1.
           """
  end

  test "an int64 range has the powers of its own type" do
    text =
      lowered("""
      .decl wide(a: int64, b: int64) mutable
      .input wide
      .decl o(v: int64)
      .output o
      o(v) :- wide(a, b), v = range(a, b).
      """)

    assert text =~ ".decl herbrand__range0(low: int64, high: int64, value: int64)"
    assert text =~ "herbrand__pow2__int64(4611686018427387904)."
  end
end
