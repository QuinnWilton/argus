defmodule Herbrand.CheckGrowthTest do
  @moduledoc """
  The growth lint (`H110`, `Herbrand.Check.Growth`): a fixture that is
  reported and one that is not for each clause of its definition, and
  the warning as a reader sees it.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Link

  @types """
  type names :: list(symbol)
  type trail :: start(at: symbol) | step(at: symbol, before: trail)
  type tensor :: tensor(axes: names)
  type outer :: wrap(inner: inner) | none()
  type inner :: hold(outer: outer)
  """

  @relations """
  relation edge(a: symbol, b: symbol), mode: :mutable
  input edge
  """

  # The warnings of a rule module made of the types (or other types),
  # the inputs and `rules`.
  defp growth(rules, types \\ @types) do
    name = "Herbrand.CheckGrowthTest.Rules#{System.unique_integer([:positive])}"

    source = """
    defmodule #{name} do
      use Herbrand.Rules
    #{types}
    #{@relations}
    #{rules}
    end
    """

    Code.compile_string(source, "lib/rules/growth.ex")
    {:ok, linked} = Link.trace(Module.concat([name]))
    diagnostics = Check.diagnostics(linked)
    assert Enum.filter(diagnostics, &Diagnostic.error?/1) == []
    {for(%Diagnostic{code: "H110"} = found <- diagnostics, do: found), source}
  end

  defp messages(rules, types \\ @types) do
    {found, _source} = growth(rules, types)
    Enum.map(found, & &1.message)
  end

  @walk """
  relation walk(at: symbol, how: trail)
  output walk
  rule walk(a, {:start, a}), do: edge(a, _)
  rule walk(b, {:step, b, how}) do
    walk(a, how)
    edge(a, b)
  end
  """

  describe "is reported" do
    test "a union value built around one of the rule's own recursion" do
      assert messages(@walk) == [
               "this rule builds a `trail` around `how`, a `trail` of its own recursion, " <>
                 "and nothing bounds how far"
             ]
    end

    test "a list built on a tail of the rule's own recursion" do
      assert [message] =
               messages("""
               relation path(at: symbol, seen: names)
               output path
               rule path(a, []), do: edge(a, _)
               rule path(b, [a | seen]) do
                 path(a, seen)
                 edge(a, b)
               end
               """)

      assert message =~ "builds a `names` around `seen`, a `names`"
    end

    test "a build through a recursion of two relations" do
      assert [_one, _other] =
               messages("""
               relation even(at: symbol, how: trail)
               relation odd(at: symbol, how: trail)
               output even
               rule even(a, {:start, a}), do: edge(a, _)
               rule odd(b, {:step, b, how}) do
                 even(a, how)
                 edge(a, b)
               end
               rule even(b, {:step, b, how}) do
                 odd(a, how)
                 edge(a, b)
               end
               """)
    end

    test "a term an equality gives a head variable" do
      assert [_found] =
               messages("""
               relation walk(at: symbol, how: trail)
               output walk
               rule walk(a, {:start, a}), do: edge(a, _)
               rule walk(b, next) do
                 walk(a, how)
                 edge(a, b)
                 next = {:step, b, how}
               end
               """)
    end

    test "a value taken out of a term the recursion gave, and wrapped again" do
      assert [_found] =
               messages("""
               relation walk(at: symbol, how: trail)
               output walk
               rule walk(a, {:start, a}), do: edge(a, _)
               rule walk(b, {:step, b, {:step, a, before}}) do
                 walk(a, {:step, _, before})
                 edge(a, b)
               end
               """)
    end

    test "a build around a value of another type of the same cycle" do
      assert [message] =
               messages("""
               relation held(at: symbol, value: outer)
               output held
               rule held(a, {:none}), do: edge(a, _)
               rule held(b, {:wrap, {:hold, value}}) do
                 held(a, value)
                 edge(a, b)
               end
               """)

      assert message =~ "builds a `outer` around `value`, a `outer`"
    end
  end

  describe "is not reported" do
    test "a build outside any recursion" do
      assert messages("""
             relation walk(at: symbol, how: trail)
             relation far(at: symbol, how: trail)
             output far
             rule walk(a, {:start, a}), do: edge(a, _)
             rule far(b, {:step, b, how}) do
               walk(a, how)
               edge(a, b)
             end
             """) == []
    end

    test "a build in a recursion around a value of an earlier stratum" do
      assert messages("""
             relation seed(at: symbol, how: trail)
             relation reach(at: symbol, how: trail)
             output reach
             rule seed(a, {:start, a}), do: edge(a, _)
             rule reach(a, how), do: seed(a, how)
             rule reach(b, {:step, b, how}) do
               reach(a, _)
               seed(a, how)
               edge(a, b)
             end
             """) == []
    end

    test "a head that spells again what its body matched" do
      assert messages("""
             relation walk(at: symbol, how: trail)
             output walk
             rule walk(a, {:step, a, {:start, a}}), do: edge(a, _)
             rule walk(b, {:step, a, how}) do
               walk(a, {:step, a, how})
               edge(a, b)
             end
             """) == []
    end

    test "a build around a value whose type cannot hold the built type" do
      assert messages("""
             relation shaped(at: symbol, names: names, tensor: tensor)
             output shaped
             rule shaped(a, [a], {:tensor, [a]}), do: edge(a, _)
             rule shaped(b, names, {:tensor, names}) do
               shaped(a, names, _)
               edge(a, b)
             end
             """) == []
    end

    test "a build on a cycle with a list that bounds its length" do
      types = String.replace(@types, "list(symbol)", "list(symbol, max: 6)")

      assert messages(
               """
               relation path(at: symbol, seen: names)
               output path
               rule path(a, []), do: edge(a, _)
               rule path(b, [a | seen]) do
                 path(a, seen)
                 edge(a, b)
               end
               """,
               types
             ) == []
    end

    test "a build on a cycle with a type that limits its values" do
      types = String.replace(@types, "before: trail)", "before: trail), limit: 100")
      assert messages(@walk, types) == []

      # A bound on any type of the cycle quiets a build on it.
      types = String.replace(@types, "hold(outer: outer)", "hold(outer: outer), limit: 100")

      assert messages(
               """
               relation held(at: symbol, value: outer)
               output held
               rule held(a, {:none}), do: edge(a, _)
               rule held(b, {:wrap, {:hold, value}}) do
                 held(a, value)
                 edge(a, b)
               end
               """,
               types
             ) == []
    end

    test "a counter the lint does not read stops no report" do
      assert [_found] =
               messages("""
               relation walk(at: symbol, depth: number, how: trail)
               output walk
               rule walk(a, 0, {:start, a}), do: edge(a, _)
               rule walk(b, depth + 1, {:step, b, how}) do
                 walk(a, depth, how)
                 edge(a, b)
                 depth < 5
               end
               """)
    end

    test "a program with no union and no list type" do
      assert messages(
               """
               relation reach(a: symbol, b: symbol)
               output reach
               rule reach(a, b), do: edge(a, b)
               rule reach(a, c) do
                 reach(a, b)
                 edge(b, c)
               end
               """,
               ""
             ) == []
    end
  end

  test "is a warning at the term that builds, and says the two ways to bound it" do
    {[found], source} = growth(@walk)

    assert found.severity == :warning
    rendered = Diagnostic.format(found, sources: %{"lib/rules/growth.ex" => source})

    assert rendered =~ "warning[H110]"
    assert rendered =~ "rule walk(b, {:step, b, how}) do"
    assert rendered =~ "a new `trail` for every `how` the recursion finds"
    assert rendered =~ "a `trail` holds a `trail`, so its values have no end"
    assert found.help =~ "list(e, max: n)"
    assert found.help =~ "type trail :: ..., limit: n"
  end
end
