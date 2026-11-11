defmodule Herbrand.Dl.ParserTest do
  use ExUnit.Case, async: true

  alias Herbrand.Dl.ParseError
  alias Herbrand.Dl.Parser
  alias Herbrand.IR

  defp statements(source), do: Parser.parse_string!(source).program.statements

  defp statement(source) do
    assert [statement] = statements(source)
    statement
  end

  defp body(source) do
    assert %IR.Rule{body: body} = statement("h(x) :- " <> source <> ".")
    body
  end

  defp error(source, opts \\ []) do
    assert {:error, %ParseError{} = error} = Parser.parse_string(source, opts)
    error
  end

  defp var(name), do: %IR.Var{name: name}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}
  defp p(name), do: atom(name, [var("x")])

  describe "declarations" do
    test "a relation has named, typed columns and an input mode" do
      assert statement(".decl edge(from: symbol, to: number, at: int64) mutable") ==
               %IR.Relation{
                 name: "edge",
                 mode: :mutable,
                 fields: [
                   %IR.Field{name: "from", type: :symbol},
                   %IR.Field{name: "to", type: :int32},
                   %IR.Field{name: "at", type: :int64}
                 ]
               }

      assert %IR.Relation{mode: nil, fields: []} = statement(".decl flag()")
      assert %IR.Relation{mode: :static} = statement(".decl r(x: symbol) static")
      assert %IR.Relation{mode: :append} = statement(".decl r(x: symbol) append")
    end

    test "aliases of a primitive type are one type" do
      assert statement(".decl r(a: number, b: string, c: float, d: unsigned)") ==
               statement(".decl r(a: int32, b: symbol, c: f32, d: uint32)")
    end

    test "a lattice column keeps the least or greatest value of its type" do
      assert %IR.Relation{fields: [_, %IR.Field{type: {:min, :int32}}]} =
               statement(".decl dist(to: symbol, d: min<number>)")

      assert %IR.Relation{fields: [%IR.Field{type: {:max, {:named, "Score"}}}]} =
               statement(".decl best(s: max<Score>)")
    end

    test "a column named for a lattice or a mode is still a column" do
      assert %IR.Relation{fields: [%IR.Field{name: "type", type: {:named, "min_depth"}}]} =
               statement(".decl r(type: min_depth)")
    end

    test "a tuple type has named fields, and may nest and be written in place" do
      assert statement(".type Reach = (tag: symbol, at: ShapedField)") ==
               %IR.TypeDecl{
                 name: "Reach",
                 kind: :alias,
                 type: {:tuple, [{"tag", :symbol}, {"at", {:named, "ShapedField"}}]}
               }

      assert %IR.Relation{fields: [%IR.Field{type: {:tuple, [{"a", :symbol}, {"b", :int32}]}}]} =
               statement(".decl r(pair: (a: symbol, b: number))")
    end

    test "a type may be used before it is declared" do
      assert [
               %IR.Relation{fields: [%IR.Field{type: {:named, "Later"}}]},
               %IR.TypeDecl{name: "Later"}
             ] =
               statements(".decl r(x: Later)\n.type Later = (a: symbol)")
    end

    test "a subtype is distinct from an alias" do
      assert %IR.TypeDecl{kind: :subtype, type: :symbol} = statement(".type FuncId <: symbol")
      assert %IR.TypeDecl{kind: :alias, type: :symbol} = statement(".type FuncId = symbol")
    end

    test "a declaration is not continued by the directive on the next line" do
      assert [%IR.TypeDecl{type: :symbol}, %IR.Relation{name: "r"}] =
               statements(".type T = symbol\n.decl r(x: T)")
    end
  end

  describe "directives" do
    test "an input takes no parameters or some" do
      assert statement(".input edge") == %IR.Input{relation: "edge", params: []}
      assert statement(".input edge()") == %IR.Input{relation: "edge", params: []}

      assert statement(~s|.input edge(IO="file", filename="e.csv")|) ==
               %IR.Input{relation: "edge", params: [{"IO", "file"}, {"filename", "e.csv"}]}
    end

    test "an output may name a file other than its relation's" do
      assert statement(~s|.output staged_process_call(filename="process_call.facts")|) ==
               %IR.Output{
                 relation: "staged_process_call",
                 params: [{"filename", "process_call.facts"}]
               }

      assert statement(".output walk.reaches") == %IR.Output{relation: "walk.reaches", params: []}
    end

    test "a size limit holds a relation to a number of rows" do
      assert statement(".limitsize var_points_to(n=100000)") ==
               %IR.Limit{relation: "var_points_to", rows: 100_000}

      assert %ParseError{message: message} = error(".limitsize r(n=-1)")
      assert message =~ "not negative"
    end

    test "directives FlowLog has and Herbrand does not read are refused by name" do
      for source <- [
            ".printsize r",
            "h(x) :- p(x).\n.plan (1)",
            ".extern fn f(x: number) -> number",
            ".decl r(x: symbol) overridable",
            ".comp C<T> { }",
            ".comp C : A, B { }",
            ".comp C { .comp D { } }",
            ".comp C { .override r }",
            ".init c = C<symbol>"
          ] do
        assert %ParseError{message: message} = error(source)
        assert message =~ "Herbrand does not read", source
      end

      assert %ParseError{message: "unknown directive `.functor`"} = error(".functor f(x: number)")
    end
  end

  describe "facts" do
    test "a fact holds constants, negative numbers and tuples included" do
      assert statement(~s|limit("a", -3, ("deep", ("", 1))).|) ==
               %IR.Fact{
                 relation: "limit",
                 args: [
                   %IR.Str{value: "a"},
                   %IR.Int{value: -3},
                   %IR.Tuple{
                     elements: [
                       %IR.Str{value: "deep"},
                       %IR.Tuple{elements: [%IR.Str{value: ""}, %IR.Int{value: 1}]}
                     ]
                   }
                 ]
               }
    end

    test "a fact may target an instance's relation, and may have no columns" do
      assert statement("teardown_reach.limit(3).") ==
               %IR.Fact{relation: "teardown_reach.limit", args: [%IR.Int{value: 3}]}

      assert statement("flag().") == %IR.Fact{relation: "flag", args: []}
    end

    test "a fact followed by a directive ends at its own dot" do
      assert [%IR.Fact{}, %IR.Relation{}] = statements("p(1).\n.decl q(x: number)")
      assert [%IR.Fact{}, %IR.Fact{}] = statements("p(1).q(2).")
    end

    test "constants are their values however they are spelled" do
      assert statement("p(0x1F, +7, 1.5, -0.25, True, False).") ==
               %IR.Fact{
                 relation: "p",
                 args: [
                   %IR.Int{value: 31},
                   %IR.Int{value: 7},
                   %IR.Float{text: "1.5"},
                   %IR.Float{text: "-0.25"},
                   %IR.Bool{value: true},
                   %IR.Bool{value: false}
                 ]
               }
    end
  end

  describe "strings" do
    test "a string may hold what would otherwise end or open something" do
      text = ~S|p("a;b :- c {d} #e %f // g . (h").|
      assert %IR.Fact{args: [%IR.Str{value: "a;b :- c {d} #e %f // g . (h"}]} = statement(text)
    end

    test "escapes are Rust's" do
      assert %IR.Fact{args: [%IR.Str{value: value}]} =
               statement(~S|p("q\"b\\s\n\t\r\0\x41\u{e9}\u{1F600}'").|)

      assert value == "q\"b\\s\n\t\r\0Aé😀'"
    end

    test "UTF-8 is kept, and a later column is still counted in characters" do
      assert %ParseError{line: 1, column: 14} = error(~S|p("é→", "é") x|)
      assert %ParseError{line: 1, column: 6} = error(~S|p("é→\q").|)
    end

    test "a raw string holds its text as written" do
      assert %IR.Fact{args: [%IR.Str{value: ~S|\d+\.\d+|}, %IR.Str{value: ~S|a "quoted" b|}]} =
               statement(~S|p(r"\d+\.\d+", r#"a "quoted" b"#).|)
    end

    test "a variable named r is not the start of a raw string" do
      assert [%IR.Compare{left: %IR.Var{name: "r"}}] = body("r = x")
    end

    test "an unknown escape and an unclosed string are errors where they are" do
      assert %ParseError{line: 2, column: 5, message: message} = error("p(1).\np(\"a\\qb\").")
      assert message =~ "unknown escape `\\q`"

      assert %ParseError{line: 1, column: 3, message: "this string is never closed"} =
               error(~S|p("abc).|)
    end
  end

  describe "rules" do
    test "a rule has a head and a conjunction of literals" do
      assert statement("path(x, z) :- edge(x, y), path(y, z).") ==
               %IR.Rule{
                 heads: [atom("path", [var("x"), var("z")])],
                 body: [atom("edge", [var("x"), var("y")]), atom("path", [var("y"), var("z")])]
               }
    end

    test "several heads share one body" do
      assert %IR.Rule{heads: [%IR.Atom{relation: "a"}, %IR.Atom{relation: "inst.b"}], body: [_]} =
               statement("a(x), inst.b(x, 1) :- p(x).")
    end

    test "a head may hold expressions and nested tuples" do
      assert %IR.Rule{heads: [%IR.Atom{args: [name, depth, reach]}]} =
               statement(
                 ~S|h(cat("f:", cat(m, to_string(n))), d + 1, ("deep", (a, "", _x))) :- p(m, n, d, a, _x).|
               )

      assert name == %IR.Call{
               name: "cat",
               args: [
                 %IR.Str{value: "f:"},
                 %IR.Call{
                   name: "cat",
                   args: [var("m"), %IR.Call{name: "to_string", args: [var("n")]}]
                 }
               ]
             }

      assert depth == %IR.BinOp{op: :add, left: var("d"), right: %IR.Int{value: 1}}

      assert reach == %IR.Tuple{
               elements: [
                 %IR.Str{value: "deep"},
                 %IR.Tuple{elements: [var("a"), %IR.Str{value: ""}, var("_x")]}
               ]
             }
    end

    test "body atoms take variables, constants and wildcards" do
      assert body(~S|edge(x, _, "lit", -1)|) ==
               [
                 atom("edge", [
                   var("x"),
                   %IR.Wildcard{},
                   %IR.Str{value: "lit"},
                   %IR.Int{value: -1}
                 ])
               ]

      assert %ParseError{message: message} = error("h(x) :- p(x + 1).")
      assert message =~ "bind an expression first"
    end

    test "variables may be named for directives and types, or carry a `?`" do
      assert body("p(try, type, decl, number, ?x)") ==
               [atom("p", Enum.map(~w[try type decl number ?x], &var/1))]
    end

    test "a keyword is not a variable" do
      assert %ParseError{message: "`count` is a keyword, not a variable"} =
               error("h(x) :- x = count.")

      assert %ParseError{message: message} = error("h(x) :- mutable(x).")
      assert message =~ "`mutable` is not a name"
      assert %ParseError{message: message} = error("h(x) :- !inst.count(x).")
      assert message =~ "`count` is not a name"
    end

    test "negation applies to an atom, an instance's atom or a string constraint" do
      assert body(
               ~S|!p(x), !(p(x)), !inst.walk.reaches(x, _), !match("a.*", x), !contains("a", x)|
             ) ==
               [
                 %IR.Not{literal: p("p")},
                 %IR.Not{literal: p("p")},
                 %IR.Not{literal: atom("inst.walk.reaches", [var("x"), %IR.Wildcard{}])},
                 %IR.Not{
                   literal: %IR.StringConstraint{
                     op: :match,
                     left: %IR.Str{value: "a.*"},
                     right: var("x")
                   }
                 },
                 %IR.Not{
                   literal: %IR.StringConstraint{
                     op: :contains,
                     left: %IR.Str{value: "a"},
                     right: var("x")
                   }
                 }
               ]
    end

    test "a string constraint is not an atom, and a relation of another arity is" do
      assert body(~S|match("a", x), contains(cat("a", y), x), contains(x)|) == [
               %IR.StringConstraint{op: :match, left: %IR.Str{value: "a"}, right: var("x")},
               %IR.StringConstraint{
                 op: :contains,
                 left: %IR.Call{name: "cat", args: [%IR.Str{value: "a"}, var("y")]},
                 right: var("x")
               },
               atom("contains", [var("x")])
             ]
    end

    test "a group of conditions cannot be negated" do
      assert %ParseError{message: message} = error("h(x) :- !(p(x), q(x)).")
      assert message =~ "expected `)` to close the negated atom"
    end

    test "comparisons compare expressions, and `=` binds" do
      assert body(~S|x = y + 1, a != "s", n < m, n <= m, n > m, n >= 2 * m|) == [
               %IR.Compare{
                 op: :eq,
                 left: var("x"),
                 right: %IR.BinOp{op: :add, left: var("y"), right: %IR.Int{value: 1}}
               },
               %IR.Compare{op: :ne, left: var("a"), right: %IR.Str{value: "s"}},
               %IR.Compare{op: :lt, left: var("n"), right: var("m")},
               %IR.Compare{op: :le, left: var("n"), right: var("m")},
               %IR.Compare{op: :gt, left: var("n"), right: var("m")},
               %IR.Compare{
                 op: :ge,
                 left: var("n"),
                 right: %IR.BinOp{op: :mul, left: %IR.Int{value: 2}, right: var("m")}
               }
             ]
    end

    test "a tuple is taken apart through `=`, on either side" do
      pattern = %IR.Tuple{
        elements: [var("a"), %IR.Wildcard{}, %IR.Tuple{elements: [var("b"), var("c")]}]
      }

      assert body("(a, _, (b, c)) = t, t = (a, _, (b, c))") == [
               %IR.Compare{op: :eq, left: pattern, right: var("t")},
               %IR.Compare{op: :eq, left: var("t"), right: pattern}
             ]
    end

    test "a one-component tuple is not a grouped value" do
      assert body("t = (a,), u = (a)") == [
               %IR.Compare{op: :eq, left: var("t"), right: %IR.Tuple{elements: [var("a")]}},
               %IR.Compare{op: :eq, left: var("u"), right: var("a")}
             ]

      assert %ParseError{message: message} = error("h(x) :- x = (_).")
      assert message =~ "`(_)` is not a value"
    end
  end

  describe "arithmetic" do
    defp op(op, left, right), do: %IR.BinOp{op: op, left: left, right: right}

    defp value(source) do
      assert [%IR.Compare{op: :eq, left: %IR.Var{name: "v"}, right: value}] =
               body("v = " <> source)

      value
    end

    test "tighter operators group first, and equals from the left" do
      [a, b, c, d] = Enum.map(~w[a b c d], &var/1)
      assert value("a + b * c") == op(:add, a, op(:mul, b, c))
      assert value("a * b + c") == op(:add, op(:mul, a, b), c)
      assert value("a - b - c") == op(:sub, op(:sub, a, b), c)

      assert value("a - b + c * d / a % b") ==
               op(:add, op(:sub, a, b), op(:mod, op(:div, op(:mul, c, d), a), b))

      assert value("a bor b band c bshl d + a") ==
               op(:bor, a, op(:band, b, op(:bshl, c, op(:add, d, a))))

      assert value("a bxor b bshr c bshru d") == op(:bxor, a, op(:bshru, op(:bshr, b, c), d))
    end

    test "powers group from the right" do
      [a, b, c] = Enum.map(~w[a b c], &var/1)
      assert value("a ^ b ^ c") == op(:pow, a, op(:pow, b, c))
      assert value("a * b ^ c") == op(:mul, a, op(:pow, b, c))
    end

    test "parentheses override, and redundant ones leave no trace" do
      [a, b, c] = Enum.map(~w[a b c], &var/1)
      assert value("(a + b) * c") == op(:mul, op(:add, a, b), c)
      assert value("a - (b - c)") == op(:sub, a, op(:sub, b, c))
      assert value("((a) + (b * c))") == value("a + b * c")
    end

    test "a sign belongs to the number it touches and is an operator otherwise" do
      a = var("a")
      assert value("a - 1") == op(:sub, a, %IR.Int{value: 1})
      assert value("a -1") == op(:sub, a, %IR.Int{value: 1})
      assert value("a - -1") == op(:sub, a, %IR.Int{value: -1})
      assert value("-1 + a") == op(:add, %IR.Int{value: -1}, a)
      assert %ParseError{message: "expected a value"} = error("h(x) :- x = - 1.")
    end

    test "a word that starts like an operator is a variable" do
      assert %ParseError{} = error("h(x) :- x = a bandy b.")
      assert value("bandy") == var("bandy")
    end

    test "a cast names its type" do
      assert value("as(a, FuncId)") == %IR.Cast{expr: var("a"), type: {:named, "FuncId"}}

      assert value("as((a + 1), int64)") == %IR.Cast{
               expr: op(:add, var("a"), %IR.Int{value: 1}),
               type: :int64
             }
    end

    test "a wildcard, a comparison and a disjunction are not values" do
      assert %ParseError{message: message} = error("h(x) :- x = _ + 1.")
      assert message =~ "not a value"

      assert %ParseError{message: "a comparison is not a value"} =
               error("h(x) :- x = (a < b, c).")

      assert %ParseError{message: "a value cannot hold `;`"} = error("h(x) :- x = (a ; b).")
      assert %ParseError{message: "a function's name has no dots"} = error("h(x) :- x = a.f(1).")
    end
  end

  describe "disjunction" do
    test "`,` binds tighter than `;`" do
      assert body("p(x), (q(x), r(x) ; s(x)), t(x)") == [
               p("p"),
               %IR.Or{alternatives: [[p("q"), p("r")], [p("s")]]},
               p("t")
             ]
    end

    test "groups nest and span lines" do
      source = """
      p(x),
        ( q(x)
        ; r(x),
          ( s(x) ; !t(x), x != 1 )
        ; u(x) )
      """

      assert body(source) == [
               p("p"),
               %IR.Or{
                 alternatives: [
                   [p("q")],
                   [
                     p("r"),
                     %IR.Or{
                       alternatives: [
                         [p("s")],
                         [
                           %IR.Not{literal: p("t")},
                           %IR.Compare{op: :ne, left: var("x"), right: %IR.Int{value: 1}}
                         ]
                       ]
                     }
                   ],
                   [p("u")]
                 ]
               }
             ]
    end

    test "a body of alternatives is one disjunction, with or without parentheses" do
      assert body("p(x) ; q(x), r(x)") == [%IR.Or{alternatives: [[p("p")], [p("q"), p("r")]]}]
      assert body("p(x) ; q(x), r(x)") == body("(p(x) ; q(x), r(x))")
    end

    test "a parenthesized conjunction is the conjunction" do
      assert body("p(x), (q(x), (r(x))), s(x)") == body("p(x), q(x), r(x), s(x)")
    end

    test "a group may open with a comparison of grouped or called values" do
      assert body("(strlen(a) < strlen(b) ; strlen(a) = strlen(b), a < b)") == [
               %IR.Or{
                 alternatives: [
                   [
                     %IR.Compare{
                       op: :lt,
                       left: %IR.Call{name: "strlen", args: [var("a")]},
                       right: %IR.Call{name: "strlen", args: [var("b")]}
                     }
                   ],
                   [
                     %IR.Compare{
                       op: :eq,
                       left: %IR.Call{name: "strlen", args: [var("a")]},
                       right: %IR.Call{name: "strlen", args: [var("b")]}
                     },
                     %IR.Compare{op: :lt, left: var("a"), right: var("b")}
                   ]
                 ]
               }
             ]

      assert [%IR.Compare{op: :gt, left: %IR.BinOp{op: :add}}] = body("(a + 1) > b")
    end

    test "a group of conditions holds conditions only" do
      assert %ParseError{message: message} = error("h(x) :- (p(x), y).")
      assert message =~ "expected a condition"
      assert %ParseError{message: "`_` is not a condition"} = error("h(x) :- (p(x), _).")
      assert %ParseError{message: message} = error("h(x) :- (p(x), q(x),).")
      assert message =~ "cannot end in a comma"
    end
  end

  describe "aggregates" do
    test "a count binds a variable" do
      assert body("n = count : edge(x, _)") == [
               %IR.Compare{
                 op: :eq,
                 left: var("n"),
                 right: %IR.Aggregate{
                   op: :count,
                   target: nil,
                   body: [atom("edge", [var("x"), %IR.Wildcard{}])]
                 }
               }
             ]
    end

    test "a count is compared in place, and the body goes on after it" do
      assert body("count : inst.handler(m, h) = 1, p(x)") == [
               %IR.Compare{
                 op: :eq,
                 left: %IR.Aggregate{
                   op: :count,
                   target: nil,
                   body: [atom("inst.handler", [var("m"), var("h")])]
                 },
                 right: %IR.Int{value: 1}
               },
               p("p")
             ]
    end

    test "other aggregates take a target, and a body may be braced" do
      assert [%IR.Compare{right: %IR.Aggregate{op: :sum, target: target, body: literals}}] =
               body(~S|s = sum w * 2 : { emp(_, d, w), w > 0, !match("x", d) }|)

      assert target == %IR.BinOp{op: :mul, left: var("w"), right: %IR.Int{value: 2}}

      assert literals == [
               atom("emp", [%IR.Wildcard{}, var("d"), var("w")]),
               %IR.Compare{op: :gt, left: var("w"), right: %IR.Int{value: 0}},
               %IR.Not{
                 literal: %IR.StringConstraint{
                   op: :match,
                   left: %IR.Str{value: "x"},
                   right: var("d")
                 }
               }
             ]

      for op <- ~w[min max mean] do
        assert [%IR.Compare{right: %IR.Aggregate{op: found}}] = body("s = #{op} w : emp(w)")
        assert Atom.to_string(found) == op
      end
    end

    test "`min` and `max` of two values or more are calls, and of one value before a `:` aggregates" do
      assert [%IR.Compare{right: call}] = body("m = min(x, max(y, 3, z + 1))")

      assert call == %IR.Call{
               name: "min",
               args: [
                 var("x"),
                 %IR.Call{
                   name: "max",
                   args: [
                     var("y"),
                     %IR.Int{value: 3},
                     %IR.BinOp{op: :add, left: var("z"), right: %IR.Int{value: 1}}
                   ]
                 }
               ]
             }

      # One value before a `:` is an aggregate's target, in parentheses or not.
      for source <- ["m = min (w) : emp(w)", "m = max (w + 1) : { emp(w), w > 0 }"] do
        assert [%IR.Compare{right: %IR.Aggregate{}}] = body(source)
      end

      # The two side by side, and a call that holds an aggregate with a
      # comma of its own.
      assert [%IR.Compare{right: %IR.Call{name: "max", args: [%IR.Aggregate{op: :count}, _]}}] =
               body("m = max(count : { emp(w), w > 0 }, 1)")

      assert %ParseError{} = error("h(m) :- p(x), m = min(x).")
    end

    test "a call of `min` or `max` is written as it is read" do
      source = """
      .decl p(x: number, y: number)
      .decl h(m: number)

      h(min(x, y) + max(x, y, 3)) :-
        p(x, y),
        to_float(ftoi(to_float(x))) = to_float(y).
      """

      assert Herbrand.FlowLog.Emit.emit(Parser.parse_string!(source).program) == source
    end

    test "an aggregate's body cannot negate an atom" do
      assert %ParseError{message: message} = error("h(n) :- n = count : { p(x), !q(x) }.")
      assert message =~ "cannot negate an atom"
    end
  end

  describe "components" do
    test "a component holds statements, and may inherit one component" do
      source = """
      .comp Reach {
        .decl seed(f: symbol)
        .decl reaches(f: symbol, g: symbol)
        reaches(f, f) :- seed(f).
      }
      .comp ReachCut : Reach {
        .decl cut(f: symbol)
        .init walk = Reach
        walk.seed(f) :- seed(f), !cut(f).
        .limitsize reaches(n=10)
        reaches(f, g) :- walk.reaches(f, g).
      }
      .init runs = ReachCut
      runs.seed("m:f/0").
      out(g) :- runs.walk.reaches(_, g).
      """

      assert [
               %IR.Component{
                 name: "Reach",
                 parent: nil,
                 body: [%IR.Relation{}, %IR.Relation{}, %IR.Rule{}]
               },
               %IR.Component{name: "ReachCut", parent: "Reach", body: members},
               %IR.Init{name: "runs", component: "ReachCut"},
               %IR.Fact{relation: "runs.seed"},
               %IR.Rule{body: [%IR.Atom{relation: "runs.walk.reaches"}]}
             ] = statements(source)

      assert [
               %IR.Relation{name: "cut"},
               %IR.Init{name: "walk", component: "Reach"},
               %IR.Rule{heads: [%IR.Atom{relation: "walk.seed"}]},
               %IR.Limit{relation: "reaches", rows: 10},
               %IR.Rule{}
             ] = members
    end

    test "a relation of a component may share a global's name with another arity" do
      assert [
               %IR.Relation{name: "sends", fields: [_, _]},
               %IR.Component{body: [%IR.Relation{name: "sends", fields: [_]}]}
             ] =
               statements(
                 ".decl sends(a: symbol, b: symbol)\n.comp C {\n  .decl sends(a: symbol)\n}"
               )
    end

    test "a component that is never closed, or that includes, is an error" do
      assert %ParseError{message: "the component's `{` is never closed"} =
               error(".comp C {\n.decl r(x: symbol)")

      assert %ParseError{message: message} = error(~s|.comp C {\n.include "a.dl"\n}|)
      assert message =~ "inside a component"
    end
  end

  describe "comments and layout" do
    test "comments may trail a line and sit between a body's literals" do
      commented = """
      // A header.

      h(x) :- // why
        p(x), // first
        // between
        ( q(x) # hash comments too
        ; r(x) ),
        s(x). // done
      """

      assert statements(commented) == statements("h(x) :- p(x), (q(x) ; r(x)), s(x).")
    end

    test "programs that differ in layout and comments are equal" do
      one = ".decl p(x:symbol)mutable\n.input p\nh(x):-p(x),!q(x,_).q(\"a\",1)."

      two = """
      // Declared here.
      .decl p(x: symbol) mutable
      .input p

      h(x) :-
        p(x),
        !q(x, _).

      q("a", 1).
      """

      assert Parser.parse_string!(one).program == Parser.parse_string!(two).program
    end

    test "the comment lines directly above a statement are its doc" do
      source = """
      // Not a doc: a blank line follows.

      // First line.
      //
      //   indented, and # kept
      .decl p(x: symbol) // trailing, dropped
      .comp C {
        // A member's doc.
        .decl q(x: symbol)
      }
      p("a").
      """

      parsed = Parser.parse_string!(source)

      assert parsed.docs == %{
               [0] => "First line.\n\n  indented, and # kept",
               [1, 0] => "A member's doc."
             }
    end
  end

  describe "spans" do
    test "every statement, head and body literal has a span, by its path" do
      source = """
      .decl p(x: symbol)
      .comp C {
        .decl q(x: symbol)
        q(x) :- p(x).
      }
      a(x), b(x) :-
        p(x),
        ( !q(x) ; x = "é", r(x) ).
      """

      parsed = Parser.parse_string!(source, file: "/src/program.dl")
      at = fn id -> {parsed.spans[id].line, parsed.spans[id].column} end

      assert at.([0]) == {1, 1}
      assert at.([1]) == {2, 1}
      assert at.([1, 0]) == {3, 3}
      assert at.([1, 1]) == {4, 3}
      assert at.([1, 1, {:head, 0}]) == {4, 3}
      assert at.([1, 1, {:body, 0}]) == {4, 11}
      assert at.([2, {:head, 1}]) == {6, 7}
      assert at.([2, {:body, 0}]) == {7, 3}
      assert at.([2, {:body, 1}]) == {8, 5}
      assert at.([2, {:body, 1}, {:alt, 0}, {:body, 0}]) == {8, 5}
      assert at.([2, {:body, 1}, {:alt, 1}, {:body, 0}]) == {8, 13}
      assert at.([2, {:body, 1}, {:alt, 1}, {:body, 1}]) == {8, 22}
      assert Enum.all?(parsed.spans, fn {_id, span} -> span.file == "/src/program.dl" end)
      assert map_size(parsed.spans) == 14
    end
  end

  describe "includes" do
    @describetag :tmp_dir

    defp write(dir, name, content) do
      path = Path.join(dir, name)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, content)
      path
    end

    test "an included file's statements take the directive's place", %{tmp_dir: dir} do
      write(dir, "lib/decls.dl", ".decl p(x: symbol)\n.include \"more/deep.dl\"\n")
      write(dir, "lib/more/deep.dl", ".decl deep(x: symbol)\n")
      write(dir, "lib/rules.dl", "h(x) :- p(x), late(x).\n")

      root =
        write(dir, "analyses/main.dl", """
        .decl h(x: symbol)
        .include "../lib/decls.dl"
        .output h
        .include "../lib/rules.dl"
        .decl late(x: symbol)
        """)

      parsed = Parser.parse_file!(root)

      assert [
               %IR.Relation{name: "h"},
               %IR.Relation{name: "p"},
               %IR.Relation{name: "deep"},
               %IR.Output{},
               %IR.Rule{},
               %IR.Relation{name: "late"}
             ] = parsed.program.statements

      assert Enum.map(parsed.files, &Path.relative_to(&1, dir)) ==
               ~w[analyses/main.dl lib/decls.dl lib/more/deep.dl lib/rules.dl]

      assert parsed.spans[[2]] == %IR.Span{
               file: Path.join(dir, "lib/more/deep.dl"),
               line: 1,
               column: 1
             }
    end

    test "a file reached twice, by any spelling, is read once", %{tmp_dir: dir} do
      write(dir, "base.dl", ".decl p(x: symbol)\n")
      write(dir, "a.dl", ".include \"base.dl\"\n.decl a(x: symbol)\n")
      write(dir, "sub/b.dl", ".include \"../base.dl\"\n.decl b(x: symbol)\n")

      root =
        write(
          dir,
          "main.dl",
          ".include \"a.dl\"\n.include \"sub/b.dl\"\n.include \"./sub/../base.dl\"\n"
        )

      assert [%IR.Relation{name: "p"}, %IR.Relation{name: "a"}, %IR.Relation{name: "b"}] =
               Parser.parse_file!(root).program.statements
    end

    test "an include in a comment or a string includes nothing", %{tmp_dir: dir} do
      root =
        write(
          dir,
          "main.dl",
          "// .include \"gone.dl\"\n#include \"gone.dl\"\np(\".include \\\"gone.dl\\\"\").\n"
        )

      assert [%IR.Fact{}] = Parser.parse_file!(root).program.statements
    end

    test "a circular include is an error at the directive that closes the circle", %{tmp_dir: dir} do
      root = write(dir, "main.dl", ".include \"a.dl\"\n")
      a = write(dir, "a.dl", "\n  .include \"main.dl\"\n")

      assert {:error, %ParseError{file: ^a, line: 2, column: 3, message: message}} =
               Parser.parse_file(root)

      assert message =~ "main.dl includes a.dl includes main.dl"
    end

    test "an error names the file it is in, and a missing file the include", %{tmp_dir: dir} do
      root = write(dir, "main.dl", ".decl p(x: symbol)\n.include \"bad.dl\"\n")
      bad = write(dir, "bad.dl", "p(x) :- .\n")

      assert {:error, %ParseError{file: ^bad, line: 1, column: 9} = error} =
               Parser.parse_file(root)

      assert Exception.message(error) == "#{bad}:1:9: expected a value"

      File.rm!(bad)

      assert {:error, %ParseError{file: ^root, line: 2, column: 1, message: message}} =
               Parser.parse_file(root)

      assert message =~ "cannot read the included file"

      assert {:error, %ParseError{message: message}} =
               Parser.parse_file(Path.join(dir, "none.dl"))

      assert message =~ "cannot read the program"
    end
  end

  describe "errors" do
    test "an error says where and what" do
      assert %ParseError{file: file, line: 2, column: 9, message: message} =
               error(".decl p(x: symbol)\nh(x) :- , p(x).", file: "rules.dl")

      assert file == Path.expand("rules.dl")
      assert message == "expected a value"
    end

    test "a statement must be a declaration, a directive, a rule or a fact" do
      assert %ParseError{line: 1, column: 1} = error("42.")
      assert %ParseError{message: message} = error("a(x), b(x).")
      assert message =~ "a fact has one head"
      assert %ParseError{message: message} = error("a(x) b(x).")
      assert message =~ "expected `.` to end a fact"
      assert %ParseError{message: message} = error("h(x) :- p(x)")
      assert message =~ "the `.` that ends the rule"
    end

    test "a character that starts no token is an error" do
      assert %ParseError{line: 1, column: 6, message: message} = error("p(1) @ q.")
      assert message =~ ~s|unexpected character "@"|
    end
  end
end
