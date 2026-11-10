defmodule Herbrand.FlowLog.EmitTest do
  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR

  defp emit(source) do
    parsed = Parser.parse_string!(source)
    Emit.emit(parsed.program, docs: parsed.docs)
  end

  # The text read back is the program it was written from, docs included.
  defp assert_round_trip(source) do
    parsed = Parser.parse_string!(source)
    again = Parser.parse_string!(Emit.emit(parsed.program, docs: parsed.docs))
    assert again.program == parsed.program
    assert again.docs == parsed.docs
  end

  test "statements start at column 0 and a component's are indented" do
    source = """
    .type Pair = (a: symbol, b: number)
    .type Id <: symbol
    .decl edge(from: symbol, to: symbol, pair: Pair, at: int64) mutable
    .input edge
    .decl dist(to: symbol, d: min<number>)
    .comp Reach { .decl seed(f: symbol) .decl reaches(f: symbol)
      reaches(f) :- seed(f). }
    .comp Cut : Reach { .init inner = Reach
      .limitsize reaches(n=5) inner.seed("a"). }
    .init walk = Cut
    .output dist(filename="dist.facts")
    walk.seed("m:f/0").
    dist(t, d + 1), seen(t) :- edge(f, t, _, _), dist(f, d), !walk.reaches(t), (d < 3 ; t = "x", d != 4).
    """

    assert emit(source) == """
           .type Pair = (a: symbol, b: number)
           .type Id <: symbol
           .decl edge(from: symbol, to: symbol, pair: Pair, at: int64) mutable
           .input edge
           .decl dist(to: symbol, d: min<number>)

           .comp Reach {
             .decl seed(f: symbol)
             .decl reaches(f: symbol)

             reaches(f) :-
               seed(f).
           }

           .comp Cut : Reach {
             .init inner = Reach
             .limitsize reaches(n=5)
             inner.seed("a").
           }
           .init walk = Cut
           .output dist(filename="dist.facts")
           walk.seed("m:f/0").

           dist(t, d + 1), seen(t) :-
             edge(f, t, _, _),
             dist(f, d),
             !walk.reaches(t),
             (d < 3 ; t = "x", d != 4).
           """
  end

  test "doc comments are written above their statements" do
    source = """
    // What an edge is.
    //
    //   Two lines of it.
    .decl edge(from: symbol, to: symbol)
    .comp C {
      // A member.
      .decl r(x: symbol)
    }
    """

    assert emit(source) == """
           // What an edge is.
           //
           //   Two lines of it.
           .decl edge(from: symbol, to: symbol)

           .comp C {
             // A member.
             .decl r(x: symbol)
           }
           """

    assert Emit.emit(Parser.parse_string!(source).program) ==
             ".decl edge(from: symbol, to: symbol)\n\n.comp C {\n  .decl r(x: symbol)\n}\n"
  end

  test "strings are written with the escapes FlowLog reads" do
    value = "q\"b\\s\n\t\r\0\e é😀 ; :- { # % //"
    program = %IR.Program{statements: [%IR.Fact{relation: "p", args: [%IR.Str{value: value}]}]}
    text = Emit.emit(program)

    assert text == ~S|p("q\"b\\s\n\t\r\0\x1B é😀 ; :- { # % //").| <> "\n"
    assert Parser.parse_string!(text).program == program
  end

  test "arithmetic keeps its grouping with no more parentheses than it needs" do
    for {source, written} <- [
          {"a + b * c", "a + b * c"},
          {"(a + b) * c", "(a + b) * c"},
          {"(a - b) - c", "a - b - c"},
          {"a - (b - c)", "a - (b - c)"},
          {"a ^ b ^ c", "a ^ b ^ c"},
          {"(a ^ b) ^ c", "(a ^ b) ^ c"},
          {"a bor (b band c)", "a bor b band c"},
          {"(a bor b) band c", "(a bor b) band c"},
          {"a - -1", "a - -1"},
          {"as((a + 1), int64) % 2", "as((a + 1), int64) % 2"},
          {"(count : p(a)) + 1", "(count : p(a)) + 1"}
        ] do
      assert emit("h(v) :- v = #{source}.") == "h(v) :-\n  v = #{written}.\n"
    end
  end

  test "every construct reads back as it was written" do
    assert_round_trip("""
    // Types, used before and after their declarations.
    .decl r(a: Later, b: (x: symbol, y: f64), c: max<uint8>, d: bool) static
    .type Later = (tag: symbol, at: Inner)
    .type Inner <: symbol
    .input r(IO="file", filename="r.tsv")
    .output r

    h((a, (b,)), cat("x", to_string(n)), n * (m + 1) - 2) :-
      r(first, second, n, True),
      (a, _) = first,
      (b, y) = second,
      !r(_, _, 0x10, False),
      !match("\\\\d+", b),
      contains("a\\"b", b),
      m = count : r(_, _, n, _),
      sum y : { r(_, pair, k, _), (_, y) = pair, k > -3.5 } >= 1.0,
      ( strlen(b) < 3 ; (a,) = t, t != (b,) ; ( p(a) ; q(a), !p(b) ) ).
    """)
  end
end
