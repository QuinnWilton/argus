defmodule Herbrand.Test.KnownFailures do
  @moduledoc """
  The least program of each known failure of the mutation property
  (`Herbrand.Test.Invariants.exceptions/0`), written out: the checker
  accepts each, and each does not run. A fault that is fixed makes its
  program run or be refused, which `Herbrand.InvariantsPropertyTest`
  reports as an exception to take out.
  """

  defmodule ValueColumnRetyped do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | unit()

    relation seen(text: symbol), mode: :mutable
    input seen

    # A record where the column holds a union.
    relation held(n: number, item: item)
    rule held(1, {3, []}), do: seen(_)
    output held
  end

  defmodule CastValueCompared do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | wrap(inner: item) | unit()

    relation given(item: item), mode: :mutable
    input given

    relation out(item: item)

    rule out({:unit}) do
      given({:wrap, inner})
      as(inner, item) != {:wrap, _}
      not given({:unit})
    end

    output out
  end

  defmodule InlineRangeNegated do
    @moduledoc false
    use Herbrand.Rules

    relation pair(a: number, b: number), mode: :mutable
    input pair

    relation below(a: number, b: number), inline: true
    rule below(x, y), do: y = range(0, x)

    # The reader is inline too, and nothing reads it.
    relation apart(a: number, b: number), inline: true
    rule apart(x, y), do: pair(x, z) and not below(z, y) and pair(y, _)

    relation out(a: number, b: number)
    rule out(x, y), do: pair(x, y)
    output out
  end

  @doc "The program of the exception named, with inputs it is solved over."
  @spec program(atom()) :: {Herbrand.IR.Program.t(), Herbrand.Reference.rows()}
  def program(:value_left_unlowered),
    do: {Herbrand.Link.link!(ValueColumnRetyped), %{"seen" => [["a"]]}}

  def program(:cast_value_compared),
    do: {Herbrand.Link.link!(CastValueCompared), %{"given" => [[{:wrap, {:unit}}]]}}

  def program(:inline_range_negated),
    do: {Herbrand.Link.link!(InlineRangeNegated), %{"pair" => [[1, 2], [2, 3]]}}
end
