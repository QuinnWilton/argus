defmodule Herbrand.ProgramTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Dl.Parser
  alias Herbrand.IR
  alias Herbrand.Program
  alias Herbrand.Program.Error
  alias Herbrand.Program.Manifest

  defp manifest(source), do: Program.manifest!(Parser.parse_string!(source).program)

  defp error(source) do
    assert {:error, %Error{} = error} = Program.manifest(Parser.parse_string!(source).program)
    error
  end

  defp names(relations), do: Enum.map(relations, & &1.name)

  describe "inputs and outputs" do
    test "an input and an output have a file and typed columns" do
      assert manifest("""
             .decl edge(from: symbol, to: symbol, weight: number, at: int64) mutable
             .input edge
             .decl path(from: symbol, to: symbol)
             .output path
             path(f, t) :- edge(f, t, _, _).
             """) == %Manifest{
               inputs: [
                 %{name: "edge", file: "edge.facts", columns: ~w[symbol symbol number int64]}
               ],
               outputs: [%{name: "path", file: "path.csv", columns: ~w[symbol symbol]}],
               limits: [],
               relations: [
                 %{
                   name: "edge",
                   columns: [
                     %{name: "from", type: "string"},
                     %{name: "to", type: "string"},
                     %{name: "weight", type: "int32"},
                     %{name: "at", type: "int64"}
                   ]
                 },
                 %{
                   name: "path",
                   columns: [%{name: "from", type: "string"}, %{name: "to", type: "string"}]
                 }
               ]
             }
    end

    test "a directive may name its file" do
      manifest =
        manifest("""
        .decl call(f: symbol) mutable
        .input call(filename="process_call.facts")
        .decl staged_call(f: symbol)
        .output staged_call(filename="call.facts")
        staged_call(f) :- call(f).
        """)

      assert [%{name: "call", file: "process_call.facts"}] = manifest.inputs
      assert [%{name: "staged_call", file: "call.facts"}] = manifest.outputs
    end

    test "relations are listed in declaration order, not in the order they are used" do
      manifest =
        manifest("""
        .decl b(x: symbol) mutable
        .decl out2(x: symbol)
        .decl a(x: symbol) mutable
        .decl out1(x: symbol)
        .input a
        .input b
        .output out1
        .output out2
        out1(x) :- a(x).
        out2(x) :- b(x).
        """)

      assert names(manifest.inputs) == ~w[b a]
      assert names(manifest.outputs) == ~w[out2 out1]
    end
  end

  describe "pruning" do
    test "an input no output reaches is not read" do
      manifest =
        manifest("""
        .decl used(x: symbol) mutable
        .input used
        .decl unused(x: symbol) mutable
        .input unused
        .decl dead(x: symbol)
        dead(x) :- unused(x).
        .decl out(x: symbol)
        .output out
        out(x) :- used(x).
        """)

      assert names(manifest.inputs) == ~w[used]
      assert names(manifest.relations) == ~w[used out]
    end

    test "an input is reached through an aggregate that stands in a head" do
      manifest =
        manifest("""
        .decl node(x: symbol) mutable
        .input node
        .decl edge(x: symbol, y: symbol) mutable
        .input edge
        .decl degree(x: symbol, n: number)
        .output degree
        degree(x, count : { edge(x, y) }) :- node(x).
        """)

      assert names(manifest.inputs) == ~w[node edge]
    end

    test "an input is reached through negation, aggregates, disjunction and recursion" do
      manifest =
        manifest("""
        .decl a(x: symbol) mutable
        .decl b(x: symbol) mutable
        .decl c(x: symbol) mutable
        .decl d(x: symbol) mutable
        .decl e(x: symbol) mutable
        .decl f(x: symbol) mutable
        .input a
        .input b
        .input c
        .input d
        .input e
        .input f
        .decl mid(x: symbol)
        .decl out(x: symbol, n: number)
        .output out
        mid(x) :- a(x), !b(x).
        mid(x) :- mid(x), (c(x) ; x = "k", d(x)).
        out(x, n) :- mid(x), n = count : e(x).
        """)

      assert names(manifest.inputs) == ~w[a b c d e]
    end

    test "every head of a rule with several depends on its body" do
      manifest =
        manifest("""
        .decl a(x: symbol) mutable
        .input a
        .decl one(x: symbol)
        .decl two(x: symbol)
        .output two
        one(x), two(x) :- a(x).
        """)

      assert names(manifest.inputs) == ~w[a]
      assert names(manifest.relations) == ~w[a two]
    end

    test "a fact is not a demand, and an output of facts alone is kept" do
      manifest =
        manifest("""
        .decl a(x: symbol) mutable
        .input a
        .decl seeded(x: symbol)
        seeded("k").
        seeded(x) :- a(x), seeded(x).
        .decl table(x: symbol)
        .output table
        table("row").
        """)

      assert manifest.inputs == []
      assert names(manifest.outputs) == ~w[table]
      assert names(manifest.relations) == ~w[table]
    end

    test "an output nothing derives is dropped unless a kept rule reads it" do
      source = """
      .decl a(x: symbol) mutable
      .input a
      .decl empty(x: symbol)
      .output empty
      .decl out(x: symbol)
      .output out
      """

      assert names(manifest(source <> "out(x) :- a(x).").outputs) == ~w[out]
      assert names(manifest(source <> "out(x) :- a(x), !empty(x).").outputs) == ~w[empty out]
    end

    test "a rule a comparison of constants makes impossible derives nothing, and keeps nothing" do
      source = """
      .decl a(x: symbol) mutable
      .input a
      .decl b(x: symbol) mutable
      .input b
      .decl out(x: symbol)
      .output out
      .decl kept(x: symbol)
      .output kept
      kept(x) :- a(x).
      """

      dropped = fn body -> manifest(source <> "out(x) :- b(x), #{body}.") end

      for body <- [~s|1 = 2|, ~s|"p" = "q"|, ~s|1 + 1 = 3|, ~s|y = 1, y = 2|, ~s|(1 = 2 ; 3 < 2)|] do
        assert names(dropped.(body).outputs) == ~w[kept], body
        assert names(dropped.(body).inputs) == ~w[a], body
        assert names(dropped.(body).relations) == ~w[a kept], body
      end

      # A comparison that holds, one FlowLog leaves to run time, and an
      # alternative that can hold keep the rule.
      for body <- [
            ~s|1 = 1|,
            ~s|"q" < "p"|,
            ~s|7 / 0 = 1|,
            ~s|x = "p", x = "q"|,
            ~s|(1 = 2 ; 2 = 2)|
          ] do
        assert names(dropped.(body).outputs) == ~w[out kept], body
        assert names(dropped.(body).inputs) == ~w[a b], body
      end

      # Another rule of the output keeps it, and not what the dropped rule read.
      both = manifest(source <> "out(x) :- b(x), 1 = 2.\nout(x) :- a(x).")
      assert names(both.outputs) == ~w[out kept]
      assert names(both.inputs) == ~w[a]
    end

    test "a rule with nothing left to test is a fact of its relation" do
      source = """
      .decl a(x: symbol) mutable
      .input a
      .decl kept(x: symbol)
      .output kept
      kept(x) :- a(x).
      .decl one(n: number)
      .output one
      one(n) :- n = 1 + 1.
      """

      assert names(manifest(source).outputs) == ~w[kept one]
    end

    test "an input that is itself an output is kept" do
      manifest = manifest(".decl a(x: symbol) mutable\n.input a\n.output a")
      assert names(manifest.inputs) == ~w[a]
      assert names(manifest.outputs) == ~w[a]
    end
  end

  describe "limits" do
    test "a kept relation's limit is listed, in declaration order" do
      manifest =
        manifest("""
        .decl a(x: symbol) mutable
        .input a
        .decl first(x: symbol)
        .decl second(x: symbol)
        .decl dead(x: symbol)
        .output second
        .limitsize second(n=20)
        .limitsize dead(n=30)
        .limitsize first(n=10)
        first(x) :- a(x).
        second(x) :- first(x).
        dead(x) :- a(x).
        """)

      assert manifest.limits == [{"first", 10}, {"second", 20}]
    end
  end

  describe "types" do
    test "a column's type resolves through aliases, subtypes, tuples and lattices" do
      manifest =
        manifest("""
        .decl out(id: FuncId, at: Reach, depth: min<Depth>, pair: (a: symbol, b: uint8))
        .type Reach = (tag: symbol, at: Shaped)
        .type Shaped = (field: FuncId, n: number)
        .type FuncId <: Name
        .type Name = symbol
        .type Depth = int64
        .output out
        out("f", ("t", ("g", 1)), 2, ("a", 3)).
        """)

      assert [%{columns: columns}] = manifest.relations

      assert Enum.map(columns, & &1.type) ==
               ["string", "(string, (string, int32))", "int64", "(string, uint8)"]

      assert [%{columns: ["symbol", "(string, (string, int32))", "int64", "(string, uint8)"]}] =
               manifest.outputs
    end

    test "a type that is unknown or defined by itself is an error" do
      assert %Error{kind: :unknown_type, name: "Missing"} =
               error(".decl r(x: Missing)\n.output r")

      assert %Error{kind: :recursive_type, name: "A"} =
               error(".type A = (x: B)\n.type B = A\n.decl r(x: A)\n.output r")
    end
  end

  describe "components" do
    @reach """
    .decl edge(f: symbol, g: symbol) mutable
    .input edge
    .decl other(f: symbol) mutable
    .input other
    .comp Reach {
      .decl seed(f: symbol)
      .decl reaches(f: symbol, g: symbol)
      reaches(f, f) :- seed(f).
      reaches(f, h) :- reaches(f, g), edge(g, h).
    }
    """

    test "an instance's relations are named under it, after the top-level ones" do
      manifest =
        manifest(
          @reach <>
            """
            .init walk = Reach
            .decl out(f: symbol)
            .output out
            walk.seed(f) :- other(f).
            out(g) :- walk.reaches(_, g).
            """
        )

      assert names(manifest.relations) == ~w[edge other out walk.seed walk.reaches]
      assert names(manifest.inputs) == ~w[edge other]
    end

    test "an instance nothing reads keeps none of its inputs" do
      manifest =
        manifest(
          @reach <>
            """
            .init walk = Reach
            .init idle = Reach
            .decl out(f: symbol)
            .output out
            idle.seed(f) :- other(f).
            walk.seed("root").
            out(g) :- walk.reaches(_, g).
            """
        )

      assert names(manifest.inputs) == ~w[edge]
      assert names(manifest.relations) == ~w[edge out walk.seed walk.reaches]
    end

    test "a child adds to its parent's relations, and its statements follow the parent's" do
      manifest =
        manifest(
          @reach <>
            """
            .comp Bounded : Reach {
              .decl limit(n: number)
              .decl far(f: symbol)
              far(f) :- reaches(_, f), other(f), limit(_).
            }
            .init walk = Bounded
            walk.limit(3).
            .output walk.far(filename="far.facts")
            .limitsize walk.reaches(n=7)
            walk.seed("root").
            """
        )

      assert names(manifest.relations) ==
               ~w[edge other walk.seed walk.reaches walk.limit walk.far]

      assert manifest.outputs == [%{name: "walk.far", file: "far.facts", columns: ["symbol"]}]
      assert manifest.limits == [{"walk.reaches", 7}]
    end

    test "nested instances are named by their path, innermost first in order" do
      manifest =
        manifest(
          @reach <>
            """
            .comp Runs {
              .decl seed(f: symbol)
              .decl runs(f: symbol)
              .init walk = Reach
              walk.seed(f) :- seed(f).
              runs(g) :- walk.reaches(_, g).
              .output runs
              .limitsize walk.reaches(n=9)
            }
            .init server = Runs
            server.seed(f) :- other(f).
            .decl deep(f: symbol)
            .output deep
            deep(f) :- server.walk.reaches(f, _).
            """
        )

      assert names(manifest.relations) ==
               ~w[edge other deep server.walk.seed server.walk.reaches server.seed server.runs]

      assert names(manifest.outputs) == ~w[deep server.runs]
      assert [%{name: "server.runs", file: "server.runs.csv"}] = tl(manifest.outputs)
      assert manifest.limits == [{"server.walk.reaches", 9}]
    end

    test "a component's relation shadows a global of the same name" do
      manifest =
        manifest("""
        .decl sends(a: symbol, b: symbol) mutable
        .input sends
        .decl plain(a: symbol) mutable
        .input plain
        .comp C {
          .decl sends(a: symbol)
          .decl out(a: symbol)
          sends(a) :- plain(a).
          out(a) :- sends(a).
          .output out
        }
        .init c = C
        """)

      assert names(manifest.inputs) == ~w[plain]
      assert names(manifest.relations) == ~w[plain c.sends c.out]
    end

    test "a nested instance reads its enclosing instance's relations and its siblings'" do
      manifest =
        manifest("""
        .decl a(x: symbol) mutable
        .input a
        .decl b(x: symbol) mutable
        .input b
        .comp Source {
          .decl rows(x: symbol)
          rows(x) :- b(x).
        }
        .comp Inner {
          .decl got(x: symbol)
          got(x) :- config(x), source.rows(x).
        }
        .comp Outer {
          .decl config(x: symbol)
          config(x) :- a(x).
          .init inner = Inner
          .decl out(x: symbol)
          out(x) :- inner.got(x).
          .output out
        }
        .init source = Source
        .init outer = Outer
        """)

      assert names(manifest.inputs) == ~w[a b]

      assert names(manifest.relations) ==
               ~w[a b source.rows outer.inner.got outer.config outer.out]
    end

    test "names match without regard to case, and keep their spelling" do
      manifest =
        manifest("""
        .decl Edge(x: symbol) mutable
        .input edge
        .comp C {
          .decl Seen(x: symbol)
          seen(x) :- EDGE(x).
        }
        .init Walk = C
        .output walk.seen
        """)

      assert names(manifest.inputs) == ~w[Edge]

      assert manifest.outputs == [
               %{name: "Walk.Seen", file: "Walk.Seen.csv", columns: ["symbol"]}
             ]
    end

    test "a component's own type is found under its instance" do
      manifest =
        manifest("""
        .comp C {
          .type Pair = (a: symbol, b: Global)
          .decl out(p: Pair)
          out(("x", 1)).
          .output out
        }
        .type Global = number
        .init c = C
        """)

      assert [%{name: "c.out", columns: [%{name: "p", type: "(string, int32)"}]}] =
               manifest.relations
    end
  end

  describe "names that do not resolve" do
    test "each is an error that names what is wrong" do
      base = ".decl a(x: symbol) mutable\n.input a\n.decl out(x: symbol)\n.output out\n"

      for {kind, name, source} <- [
            {:undeclared_relation, "missing", base <> "out(x) :- missing(x)."},
            {:undeclared_relation, "missing", base <> "missing(x) :- a(x)."},
            {:undeclared_relation, "missing", base <> "missing(1)."},
            {:undeclared_relation, "missing", base <> ".output missing"},
            {:undeclared_relation, "missing", base <> ".input missing"},
            {:undeclared_relation, "missing", base <> ".limitsize missing(n=1)"},
            {:undeclared_relation, "walk.missing",
             base <> ".comp C { }\n.init walk = C\nout(x) :- walk.missing(x)."},
            {:undeclared_relation, "c.walk.r",
             base <> ".comp C { .decl r(x: symbol) }\n.init c = C\nout(x) :- c.walk.r(x)."},
            {:unresolved_instance, "nowhere.r",
             base <> ".comp C { .decl r(x: symbol) r(x) :- nowhere.r(x). }\n.init c = C"},
            {:duplicate_relation, "A", base <> ".decl A(y: number)"},
            {:duplicate_relation, "c.r",
             base <> ".comp C { .decl r(x: symbol) }\n.init c = C\n.init c = C"},
            {:duplicate_directive, "out", base <> ".output out"},
            {:duplicate_directive, "a", base <> ".limitsize a(n=1)\n.limitsize a(n=2)"},
            {:unknown_component, "Missing", base <> ".init c = Missing"},
            {:unknown_component, "Missing", base <> ".comp C : Missing { }\n.init c = C"},
            {:circular_inheritance, "A", base <> ".comp A : B { }\n.comp B : A { }\n.init c = A"},
            {:circular_instantiation, "A", base <> ".comp A { .init again = A }\n.init c = A"}
          ] do
        assert %Error{kind: ^kind, name: ^name, message: message} = error(source)
        assert message =~ name
      end
    end
  end

  describe "declarations" do
    defp declarations(source) do
      declarations = Program.declarations(Parser.parse_string!(source).program)

      for {id, names} <- declarations, into: %{} do
        {id,
         Map.new(names, fn
           {name, {:ok, fields}} -> {name, Enum.map(fields, & &1.name)}
           {name, other} -> {name, other}
         end)}
      end
    end

    test "every statement's references resolve to their relations' fields" do
      assert declarations("""
             .decl edge(from: symbol, to: symbol)
             .decl out(n: number)
             out(n) :- edge(f, _), !edge(_, f), (edge(f, f) ; missing(f)), n = count : edge(f, _).
             edge("a", "b").
             .output out
             .limitsize out(n=3)
             .input nowhere
             """) == %{
               [2] => %{"out" => ["n"], "edge" => ["from", "to"], "missing" => :undeclared},
               [3] => %{"edge" => ["from", "to"]},
               [4] => %{"out" => ["n"]},
               [5] => %{"out" => ["n"]},
               [6] => %{"nowhere" => :undeclared}
             }
    end

    test "a component's statement resolves in its instances, shadowing a global" do
      assert declarations("""
             .decl decides(func: symbol, site: symbol)
             .decl edge(from: symbol, to: symbol)
             .comp Backward {
               .decl decides(func: symbol)
               .decl seed(func: symbol)
               decides(f) :- seed(f), edge(f, _).
             }
             .comp Walk : Backward {
               .init inner = Backward
               seed(f) :- inner.decides(f).
             }
             .init walk = Walk
             decides(f, f) :- walk.inner.seed(f), walk.decides(f).
             """) == %{
               [2, 2] => %{"decides" => ["func"], "seed" => ["func"], "edge" => ["from", "to"]},
               [3, 1] => %{"seed" => ["func"], "inner.decides" => ["func"]},
               [5] => %{
                 "decides" => ["func", "site"],
                 "walk.inner.seed" => ["func"],
                 "walk.decides" => ["func"]
               }
             }
    end

    test "a statement that means different relations in different instances is ambiguous" do
      assert %{[1, 0] => %{"found" => ["x"], "seed" => :ambiguous}} =
               declarations("""
               .decl seed(a: symbol, b: symbol)
               .comp Reads {
                 found(x) :- seed(x, _).
               }
               .comp One { .decl found(x: symbol) .decl seed(x: symbol, y: symbol) .init r = Reads }
               .comp Two { .decl found(x: symbol) .init r = Reads }
               .init one = One
               .init two = Two
               """)
    end

    # A walk written once, with the type of what it carries left to the
    # components that extend it: `reaches` is one relation's name in
    # the walk's rule, of another column type in each instance.
    @typed_walk """
    .comp Walk {
      .decl seed(func: symbol, target: Target)
      .decl reaches(func: symbol, target: Target)
      reaches(f, t) :- seed(f, t).
    }
    .comp ToName : Walk { .type Target = symbol }
    .comp ToNumber : Walk { .type Target = number }
    .init names = ToName
    .init numbers = ToNumber
    .decl start(func: symbol, name: symbol, at: number) mutable
    .input start
    names.seed(f, n) :- start(f, n, _).
    numbers.seed(f, k) :- start(f, _, k).
    .decl found(func: symbol, name: symbol, at: number)
    .output found
    found(f, n, k) :- names.reaches(f, n), numbers.reaches(f, k).
    """

    test "instances that differ in a type their component declares are one declaration" do
      assert %{[0, 2] => %{"seed" => ["func", "target"], "reaches" => ["func", "target"]}} =
               declarations(@typed_walk)
    end

    test "each such instance is checked and solved with its own type" do
      program = Parser.parse_string!(@typed_walk).program
      assert Herbrand.Check.diagnostics(program) == []

      assert Herbrand.Reference.solve(Herbrand.TestCheck.check!(program), %{
               "start" => [["f", "n", 3]]
             }) ==
               {:ok, %{"found" => [["f", "n", 3]]}}

      # A name where the instance's type is a number is refused there.
      mistyped =
        String.replace(
          @typed_walk,
          "numbers.seed(f, k) :- start(f, _, k).",
          "numbers.seed(f, n) :- start(f, n, _)."
        )

      assert [%{code: "H0414", message: message}] =
               Herbrand.Check.diagnostics(Parser.parse_string!(mistyped).program)

      assert message =~ "numbers.seed.target"
    end

    test "a component nothing instantiates resolves as one instance of its own" do
      assert declarations("""
             .decl edge(from: symbol, to: symbol)
             .comp Unused {
               .decl reaches(f: symbol, t: symbol, depth: number)
               reaches(f, t, 0) :- edge(f, t), elsewhere(t).
             }
             """) == %{
               [1, 1] => %{
                 "reaches" => ["f", "t", "depth"],
                 "edge" => ["from", "to"],
                 "elsewhere" => :undeclared
               }
             }
    end

    test "a unit that still includes another has no whole program to resolve in" do
      parsed = Parser.parse_string!(~s(.include "other.dl"\n), includes: :keep)

      assert_raise ArgumentError, ~r/still includes "other.dl"/, fn ->
        Program.declarations(parsed.program)
      end
    end
  end

  describe "instantiate/1" do
    @nested """
    .decl edge(from: symbol, to: symbol)
    .comp Walk {
      .type Hop = (from: symbol, to: symbol)
      .decl seed(node: symbol)
      .decl hop(h: Hop)
      .decl reaches(node: symbol, depth: min<number>)
      reaches(n, 0) :- seed(n).
      reaches(t, d + 1) :- reaches(f, d), edge(f, t), !blocked(t).
      hop((f, t)) :- reaches(f, _), n = count : edge(f, _), edge(f, t), n > 0.
    }
    .comp Runs {
      .init walk = Walk
      .decl blocked(node: symbol)
      walk.seed("main").
      .limitsize walk.reaches(n=10)
    }
    .decl blocked(node: symbol, why: symbol)
    .init runs = Runs
    .output runs.walk.reaches
    """

    defp instantiated(source), do: Program.instantiate(Parser.parse_string!(source).program)

    test "names every relation and type as the flat program does" do
      flat = instantiated(@nested)

      assert Enum.map(flat.relations, &{&1.name, &1.key, &1.id, &1.via}) == [
               {"edge", "edge", [0], []},
               {"blocked", "blocked", [3], []},
               {"runs.walk.seed", "runs.walk.seed", [1, 1], [[4], [2, 0]]},
               {"runs.walk.hop", "runs.walk.hop", [1, 2], [[4], [2, 0]]},
               {"runs.walk.reaches", "runs.walk.reaches", [1, 3], [[4], [2, 0]]},
               {"runs.blocked", "runs.blocked", [2, 1], [[4]]}
             ]

      assert [{%IR.TypeDecl{name: "runs.walk.Hop"}, %{id: [1, 0], via: [[4], [2, 0]]}}] =
               flat.types

      hop = Enum.find(flat.relations, &(&1.name == "runs.walk.hop"))
      assert [%IR.Field{type: {:named, "runs.walk.Hop"}}] = hop.fields
    end

    test "rewrites every reference of a rule, a negated one and a counted one included" do
      flat = instantiated(@nested)

      assert [{_seeded, _}, {recursive, %{id: [1, 5], via: [[4], [2, 0]]}}, {counted, _}] =
               flat.rules

      assert [%IR.Atom{relation: "runs.walk.reaches"}] = recursive.heads

      # Inside `runs`, `blocked` is the component's own, not the global.
      assert IR.body_references(recursive.body) == [
               positive: "runs.walk.reaches",
               positive: "edge",
               negative: "runs.blocked"
             ]

      assert IR.body_references(counted.body) == [
               positive: "runs.walk.reaches",
               aggregate: "edge",
               positive: "edge"
             ]
    end

    test "rewrites facts and directives, each with the instances it was made through" do
      flat = instantiated(@nested)

      assert [{%IR.Fact{relation: "runs.walk.seed"}, %{id: [2, 2], via: [[4]]}}] = flat.facts
      assert [{%IR.Limit{relation: "runs.walk.reaches", rows: 10}, %{via: [[4]]}}] = flat.limits
      assert [{%IR.Output{relation: "runs.walk.reaches"}, %{id: [5], via: []}}] = flat.outputs
      assert flat.inputs == []
    end

    test "leaves a relation declared twice and a reference to none for a checker" do
      flat = instantiated(".decl a(x: symbol)\n.decl A(y: symbol)\na(x) :- nowhere(x).\n")
      assert Enum.map(flat.relations, & &1.key) == ["a", "a"]
      assert [{%IR.Rule{body: [%IR.Atom{relation: "nowhere"}]}, %{id: [2]}}] = flat.rules
    end

    test "makes nothing of a component nothing instantiates" do
      flat =
        instantiated(".decl a(x: symbol)\n.comp Unused {\n.decl b(x: symbol)\nb(x) :- a(x).\n}\n")

      assert Enum.map(flat.relations, & &1.name) == ["a"]
      assert flat.rules == []
    end

    test "says which statement names an instance that is not there" do
      error =
        assert_raise Error, fn ->
          instantiated(".comp C {\n.decl r(x: symbol)\nr(x) :- gone.r(x).\n}\n.init c = C\n")
        end

      assert %Error{kind: :unresolved_instance, name: "gone.r", id: [0, 1]} = error

      error = assert_raise Error, fn -> instantiated(".decl r(x: symbol)\n.init c = Nope\n") end
      assert %Error{kind: :unknown_component, name: "Nope", id: [1]} = error
    end
  end

  describe "a program module" do
    defmodule Rules do
      use Herbrand.Rules

      input edge(from: symbol, to: symbol)
      relation reaches(from: symbol, to: symbol)
      output reaches

      rule reaches(f, t), do: edge(f, t)

      rule reaches(f, t) do
        reaches(f, m)
        edge(m, t)
      end
    end

    defmodule Reachability do
      use Herbrand.Program, entry: Herbrand.ProgramTest.Rules
    end

    defmodule Unhosted do
      use Herbrand.Program,
        entry: Herbrand.ProgramTest.Static,
        name: "static edges",
        interface: false
    end

    defmodule Static do
      use Herbrand.Rules

      input edge(from: symbol, to: symbol)
      relation out(from: symbol)
      output out

      rule out(f), do: edge(from: f, too: "end")
    end

    test "says what it declares, and is found as one" do
      assert Reachability.__herbrand_program__() == %{
               entry: Rules,
               name: "reachability",
               interface: true,
               complete: true,
               lints: []
             }

      assert Unhosted.__herbrand_program__() == %{
               entry: Static,
               name: "static edges",
               interface: false,
               complete: true,
               lints: []
             }

      assert Reachability.__info__(:attributes)[:herbrand_program] == [true]

      assert Program.program?(Reachability)
      refute Program.program?(Rules)
      refute Program.program?(Herbrand.ProgramTest.Nowhere)
    end

    test "links to its entry module's program, with its origins" do
      assert {:ok, %Herbrand.Link.Linked{entry: Rules} = linked} = Program.link(Reachability)
      assert linked.program == Herbrand.Link.link!(Rules)
      assert %{line: line} = Herbrand.Link.Origins.place(linked.origins, [0])
      assert is_integer(line)
    end

    test "checks clean, or says what is wrong and where" do
      assert Program.check(Reachability) == []

      assert [%Herbrand.Diagnostic{severity: :error, code: "H0102"} = diagnostic] =
               Program.check(Unhosted)

      assert diagnostic.message == "relation `edge` has no field `too`"
      assert diagnostic.help == "did you mean `to`?"
      assert %{module: Static, token: "too:", line: line} = diagnostic.span
      assert is_integer(line)
    end

    test "passes on whether an engine must be able to host it" do
      [{module, _}] =
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.StaticFixed do
          use Herbrand.Rules
          relation edge(from: symbol, to: symbol)
          fact edge("start", "end")
          relation out(from: symbol)
          output out
          rule out(f), do: edge(from: f, to: "end")
        end
        """)

      [{hosted, _}, {unhosted, _}] =
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.Hosted do
          use Herbrand.Program, entry: #{inspect(module)}
        end

        defmodule Herbrand.ProgramTest.NotHosted do
          use Herbrand.Program, entry: #{inspect(module)}, interface: false
        end
        """)

      # It reads nothing from outside, which an engine kept between solves hosts no program for.
      assert [%Herbrand.Diagnostic{code: "H1204"}] = Program.check(hosted)
      assert Program.check(unhosted) == []
    end

    test "is not any module" do
      assert_raise ArgumentError, ~r/Enum declares no program/, fn -> Program.check(Enum) end
      assert_raise ArgumentError, ~r/declares no program/, fn -> Program.link(Rules) end
    end

    test "names an entry module, and takes a string and a boolean" do
      compile = fn opts ->
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.Bad#{System.unique_integer([:positive])} do
          use Herbrand.Program#{opts}
        end
        """)
      end

      assert_raise CompileError, ~r/a program names its entry module/, fn -> compile.("") end

      assert_raise CompileError, ~r/`entry:` takes a module's name, not `"rules"`/, fn ->
        compile.(~s(, entry: "rules"))
      end

      assert_raise CompileError, ~r/`name:` takes a string/, fn ->
        compile.(", entry: Some.Rules, name: :atom")
      end
    end

    test "refuses an option it does not have, which would be left at its default" do
      compile = fn opts ->
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.Bad#{System.unique_integer([:positive])} do
          use Herbrand.Program, entry: Some.Rules, #{opts}
        end
        """)
      end

      assert_raise CompileError, ~r/not `closd:`/, fn -> compile.("closd: false") end

      assert_raise CompileError, ~r/not `interfce:`, `lint:`/, fn ->
        compile.("interfce: false, complete: false, lint: [Some.Lint]")
      end

      assert [{module, _}] = compile.(~s(name: "p", interface: false, complete: false, lints: []))
      assert %{complete: false, interface: false} = module.__herbrand_program__()
    end
  end

  describe "given/2" do
    defmodule Options do
      use Herbrand.Rules

      type where :: at(site: symbol, depth: number) | nowhere()
      type trail :: list(symbol)

      input edge(from: symbol, to: symbol)
      input skipped(name: symbol, where: where)
      input never(name: symbol)
      input walked(trail: trail)

      relation kept(from: symbol, to: symbol)
      output kept

      rule kept(a, b) do
        edge(a, b)
        not skipped(a, {:nowhere})
        not never(b)
      end

      relation site(site: symbol, depth: number)
      output site
      rule site(s, d), do: skipped(_, {:at, s, d})

      relation first(name: symbol)
      output first
      rule first(name), do: walked([name | _])
    end

    @edges %{"edge" => [["a", "b"], ["b", "c"]]}

    defp options, do: Herbrand.Link.link!(Options)

    test "the rows are the relation's, and the program reads no file for it" do
      rows = %{
        skipped: [["a", {:nowhere}], ["z", {:at, "s1", 2}]],
        never: [],
        walked: [[["x", "y"]], [[]]]
      }

      assert {:ok, given} = Program.given(options(), rows)

      assert Enum.map(Program.manifest!(given).inputs, & &1.name) == ["edge"]

      # As the program answers with the same rows read as inputs.
      inputs = Map.new(rows, fn {name, rows} -> {Atom.to_string(name), rows} end)

      assert {:ok, %{"kept" => [["b", "c"]], "site" => [["s1", 2]], "first" => [["x"]]}} =
               answer = Herbrand.Reference.solve(Herbrand.TestCheck.check!(given), @edges)

      assert answer ==
               Herbrand.Reference.solve(
                 Herbrand.TestCheck.check!(options()),
                 Map.merge(@edges, inputs)
               )
    end

    test "a relation given no rows holds none, and one not named stays an input" do
      {:ok, given} = Program.given(options(), %{"never" => [["c"]], "walked" => []})

      assert Enum.map(Program.manifest!(given).inputs, & &1.name) == ["edge", "skipped"]

      assert Herbrand.Reference.solve(
               Herbrand.TestCheck.check!(given),
               Map.put(@edges, "skipped", [])
             ) ==
               {:ok, %{"kept" => [["a", "b"]], "site" => [], "first" => []}}
    end

    test "other rows are another program's text" do
      text = fn rows ->
        {:ok, given} = Program.given(options(), rows)
        {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(given))

        prepared.text
      end

      assert text.(%{never: [["c"]]}) == text.(%{"never" => [["c"]]})
      assert text.(%{never: [["c"]]}) != text.(%{never: [["b"]]})
      assert text.(%{never: []}) != text.(%{})
    end

    test "what is no row of an input of the program is answered, saying which" do
      refused = fn rows ->
        assert {:error, {:bad_input, message}} = Program.given(options(), rows)
        message
      end

      assert refused.(%{nope: []}) =~
               "rows are given for `nope`, and the program declares no relation of that name"

      assert refused.(%{kept: []}) =~
               "rows are given for `kept`, which is no input of the program"

      assert refused.(%{never: [["a", "b"]]}) =~
               ~s|["a", "b"] is given as row 1 of the input `never`, and holds 2 values | <>
                 "where the relation has 1 column (`name`)"

      assert refused.(%{never: [[1]]}) =~
               "1 is given in column 1, `name`, of the input `never` (row 1: [1]), and is no " <>
                 "`symbol`: the column holds a string"

      assert refused.(%{skipped: [["a", {:att, "s", 1}]]}) =~
               ~s|{:att, "s", 1} is given in column 2, `where`, of the input `skipped`|

      assert refused.(%{skipped: [["a", {:at, "s", "deep"}]]}) =~
               ~s|"deep" is given in column 2, `where`, of the input `skipped`, as the | <>
                 "`depth` of an `at`"

      assert refused.(%{walked: [[["x" | "y"]]]}) =~ "of the input `walked`"
    end

    test "a row is refused in the words a solve refuses it in" do
      for rows <- [
            %{"never" => [["a", "b"]]},
            %{"never" => [[1]]},
            %{"never" => :rows},
            %{"skipped" => [["a", {:at, "s", "deep"}]]},
            %{"never" => [["c"]], "NEVER" => [["d"]]}
          ] do
        assert {:error, {:bad_input, message}} = Program.given(options(), rows)

        assert {:error, %Herbrand.Reference.Error{kind: :bad_input, message: ^message}} =
                 Herbrand.Reference.solve(Herbrand.TestCheck.check!(options()), rows)
      end
    end

    test "a value the checker would refuse as a constant is refused as a row" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.Held#{System.unique_integer([:positive])} do
          use Herbrand.Rules

          type restart :: one_of("permanent", "transient")
          type again :: subtype(restart)
          type few :: list(symbol, max: 2)

          input narrow(small: uint8, big: uint32, signed: int8)
          input spec(restart: again)
          input listed(few: few)

          relation out(small: uint8)
          output out
          rule out(s), do: narrow(s, _, _) and spec(_) and listed(_)
        end
        """)

      program = Herbrand.Link.link!(module)

      refused = fn rows ->
        assert {:error, {:bad_input, message}} = Program.given(program, rows)
        message
      end

      assert refused.(%{narrow: [[300, 0, 0]]}) =~
               "300 is given in column 1, `small`, of the input `narrow` (row 1: [300, 0, 0]), " <>
                 "and is outside the type: a `uint8` is a whole number from 0 to 255"

      assert refused.(%{narrow: [[0, -1, 0]]}) =~ "-1 is given in column 2, `big`"
      assert refused.(%{narrow: [[0, 0, 128]]}) =~ "128 is given in column 3, `signed`"

      assert refused.(%{spec: [["permanet"]]}) =~
               ~s|"permanet" is given in column 1, `restart`, of the input `spec` | <>
                 ~s|(row 1: ["permanet"]), and is no member of the closed type `restart`|

      assert refused.(%{listed: [[["a", "b", "c"]]]}) ==
               ~s|["a", "b", "c"] is given in `listed.few` (row 1), and holds a list of 3, | <>
                 "where `few` is a list of at most 2"

      assert refused.(%{"spec" => [["permanent"]], "SPEC" => [["transient"]]}) =~
               "which are one relation"

      assert refused.(%{spec: "permanent"}) =~ "the rows given for `spec` are no list"

      # What is within each is given as before.
      {:ok, given} =
        Program.given(program, %{
          narrow: [[255, 4_294_967_295, -128]],
          spec: [["transient"]],
          listed: [[["a", "b"]], [[]]]
        })

      assert Herbrand.Reference.solve(Herbrand.TestCheck.check!(given), %{}) ==
               {:ok, %{"out" => [[255]]}}
    end

    test "an infinity and the NaN are rows of an input, and no fact holds one" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.GivenInfinity#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          input measured(wide: f64)
          relation out(wide: f64)
          output out
          rule out(w), do: measured(w)
        end
        """)

      program = Herbrand.Link.link!(module)

      assert {:ok, %{"out" => [[:infinity]]}} =
               Herbrand.solve(program, %{"measured" => [[:infinity]]})

      assert {:error, {:bad_input, message}} = Program.given(program, %{measured: [[:nan]]})

      assert message ==
               ":nan is given in `measured.wide` (row 1), and is written into the program as " <>
                 "a fact, which holds a float a rule can write: an infinity and the NaN are " <>
                 "given to a solve's inputs"
    end

    property "a float given is the constant a rule would write for it: no exponent, the same float" do
      [{module, _binary}] =
        Code.compile_string("""
        defmodule Herbrand.ProgramTest.GivenFloats#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          input measured(wide: f64, narrow: f32)
          relation out(wide: f64)
          output out
          rule out(w), do: measured(w, _)
        end
        """)

      program = Herbrand.Link.link!(module)

      check all(
              # Every magnitude: Erlang's short form of a large or a small
              # float holds an exponent.
              mantissa <- StreamData.float(min: -10.0, max: 10.0),
              exponent <- StreamData.integer(-300..300),
              max_runs: Herbrand.Test.Property.runs(200)
            ) do
        float = mantissa * :math.pow(10, exponent)
        {:ok, given} = Program.given(program, %{measured: [[float, 1.5]]})

        assert [%IR.Fact{args: [%IR.Float{text: text}, %IR.Float{text: "1.5"}]}] =
                 for(%IR.Fact{relation: "measured"} = fact <- given.statements, do: fact)

        assert text =~ ~r/\A-?[0-9]+\.[0-9]+\z/
        assert Herbrand.Reference.Value.float_of_decimal(text, :f64) == {:ok, float}

        # And the text an engine is given spells that program.
        {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.TestCheck.check!(given))
        text = IO.iodata_to_binary(prepared.text)
        assert Parser.parse_string!(text).program.statements != []
        refute text =~ ~r/[0-9]e[-+]?[0-9]/
      end
    end
  end
end
