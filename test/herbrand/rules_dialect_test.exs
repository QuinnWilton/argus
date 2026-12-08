defmodule Herbrand.RulesDialectTest do
  @moduledoc """
  What the rule macros make of floats, the operators, whole aggregates,
  ranges and `inline: true`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.IR

  defmodule Spelled do
    use Herbrand.Rules

    input n(x: number, y: number)
    input f(x: f64)

    relation less(x: number, y: number), inline: true
    rule less(x, y), do: x < y

    relation floats(a: f64, b: f64, c: f64)
    rule floats(1.5, -0.25, x / 3.4e38), do: f(x)

    relation ops(a: number, b: number, c: number)
    rule ops(x / y, rem(x, y), div(x, y) ** 2), do: n(x, y)

    relation bits(a: number, b: number, c: number)
    rule bits(band(x, y) ||| bxor(x, 1), bnot(x) &&& bsl(y, 2), -x <<< bshru(y, 1)), do: n(x, y)

    relation both(a: number, b: number)
    rule both(min(x, y), max(x, y, 3)), do: n(x, y)

    relation counted(a: number, b: number, c: number)

    rule counted(x, total, least) do
      n(x, _)
      total = count(n(x, y) and n(y, z) and y < z)
      least = min(w, over: n(x, w) and w > 0)
    end

    relation summed(a: number)
    rule summed(sum(y * 2, over: n(_, y))), do: n(_, _)

    relation usual(a: number, b: f64, c: f32)

    rule usual(x, mean(y, over: n(x, y)), narrow) do
      n(x, _)
      narrow = mean(z * 2, over: n(x, z) and z > 0)
    end

    relation ranged(a: number, b: number)

    rule ranged(x, at) do
      n(x, y)
      at = range(x, y)
      less(x, at)
    end
  end

  defmodule Means do
    use Herbrand.Rules

    input n(x: number, y: number)

    relation usual(a: number, b: f64, c: f32)
    output usual

    rule usual(x, mean(y, over: n(x, y)), narrow) do
      n(x, _)
      narrow = mean(z * 2, over: n(x, z) and z > 0)
    end
  end

  defp rule(relation) do
    Enum.find(Spelled.__herbrand__(:ir).statements, fn
      %IR.Rule{heads: [%IR.Atom{relation: ^relation}]} -> true
      _other -> false
    end)
  end

  defp v(name), do: %IR.Var{name: name}
  defp op(op, left, right), do: %IR.BinOp{op: op, left: left, right: right}

  test "a float is the shortest decimal that reads back, written out in full" do
    assert %IR.Rule{heads: [%IR.Atom{args: [a, b, c]}]} = rule("floats")
    assert a == %IR.Float{text: "1.5"}
    assert b == %IR.Float{text: "-0.25"}

    assert c ==
             op(:div, v("x"), %IR.Float{text: "340000000000000000000000000000000000000.0"})
  end

  test "division, remainder and power, by Elixir's operators and words" do
    assert %IR.Rule{heads: [%IR.Atom{args: args}]} = rule("ops")

    assert args == [
             op(:div, v("x"), v("y")),
             op(:mod, v("x"), v("y")),
             op(:pow, op(:div, v("x"), v("y")), %IR.Int{value: 2})
           ]
  end

  test "the bit operators, by FlowLog's words and by Elixir's" do
    assert %IR.Rule{heads: [%IR.Atom{args: [a, b, c]}]} = rule("bits")
    assert a == op(:bor, op(:band, v("x"), v("y")), op(:bxor, v("x"), %IR.Int{value: 1}))

    assert b ==
             op(
               :band,
               op(:bxor, v("x"), %IR.Int{value: -1}),
               op(:bshl, v("y"), %IR.Int{value: 2})
             )

    assert c ==
             op(
               :bshl,
               op(:sub, %IR.Int{value: 0}, v("x")),
               op(:bshru, v("y"), %IR.Int{value: 1})
             )
  end

  test "`min` and `max` of values are functions, and with `over:` aggregates" do
    assert %IR.Rule{heads: [%IR.Atom{args: [least, greatest]}]} = rule("both")
    assert least == %IR.Call{name: "min", args: [v("x"), v("y")]}
    assert greatest == %IR.Call{name: "max", args: [v("x"), v("y"), %IR.Int{value: 3}]}

    assert %IR.Rule{body: [_atom, total, least]} = rule("counted")

    assert %IR.Compare{right: %IR.Aggregate{op: :count, target: nil, body: [_, _, compare]}} =
             total

    assert compare == %IR.Compare{op: :lt, left: v("y"), right: v("z")}

    assert %IR.Compare{right: %IR.Aggregate{op: :min, target: target, body: [_atom, _test]}} =
             least

    assert target == v("w")

    assert %IR.Rule{heads: [%IR.Atom{args: [%IR.Aggregate{op: :sum, target: target}]}]} =
             rule("summed")

    assert target == op(:mul, v("y"), %IR.Int{value: 2})
  end

  test "`mean` with `over:` is an aggregate, a float of its column's width" do
    assert %IR.Rule{heads: [%IR.Atom{args: [_x, wide, _narrow]}], body: [_atom, narrow]} =
             rule("usual")

    assert %IR.Aggregate{op: :mean, target: target, body: [_atom]} = wide
    assert target == v("y")

    assert %IR.Compare{right: %IR.Aggregate{op: :mean, target: target, body: [_atom, _test]}} =
             narrow

    assert target == op(:mul, v("z"), %IR.Int{value: 2})

    # A mean of whole numbers is no whole number, and is rounded once
    # to its column's width. Over no match it has no value: the rule
    # derives no row for `2`, whose numbers are not above zero.
    assert {:ok, %{"usual" => rows}} =
             Herbrand.solve(Means, %{n: [[1, 1], [1, 2], [1, 7], [2, -4]]})

    third = 10 / 3
    <<narrow::float-32>> = <<20 / 3::float-32>>
    assert rows == [[1, third, narrow]]
  end

  test "a range is a call, and an inline relation says so" do
    assert %IR.Rule{body: [_n, range, _less]} = rule("ranged")

    assert range == %IR.Compare{
             op: :eq,
             left: v("at"),
             right: %IR.Call{name: "range", args: [v("x"), v("y")]}
           }

    assert %IR.Relation{inline: true} =
             Enum.find(
               Spelled.__herbrand__(:ir).statements,
               &match?(%IR.Relation{name: "less"}, &1)
             )

    assert %IR.Relation{inline: false} =
             Enum.find(Spelled.__herbrand__(:ir).statements, &match?(%IR.Relation{name: "n"}, &1))
  end

  defp compile_error(body) do
    source = """
    defmodule Herbrand.RulesDialectTest.Refused#{System.unique_integer([:positive])} do
      use Herbrand.Rules
      relation n(x: number, y: number)
      relation out(x: number)
    #{body}
    end
    """

    assert_raise CompileError, fn -> Code.compile_string(source, "lib/rules/refused.ex") end
  end

  test "what the macros refuse" do
    # An aggregate ranges over atoms and comparisons, and negates no atom.
    assert compile_error("rule out(c), do: c = count(n(x, y) or n(y, x))").description =~
             "not `or`"

    assert compile_error("rule out(c), do: c = count(n(x, y) and not n(y, x))").description =~
             "cannot negate the atom `n`"

    # A float's whole part is spelled as Elixir spells it.
    assert compile_error("rule out(ftoi(x)), do: n(x, _)").description =~ "`trunc(x)`"

    # `over:` is the one option an aggregate takes.
    assert compile_error("rule out(c), do: c = min(x, of: n(x, y))").description =~
             "min(value, over: atom(...) and ...)"

    assert compile_error("relation other(x: number), inline: :yes").description =~
             "`inline: true`"

    # A head's variable that no literal binds, where the relation is not inline.
    assert compile_error("rule out(x), do: x < 3").description =~
             "the head's variable `x` is bound by no literal"
  end
end
