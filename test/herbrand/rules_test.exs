defmodule Herbrand.RulesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.IR

  defmodule Graph do
    use Herbrand.Rules

    type EtsTable :: record(kind: symbol, ident: symbol)
    type shaped :: record(table: EtsTable, depth: number)
    type UserId :: subtype(number)

    @doc "An edge of the call graph."
    input edge(from: symbol, to: symbol)

    @doc """
    Every table.

    With its owner.
    """
    relation table(owner: symbol, table: EtsTable, rows: int64, user: UserId)

    relation ready()
    relation undocumented(depth: min(number), permille: max(number))

    output table
    output edge, file: "edges.facts"
    limit table, 1000
  end

  defmodule Records do
    @moduledoc false
    use Herbrand.Rules

    type place :: record(x: number, y: number)
    type spot :: record(tag: symbol, at: place)

    input given(tag: symbol, x: number, y: number)
    relation held(spot: spot)
    relation on_axis(tag: symbol, x: number)
    relation written(tag: symbol, x: number)

    rule held({tag, {x, y}}), do: given(tag, x, y)

    # The pattern where the record is read, nested and with `_`.
    rule on_axis(tag, x), do: held(spot: {tag, {x, 0}})

    # The same, as the equalities the pattern stands for.
    rule written(tag, x) do
      held(spot)
      spot = {tag, at}
      at = {x, y}
      y = 0
    end

    output on_axis
    output written
  end

  defmodule Reach do
    use Herbrand.Rules

    include Herbrand.RulesTest.Graph
    include :"Elixir.Herbrand.RulesTest.Missing"

    component Backward do
      relation seed(func: symbol, target: symbol)
      relation reaches(func: symbol, target: symbol)
      rule reaches(f, t), do: seed(f, t)
    end

    component Walk, extends: Backward do
      instance inner = Backward

      rule reaches(f, t) do
        edge(f, g)
        not inner.reaches(g, t)
        reaches(g, t)
      end

      fact inner.seed("a", "b")
    end

    instance walk = Walk
    instance runs = Walk

    rule [walk.seed(f, t), runs.inner.seed(f, t)] do
      edge(from: f, to: t)
    end

    limit runs.inner.reaches, 5
    output walk.reaches
    fact walk.seed("main", "exit")
    fact table(owner: "o", table: {"set", "t"}, rows: -1, user: 7)
    facts edge: [{"a", "b"}, {"b", "c"}], ready: [{}]
  end

  defp statements(module), do: module.__herbrand__(:ir).statements

  defp body(source) do
    [{module, _beam}] =
      Code.compile_string("""
      defmodule Herbrand.RulesTest.Body#{System.unique_integer([:positive])} do
        use Herbrand.Rules
        #{source}
      end
      """)

    [%IR.Rule{} = rule] = statements(module)
    rule
  end

  defp statements_of(source) do
    [{module, _beam}] =
      Code.compile_string("""
      defmodule Herbrand.RulesTest.Stated#{System.unique_integer([:positive])} do
        use Herbrand.Rules
        #{source}
      end
      """)

    statements(module)
  end

  defp declared(source) do
    [{module, _beam}] =
      Code.compile_string("""
      defmodule Herbrand.RulesTest.Declared#{System.unique_integer([:positive])} do
        use Herbrand.Rules
        #{source}
      end
      """)

    [%IR.Relation{} = relation] = statements(module)
    relation
  end

  defp var(name), do: %IR.Var{name: name}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}

  defp compile_error(source) do
    error =
      assert_raise CompileError, fn ->
        Code.compile_string(
          """
          defmodule Herbrand.RulesTest.Bad#{System.unique_integer([:positive])} do
            use Herbrand.Rules
            #{source}
          end
          """,
          "bad.ex"
        )
      end

    assert error.file =~ "bad.ex"
    assert error.line >= 3
    error.description
  end

  describe "declarations and directives" do
    test "types keep the names they are declared by" do
      assert [
               %IR.TypeDecl{
                 name: "EtsTable",
                 kind: :alias,
                 type: {:tuple, [{"kind", :symbol}, {"ident", :symbol}]}
               },
               %IR.TypeDecl{
                 name: "shaped",
                 kind: :alias,
                 type: {:tuple, [{"table", {:named, "EtsTable"}}, {"depth", :int32}]}
               },
               %IR.TypeDecl{name: "UserId", kind: :subtype, type: :int32}
               | _
             ] = statements(Graph)
    end

    test "relations hold their fields, modes and lattice columns" do
      relations = for %IR.Relation{} = relation <- statements(Graph), do: relation

      assert relations == [
               %IR.Relation{
                 name: "edge",
                 mode: :mutable,
                 fields: [
                   %IR.Field{name: "from", type: :symbol},
                   %IR.Field{name: "to", type: :symbol}
                 ]
               },
               %IR.Relation{
                 name: "table",
                 fields: [
                   %IR.Field{name: "owner", type: :symbol},
                   %IR.Field{name: "table", type: {:named, "EtsTable"}},
                   %IR.Field{name: "rows", type: :int64},
                   %IR.Field{name: "user", type: {:named, "UserId"}}
                 ]
               },
               %IR.Relation{name: "ready", fields: []},
               %IR.Relation{
                 name: "undocumented",
                 fields: [
                   %IR.Field{name: "depth", type: {:min, :int32}},
                   %IR.Field{name: "permille", type: {:max, :int32}}
                 ]
               }
             ]
    end

    test "a relation takes the @doc before it" do
      assert Graph.__herbrand__(:docs) == %{
               [3] => "An edge of the call graph.",
               [5] => "Every table.\n\nWith its owner."
             }
    end

    test "inputs, outputs with files and limits" do
      assert [%IR.Relation{name: "edge"}, %IR.Input{relation: "edge", params: []} | _] =
               Enum.drop(statements(Graph), 3)

      assert [
               %IR.Output{relation: "table", params: []},
               %IR.Output{relation: "edge", params: [{"filename", "edges.facts"}]},
               %IR.Limit{relation: "table", rows: 1000}
             ] = Enum.drop(statements(Graph), 8)
    end

    test "spans give each statement's line, and the file is given once" do
      spans = Graph.__herbrand__(:spans)
      assert Graph.__herbrand__(:file) == "test/herbrand/rules_test.exs"
      assert map_size(spans) == length(statements(Graph))
      assert spans[[0]] + 1 == spans[[1]]
      assert Enum.all?(Map.values(spans), &is_integer/1)
    end
  end

  describe "includes, components and facts" do
    test "an include records the module's name and needs no such module" do
      assert [
               %IR.Include{unit: Herbrand.RulesTest.Graph},
               %IR.Include{unit: Herbrand.RulesTest.Missing} | _
             ] = statements(Reach)

      refute Code.ensure_loaded?(Herbrand.RulesTest.Missing)
    end

    test "a module says what it includes, and has a digest of what it states and where" do
      assert Reach.__herbrand__(:includes) == [
               Herbrand.RulesTest.Graph,
               Herbrand.RulesTest.Missing
             ]

      assert Graph.__herbrand__(:includes) == []

      compile = fn source ->
        [{module, _}] = Code.compile_string(source, "digest_rules.ex")
        digest = module.__herbrand__(:digest)
        :code.purge(module)
        :code.delete(module)
        digest
      end

      source = """
      defmodule Herbrand.RulesTest.Digest do
        use Herbrand.Rules
        # A comment.
        relation edge(from: symbol, to: symbol)
        fact edge("a", "b")
      end
      """

      digest = compile.(source)
      assert byte_size(digest) == 32
      assert compile.(source) == digest
      assert compile.(String.replace(source, "A comment.", "Another.")) == digest
      refute compile.(String.replace(source, ~s("b"), ~s("c"))) == digest
      refute compile.(String.replace(source, "  # A comment.\n", "")) == digest
    end

    test "components hold their statements, their parent and their instances" do
      assert [
               %IR.Component{name: "Backward", parent: nil, body: [_, _, %IR.Rule{}]},
               %IR.Component{
                 name: "Walk",
                 parent: "Backward",
                 body: [
                   %IR.Init{name: "inner", component: "Backward"},
                   %IR.Rule{body: [_, %IR.Not{literal: negated}, _]},
                   %IR.Fact{relation: "inner.seed"}
                 ]
               },
               %IR.Init{name: "walk", component: "Walk"},
               %IR.Init{name: "runs", component: "Walk"} | _
             ] = Enum.drop(statements(Reach), 2)

      assert negated == atom("inner.reaches", [var("g"), var("t")])
    end

    test "a component's statements have spans under it" do
      spans = Reach.__herbrand__(:spans)
      assert spans[[2]] < spans[[2, 0]]
      assert spans[[3, 1]] < spans[[3, 1, {:body, 1}]]
    end

    test "instance relations are named by their path, in heads and directives" do
      assert [
               %IR.Rule{
                 heads: [
                   %IR.Atom{relation: "walk.seed"},
                   %IR.Atom{relation: "runs.inner.seed"}
                 ],
                 body: [%IR.Atom{relation: "edge", args: {:named, [{"from", _}, {"to", _}]}}]
               },
               %IR.Limit{relation: "runs.inner.reaches", rows: 5},
               %IR.Output{relation: "walk.reaches"} | _
             ] = Enum.drop(statements(Reach), 6)
    end

    test "facts, by position, by field and as a table" do
      assert Enum.drop(statements(Reach), 9) == [
               %IR.Fact{
                 relation: "walk.seed",
                 args: [%IR.Str{value: "main"}, %IR.Str{value: "exit"}]
               },
               %IR.Fact{
                 relation: "table",
                 args:
                   {:named,
                    [
                      {"owner", %IR.Str{value: "o"}},
                      {"table",
                       %IR.Tuple{elements: [%IR.Str{value: "set"}, %IR.Str{value: "t"}]}},
                      {"rows", %IR.Int{value: -1}},
                      {"user", %IR.Int{value: 7}}
                    ]}
               },
               %IR.Fact{relation: "edge", args: [%IR.Str{value: "a"}, %IR.Str{value: "b"}]},
               %IR.Fact{relation: "edge", args: [%IR.Str{value: "b"}, %IR.Str{value: "c"}]},
               %IR.Fact{relation: "ready", args: []}
             ]
    end
  end

  describe "rules" do
    test "named fields, positions, and an atom that reads nothing" do
      rule =
        body("""
        rule out(caller: f, kind: "spawn_link") do
          spawn_call(caller: f, kind: "spawn_link")
          reaches(f, _)
          ready()
        end
        """)

      assert rule.heads == [
               atom(
                 "out",
                 {:named, [{"caller", var("f")}, {"kind", %IR.Str{value: "spawn_link"}}]}
               )
             ]

      assert rule.body == [
               atom(
                 "spawn_call",
                 {:named, [{"caller", var("f")}, {"kind", %IR.Str{value: "spawn_link"}}]}
               ),
               atom("reaches", [var("f"), %IR.Wildcard{}]),
               atom("ready", {:named, []})
             ]
    end

    test "a one-line body and a block are the same rule" do
      assert body("rule a(x), do: b(x)") ==
               body("""
               rule a(x) do
                 b(x)
               end
               """)
    end

    test "negation of atoms and of string constraints" do
      rule =
        body("""
        rule a(x) do
          b(x)
          not c(x)
          not walk.reaches(x, x)
          matches?(x, "a.*")
          not contains?(x, "b")
        end
        """)

      assert [
               %IR.Atom{},
               %IR.Not{literal: %IR.Atom{relation: "c"}},
               %IR.Not{literal: %IR.Atom{relation: "walk.reaches"}},
               %IR.StringConstraint{
                 op: :match,
                 left: %IR.Str{value: "a.*"},
                 right: %IR.Var{name: "x"}
               },
               %IR.Not{
                 literal: %IR.StringConstraint{
                   op: :contains,
                   left: %IR.Str{value: "b"},
                   right: %IR.Var{name: "x"}
                 }
               }
             ] = rule.body
    end

    test "FlowLog's words for a string test are a relation's name, and the check says the surface's" do
      [{module, _}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.OldTests#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          input b(x: symbol)
          relation a(x: symbol)
          rule a(x), do: b(x) and match("a.*", x)
        end
        """)

      assert {:error, %Herbrand.Link.Error{kind: :unknown_relation} = error} =
               Herbrand.Link.link(module)

      assert Herbrand.Check.link_error(error).help =~ "matches?(text, pattern)"
    end

    test "both spellings of equality are the one comparison, beside the others" do
      rule =
        body("""
        rule a(x, y) do
          b(x, y)
          x = y
          x == y
          x != y
          x < y
          x <= y
          x > y
          x >= y
        end
        """)

      assert [%IR.Atom{} | compares] = rule.body
      assert Enum.map(compares, & &1.op) == [:eq, :eq, :ne, :lt, :le, :gt, :ge]
      assert Enum.uniq(for(c <- compares, do: {c.left, c.right})) == [{var("x"), var("y")}]
    end

    test "arithmetic, concatenation and functions" do
      rule =
        body("""
        rule a(x + 1 - y * 2, "p" <> x <> "s", (x <> y) <> "z") do
          b(x, y)
          to_string(x) == y
          strlen(x) < 3
        end
        """)

      cat = fn left, right -> %IR.Call{name: "cat", args: [left, right]} end

      assert [%IR.Atom{args: [sum, right_nested, left_nested]}] = rule.heads

      assert sum == %IR.BinOp{
               op: :sub,
               left: %IR.BinOp{op: :add, left: var("x"), right: %IR.Int{value: 1}},
               right: %IR.BinOp{op: :mul, left: var("y"), right: %IR.Int{value: 2}}
             }

      assert right_nested == cat.(%IR.Str{value: "p"}, cat.(var("x"), %IR.Str{value: "s"}))
      assert left_nested == cat.(cat.(var("x"), var("y")), %IR.Str{value: "z"})

      assert [
               _,
               %IR.Compare{left: %IR.Call{name: "to_string"}},
               %IR.Compare{left: %IR.Call{name: "strlen"}}
             ] =
               rule.body
    end

    test "tuples as values and as patterns" do
      rule =
        body("""
        rule a({x, {y, 1}}) do
          b(t)
          {x, _, y} = t
          t != {x, y, x}
        end
        """)

      assert [
               %IR.Atom{
                 args: [%IR.Tuple{elements: [_, %IR.Tuple{elements: [_, %IR.Int{value: 1}]}]}]
               }
             ] =
               rule.heads

      assert [
               _,
               %IR.Compare{op: :eq, left: %IR.Tuple{elements: [_, %IR.Wildcard{}, _]}},
               %IR.Compare{op: :ne}
             ] =
               rule.body
    end

    test "a record pattern in a positive atom is a variable and its equality, on the atom's line" do
      rule =
        body("""
        rule a(x, y) do
          b(row: {x, {y, _}}, at: z)
          c({x, 1}, z)
          (d({y, z}) and x != y) or e(record: {z, _})
        end
        """)

      assert [
               %IR.Atom{relation: "b", args: {:named, [{"row", %IR.Var{name: "row"}}, _]}},
               %IR.Compare{
                 op: :eq,
                 left: %IR.Var{name: "row"},
                 right: %IR.Tuple{elements: [_, %IR.Var{name: "row1"}]}
               },
               %IR.Compare{
                 op: :eq,
                 left: %IR.Var{name: "row1"},
                 right: %IR.Tuple{elements: [_, %IR.Wildcard{}]}
               },
               %IR.Atom{relation: "c", args: [%IR.Var{name: "record"}, _]},
               %IR.Compare{op: :eq, left: %IR.Var{name: "record"}, right: %IR.Tuple{}},
               %IR.Or{
                 alternatives: [
                   [
                     %IR.Atom{relation: "d", args: [%IR.Var{name: "record1"}]},
                     %IR.Compare{op: :eq, left: %IR.Var{name: "record1"}},
                     %IR.Compare{op: :ne}
                   ],
                   [
                     %IR.Atom{
                       relation: "e",
                       args: {:named, [{"record", %IR.Var{name: "record2"}}]}
                     },
                     %IR.Compare{op: :eq, left: %IR.Var{name: "record2"}}
                   ]
                 ]
               }
             ] = rule.body
    end

    test "an expression in an atom that binds is a variable and its equality, on the atom's line" do
      rule =
        body("""
        rule a(x, n) do
          b(x, y)
          c(x + 1, y)
          c(at: x, level: y * 2)
          d(x - y, rem(y, 2))
          (e(-x) and x != y) or f(key: to_string(y))
          n = count(g(x, y + 1) and h(v) and (v > y)) + sum(w, over: g(w, w + x))
        end
        """)

      assert [
               %IR.Atom{relation: "b"},
               %IR.Atom{relation: "c", args: [%IR.Var{name: "value"}, %IR.Var{name: "y"}]},
               %IR.Compare{op: :eq, left: %IR.Var{name: "value"}, right: %IR.BinOp{op: :add}},
               %IR.Atom{relation: "c", args: {:named, [_, {"level", %IR.Var{name: "level"}}]}},
               %IR.Compare{op: :eq, left: %IR.Var{name: "level"}, right: %IR.BinOp{op: :mul}},
               %IR.Atom{relation: "d", args: [%IR.Var{name: "value1"}, %IR.Var{name: "value2"}]},
               %IR.Compare{op: :eq, left: %IR.Var{name: "value1"}, right: %IR.BinOp{op: :sub}},
               %IR.Compare{op: :eq, left: %IR.Var{name: "value2"}, right: %IR.BinOp{}},
               %IR.Or{
                 alternatives: [
                   [
                     %IR.Atom{relation: "e", args: [%IR.Var{name: "value3"}]},
                     %IR.Compare{op: :eq, left: %IR.Var{name: "value3"}, right: %IR.BinOp{}},
                     %IR.Compare{op: :ne}
                   ],
                   [
                     %IR.Atom{relation: "f", args: {:named, [{"key", %IR.Var{name: "key"}}]}},
                     %IR.Compare{op: :eq, left: %IR.Var{name: "key"}, right: %IR.Call{}}
                   ]
                 ]
               },
               %IR.Compare{
                 op: :eq,
                 left: %IR.Var{name: "n"},
                 right: %IR.BinOp{
                   op: :add,
                   left: %IR.Aggregate{
                     op: :count,
                     body: [
                       %IR.Atom{relation: "g", args: [_, %IR.Var{name: "value4"}]},
                       %IR.Compare{op: :eq, left: %IR.Var{name: "value4"}},
                       %IR.Atom{relation: "h"},
                       %IR.Compare{op: :gt}
                     ]
                   },
                   right: %IR.Aggregate{
                     op: :sum,
                     body: [
                       %IR.Atom{relation: "g", args: [_, %IR.Var{name: "value5"}]},
                       %IR.Compare{op: :eq, left: %IR.Var{name: "value5"}}
                     ]
                   }
                 }
               }
             ] = rule.body
    end

    test "a record pattern's variable is one the rule has not named" do
      rule =
        body("""
        rule a(row, record) do
          b(row: {row, record})
          c({row, record})
        end
        """)

      assert [
               %IR.Atom{args: {:named, [{"row", %IR.Var{name: "row1"}}]}},
               %IR.Compare{left: %IR.Var{name: "row1"}},
               %IR.Atom{args: [%IR.Var{name: "record1"}]},
               %IR.Compare{left: %IR.Var{name: "record1"}}
             ] = rule.body
    end

    test "a record pattern reads what its written equalities read" do
      rows = %{"given" => [["a", 1, 0], ["a", 2, 3], ["b", 4, 0]]}

      assert {:ok, %{"on_axis" => axis, "written" => written}} =
               Herbrand.Reference.solve(
                 Herbrand.TestCheck.check!(Herbrand.Link.link!(Records)),
                 rows
               )

      assert axis == [["a", 1], ["b", 4]]
      assert written == axis
    end

    test "a negated atom and a counted one take no record pattern" do
      assert compile_error("rule a(x), do: b(x) and not c({x, 1})") =~ "in a positive atom"
      assert compile_error("rule a(n), do: n = count(c({_, 1}))") =~ "in a positive atom"
    end

    test "both forms of count" do
      rule =
        body("""
        rule a(x, n) do
          b(x)
          n = count(edge(from: x))
          count(walk.reaches(x, t)) == 1
        end
        """)

      counted = %IR.Aggregate{op: :count, body: [atom("edge", {:named, [{"from", var("x")}]})]}

      assert [
               _,
               %IR.Compare{op: :eq, left: %IR.Var{name: "n"}, right: ^counted},
               %IR.Compare{
                 op: :eq,
                 left: %IR.Aggregate{op: :count, body: [%IR.Atom{relation: "walk.reaches"}]},
                 right: %IR.Int{value: 1}
               }
             ] = rule.body
    end

    test "a cast names a declared type or a primitive, in a head and in a body" do
      rule =
        body("""
        rule a(as(x, func_id), n) do
          b(x, m)
          n = as(m + 1, int64)
          as(x, Site) != x
        end
        """)

      assert [%IR.Atom{args: [%IR.Cast{expr: %IR.Var{name: "x"}, type: {:named, "func_id"}}, _]}] =
               rule.heads

      assert [
               _,
               %IR.Compare{right: %IR.Cast{expr: %IR.BinOp{op: :add}, type: :int64}},
               %IR.Compare{left: %IR.Cast{type: {:named, "Site"}}}
             ] = rule.body
    end

    test "a cast binds nothing, and reads what it holds" do
      assert compile_error("""
             rule a(as(x, func_id)) do
               b(y)
               y = as(y, func_id)
             end
             """) =~ "the head's variable `x` is bound by no literal"
    end

    test "disjunctions, with conjunctions inside and a disjunction as an alternative" do
      rule =
        body("""
        rule a(x) do
          b(x)
          c(x) or (d(x) and not e(x)) or (x = "k")
          f(x) or (g(x) or h(x))
          i(x) and (j(x) or k(x))
        end
        """)

      a = fn name -> atom(name, [var("x")]) end

      assert rule.body == [
               a.("b"),
               %IR.Or{
                 alternatives: [
                   [a.("c")],
                   [a.("d"), %IR.Not{literal: a.("e")}],
                   [%IR.Compare{op: :eq, left: var("x"), right: %IR.Str{value: "k"}}]
                 ]
               },
               %IR.Or{alternatives: [[a.("f")], [%IR.Or{alternatives: [[a.("g")], [a.("h")]]}]]},
               a.("i"),
               %IR.Or{alternatives: [[a.("j")], [a.("k")]]}
             ]
    end

    test "heads, literals and alternatives have their own lines" do
      [{module, _}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.Lines do
          use Herbrand.Rules
          rule [a(x),
                b(x)] do
            c(x)
            d(x) or
              e(x)
          end
        end
        """)

      assert module.__herbrand__(:spans) == %{
               [0] => 3,
               [0, {:head, 0}] => 3,
               [0, {:head, 1}] => 4,
               [0, {:body, 0}] => 5,
               [0, {:body, 1}] => 6,
               [0, {:body, 1}, {:alt, 0}, {:body, 0}] => 6,
               [0, {:body, 1}, {:alt, 1}, {:body, 0}] => 7
             }
    end

    test "names that are words elsewhere are relations and fields here" do
      rule =
        body("""
        rule limit(n) do
          rule(n)
          runs_after(before: n, after: n)
          input(n)
        end
        """)

      assert [%IR.Atom{relation: "limit"}] = rule.heads

      assert [
               %IR.Atom{relation: "rule"},
               %IR.Atom{relation: "runs_after", args: {:named, [{"before", _}, {"after", _}]}},
               %IR.Atom{relation: "input"}
             ] = rule.body
    end
  end

  describe "preference and witnesses" do
    test "a relation's preference names the columns it is grouped by" do
      assert %IR.Relation{prefer: ["from", "to"], fields: [_, _, _]} =
               declared(
                 "relation at(from: symbol, to: symbol, site: symbol), prefer: [by: [:from, :to]]"
               )

      assert %IR.Relation{prefer: []} = declared("relation at(site: symbol), prefer: [by: []]")
      assert %IR.Relation{prefer: nil} = declared("relation at(site: symbol)")

      assert %IR.Relation{prefer: ["site"], library: true} =
               declared("relation at(site: symbol), library: true, prefer: [by: [:site]]")
    end

    test "a rule's tier, alone and beside its other option, in a block and in one line" do
      assert %IR.Rule{tier: 0, derives_input: false} = body("rule a(x), do: b(x)")
      assert %IR.Rule{tier: 2} = body("rule a(x), tier: 2, do: b(x)")

      assert %IR.Rule{tier: 1, body: [_, _]} =
               body("""
               rule a(x), tier: 1 do
                 b(x)
                 c(x)
               end
               """)

      assert %IR.Rule{tier: 3, derives_input: true} =
               body("rule a(x), derives_input: true, tier: 3, do: b(x)")

      assert %IR.Rule{tier: 0, derives_input: true} =
               body("""
               rule a(x), derives_input: true do
                 b(x)
               end
               """)
    end

    test "a witness column is typed beside a lattice column" do
      assert %IR.Relation{fields: fields} =
               declared("relation near(func: symbol, depth: min(number), via: witness(func_id))")

      assert Enum.map(fields, & &1.type) == [
               :symbol,
               {:min, :int32},
               {:witness, {:named, "func_id"}}
             ]
    end

    test "what is not a preference, a tier or a witness says how each is written" do
      assert compile_error("relation a(f: symbol), prefer: [:f]") =~
               "a preference is written `prefer: [by: [:column, ...]]`"

      assert compile_error("relation a(f: symbol), prefer: [by: :f]") =~ "a preference is written"

      assert compile_error(~S|relation a(f: symbol), prefer: [by: ["f"]]|) =~
               "`by:` names columns"

      assert compile_error("rule a(x), tier: -1, do: b(x)") =~ "a rule's options are"
      assert compile_error("rule a(x), tier: :last, do: b(x)") =~ "a rule's options are"
      assert compile_error("rule a(x), tier: 1, tier: 2, do: b(x)") =~ "a rule's options are"
      assert compile_error("rule a(x), later: true, do: b(x)") =~ "a rule's options are"
      assert compile_error("rule a(x), [1, 2] do\n b(x)\n end") =~ "a rule is written"
      assert compile_error("type W :: witness(symbol)") =~ "a column beside a lattice column"
      assert compile_error("relation a(f: record(w: witness(symbol)))") =~ "a column beside"
    end
  end

  describe "a rule with no body" do
    test "is refused, saying what to write" do
      source = """
      defmodule Herbrand.RulesTest.Bodiless#{System.unique_integer([:positive])} do
        use Herbrand.Rules
        relation edge(from: symbol, to: symbol)
        rule edge("a", "b")
      end
      """

      error = assert_raise CompileError, fn -> Code.compile_string(source, "bodiless.ex") end
      assert error.line == 4
      assert error.description =~ ~S|a rule has a body: `rule edge("a", "b") do ... end`|
      assert error.description =~ "is a `fact`"
    end
  end

  describe "facts/2" do
    defmodule Tables do
      @moduledoc false
      use Herbrand.Rules

      type where :: at(site: symbol) | nowhere()
      type keys :: list(symbol)
      type place :: record(x: number, y: number)

      relation option_key(function: symbol, key: symbol, position: number)
      relation shaped(origin: where, keys: keys, place: place, exact: bool)
      relation unstated(name: symbol)

      facts option_key: [
              {"sum", "axes", 1},
              {"sum", "keep_axes", 1}
            ]

      fact option_key("mean", "axes", 1)
      fact shaped({:at, "a"}, ["x", "y"], {1, 2}, true)
      fact shaped({:nowhere}, [], {0, 0}, false)
    end

    test "a module's facts of a relation are rows of values, in the order stated" do
      assert Herbrand.Rules.facts(Tables, :option_key) == [
               ["sum", "axes", 1],
               ["sum", "keep_axes", 1],
               ["mean", "axes", 1]
             ]

      assert Herbrand.Rules.facts(Tables, "option_key") ==
               Herbrand.Rules.facts(Tables, :option_key)
    end

    # However a fact is written, it is the same row: by position, by
    # field in any order, of a relation the module declares or includes.
    property "a fact written by field is the row written by position" do
      check all(
              rows <-
                list_of(tuple({string(:alphanumeric), string(:alphanumeric), integer()}),
                  min_length: 1,
                  max_length: 4
                ),
              orders <- list_of(shuffle([:function, :key, :position]), length: length(rows)),
              included? <- boolean(),
              max_runs: 15
            ) do
        tag = System.unique_integer([:positive])
        declaration = "relation option_key(function: symbol, key: symbol, position: number)"

        facts =
          for {{function, key, position}, order} <- Enum.zip(rows, orders) do
            values = [function: inspect(function), key: inspect(key), position: position]
            "fact option_key(" <> Enum.map_join(order, ", ", &"#{&1}: #{values[&1]}") <> ")"
          end

        source = """
        defmodule Herbrand.RulesTest.Declares#{tag} do
          use Herbrand.Rules
          #{declaration}
        end

        defmodule Herbrand.RulesTest.ByField#{tag} do
          use Herbrand.Rules
          #{if included?, do: "include Herbrand.RulesTest.Declares#{tag}", else: declaration}
          #{Enum.join(facts, "\n  ")}
        end
        """

        [{_declares, _}, {by_field, _}] = Code.compile_string(source)

        assert Herbrand.Rules.facts(by_field, :option_key) ==
                 for({function, key, position} <- rows, do: [function, key, position])
      end
    end

    test "a union's value, a list and a record are read as a row is given" do
      rows = Herbrand.Rules.facts(Tables, :shaped)

      assert rows == [
               [{:at, "a"}, ["x", "y"], {1, 2}, true],
               [{:nowhere}, [], {0, 0}, false]
             ]

      # What is read is what `Herbrand.Program.given/2` takes: the rows
      # given to a program that inputs the relation are these facts.
      [{inputs, _beam}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.Given#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type where :: at(site: symbol) | nowhere()
          type keys :: list(symbol)
          type place :: record(x: number, y: number)
          input shaped(origin: where, keys: keys, place: place, exact: bool)
        end
        """)

      {:ok, given} = Herbrand.Program.given(inputs.__herbrand__(:ir), %{shaped: rows})
      stated = for %IR.Fact{relation: "shaped", args: args} <- statements(Tables), do: args

      assert for(%IR.Fact{args: args} <- given.statements, do: Enum.map(args, &untyped/1)) ==
               Enum.map(stated, fn args -> Enum.map(args, &untyped/1) end)
    end

    test "a module's relations are read with their columns and what the module makes of them" do
      [{declared, _beam}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.Declared#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type where :: at(site: symbol) | nowhere()
          input threshold(least: number)
          relation found(origin: where, name: symbol, depth: min(number))
          output found
          relation helper(name: symbol)

          rule helper(name) do
            found(name: name)
          end

          rule found({:nowhere}, "none", n) do
            threshold(n)
          end
        end
        """)

      assert Herbrand.Rules.relations(declared) == [
               %{name: :threshold, columns: [least: :int32], input?: true, output?: false},
               %{
                 name: :found,
                 columns: [origin: {:named, "where"}, name: :symbol, depth: {:min, :int32}],
                 input?: false,
                 output?: true
               },
               %{name: :helper, columns: [name: :symbol], input?: false, output?: false}
             ]

      assert_raise ArgumentError, ~r/String is no rule module/, fn ->
        Herbrand.Rules.relations(String)
      end
    end

    test "a module's inputs are its own and those of the modules it includes, each once" do
      n = System.unique_integer([:positive])

      entry = Module.concat(Herbrand.RulesTest, "Entry#{n}")

      [_ | _] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.Entry#{n} do
          use Herbrand.Rules
          include Herbrand.RulesTest.Shared#{n}
          include Herbrand.RulesTest.Base#{n}
          input threshold(least: number)
          relation found(name: symbol)
          output found

          rule found(name) do
            edge(from: name)
            threshold(n)
            limit(n)
          end
        end

        defmodule Herbrand.RulesTest.Shared#{n} do
          use Herbrand.Rules
          include Herbrand.RulesTest.Base#{n}
          input limit(most: number)
        end

        defmodule Herbrand.RulesTest.Base#{n} do
          use Herbrand.Rules
          input edge(from: symbol, to: symbol)
          relation derived(name: symbol)
        end
        """)

      assert Herbrand.Rules.inputs(entry) == [:threshold, :limit, :edge]

      assert_raise ArgumentError, ~r/String is no rule module/, fn ->
        Herbrand.Rules.inputs(String)
      end
    end

    @tag :tmp_dir
    test "a module body that reads a rule module's tables waits for it, in any build order", %{
      tmp_dir: dir
    } do
      unique = System.unique_integer([:positive])
      rules = "Herbrand.RulesTest.Late#{unique}"
      reader = "Herbrand.RulesTest.Reader#{unique}"

      # The reader's file first, and the rule module's slower to start:
      # a build that reached the reader before the rules.
      File.write!(Path.join(dir, "a_reader.ex"), """
      defmodule #{reader} do
        @keys Herbrand.Rules.facts(#{rules}, :option_key)
        @columns hd(Herbrand.Rules.relations(#{rules})).columns
        def keys, do: @keys
        def columns, do: @columns
      end
      """)

      File.write!(Path.join(dir, "b_rules.ex"), """
      Process.sleep(200)

      defmodule #{rules} do
        use Herbrand.Rules
        relation option_key(function: symbol, key: symbol)
        fact option_key("sum", "axes")
      end
      """)

      files = [Path.join(dir, "a_reader.ex"), Path.join(dir, "b_rules.ex")]

      assert {:ok, modules, _warnings} =
               Kernel.ParallelCompiler.compile(files, return_diagnostics: true)

      reader = Module.concat([reader])
      assert reader in modules
      assert reader.keys() == [["sum", "axes"]]
      assert reader.columns() == [function: :symbol, key: :symbol]
    end

    test "a relation with no fact has no rows, and a module that is none is refused" do
      assert Herbrand.Rules.facts(Tables, :unstated) == []
      assert Herbrand.Rules.facts(Tables, :no_such_relation) == []

      assert_raise ArgumentError, ~r/String is no rule module/, fn ->
        Herbrand.Rules.facts(String, :option_key)
      end
    end

    # A constructed value without the union `given/2` resolved it to.
    defp untyped(%IR.Construct{args: args} = term),
      do: %{term | type: nil, args: Enum.map(args, &untyped/1)}

    defp untyped(%IR.Cons{head: head, tail: tail}),
      do: %IR.Cons{head: untyped(head), tail: untyped(tail)}

    defp untyped(%IR.Tuple{elements: elements}),
      do: %IR.Tuple{elements: Enum.map(elements, &untyped/1)}

    defp untyped(other), do: other
  end

  describe "union values and lists" do
    defp types(source) do
      [{module, _beam}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.Types#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          #{source}
        end
        """)

      for %IR.TypeDecl{} = decl <- statements(module), do: decl
    end

    test "a union names its constructors and their fields, one that has none included" do
      assert [
               %IR.TypeDecl{
                 name: "context",
                 kind: :alias,
                 type:
                   {:union,
                    [
                      {"canonical", [{"function", :symbol}]},
                      {"called", [{"site", :symbol}, {"caller", {:named, "context"}}]},
                      {"nowhere", []}
                    ]}
               },
               %IR.TypeDecl{name: "wrapped", type: {:union, [{"wrap", [{"inner", :int32}]}]}}
             ] =
               types("""
               type context ::
                      canonical(function: symbol)
                      | called(site: symbol, caller: context)
                      | nowhere()

               type wrapped :: wrap(inner: number)
               """)
    end

    test "a list names its element, a record written in place among them" do
      assert [
               %IR.TypeDecl{name: "names", kind: :alias, type: {:list, :symbol, nil}},
               %IR.TypeDecl{
                 name: "axes",
                 type: {:list, {:tuple, [{"size", :int32}, {"name", :symbol}]}, nil}
               },
               %IR.TypeDecl{name: "nested", type: {:list, {:named, "names"}, nil}}
             ] =
               types("""
               type names :: list(symbol)
               type axes :: list(record(size: number, name: symbol))
               type nested :: list(names)
               """)
    end

    test "a tuple that opens with an atom is a union value, in a head and in a body" do
      rule =
        body("""
        rule a({:called, s, {:canonical, "main"}}, {:nowhere}) do
          b({:called, s, _})
          v = {:wrap, 1}
          not c({:nowhere}, v)
        end
        """)

      assert [
               %IR.Atom{
                 args: [
                   %IR.Construct{
                     constructor: "called",
                     args: [
                       %IR.Var{name: "s"},
                       %IR.Construct{constructor: "canonical", args: [%IR.Str{value: "main"}]}
                     ]
                   },
                   %IR.Construct{constructor: "nowhere", args: []}
                 ]
               }
             ] = rule.heads

      assert [
               %IR.Atom{
                 args: [%IR.Construct{constructor: "called", args: [_, %IR.Wildcard{}]}]
               },
               %IR.Compare{
                 op: :eq,
                 right: %IR.Construct{constructor: "wrap", args: [%IR.Int{value: 1}]}
               },
               %IR.Not{literal: %IR.Atom{args: [%IR.Construct{constructor: "nowhere"}, _]}}
             ] = rule.body
    end

    test "a list is its cells, its tail the empty list unless one is written" do
      rule =
        body("""
        rule a([x, y], [{n, x} | rest]) do
          b([x | _], [], y, n)
          rest = [_, {:wrap, y} | _]
        end
        """)

      x = var("x")
      y = var("y")

      assert [
               %IR.Atom{
                 args: [
                   %IR.Cons{head: ^x, tail: %IR.Cons{head: ^y, tail: %IR.Nil{}}},
                   %IR.Cons{head: %IR.Tuple{elements: [_, ^x]}, tail: %IR.Var{name: "rest"}}
                 ]
               }
             ] = rule.heads

      assert [
               %IR.Atom{args: [%IR.Cons{head: ^x, tail: %IR.Wildcard{}}, %IR.Nil{}, ^y, _]},
               %IR.Compare{
                 right: %IR.Cons{
                   head: %IR.Wildcard{},
                   tail: %IR.Cons{head: %IR.Construct{constructor: "wrap"}, tail: %IR.Wildcard{}}
                 }
               }
             ] = rule.body
    end

    test "a fact holds values of constants, and named fields hold lists" do
      [{module, _beam}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.ValueFacts do
          use Herbrand.Rules
          fact seen("a", {:called, "s", {:nowhere}}, ["x", "y"])
          fact held(tag: "t", values: [{:wrap, 1}])
          facts seen: [{"b", {:nowhere}, []}]
        end
        """)

      assert [
               %IR.Fact{
                 relation: "seen",
                 args: [_, %IR.Construct{constructor: "called"}, %IR.Cons{}]
               },
               %IR.Fact{
                 relation: "held",
                 args:
                   {:named,
                    [
                      {"tag", _},
                      {"values",
                       %IR.Cons{head: %IR.Construct{constructor: "wrap"}, tail: %IR.Nil{}}}
                    ]}
               },
               %IR.Fact{relation: "seen", args: [_, %IR.Construct{args: []}, %IR.Nil{}]}
             ] = statements(module)
    end

    test "a list bounds its length and a type limits its values" do
      [{module, _beam}] =
        Code.compile_string("""
        defmodule Herbrand.RulesTest.Bounded#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          type factors :: list(symbol, max: 6)
          type names :: list(symbol), bound: 10

          type context :: canonical(function: symbol) | called(site: symbol, caller: context),
               bound: 1_000_000

          type id :: subtype(symbol), bound: 3
        end
        """)

      assert [
               %IR.TypeDecl{name: "factors", type: {:list, :symbol, 6}, bound: nil},
               %IR.TypeDecl{name: "names", type: {:list, :symbol, nil}, bound: 10},
               %IR.TypeDecl{name: "context", type: {:union, [_, _]}, bound: 1_000_000},
               %IR.TypeDecl{name: "id", kind: :subtype, bound: 3}
             ] = statements(module)
    end

    test "what is no union, no list and no term says how each is written" do
      assert compile_error("type t :: list(symbol, most: 3)") =~
               "written `list(type)` or `list(type, max: n)`"

      assert compile_error("type t :: list(symbol, max: :many)") =~ "`list(type, max: n)`"
      assert compile_error("type t :: list(symbol), bound: :few") =~ "`bound: n`"
      assert compile_error("type t :: a(x: symbol), limit: 3") =~ "`limit` is a relation's"
      assert compile_error("type t :: a(symbol)") =~ "a constructor is written"
      assert compile_error("type t :: a(x: symbol) | 3") =~ "a constructor is written"
      assert compile_error("type t :: a(x: symbol, x: number)") =~ "name `x` twice"
      assert compile_error("type t :: symbol(x: symbol)") =~ "not a name a constructor can have"
      assert compile_error("relation r(x: list(symbol))") =~ "declared by name"
      assert compile_error("relation r(x: a(y: symbol) | b())") =~ "declared by name"
      assert compile_error("rule a(x), do: b(x, {:Wrap, x})") =~ "not a name a constructor"
      assert compile_error("rule a(x), do: b(x, {nil, x})") =~ "the empty list is `[]`"
      assert compile_error("rule a(x), do: b(x, :wrap)") =~ "not a value"
      assert compile_error("fact a([x])") =~ "holds constants only"

      # A list of tagged pairs is a keyword list to Elixir, and fields here.
      assert compile_error("rule a(x), do: b(x, [{:wrap, x}])") =~ "write its tail"
    end
  end

  describe "an argument that is not read" do
    # A word a blank may carry: any name a variable can have.
    defp word do
      StreamData.map(
        {StreamData.member_of(Enum.to_list(?a..?z)),
         StreamData.string([?a..?z, ?A..?Z, ?0..?9, ?_], max_length: 8)},
        fn {first, rest} -> <<first>> <> rest end
      )
    end

    property "named with `_` and a word is `_`, wherever `_` stands" do
      check all(word <- word()) do
        named =
          body("""
          rule out(a) do
            edge(a, _#{word})
            table(owner: a, table: {_#{word}_1, kind})
            not edge(_#{word}_2, a)
            n = count(edge(a, _#{word}_3))
            lists([_#{word}_4 | rest])
            n > 0 and kind != "" and rest != []
          end
          """)

        bare =
          body("""
          rule out(a) do
            edge(a, _)
            table(owner: a, table: {_, kind})
            not edge(_, a)
            n = count(edge(a, _))
            lists([_ | rest])
            n > 0 and kind != "" and rest != []
          end
          """)

        assert named == bare
      end
    end

    property "is written once in a rule, and the refusal says what joins" do
      check all(name <- word()) do
        message = compile_error("rule out(a), do: edge(a, _#{name}) and edge(_#{name}, a)")
        assert message =~ "`_#{name}` is written twice in the rule"
        assert message =~ "Write `#{name}` to hold the two equal"

        # Two rules may each write the name.
        assert [%IR.Rule{}, %IR.Rule{}] =
                 statements_of("""
                 rule out(a), do: edge(a, _#{name})
                 rule out(a), do: edge(_#{name}, a)
                 """)
      end
    end

    test "stands where `_` does: not as a value, and not in a head" do
      assert compile_error("rule out(a), do: edge(a, b) and a = _rest <> b") =~
               "`_rest` stands for an atom's argument or a tuple's component, not a value"

      assert compile_error("rule out(_first), do: edge(a, a)") =~
               "the head `out` cannot hold `_first`"

      assert compile_error("rule out(a), do: edge(a, __MODULE__)") =~
               "`__MODULE__` is not a name a variable can have"
    end
  end

  describe "what one rule shows" do
    test "an atom mixing positions and fields" do
      assert compile_error("rule a(x), do: b(x, kind: x)") =~
               "mixes arguments by position and by field"

      assert compile_error("rule a(x, kind: x), do: b(x)") =~ "mixes"
    end

    test "a field named twice" do
      assert compile_error("rule a(x), do: b(kind: x, kind: x)") =~ "name `kind` twice"
      assert compile_error("relation a(f: symbol, f: symbol)") =~ "name `f` twice"
    end

    test "a head variable no literal binds" do
      assert compile_error("rule a(x, y), do: b(x)") =~ "`y` is bound by no literal"
      assert compile_error("rule a(x, y), do: b(x) and not c(y)") =~ "`y` is bound by no literal"
    end

    test "a head variable of a relation another module declares is the checker's to read" do
      tag = System.unique_integer([:positive])
      declares = "Herbrand.RulesTest.Declares#{tag}"

      Code.compile_string("""
      defmodule #{declares} do
        use Herbrand.Rules

        input seen(node: symbol)
        input asking(node: symbol)

        relation known(node: symbol, size: number), inline: true
        relation sized(node: symbol, size: number), demand: [:node]
        rule sized_asked(node), do: asking(node)
        relation plain(node: symbol, size: number)

        component Walk do
          input wanted(node: symbol)
          relation reached(node: symbol, size: number), demand: [:node]
          rule reached_asked(node), do: wanted(node)
        end

        instance walk = Walk
      end
      """)

      compile = fn rules ->
        [{module, _binary}] =
          Code.compile_string(
            """
            defmodule Herbrand.RulesTest.Derives#{System.unique_integer([:positive])} do
              use Herbrand.Rules
              include #{declares}
              relation out(node: symbol, size: number)
              output out
              rule out(n, s), do: seen(n) and known(n, s)
              rule out(n, s), do: sized(n, s)
              rule out(n, s), do: walk.reached(n, s)
              #{rules}
            end
            """,
            "derives.ex"
          )

        for diagnostic <- Herbrand.Check.diagnostics(Herbrand.Link.trace!(module)),
            Herbrand.Diagnostic.error?(diagnostic),
            do: diagnostic.code
      end

      # An inline relation's rule leaves a column to its reader, and a
      # demanded relation's leaves its key to the guard, in an instance too.
      assert compile.("""
             rule known(n, s), do: s = 1
             rule sized(n, 2), do: seen(n)
             rule walk.reached(n, 3), do: seen(n)
             """) == []

      # A plain relation's rule that binds no value for its head compiles,
      # and is the checker's fault to find in the whole program.
      assert compile.("""
             rule known(n, s), do: s = 1
             rule plain(n, s), do: seen(n)
             rule out(n, s), do: plain(n, s)
             """) == ["H0601"]
    end

    test "a head variable an equality binds is bound" do
      assert %IR.Rule{} =
               body("""
               rule a(x, y) do
                 b(x)
                 y = x + 1
               end
               """)
    end

    test "a variable used once is a warning, not inside a count" do
      # The compiler's diagnostics for these compiles alone: standard error is
      # shared with every test running beside this one.
      {_ir, [warning]} =
        Code.with_diagnostics(fn -> body("rule a(x), do: b(x, lonely)") end)

      assert warning.severity == :warning
      assert warning.message =~ "the variable `lonely` is used once"

      {_ir, diagnostics} =
        Code.with_diagnostics(fn ->
          body("""
          rule a(x, n) do
            b(x)
            n = count(c(x, each))
          end
          """)
        end)

      assert diagnostics == []
    end

    test "a wildcard in a head, and as a value" do
      assert compile_error("rule a(_), do: b(x)") =~ "cannot hold `_`"
      assert compile_error("rule a(x), do: x = _") =~ "not a value"
    end

    test "a variable of an atom's expression that no other literal binds" do
      message = compile_error("rule a(x), do: b(x + 1)")
      assert message =~ "`x` in `x + 1`, an argument of `b`, is bound by no other literal"
      assert message =~ "Bind `x` with another atom or an equality"

      # By field, in a disjunction and in an aggregate's body, the
      # expression is named as it is written.
      assert compile_error(~S|rule a(x), do: c(x) and b(key: "k/" <> y, at: x)|) =~
               ~S|`y` in `"k/" <> y`, an argument of `b`|

      assert compile_error("rule a(x), do: c(x) and (c(x) or b(rem(y, 2)))") =~
               "`y` in `rem(y, 2)`, an argument of `b`"

      assert compile_error("rule a(x, n), do: c(x) and n = count(b(x, y * 2))") =~
               "`y` in `y * 2`, an argument of `b`"

      assert compile_error("rule a(x, count(b(x, y * 2))), do: c(x)") =~
               "`y` in `y * 2`, an argument of `b`"
    end

    test "an atom's expression reads what another literal binds, whichever it is" do
      # Another column of the same atom, an equality, an atom of the
      # aggregate's own body, and the rule's body for an aggregate.
      for source <- [
            "rule a(x), do: b(x, x + 1)",
            "rule a(x), do: b(x + 1) and (x = 3)",
            "rule a(n), do: c(n) and n = count(c(y) and b(y + 1))",
            "rule a(x, n), do: c(x) and n = count(b(x + 1))",
            "rule a(x, n), do: c(x) and n = sum(v, over: b(x + 1, v))"
          ] do
        assert %IR.Rule{} = body(source)
      end
    end

    test "a negated atom takes no expression, and says where the value is read from" do
      message = compile_error("rule a(x), do: b(x) and not c(x + 1)")
      assert message =~ "an argument of the negated atom `c`"
      assert message =~ "not `x + 1`: a negated atom binds nothing"
      assert message =~ "Read the value from a relation that holds it as a column"

      assert compile_error("rule a(x), do: b(x) and not c(count(b(x)))") =~
               "a negated atom binds nothing"
    end

    test "a fault in a body's literal is at the literal's line, not the rule's" do
      source = """
      defmodule Herbrand.RulesTest.BadLine#{System.unique_integer([:positive])} do
        use Herbrand.Rules

        rule a(x) do
          b(x)
          c(x, y)
          d(z + 1)
          e(y)
        end
      end
      """

      error = assert_raise CompileError, fn -> Code.compile_string(source, "bad.ex") end
      assert error.description =~ "`z` in `z + 1`, an argument of `d`"
      assert error.line == 7

      negated = String.replace(source, "d(z + 1)", "not (x < y)")
      error = assert_raise CompileError, fn -> Code.compile_string(negated, "bad.ex") end
      assert error.description =~ "`not` negates one atom"
      assert error.line == 7
    end

    test "literals and statements of the wrong shape" do
      assert compile_error("rule a(x), do: x") =~ "a body literal is a relation applied"
      assert compile_error("rule a(x), do: not (b(x) or c(x))") =~ "`not` negates one atom"
      assert compile_error("rule a(x), do: not (x == 1)") =~ "`not` negates one atom"
      assert compile_error("rule a(x), else: b(x)") =~ "a rule is written"
      assert compile_error(~S|rule a(x), do: b("#{x}")|) =~ "interpolates"
      assert compile_error("rule a(X), do: b(X)") =~ "not a value"
      assert compile_error("fact a(x)") =~ "holds constants only"
      assert compile_error("facts a: [1]") =~ "a row of `a` is a tuple"
      assert compile_error("relation a(symbol)") =~ "written `field: type`"

      assert compile_error("relation a(f: symbol), mode: :sometimes") =~
               "a relation's options are"

      assert compile_error("relation a(f: min(Pair, 2))") =~ "expected a type's name"
      assert compile_error("type number :: record(a: symbol)") =~ "primitive"
      assert compile_error("output a, to: 1") =~ "only option"
      assert compile_error("limit a, -1") =~ "not negative"
      assert compile_error("instance walk = reach") =~ "named like a module"
      assert compile_error("include \"other.dl\"") =~ "module's name"
    end

    test "a component inside a component, and an include inside one" do
      assert compile_error("""
             component A do
               component B do
               end
             end
             """) =~ "inside a component"

      assert compile_error("""
             component A do
               include Some.Module
             end
             """) =~ "included inside a component"
    end
  end

  test "a library module's relations are library relations, in a component too" do
    [{module, _beam}] =
      Code.compile_string("""
      defmodule Herbrand.RulesTest.Library#{System.unique_integer([:positive])} do
        use Herbrand.Rules, library: true

        relation edge(from: symbol, to: symbol)

        component Walk do
          relation seed(from: symbol)
        end
      end
      """)

    assert [%IR.Relation{name: "edge", library: true}, component] =
             statements(module)

    assert [%IR.Relation{name: "seed", library: true}] = component.body

    assert [%IR.Relation{library: false} | _] =
             for(%IR.Relation{} = r <- statements(Graph), do: r)

    error =
      assert_raise CompileError, fn ->
        Code.compile_string("""
        defmodule Herbrand.RulesTest.NotALibrary do
          use Herbrand.Rules, library: :yes
        end
        """)
      end

    assert error.description =~
             "`use Herbrand.Rules`'s only option is `library: true`, not `[library: :yes]`"
  end

  test "the formatter is told of every statement macro" do
    {opts, _binding} = Code.eval_file(".formatter.exs")

    assert Enum.sort(opts[:locals_without_parens]) ==
             Enum.sort(Herbrand.Rules.locals_without_parens())

    # The package exports the list, for a project that depends on it to
    # import (`import_deps:`): a copy kept by hand goes stale unseen.
    assert Enum.sort(opts[:export][:locals_without_parens]) ==
             Enum.sort(Herbrand.Rules.locals_without_parens())

    # `rule/1` states nothing: it is there to refuse a rule with no body.
    statements =
      Herbrand.Rules.__info__(:macros) -- [__using__: 1, __before_compile__: 1, rule: 1]

    assert Enum.sort(Herbrand.Rules.locals_without_parens()) == Enum.sort(statements)
  end

  test "the IR is kept as one compressed binary, not as a literal" do
    [{_module, beam}] =
      Code.compile_string("""
      defmodule Herbrand.RulesTest.Packed do
        use Herbrand.Rules
        relation a(x: symbol)
        rule a(x), do: a(x)
      end
      """)

    {:ok, {_module, [literals: literals]}} = :beam_lib.chunks(beam, [:literals])
    literals = Enum.map(literals, fn {_index, literal} -> literal end)

    refute Enum.any?(literals, &match?(%IR.Program{}, &1))
    assert Enum.any?(literals, &(is_binary(&1) and match?(%IR.Program{}, unpacked(&1))))
  end

  test "a @doc left pending does not reach the next function" do
    source = """
    defmodule Herbrand.RulesTest.Pending do
      use Herbrand.Rules
      @doc "Documented."
      relation a(x: symbol)
      def helper, do: :ok
    end
    """

    # The compiler's own diagnostics for this compile, not everything
    # other tests write to standard error while it runs.
    {[{module, _beam}], diagnostics} =
      Code.with_diagnostics(fn -> Code.compile_string(source) end)

    assert diagnostics == []
    assert module.__herbrand__(:docs) == %{[0] => "Documented."}
  end

  defp unpacked(binary) do
    :erlang.binary_to_term(binary)
  rescue
    ArgumentError -> nil
  end
end
