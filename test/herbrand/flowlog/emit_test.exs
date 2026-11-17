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

  defmodule Graph do
    use Herbrand.Rules

    relation raw(from: symbol, to: symbol), mode: :mutable
    input raw

    @doc "Derived once, by the program that writes it."
    relation link(from: symbol, to: symbol), shared: true
    relation hops(from: symbol, n: number), shared: true
  end

  defmodule Derives do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Graph

    relation seen(from: symbol)
    rule seen(f), do: raw(f, _)

    rule link(f, t), do: raw(f, t)
    output link, file: "link.facts"

    rule hops(f, n) do
      seen(f)
      n = count(raw(from: f))
    end

    output hops, file: "hops.facts"
  end

  defmodule Common do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Graph

    relation ends(node: symbol)
    rule ends(t), do: link(_, t)
  end

  defmodule ReadsLinks do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Common
    output ends
  end

  defmodule ReadsHops do
    use Herbrand.Rules

    include Herbrand.FlowLog.EmitTest.Graph

    relation busy(from: symbol)

    rule busy(f) do
      hops(f, n)
      n > 3
    end

    output busy
  end

  @paths %{
    Graph => "shared/graph.dl",
    Derives => "derives.dl",
    Common => "lib/common.dl",
    ReadsLinks => "reads_links.dl",
    ReadsHops => "reads_hops.dl",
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

  test "a string that is not UTF-8 is refused, since FlowLog's text spells none" do
    program = %IR.Program{
      statements: [%IR.Fact{relation: "p", args: [%IR.Str{value: <<?a, 255, ?b>>}]}]
    }

    assert_raise ArgumentError, ~r/the byte 255/, fn -> Emit.emit(program) end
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

    test "writes a module two programs link differently once for each" do
      files = Map.new(Emit.files([Link.trace!(Narrow), Link.trace!(Wide)], path: &path/1))

      # As many programs link it each way: the first keeps the module's
      # path, and the other's file is named for its program.
      assert files["reads.dl"] =~ "edge(f)."
      assert files["reads.for_wide.dl"] =~ "edge(f, _, _, _)."
      assert files["narrow.dl"] =~ ~s(.include "reads.dl"\n)
      assert files["wide.dl"] =~ ~s(.include "reads.for_wide.dl"\n)
      assert map_size(files) == 5
    end

    test "writes a shared relation as an input for its readers and plainly for its deriver" do
      linked = Enum.map([Derives, ReadsLinks, ReadsHops], &Link.trace!/1)
      files = Map.new(Emit.files(linked, path: &path/1))

      # Most programs read the relations: theirs is the module's own file.
      assert files["shared/graph.dl"] == """
             .decl raw(from: symbol, to: symbol) mutable
             .input raw
             .decl link(from: symbol, to: symbol) mutable
             .input link
             .decl hops(from: symbol, n: number) mutable
             .input hops
             """

      # FlowLog takes no `mutable` on a relation rules derive, so the
      # program that derives them has a file of the module of its own.
      assert files["shared/graph.for_derives.dl"] == """
             .decl raw(from: symbol, to: symbol) mutable
             .input raw
             .decl link(from: symbol, to: symbol)
             .decl hops(from: symbol, n: number)
             """

      assert files["derives.dl"] == """
             .include "shared/graph.for_derives.dl"
             .decl seen(from: symbol)

             seen(f) :-
               raw(f, _).

             link(f, t) :-
               raw(f, t).
             .output link(filename="link.facts")

             hops(f, n) :-
               seen(f),
               n = count : raw(f, _).
             .output hops(filename="hops.facts")
             """

      # A module that includes it has one file while every program that
      # links it reads the same form.
      assert files["lib/common.dl"] =~ ~s(.include "../shared/graph.dl"\n)
      assert files["reads_hops.dl"] =~ ~s(.include "shared/graph.dl"\n)

      assert Enum.sort(Map.keys(files)) == [
               "derives.dl",
               "lib/common.dl",
               "reads_hops.dl",
               "reads_links.dl",
               "shared/graph.dl",
               "shared/graph.for_derives.dl"
             ]
    end

    @tag :tmp_dir
    test "each program of shared relations reads back from its entry file as it links", %{
      tmp_dir: dir
    } do
      linked = Enum.map([Derives, ReadsLinks, ReadsHops], &Link.trace!/1)

      for {relative, text} <- Emit.files(linked, path: &path/1) do
        file = Path.join(dir, relative)
        File.mkdir_p!(Path.dirname(file))
        File.write!(file, text)
      end

      for %Link.Linked{entry: entry, program: program} <- linked do
        read = Parser.parse_file!(Path.join(dir, path(entry))).program

        # A file has no word for `shared`.
        unshared =
          Enum.map(program.statements, fn
            %IR.Relation{} = relation -> %{relation | shared: false}
            other -> other
          end)

        assert read.statements == unshared
      end
    end

    test "an entry module keeps its own path, whichever way more programs link it" do
      # `Common` is the entry of no program here; `Derives` is its own
      # program's, and is alone in deriving.
      linked = Enum.map([ReadsLinks, ReadsHops, Derives], &Link.trace!/1)
      files = Map.new(Emit.files(linked, path: &path/1))
      assert files["derives.dl"] =~ ~s(.include "shared/graph.for_derives.dl"\n)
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
