defmodule Herbrand.Test.Regressions do
  @moduledoc """
  Programs the mutation property once failed on, each the least program
  of a fault since fixed: the checker accepted it and a lowering could
  not run it. `Herbrand.InvariantsPropertyTest` holds each to the
  property still, by name, whatever the generators come to make.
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

  defmodule RecordCompared do
    @moduledoc false
    use Herbrand.Rules

    type names :: list(symbol)

    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge

    # A record that holds a list, held apart from a string.
    relation out(to: symbol)
    rule out(to), do: edge("b", to) and to != {2, ["a"]}
    output out
  end

  defmodule InlineColumnUnnamed do
    @moduledoc false
    use Herbrand.Rules

    relation pair(a: number, b: number), mode: :mutable
    input pair

    # The head's second variable is named by no literal: the rule
    # leaves it to its reader, and this reader reads past it.
    relation known(a: number, b: number), inline: true
    rule known(x, y), do: pair(x, _)

    relation out(a: number, b: number)
    rule out(x, y), do: pair(x, y) and known(y, _)
    output out
  end

  @doc "The regressions' names."
  @spec names() :: [atom(), ...]
  def names,
    do: [
      :value_left_unlowered,
      :cast_value_compared,
      :inline_range_negated,
      :record_compared,
      :inline_column_unnamed
    ]

  @doc """
  The program of the regression named, with inputs it is solved over:

    * `:value_left_unlowered` — a record written where a column holds a
      union, which the checker now refuses (`H102`);
    * `:cast_value_compared` — a variable cast to its own type and held
      apart from a term, beside a negated atom of a value;
    * `:inline_range_negated` — an inline relation nothing reads, whose
      rule negates an inline relation that tests a range;
    * `:record_compared` — a record that holds a list, compared with a
      value of another type (a variable renamed), which the checker now
      refuses (`H102`);
    * `:inline_column_unnamed` — an inline rule whose head holds a
      variable no literal of it names, read with `_` there: the
      checker accepts it, and the reference engine, which reads an
      inline relation from its definition, once asked the variable for
      a value nothing gives.
  """
  @spec program(atom()) :: {Herbrand.IR.Program.t(), Herbrand.Reference.rows()}
  def program(:value_left_unlowered),
    do: {Herbrand.Link.link!(ValueColumnRetyped), %{"seen" => [["a"]]}}

  def program(:cast_value_compared),
    do: {Herbrand.Link.link!(CastValueCompared), %{"given" => [[{:wrap, {:unit}}]]}}

  def program(:inline_range_negated),
    do: {Herbrand.Link.link!(InlineRangeNegated), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:inline_column_unnamed),
    do: {Herbrand.Link.link!(InlineColumnUnnamed), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:record_compared),
    do: {Herbrand.Link.link!(RecordCompared), %{"edge" => [["b", "c"]]}}
end
