defmodule Herbrand.ReferenceTest do
  @moduledoc """
  `Herbrand.Reference.solve/3` as a function: its answers' shapes, its
  options, and each way it refuses a program or its inputs. What the
  answers are is held by the semantics' cases
  (`Herbrand.ReferenceConformanceTest`).
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.IR
  alias Herbrand.Reference
  alias Herbrand.Reference.Error
  alias Herbrand.Reference.Value

  defp parse(text), do: Parser.parse_string!(text).program

  @reach """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl unread(x: number) mutable
  .input unread
  .decl reach(x: symbol, y: symbol)
  reach(x, y) :- edge(x, y).
  reach(x, z) :- reach(x, y), edge(y, z).
  .decl far(x: symbol)
  .output far
  far(x) :- reach("a", x), !edge("a", x).
  .decl idle(x: number)
  idle(x) :- unread(x).
  .limitsize idle(n=0)
  """

  @edges %{"edge" => [["a", "b"], ["b", "c"], ["c", "d"]]}

  describe "solve/3" do
    test "answers every output's rows, sorted" do
      assert Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), @edges) ==
               {:ok, %{"far" => [["c"], ["d"]]}}
    end

    test "both modes give one answer" do
      program = parse(@reach)

      assert Reference.solve(Herbrand.TestCheck.check!(program), @edges, mode: :naive) ==
               Reference.solve(Herbrand.TestCheck.check!(program), @edges)
    end

    test "answers every relation an output depends on when asked" do
      assert {:ok, rows} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), @edges, relations: :all)

      assert Map.keys(rows) == ["edge", "far", "reach"]
      assert length(rows["reach"]) == 6
    end

    test "an input no output depends on need not be given, is not read, and its readers' " <>
           "limits are not reached" do
      program = parse(@reach)
      inputs = Map.put(@edges, "unread", [[1], [2]])

      assert Reference.solve(Herbrand.TestCheck.check!(program), inputs) ==
               Reference.solve(Herbrand.TestCheck.check!(program), @edges)
    end

    test "arithmetic over float constants alone is computed in floats" do
      for {column, value, expected} <- [
            {"symbol", "to_string(1.5 + 2.5)", "4"},
            {"number", "ftoi(1.5 * 2.0)", 3},
            {"symbol", "to_string(max(1.5, 2.5) - 0.5)", "2"}
          ] do
        program =
          parse("""
          .decl a(x: symbol) mutable
          .input a
          .decl o(v: #{column})
          .output o
          o(#{value}) :- a(_), 1.5 + 2.5 < 5.0.
          """)

        assert Reference.solve(Herbrand.TestCheck.check!(program), %{"a" => [["k"]]}) ==
                 {:ok, %{"o" => [[expected]]}},
               value
      end
    end

    test "a term names its constructor without regard to case, and its value has one tag" do
      var = &%IR.Var{name: &1}

      shapes = fn spelled, limit ->
        %IR.Program{
          statements: [
            %IR.TypeDecl{
              name: "shape",
              kind: :alias,
              type: {:union, [{"circle", [{"r", :int32}]}, {"dot", []}]},
              bound: limit
            },
            %IR.Relation{
              name: "given",
              fields: [%IR.Field{name: "s", type: {:named, "shape"}}],
              mode: :mutable
            },
            %IR.Input{relation: "given"},
            %IR.Relation{name: "radius", fields: [%IR.Field{name: "r", type: :int32}]},
            %IR.Output{relation: "radius"},
            %IR.Relation{name: "made", fields: [%IR.Field{name: "s", type: {:named, "shape"}}]},
            %IR.Output{relation: "made"},
            %IR.Fact{
              relation: "made",
              args: [%IR.Construct{constructor: spelled, args: [%IR.Int{value: 9}]}]
            },
            %IR.Rule{
              heads: [%IR.Atom{relation: "radius", args: [var.("r")]}],
              body: [
                %IR.Atom{
                  relation: "given",
                  args: [%IR.Construct{constructor: spelled, args: [var.("r")]}]
                }
              ]
            },
            %IR.Rule{
              heads: [
                %IR.Atom{
                  relation: "made",
                  args: [%IR.Construct{constructor: spelled, args: [%IR.Int{value: 7}]}]
                }
              ],
              body: [%IR.Atom{relation: "given", args: [%IR.Wildcard{}]}]
            }
          ]
        }
      end

      for spelled <- ["circle", "Circle"], limit <- [nil, 10] do
        assert Reference.solve(Herbrand.TestCheck.check!(shapes.(spelled, limit)), %{
                 "given" => [[{:circle, 3}]]
               }) ==
                 {:ok, %{"made" => [[{:circle, 7}], [{:circle, 9}]], "radius" => [[3]]}},
               inspect({spelled, limit})
      end
    end

    test "a relation read in full keeps no index, and a lattice's rows are still replaced" do
      program =
        parse("""
        .decl e(k: number, d: number) mutable
        .input e
        .decl best(k: number, d: min<number>)
        best(k, d) :- e(k, d).
        .decl o(k: number, d: number)
        .output o
        o(k, d) :- best(k, d).
        .decl one(d: number)
        .output one
        one(d) :- best(1, d).
        """)

      plan = Herbrand.Reference.Plan.build(program)
      assert plan.indexes == %{"best" => [[0]]}

      rows = for(k <- 1..50, do: [k, 5]) ++ for(k <- 1..50, do: [k, 1])

      assert Reference.solve(Herbrand.TestCheck.check!(program), %{"e" => rows}) ==
               {:ok, %{"o" => for(k <- 1..50, do: [k, 1]), "one" => [[1]]}}
    end

    test "names resolve without regard to case" do
      assert Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), %{
               "EDGE" => [["a", "b"], ["b", "c"]]
             }) ==
               {:ok, %{"far" => [["c"]]}}
    end

    test "an output is named as its relation is declared, however the directive spells it" do
      program = parse(String.replace(@reach, ".output far", ".output FAR"))

      assert Reference.solve(Herbrand.TestCheck.check!(program), @edges) ==
               {:ok, %{"far" => [["c"], ["d"]]}}
    end

    test "a limit reached is an answer of its own, naming the relation" do
      program = parse(String.replace(@reach, ".decl far", ".limitsize reach(n=5)\n.decl far"))

      assert {:limit, %{relation: "reach", limit: 5, rows: rows}} =
               Reference.solve(Herbrand.TestCheck.check!(program), @edges)

      assert rows > 5

      assert {:limit, %{relation: "reach"}} =
               Reference.solve(Herbrand.TestCheck.check!(program), @edges, mode: :naive)
    end
  end

  # Programs `Herbrand.Check` refuses (`H0703`): each reads a lattice value
  # in its own recursion in a way a better value undoes. Solved
  # unchecked, they show what rounds as written make of such a read.
  @bounded_depth """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl depth(x: symbol, d: max<number>)
  .output depth
  depth("a", 0) :- edge("a", _).
  depth(y, d + 1) :- depth(x, d), edge(x, y), d < 5.
  """

  @exact_value """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl hops(x: symbol, y: symbol, d: min<number>)
  .output hops
  .decl seen(x: symbol, y: symbol, d: number)
  hops(x, y, 5) :- edge(x, y).
  hops(x, y, 1) :- seen(x, y, 5), edge(x, y).
  seen(x, y, d) :- hops(x, y, d).
  """

  @copied """
  .decl edge(x: symbol, y: symbol) mutable
  .input edge
  .decl start(x: symbol, d: number) mutable
  .input start
  .decl dist(x: symbol, d: min<number>)
  .output dist
  .decl seen(x: symbol, d: number)
  .output seen
  dist(x, d) :- start(x, d).
  dist(y, d + 1) :- dist(x, d), edge(x, y).
  dist(y, d) :- seen(y, d).
  seen(x, d) :- dist(x, d).
  """

  describe "a program solved unchecked, whose lattice reads are not monotone" do
    test "has no answer when its rounds come back to rows they held before" do
      for {text, edges} <- [
            {@bounded_depth, [["a", "b"], ["b", "a"]]},
            {@exact_value, [["a", "b"]]}
          ],
          mode <- [:naive, :semi_naive] do
        assert {:error, %Error{kind: :no_fixpoint, message: message}} =
                 Reference.solve(Herbrand.Elaborated.unchecked(parse(text)), %{"edge" => edges},
                   mode: mode
                 )

        assert message =~ "never settles"
      end
    end

    test "keeps a row only if the final lattice values derive it, when its rounds settle" do
      inputs = %{
        "edge" => [["a", "b"], ["b", "c"], ["c", "d"]],
        "start" => [["a", 0], ["d", 10]]
      }

      final = [["a", 0], ["b", 1], ["c", 2], ["d", 3]]

      for mode <- [:naive, :semi_naive] do
        assert Reference.solve(Herbrand.Elaborated.unchecked(parse(@copied)), inputs, mode: mode) ==
                 {:ok, %{"dist" => final, "seen" => final}}
      end
    end
  end

  describe "a recursion with no last round" do
    @growing """
    .decl s(x: symbol)
    .output s
    s("a").
    s(cat(x, "a")) :- s(x).
    """

    test "is given up after the solve's rounds, in either mode" do
      for mode <- [:naive, :semi_naive] do
        assert {:error, %Error{kind: :no_fixpoint, message: message}} =
                 Reference.solve(Herbrand.TestCheck.check!(parse(@growing)), %{},
                   mode: mode,
                   max_rounds: 20
                 )

        assert message =~ "`s`"
        assert message =~ "20 rounds"
      end

      # The default is a number of rounds too: the solve returns.
      assert {:error, %Error{kind: :no_fixpoint}} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@growing)), %{})
    end

    test "a recursion that ends within the rounds is not given up" do
      chain = for i <- 1..30, do: ["n#{i}", "n#{i + 1}"]
      program = parse(@reach)

      assert {:ok, answer} =
               Reference.solve(Herbrand.TestCheck.check!(program), %{"edge" => chain},
                 relations: :all
               )

      assert length(answer["reach"]) == div(30 * 31, 2)

      for mode <- [:naive, :semi_naive] do
        assert Reference.solve(Herbrand.TestCheck.check!(program), %{"edge" => chain},
                 mode: mode,
                 max_rounds: 40,
                 relations: :all
               ) == {:ok, answer}

        assert {:error, %Error{kind: :no_fixpoint}} =
                 Reference.solve(Herbrand.TestCheck.check!(program), %{"edge" => chain},
                   mode: mode,
                   max_rounds: 5
                 )

        assert {:ok, ^answer} =
                 Reference.solve(Herbrand.TestCheck.check!(program), %{"edge" => chain},
                   mode: mode,
                   max_rounds: :infinity,
                   relations: :all
                 )
      end
    end
  end

  describe "options and inputs that are malformed" do
    test "an option solve/3 does not have, or a value an option does not take, raises" do
      for opts <- [
            [mode: :seminaive],
            [relations: :every],
            [max_rounds: 0],
            [max_rounds: 1.5],
            [chek: false],
            [:naive],
            %{mode: :naive}
          ] do
        assert_raise ArgumentError, fn ->
          Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), @edges, opts)
        end
      end

      assert_raise ArgumentError, ~r/`:chek` is no option/, fn ->
        Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), @edges, chek: false)
      end
    end

    test "inputs that are no map raise" do
      assert_raise ArgumentError, fn ->
        Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), [{"edge", []}])
      end
    end
  end

  describe "what is refused" do
    test "a program the checker refuses, with what it found" do
      program =
        parse("""
        .decl edge(x: symbol, y: symbol) mutable
        .input edge
        .decl out(x: symbol)
        .output out
        out(z) :- edge(x, y).
        """)

      assert {:error, [%Herbrand.Diagnostic{code: "H0601"} | _]} =
               Herbrand.Check.check(program, interface: false)

      # A program nothing checked is no program to solve, and nothing
      # here checks one.
      assert_raise ArgumentError,
                   ~r/Herbrand\.Check\.check.*Herbrand\.Elaborated\.unchecked/s,
                   fn ->
                     Reference.solve(program, @edges)
                   end

      # Unchecked, the same fault is found when the rule is put in order.
      assert {:error, %Error{kind: :unsafe}} =
               Reference.solve(Herbrand.Elaborated.unchecked(program), @edges)
    end

    test "a lattice value read in its own recursion in a way that is not monotone" do
      program = parse(@bounded_depth)

      assert {:error, [%Herbrand.Diagnostic{code: "H0703"} | _]} =
               Herbrand.Check.check(program, interface: false)
    end

    test "rows for a relation that is no input" do
      assert {:error, %Error{kind: :bad_input, message: message}} =
               Reference.solve(
                 Herbrand.TestCheck.check!(parse(@reach)),
                 Map.put(@edges, "reach", [["a", "b"]])
               )

      assert message =~ "`reach`"

      assert {:error, %Error{kind: :bad_input}} =
               Reference.solve(
                 Herbrand.TestCheck.check!(parse(@reach)),
                 Map.put(@edges, "nothing", [])
               )
    end

    test "a name that is no string, rows that are no list, and one relation given twice" do
      for inputs <- [
            %{edge: [["a", "b"]]},
            %{"edge" => nil},
            %{"edge" => %{}},
            %{"edge" => [["a", "b"] | :more]},
            %{"edge" => [["a", "b"]], "EDGE" => [["b", "c"]]}
          ] do
        assert {:error, %Error{kind: :bad_input}} =
                 Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), inputs),
               inspect(inputs)
      end

      assert {:error, %Error{message: message}} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), %{
                 "edge" => [],
                 "Edge" => []
               })

      assert message =~ "one relation"
    end

    test "a string that is not text" do
      assert {:error, %Error{kind: :bad_input}} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), %{
                 "edge" => [[<<255, 97>>, "b"]]
               })
    end

    test "a row that is not of its relation's columns" do
      for row <- [["a"], ["a", 1], ["a", "b", "c"], "ab", [:a, :b]] do
        assert {:error, %Error{kind: :bad_input}} =
                 Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), %{"edge" => [row]}),
               inspect(row)
      end
    end

    test "an input an output depends on that is not given" do
      assert {:error, %Error{kind: :missing_input, message: message}} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@reach)), %{})

      assert message =~ "`edge`"
    end

    test "what the reference does not hold" do
      # A float's power is the platform's in its last bits, and `ord` an
      # engine's own numbering.
      for {column, value} <- [
            {"f64", "1.5 ^ 2.0"},
            {"number", "ord(x)"}
          ] do
        program =
          parse("""
          .decl edge(x: symbol, y: symbol) mutable
          .input edge
          .decl out(x: symbol, v: #{column})
          .output out
          out(x, #{value}) :- edge(x, _).
          """)

        assert {:error, %Error{kind: :unsupported}} =
                 Reference.solve(Herbrand.Elaborated.unchecked(program), @edges),
               value
      end
    end

    test "rows that are no values of an input's union or list type" do
      shapes = fn rows ->
        program = %IR.Program{
          statements: [
            %IR.TypeDecl{
              name: "shape",
              kind: :alias,
              type: {:union, [{"circle", [{"r", :int32}]}, {"dot", []}]}
            },
            %IR.TypeDecl{name: "shapes", kind: :alias, type: {:list, {:named, "shape"}, nil}},
            %IR.Relation{
              name: "given",
              fields: [%IR.Field{name: "shapes", type: {:named, "shapes"}}],
              mode: :mutable
            },
            %IR.Input{relation: "given"},
            %IR.Relation{name: "radius", fields: [%IR.Field{name: "r", type: :int32}]},
            %IR.Output{relation: "radius"},
            %IR.Rule{
              heads: [%IR.Atom{relation: "radius", args: [%IR.Var{name: "r"}]}],
              body: [
                %IR.Atom{
                  relation: "given",
                  args: [
                    %IR.Cons{
                      head: %IR.Wildcard{},
                      tail: %IR.Cons{
                        head: %IR.Construct{constructor: "circle", args: [%IR.Var{name: "r"}]},
                        tail: %IR.Wildcard{}
                      }
                    }
                  ]
                }
              ]
            }
          ]
        }

        Reference.solve(Herbrand.TestCheck.check!(program), %{"given" => rows})
      end

      assert shapes.([[[{:dot}, {:circle, 3}]], [[{:circle, 1}]], [[]]]) ==
               {:ok, %{"radius" => [[3]]}}

      for row <- [[[{:circle, "3"}]], [[{:square, 1}]], [[{:circle}]], [{:dot}], [[1 | 2]]] do
        assert {:error, %Error{kind: :bad_input}} = shapes.([row]), inspect(row)
      end
    end

    test "a float inside an input's union value or list is held as its type holds it" do
      var = &%IR.Var{name: &1}
      field = &%IR.Field{name: &1, type: &2}

      program = %IR.Program{
        statements: [
          %IR.TypeDecl{name: "pt", kind: :alias, type: {:union, [{"at", [{"x", :f32}]}]}},
          %IR.TypeDecl{name: "fs", kind: :alias, type: {:list, :f32, nil}},
          %IR.Relation{name: "given", fields: [field.("p", {:named, "pt"})], mode: :mutable},
          %IR.Input{relation: "given"},
          %IR.Relation{name: "listed", fields: [field.("l", {:named, "fs"})], mode: :mutable},
          %IR.Input{relation: "listed"},
          %IR.Relation{name: "a", fields: [field.("x", :f32)], mode: :mutable},
          %IR.Input{relation: "a"},
          %IR.Relation{name: "xs", fields: [field.("x", :f32)]},
          %IR.Output{relation: "xs"},
          %IR.Relation{name: "both", fields: [field.("x", :f32)]},
          %IR.Output{relation: "both"},
          %IR.Relation{name: "heads", fields: [field.("x", :f32)]},
          %IR.Output{relation: "heads"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "xs", args: [var.("x")]}],
            body: [
              %IR.Atom{
                relation: "given",
                args: [%IR.Construct{constructor: "at", args: [var.("x")]}]
              }
            ]
          },
          %IR.Rule{
            heads: [%IR.Atom{relation: "both", args: [var.("x")]}],
            body: [
              %IR.Atom{
                relation: "given",
                args: [%IR.Construct{constructor: "at", args: [var.("x")]}]
              },
              %IR.Atom{relation: "a", args: [var.("x")]}
            ]
          },
          %IR.Rule{
            heads: [%IR.Atom{relation: "heads", args: [var.("x")]}],
            body: [
              %IR.Atom{
                relation: "listed",
                args: [%IR.Cons{head: var.("x"), tail: %IR.Wildcard{}}]
              }
            ]
          }
        ]
      }

      assert {:ok, rows} =
               Reference.solve(Herbrand.TestCheck.check!(program), %{
                 "given" => [[{:at, -0.0}], [{:at, 0.0}], [{:at, 0.1}]],
                 "listed" => [[[-0.0]], [[0.0, 0.1]]],
                 "a" => [[0.0], [0.1]]
               })

      # One zero, and `0.1` as the `f32` nearest it, which is what the
      # scalar column `a` holds too: the join finds both.
      tenth = Value.float(0.1, :f32)
      assert [[zero], [^tenth]] = rows["xs"]
      assert zero === 0.0
      assert rows["both"] == rows["xs"]
      assert [[head]] = rows["heads"]
      assert head === 0.0
    end

    test "a negated atom over a term with no value holds of nothing, with rows or none" do
      var = &%IR.Var{name: &1}
      field = &%IR.Field{name: &1, type: &2}

      # `r + 2147483647` leaves its width for every `r` above zero, so
      # the term is no value, and its negation holds of none either.
      program = %IR.Program{
        statements: [
          %IR.TypeDecl{
            name: "shape",
            kind: :alias,
            type: {:union, [{"circle", [{"r", :int32}]}]}
          },
          %IR.Relation{name: "n", fields: [field.("r", :int32)], mode: :mutable},
          %IR.Input{relation: "n"},
          %IR.Relation{name: "seen", fields: [field.("s", {:named, "shape"})], mode: :mutable},
          %IR.Input{relation: "seen"},
          %IR.Relation{name: "unseen", fields: [field.("r", :int32)]},
          %IR.Output{relation: "unseen"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "unseen", args: [var.("r")]}],
            body: [
              %IR.Atom{relation: "n", args: [var.("r")]},
              %IR.Not{
                literal: %IR.Atom{
                  relation: "seen",
                  args: [
                    %IR.Construct{
                      constructor: "circle",
                      args: [
                        %IR.BinOp{op: :add, left: var.("r"), right: %IR.Int{value: 2_147_483_647}}
                      ]
                    }
                  ]
                }
              }
            ]
          }
        ]
      }

      for seen <- [[], [[{:circle, 5}]]] do
        assert Reference.solve(Herbrand.Elaborated.unchecked(program), %{
                 "n" => [[0], [1]],
                 "seen" => seen
               }) ==
                 {:ok, %{"unseen" => [[0]]}},
               inspect(seen)
      end
    end

    test "names that do not resolve, unchecked" do
      program = %IR.Program{
        statements: [
          %IR.Relation{name: "out", fields: [%IR.Field{name: "x", type: :symbol}]},
          %IR.Output{relation: "out"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "out", args: [%IR.Var{name: "x"}]}],
            body: [%IR.Atom{relation: "missing", args: [%IR.Var{name: "x"}]}]
          }
        ]
      }

      assert {:error, %Error{kind: :unresolved}} =
               Reference.solve(Herbrand.Elaborated.unchecked(program), %{})

      # A program whose components do not hold together is no program
      # to elaborate, checked or not.
      assert_raise Herbrand.Program.Error, ~r/no component is named `Missing`/, fn ->
        Herbrand.Elaborated.unchecked(%IR.Program{
          statements: [%IR.Init{name: "i", component: "Missing"}]
        })
      end
    end

    test "a value that doubles each round, past the parts a solve allows" do
      program =
        Parser.parse_string!("""
        .decl n(x: number) mutable
        .input n
        .decl any(x: number)
        .output any
        """).program

      tree =
        {:union,
         [{"leaf", []}, {"fork", [{"left", {:named, "tree"}}, {"right", {:named, "tree"}}]}]}

      t = %IR.Var{name: "t"}

      doubled = %IR.Program{
        statements:
          program.statements ++
            [
              %IR.TypeDecl{name: "tree", kind: :alias, type: tree},
              %IR.Relation{
                name: "grown",
                fields: [%IR.Field{name: "tree", type: {:named, "tree"}}]
              },
              %IR.Rule{
                heads: [
                  %IR.Atom{
                    relation: "grown",
                    args: [%IR.Construct{constructor: "leaf", args: []}]
                  }
                ],
                body: [%IR.Atom{relation: "n", args: [%IR.Wildcard{}]}]
              },
              %IR.Rule{
                heads: [
                  %IR.Atom{
                    relation: "grown",
                    args: [%IR.Construct{constructor: "fork", args: [t, t]}]
                  }
                ],
                body: [%IR.Atom{relation: "grown", args: [t]}]
              },
              %IR.Rule{
                heads: [%IR.Atom{relation: "any", args: [%IR.Var{name: "x"}]}],
                body: [
                  %IR.Atom{relation: "n", args: [%IR.Var{name: "x"}]},
                  %IR.Atom{relation: "grown", args: [%IR.Wildcard{}]}
                ]
              }
            ]
      }

      # The checker warns of it and accepts it, and the type has no bound
      # to stop at: the solve ends all the same, and says why.
      elaborated = Herbrand.TestCheck.check!(doubled)

      assert {:error, %Error{kind: :value_size, message: message}} =
               Reference.solve(elaborated, %{"n" => [[1]]})

      assert message =~ "more than 100000 parts"

      assert {:error, %Error{kind: :value_size}} =
               Reference.solve(elaborated, %{"n" => [[1]]}, max_value_size: 7)

      # Nothing to derive from, nothing built.
      assert Reference.solve(elaborated, %{"n" => []}) == {:ok, %{"any" => []}}

      assert_raise ArgumentError, ~r/`:max_value_size` takes a positive integer/, fn ->
        Reference.solve(elaborated, %{"n" => []}, max_value_size: 0)
      end
    end

    test "a negation inside its own recursion, unchecked" do
      program =
        parse("""
        .decl edge(x: symbol, y: symbol) mutable
        .input edge
        .decl p(x: symbol)
        .output p
        p(x) :- edge(x, _), !p(x).
        """)

      assert {:error, %Error{kind: :unstratified}} =
               Reference.solve(Herbrand.Elaborated.unchecked(program), @edges)
    end

    test "a program that is not whole raises" do
      program = %IR.Program{statements: [%IR.Include{unit: "other.dl"}]}

      assert_raise ArgumentError, fn ->
        Reference.solve(Herbrand.Elaborated.unchecked(program), %{})
      end
    end
  end

  describe "Value.arith/4" do
    @max 2_147_483_647
    @min -2_147_483_648

    test "a result inside the width is itself" do
      assert Value.arith(:add, :int32, @max - 1, 1) == @max
      assert Value.arith(:sub, :int32, @min + 1, 1) == @min
      assert Value.arith(:mul, :int64, @max, 2) == 2 * @max
      assert Value.arith(:div, :int32, -7, 2) == -3
      assert Value.arith(:mod, :int32, -7, 2) == -1
      assert Value.arith(:mod, :int32, @min, -1) == 0
      assert Value.arith(:div, :int32, 1, 0) == :none
      assert Value.arith(:mod, :int32, 1, 0) == :none
    end

    test "a result outside the width has no value" do
      for {op, type, a, b} <- [
            {:add, :int32, @max, 1},
            {:sub, :int32, @min, 1},
            {:mul, :int32, @max, 2},
            {:mul, :int32, @min, 2},
            {:div, :int32, @min, -1},
            {:pow, :int32, 2, 31},
            {:pow, :int32, 3, 31},
            {:pow, :int32, 31, 31},
            {:bshl, :int32, 1_073_741_824, 1},
            {:add, :uint8, 255, 1},
            {:sub, :uint8, 0, 1},
            {:add, :int64, 9_223_372_036_854_775_807, 1}
          ] do
        assert Value.arith(op, type, a, b) == :none, inspect({op, type, a, b})
      end
    end

    test "powers, shifts and bits" do
      assert Value.arith(:pow, :int32, -2, 31) == @min
      assert Value.arith(:pow, :int32, 0, 0) == 1
      assert Value.arith(:pow, :int32, 3, -2) == 0
      assert Value.arith(:pow, :int32, -1, -3) == -1
      assert Value.arith(:pow, :int32, -1, @min) == 1
      assert Value.arith(:pow, :int32, 1, @min) == 1

      # The bases whose every power is 1 or 0 are answered without
      # multiplying them out, in an unsigned type too.
      assert Value.arith(:pow, :uint64, 1, 4_000_000_000_000) == 1
      assert Value.arith(:pow, :uint64, 0, 4_000_000_000_000) == 0
      assert Value.arith(:pow, :uint8, 2, 4_000_000_000_000) == :none

      # As FlowLog's generic engine answers for -8, 5 and a count of 33.
      assert Value.arith(:bshl, :int32, -8, 1) == -16
      assert Value.arith(:bshr, :int32, -8, 1) == -4
      assert Value.arith(:bshru, :int32, -8, 1) == 2_147_483_644
      assert Value.arith(:bshru, :int32, -8, 32) == -8
      assert Value.arith(:bshru, :uint8, 255, 1) == 127
      assert Value.arith(:bshl, :int32, 5, 33) == 10
      assert Value.arith(:band, :int32, -8, 6) == 0
      assert Value.arith(:bor, :int32, -8, 6) == -2
      assert Value.arith(:bxor, :int32, 5, 6) == 3
    end

    test "a sum is taken in the integers before it is held to its width" do
      assert Value.sum([@max, 1, -1], :int32) == @max
      assert Value.sum([@max, 1], :int32) == :none
      assert Value.sum([], :int32) == 0
    end
  end

  describe "Value's strings" do
    test "a pattern is held to the whole string" do
      assert Value.match?(Value.pattern("a.*"), "abc")
      refute Value.match?(Value.pattern("b"), "abc")
      refute Value.match?(Value.pattern("a.*"), "a\nb")
      refute Value.match?(Value.pattern("a"), "a\n")
      assert Value.match?(Value.pattern("a|b"), "b")
      refute Value.match?(Value.pattern("a|b"), "ab")
      assert Value.pattern("(") == :invalid
      # A source that is no pattern alone is none inside the group that
      # holds it to the whole string.
      assert Value.pattern("a)|(?:b") == :invalid
      assert Value.pattern("a)(b") == :invalid
      refute Value.match?(:invalid, "(")
      refute Value.match?(Value.pattern(".*"), <<255>>)
    end

    test "lengths and substrings count characters" do
      assert Value.strlen("héllo") == 5
      assert Value.strlen("é") == 2
      assert Value.substr("héllo", 1, 2) == "él"
      assert Value.substr("abc", 3, 5) == ""
      assert Value.substr("abc", 4, 0) == :none
      assert Value.substr("abc", 0, -1) == :none
      assert Value.contains?("", "") and Value.contains?("b", "abc")
      refute Value.contains?("abc", "b")
    end
  end

  describe "a stop, published" do
    # A recursion held to three rows, and a relation of each standing
    # over it: one that never reads it, one that reads its rows, a
    # lattice over them, and ones that negate it, count it, read the
    # lattice's value, or read a withheld relation.
    @stopped """
    .decl edge(a: number, b: number) mutable
    .input edge
    .decl node(a: number) mutable
    .input node
    .decl reach(a: number, b: number)
    reach(a, b) :- edge(a, b).
    reach(a, c) :- reach(a, b), edge(b, c).
    .decl seen(a: number)
    seen(a) :- node(a).
    .decl from(a: number)
    from(a) :- reach(a, _).
    .decl best(a: number, b: max<number>)
    best(a, b) :- reach(a, b).
    .decl apart(a: number)
    apart(a) :- node(a), !reach(a, _).
    .decl sized(a: number, n: number)
    sized(a, n) :- node(a), n = count : { reach(a, _) }.
    .decl far(a: number, b: number)
    far(a, b) :- best(a, b).
    .decl over(a: number)
    over(a) :- apart(a).
    .decl later(a: number, b: number)
    later(a, b) :- seen(a), edge(a, b).
    later(a, c) :- later(a, b), edge(b, c).
    .output reach
    .output seen
    .output from
    .output best
    .output apart
    .output sized
    .output far
    .output over
    .output later
    """

    @limited @stopped <> ".limitsize reach(n=5)\n"

    # A chain of five nodes: ten pairs reach each other.
    @chain %{"edge" => for(n <- 1..4, do: [n, n + 1]), "node" => for(n <- 1..5, do: [n])}

    test "is asked for: a limit alone answers no row" do
      assert {:limit, %{relation: "reach", limit: 5, rows: rows} = exceeded} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), @chain)

      assert rows > 5

      assert {:stopped, ^exceeded, %{standing: _, rows: _}} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), @chain,
                 stopped: :published
               )

      # A solve within its limits is the same either way.
      short = %{"edge" => [[1, 2]], "node" => [[1]]}

      assert Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), short,
               stopped: :published
             ) ==
               Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), short)

      assert_raise ArgumentError, ~r/`:stopped` takes/, fn ->
        Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), short, stopped: true)
      end
    end

    test "gives each relation the standing its rules' reads leave it" do
      for mode <- [:semi_naive, :naive] do
        assert {:stopped, _exceeded, %{standing: standing}} =
                 Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), @chain,
                   stopped: :published,
                   mode: mode
                 )

        assert standing == %{
                 "reach" => :prefix,
                 "seen" => :whole,
                 "from" => :prefix,
                 "best" => :bound,
                 "apart" => :withheld,
                 "sized" => :withheld,
                 "far" => :withheld,
                 "over" => :withheld,
                 "later" => :prefix
               }
      end
    end

    test "answers rows of the fixpoint for what stands, and none of what is withheld" do
      {:ok, whole} = Reference.solve(Herbrand.TestCheck.check!(parse(@stopped)), @chain)

      for mode <- [:semi_naive, :naive] do
        assert {:stopped, %{rows: held}, %{standing: standing, rows: rows}} =
                 Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), @chain,
                   stopped: :published,
                   mode: mode
                 )

        assert Map.keys(rows) == for({name, at} <- Enum.sort(standing), at != :withheld, do: name)

        # The rows that passed the limit are there, and the recursion
        # is short of its fixpoint.
        assert length(rows["reach"]) == held
        assert length(rows["reach"]) < length(whole["reach"])
        assert rows["seen"] == whole["seen"]

        for name <- ~w[reach from later] do
          assert rows[name] -- whole[name] == [], name
        end

        # What is derived from the prefix is derived from all of it.
        assert rows["from"] == rows["reach"] |> Enum.map(&[hd(&1)]) |> Enum.uniq()

        # A lattice's value is one derived for its key: the whole
        # relation's is that or better.
        for [key, value] <- rows["best"] do
          assert [[^key, best]] = Enum.filter(whole["best"], &(hd(&1) == key))
          assert best >= value
        end

        # A recursion that begins after the stop holds its first round.
        assert rows["later"] == @chain["edge"]
      end
    end

    test "leaves whole a relation past its limit outside any recursion, and what reads it" do
      program =
        parse("""
        .decl edge(a: number, b: number) mutable
        .input edge
        .decl step(a: number, b: number)
        step(a, b) :- edge(a, b).
        .limitsize step(n=2)
        .decl ends(a: number)
        ends(b) :- edge(_, b), !step(b, _).
        .decl reach(a: number, b: number)
        reach(a, b) :- step(a, b).
        reach(a, c) :- reach(a, b), step(b, c).
        .decl last(a: number)
        last(b) :- step(_, b), !reach(b, _).
        .output step
        .output ends
        .output reach
        .output last
        """)

      assert {:stopped, %{relation: "step", rows: 4}, %{standing: standing, rows: rows}} =
               Reference.solve(Herbrand.TestCheck.check!(program), Map.take(@chain, ["edge"]),
                 stopped: :published
               )

      # The relation holds every row it has, so a negation of it is
      # sound; the recursion after it is cut, and a negation of that is
      # not.
      assert standing == %{
               "step" => :whole,
               "ends" => :whole,
               "reach" => :prefix,
               "last" => :withheld
             }

      assert rows == %{"step" => @chain["edge"], "ends" => [[5]], "reach" => @chain["edge"]}
    end

    test "answers the relations asked for" do
      assert {:stopped, _exceeded, %{standing: standing, rows: rows}} =
               Reference.solve(Herbrand.TestCheck.check!(parse(@limited)), @chain,
                 stopped: :published,
                 relations: :all
               )

      assert standing["edge"] == :whole and standing["node"] == :whole
      assert rows["edge"] == @chain["edge"]
    end
  end

  describe "bounds" do
    alias Herbrand.Conformance.Bounds

    test "a list past its type's bound, or a value past its type's limit, is the answer" do
      walk = Herbrand.Link.link!(Bounds.Walk)
      chain = fn count -> for i <- 1..count//1, do: ["n#{i}", "n#{i + 1}"] end

      assert {:ok, %{"path" => [_ | _]}} =
               Reference.solve(Herbrand.TestCheck.check!(walk), %{
                 "n" => [],
                 "edge" => chain.(3)
               })

      assert Reference.solve(Herbrand.TestCheck.check!(walk), %{"n" => [], "edge" => chain.(4)}) ==
               {:bound, "names"}

      trail = Herbrand.Link.link!(Bounds.Trail)

      assert Reference.solve(Herbrand.TestCheck.check!(trail), %{
               "n" => [],
               "edge" => chain.(4)
             }) == {:bound, "trail"}
    end

    test "both modes end a recursion that builds for ever at its bound" do
      round = %{"n" => [], "edge" => [["n1", "n2"], ["n2", "n1"]]}

      for module <- [Bounds.Walk, Bounds.Trail], mode <- [:semi_naive, :naive] do
        assert {:bound, _type} =
                 Reference.solve(Herbrand.TestCheck.check!(Herbrand.Link.link!(module)), round,
                   mode: mode
                 )
      end
    end

    test "an input's values are built by the solve that reads them" do
      program = %IR.Program{
        statements: [
          %IR.TypeDecl{name: "names", kind: :alias, type: {:list, :symbol, 2}, bound: 3},
          %IR.Relation{
            name: "given",
            fields: [%IR.Field{name: "names", type: {:named, "names"}}],
            mode: :mutable
          },
          %IR.Input{relation: "given"},
          %IR.Relation{name: "out", fields: [%IR.Field{name: "names", type: {:named, "names"}}]},
          %IR.Output{relation: "out"},
          %IR.Rule{
            heads: [%IR.Atom{relation: "out", args: [%IR.Var{name: "x"}]}],
            body: [%IR.Atom{relation: "given", args: [%IR.Var{name: "x"}]}]
          }
        ]
      }

      solve = &Reference.solve(Herbrand.TestCheck.check!(program), %{"given" => &1})

      assert solve.([[["a", "b"]], [["b"]], [[]]]) ==
               {:ok, %{"out" => [[[]], [["a", "b"]], [["b"]]]}}

      # Three elements are past the bound of two.
      assert solve.([[["a", "b", "c"]]]) == {:bound, "names"}

      # `["a", "b"]`, `["b"]`, `["c", "b"]` are three lists, and `["d"]`
      # is a fourth.
      assert {:ok, _rows} = solve.([[["a", "b"]], [["c", "b"]]])
      assert solve.([[["a", "b"]], [["c", "b"]], [["d"]]]) == {:bound, "names"}
    end
  end
end
