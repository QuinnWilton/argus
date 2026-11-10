defmodule Herbrand.ReferenceTest do
  @moduledoc """
  `Herbrand.Reference.solve/3` as a function: its answers' shapes, its
  options, and each way it refuses a program or its inputs. What the
  answers are is held by the semantics' cases
  (`Herbrand.ReferenceCasesTest`).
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
      assert Reference.solve(parse(@reach), @edges) == {:ok, %{"far" => [["c"], ["d"]]}}
    end

    test "both modes give one answer" do
      program = parse(@reach)
      assert Reference.solve(program, @edges, mode: :naive) == Reference.solve(program, @edges)
    end

    test "answers every relation an output depends on when asked" do
      assert {:ok, rows} = Reference.solve(parse(@reach), @edges, relations: :all)
      assert Map.keys(rows) == ["edge", "far", "reach"]
      assert length(rows["reach"]) == 6
    end

    test "an input no output depends on need not be given, is not read, and its readers' " <>
           "limits are not reached" do
      program = parse(@reach)
      inputs = Map.put(@edges, "unread", [[1], [2]])
      assert Reference.solve(program, inputs) == Reference.solve(program, @edges)
    end

    test "names resolve without regard to case" do
      assert Reference.solve(parse(@reach), %{"EDGE" => [["a", "b"], ["b", "c"]]}) ==
               {:ok, %{"far" => [["c"]]}}
    end

    test "a limit reached is an answer of its own, naming the relation" do
      program = parse(String.replace(@reach, ".decl far", ".limitsize reach(n=5)\n.decl far"))

      assert {:limit, %{relation: "reach", limit: 5, rows: rows}} =
               Reference.solve(program, @edges)

      assert rows > 5
      assert {:limit, %{relation: "reach"}} = Reference.solve(program, @edges, mode: :naive)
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

      assert {:error, %Error{kind: :unchecked, diagnostics: [diagnostic | _]} = error} =
               Reference.solve(program, @edges)

      assert diagnostic.code == "H030"
      assert error.message =~ "does not check"

      # Unchecked, the same fault is found when the rule is put in order.
      assert {:error, %Error{kind: :unsafe}} = Reference.solve(program, @edges, check: false)
    end

    test "rows for a relation that is no input" do
      assert {:error, %Error{kind: :bad_input, message: message}} =
               Reference.solve(parse(@reach), Map.put(@edges, "reach", [["a", "b"]]))

      assert message =~ "`reach`"

      assert {:error, %Error{kind: :bad_input}} =
               Reference.solve(parse(@reach), Map.put(@edges, "nothing", []))
    end

    test "a row that is not of its relation's columns" do
      for row <- [["a"], ["a", 1], ["a", "b", "c"], "ab", [:a, :b]] do
        assert {:error, %Error{kind: :bad_input}} =
                 Reference.solve(parse(@reach), %{"edge" => [row]}),
               inspect(row)
      end
    end

    test "an input an output depends on that is not given" do
      assert {:error, %Error{kind: :missing_input, message: message}} =
               Reference.solve(parse(@reach), %{})

      assert message =~ "`edge`"
    end

    test "what the reference does not hold" do
      for {column, value} <- [
            {"f64", "1.5"},
            {"uint64", "hash(x)"},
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
                 Reference.solve(program, @edges, check: false),
               value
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

      assert {:error, %Error{kind: :unresolved}} = Reference.solve(program, %{}, check: false)

      assert {:error, %Error{kind: :unresolved}} =
               Reference.solve(
                 %IR.Program{statements: [%IR.Init{name: "i", component: "Missing"}]},
                 %{},
                 check: false
               )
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
               Reference.solve(program, @edges, check: false)
    end

    test "a program that is not whole raises" do
      program = %IR.Program{statements: [%IR.Include{unit: "other.dl"}]}
      assert_raise ArgumentError, fn -> Reference.solve(program, %{}, check: false) end
    end
  end

  describe "Value.arith/5" do
    @max 2_147_483_647
    @min -2_147_483_648

    test "a result inside the width is itself either way" do
      for overflow <- [:no_row, :wrap] do
        assert Value.arith(:add, :int32, @max - 1, 1, overflow) == @max
        assert Value.arith(:sub, :int32, @min + 1, 1, overflow) == @min
        assert Value.arith(:mul, :int64, @max, 2, overflow) == 2 * @max
        assert Value.arith(:div, :int32, -7, 2, overflow) == -3
        assert Value.arith(:mod, :int32, -7, 2, overflow) == -1
        assert Value.arith(:mod, :int32, @min, -1, overflow) == 0
        assert Value.arith(:div, :int32, 1, 0, overflow) == :none
        assert Value.arith(:mod, :int32, 1, 0, overflow) == :none
      end
    end

    test "a result outside the width has no value, or wraps as FlowLog computes it" do
      # Each wrapped value is what FlowLog's generic engine answers.
      for {op, type, a, b, wrapped} <- [
            {:add, :int32, @max, 1, @min},
            {:sub, :int32, @min, 1, @max},
            {:mul, :int32, @max, 2, -2},
            {:mul, :int32, @min, 2, 0},
            {:div, :int32, @min, -1, @min},
            {:pow, :int32, 2, 31, @min},
            {:pow, :int32, 3, 31, 1_264_544_299},
            {:pow, :int32, 31, 31, -2_010_103_841},
            {:bshl, :int32, 1_073_741_824, 1, @min},
            {:add, :uint8, 255, 1, 0},
            {:sub, :uint8, 0, 1, 255},
            {:add, :int64, 9_223_372_036_854_775_807, 1, -9_223_372_036_854_775_808}
          ] do
        assert Value.arith(op, type, a, b, :no_row) == :none, inspect({op, type, a, b})
        assert Value.arith(op, type, a, b, :wrap) == wrapped, inspect({op, type, a, b})
      end
    end

    test "powers, shifts and bits" do
      assert Value.arith(:pow, :int32, -2, 31, :no_row) == @min
      assert Value.arith(:pow, :int32, 0, 0, :no_row) == 1
      assert Value.arith(:pow, :int32, 3, -2, :no_row) == 0
      assert Value.arith(:pow, :int32, -1, -3, :no_row) == -1
      assert Value.arith(:pow, :int32, -1, @min, :no_row) == 1
      assert Value.arith(:pow, :int32, 1, @min, :no_row) == 1

      # As FlowLog's generic engine answers for -8, 5 and a count of 33.
      assert Value.arith(:bshl, :int32, -8, 1, :no_row) == -16
      assert Value.arith(:bshr, :int32, -8, 1, :no_row) == -4
      assert Value.arith(:bshru, :int32, -8, 1, :no_row) == 2_147_483_644
      assert Value.arith(:bshl, :int32, 5, 33, :no_row) == 10
      assert Value.arith(:band, :int32, -8, 6, :no_row) == 0
      assert Value.arith(:bor, :int32, -8, 6, :no_row) == -2
      assert Value.arith(:bxor, :int32, 5, 6, :no_row) == 3
    end

    test "a sum is taken in the integers before it is held to its width" do
      assert Value.sum([@max, 1, -1], :int32, :no_row) == @max
      assert Value.sum([@max, 1], :int32, :no_row) == :none
      assert Value.sum([@max, 1], :int32, :wrap) == @min
      assert Value.sum([], :int32, :no_row) == 0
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
end
