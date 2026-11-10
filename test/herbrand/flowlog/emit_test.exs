defmodule Herbrand.FlowLog.EmitTest do
  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link

  defmodule Edges do
    use Herbrand.Rules

    relation edge(from: symbol, to: symbol, kind: symbol, weight: number), mode: :mutable
    input edge
  end

  defmodule Lib do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Edges

    component Walk do
      relation seed(node: symbol)
      relation reaches(node: symbol)
      rule reaches(n), do: seed(n)

      rule reaches(t) do
        reaches(f)
        edge(from: f, to: t)
      end
    end

    # No program makes an instance of this one, and it reads what none declares.
    component Unused do
      relation found(node: symbol)
      rule found(n), do: nowhere(node: n, kind: "k")
    end

    relation heavy(from: symbol, to: symbol)

    rule heavy(f, t) do
      edge(from: f, to: t, weight: w)
      w > 10
    end
  end

  defmodule Walks do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Lib

    instance walk = Walk
    fact walk.seed("a")
    relation out(node: symbol)
    rule out(n), do: walk.reaches(n)
    output out
  end

  defmodule Weights do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Edges
    include Herbrand.FlowLog.EmitTest.Lib

    relation out(from: symbol)
    rule out(f), do: heavy(from: f)
    output out, file: "heavy.csv"
  end

  # A module that reads `edge` as its includer declares it.
  defmodule Reads do
    use Herbrand.Rules

    relation read(from: symbol)
    rule read(f), do: edge(from: f)
    output read
  end

  defmodule Narrow do
    use Herbrand.Rules

    relation edge(from: symbol), mode: :mutable
    input edge
    include Herbrand.FlowLog.EmitTest.Reads
  end

  defmodule Wide do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Edges
    include Herbrand.FlowLog.EmitTest.Reads
  end

  @paths %{
    Edges => "edges.dl",
    Lib => "lib/walk.dl",
    Walks => "programs/walks.dl",
    Weights => "programs/deep/weights.dl",
    Reads => "reads.dl",
    Narrow => "narrow.dl",
    Wide => "wide.dl"
  }

  defp path(module), do: Map.fetch!(@paths, module)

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

  describe "files/2" do
    test "writes each module as one file, its includes as includes of files" do
      files = Emit.files([Link.trace!(Walks), Link.trace!(Weights)], path: &path/1)

      assert Enum.map(files, &elem(&1, 0)) ==
               ["edges.dl", "lib/walk.dl", "programs/deep/weights.dl", "programs/walks.dl"]

      files = Map.new(files)

      assert files["edges.dl"] == """
             .decl edge(from: symbol, to: symbol, kind: symbol, weight: number) mutable
             .input edge
             """

      # The component one program instantiates is written, for both; the
      # one neither instantiates is not.
      assert files["lib/walk.dl"] == """
             .include "../edges.dl"

             .comp Walk {
               .decl seed(node: symbol)
               .decl reaches(node: symbol)

               reaches(n) :-
                 seed(n).

               reaches(t) :-
                 reaches(f),
                 edge(f, t, _, _).
             }
             .decl heavy(from: symbol, to: symbol)

             heavy(f, t) :-
               edge(f, t, _, w),
               w > 10.
             """

      assert files["programs/deep/weights.dl"] == """
             .include "../../edges.dl"
             .include "../../lib/walk.dl"
             .decl out(from: symbol)

             out(f) :-
               heavy(f, _).
             .output out(filename="heavy.csv")
             """

      assert files["programs/walks.dl"] =~ ~s(.include "../lib/walk.dl"\n.init walk = Walk\n)
    end

    @tag :tmp_dir
    test "a program's entry file reads back as the linked program", %{tmp_dir: dir} do
      linked = [Link.trace!(Walks), Link.trace!(Weights)]

      for {relative, text} <- Emit.files(linked, path: &path/1) do
        file = Path.join(dir, relative)
        File.mkdir_p!(Path.dirname(file))
        File.write!(file, text)
      end

      assert Parser.parse_file!(Path.join(dir, path(Walks))).program == Link.link!(Walks)

      # A file is the same file for every program: this one reads the
      # component it makes no instance of, which the linker left out.
      read = Parser.parse_file!(Path.join(dir, path(Weights))).program

      assert Enum.reject(read.statements, &is_struct(&1, IR.Component)) ==
               Link.link!(Weights).statements

      assert [%IR.Component{name: "Walk"}] =
               Enum.filter(read.statements, &is_struct(&1, IR.Component))
    end

    test "a header opens each file as a comment, set off from the first statement" do
      files =
        Emit.files([Link.trace!(Weights)],
          path: &path/1,
          header: fn
            Edges -> "Written from Edges.\nDo not edit."
            _other -> nil
          end
        )

      assert {"edges.dl", "// Written from Edges.\n// Do not edit.\n\n.decl edge(" <> _} =
               List.keyfind(files, "edges.dl", 0)

      assert {"lib/walk.dl", ".include " <> _} = List.keyfind(files, "lib/walk.dl", 0)
    end

    test "refuses a module two programs link differently" do
      assert_raise ArgumentError, ~r/Reads links differently in two programs/, fn ->
        Emit.files([Link.trace!(Narrow), Link.trace!(Wide)], path: &path/1)
      end
    end

    test "refuses two modules at one path, and a program with no record of its modules" do
      assert_raise ArgumentError, ~r/more than one rule module is written to same.dl/, fn ->
        Emit.files([Link.trace!(Weights)], path: fn _module -> "same.dl" end)
      end

      assert_raise ArgumentError, ~r/no record of its modules/, fn ->
        Emit.files([Link.Linked.new(Link.link!(Weights))], path: &path/1)
      end
    end
  end
end
