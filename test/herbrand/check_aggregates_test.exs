defmodule Herbrand.CheckAggregatesTest do
  @moduledoc """
  What the check says of a variable an aggregate shares: with the rule,
  and with another aggregate of the rule, where each is the other's
  outside and the fault names both.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Dl.Parser
  alias Herbrand.Test.CheckCases

  defp diagnostics(source),
    do: Check.diagnostics(Parser.parse_string!(CheckCases.base() <> source).program)

  defp found(diagnostics, code), do: Enum.filter(diagnostics, &(&1.code == code))

  describe "a variable two aggregates share" do
    # An aggregate over the rows of `w` at `key`, as FlowLog's text
    # spells one, and the type of its value.
    defp aggregate(:count, key, _n), do: {"count : w(#{key}, _)", "number"}
    defp aggregate(op, key, n), do: {"#{op} v#{n} : w(#{key}, v#{n})", "int64"}

    defp two(first, second, keys, beside \\ "") do
      {left, p} = aggregate(first, elem(keys, 0), 1)
      {right, q} = aggregate(second, elem(keys, 1), 2)

      diagnostics("""
      .decl two(a: symbol, p: #{p}, q: #{q})
      .output two
      two(a, p, q) :- s(a, _), #{beside}p = #{left}, q = #{right}.
      """)
    end

    property "and nothing binds is said of both, and checks once named apart or bound" do
      ops = [:count, :sum, :min, :max]

      check all(first <- member_of(ops), second <- member_of(ops)) do
        assert [%Diagnostic{code: "H0607"} = shared] =
                 Enum.filter(two(first, second, {"m", "m"}), &Diagnostic.error?/1)

        # Each aggregate is the other's "outside": the fault names the
        # two, and does not send its reader to look for a third place.
        assert shared.message =~ "inside this `#{first}`"
        assert shared.message =~ "`#{second}` of the rule"
        refute shared.message =~ "bound only inside it"
        assert shared.help =~ "apart"

        # Either thing the help says to write is accepted.
        refute Enum.any?(two(first, second, {"m1", "m2"}), &Diagnostic.error?/1)
        refute Enum.any?(two(first, second, {"m", "m"}, "s(m, _), "), &Diagnostic.error?/1)
      end
    end

    test "with the rule is said as bound only inside the aggregate" do
      [shared] =
        found(diagnostics("outw(a, n) :- s(a, _), n = count : w(m, _), m != a.\n"), "H0607")

      assert shared.message ==
               "`m` chooses what `count` is taken over, and is bound only inside it"
    end
  end
end
