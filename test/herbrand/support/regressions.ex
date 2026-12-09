defmodule Herbrand.Test.Regressions do
  @moduledoc """
  Programs the mutation property once failed on, each the least program
  of a fault since fixed: the checker accepted it and a lowering could
  not run it. `Herbrand.InvariantsPropertyTest` holds each to the
  property still, by name, whatever the generators come to make.
  """

  alias Herbrand.IR

  defmodule ValueColumnRetyped do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | unit()

    input seen(text: symbol)

    # A record where the column holds a union.
    relation held(n: number, item: item)
    rule held(1, {3, []}), do: seen(_)
    output held
  end

  defmodule CastValueCompared do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | wrap(inner: item) | unit()

    input given(item: item)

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

    input pair(a: number, b: number)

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

    input edge(from: symbol, to: symbol)

    # A record that holds a list, held apart from a string.
    relation out(to: symbol)
    rule out(to), do: edge("b", to) and to != {2, ["a"]}
    output out
  end

  defmodule InlineColumnUnnamed do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    # The head's second variable is named by no literal: the rule
    # leaves it to its reader, and this reader reads past it.
    relation known(a: number, b: number), inline: true
    rule known(x, y), do: pair(x, _)

    relation out(a: number, b: number)
    rule out(x, y), do: pair(x, y) and known(y, _)
    output out
  end

  defmodule FieldApartSettled do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | pair(first: item, rest: items) | unit()
    type items :: list(item)

    input given(item: item, items: items)

    relation out(item: item)

    # The value held apart is a term an equality gives it, so the field
    # read out of it to be compared is a list the rule spells.
    rule out(first) do
      given(first, rest)
      whole = {:pair, first, [{:leaf, 0} | rest]}
      whole != {:pair, _, []}
    end

    output out
  end

  defmodule ImpossibleUnbound do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    relation out(a: number, b: number)

    # The second alternative binds no `y`, and no row matches either.
    rule out(x, y), do: (pair(x, y) or pair(x, _)) and 1 < 1
    rule out(x, y), do: pair(x, y)
    output out
  end

  defmodule RangeCastTested do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    # The value held to the range is named a wider type than its ends'.
    relation out(a: number, b: number)
    rule out(x, y), do: pair(x, y) and as(y, int64) = range(x, 5)
    output out
  end

  defmodule InlineRangeWidened do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    # The head's column is wider than the range's ends, and the reader
    # leaves the variable to the range.
    relation below(v: int64, x: number), inline: true
    rule below(v, x), do: v = range(0, x)

    relation out(v: int64, x: number)
    rule out(v, x), do: pair(x, _) and below(v, x)
    output out
  end

  defmodule DoublingQuieted do
    @moduledoc false
    use Herbrand.Rules

    type item :: leaf(n: number) | pair(first: item, rest: items) | unit()
    type items :: list(item, max: 1)

    input given(item: item)

    # The list's `max:` is on the cycle the rule builds round, which
    # quiets the growth lint, and stops no list of one.
    relation grown(item: item, depth: number)
    rule grown(item, 0), do: given(item)
    rule grown({:pair, item, [item]}, depth + 1), do: grown(item, depth)
    output grown
  end

  defmodule InlineApartUnread do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    relation one(a: number, b: number), inline: true
    fact one(1, 5)

    # No rule of `one` has a 0 there, so the rule derives nothing. The
    # regression gives its first atom a column more than `pair` has,
    # which a rule module is refused for where it is linked.
    relation out(a: number, b: number)
    rule out(x, y), do: pair(x, y) and one(x, 0)
    output out

    relation kept(a: number, b: number)
    rule kept(x, y), do: pair(x, y)
    output kept
  end

  defmodule InlineApartUnbound do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    # The second rule leaves `x` to its reader, and cannot hold of a 2.
    relation pick(x: number, k: number), inline: true
    rule pick(x, 2), do: pair(x, _)
    rule pick(x, 1), do: x < 3

    relation out(x: number)
    rule out(x), do: pick(x, 2)
    output out
  end

  defmodule LatticeReadWidened do
    @moduledoc false
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    input start(at: symbol, depth: number)
    input cap(depth: int64)

    # The least depth is a `number`, and is compared with an `int64`
    # inside the recursion that derives it.
    relation dist(at: symbol, depth: min(number))
    relation near(at: symbol)

    rule dist(at, depth), do: start(at, depth)
    rule dist(to, depth + 1), do: dist(from, depth) and edge(from, to) and near(from)
    rule near(at), do: dist(at, depth) and cap(most) and depth < most

    output dist
  end

  defmodule InlineWidthRead do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)
    input wide(a: int64)

    relation under(a: number, b: number), inline: true
    rule under(a, b), do: a < b

    # The second argument is an `int64`, and the column a `number`.
    relation out(a: number)
    rule out(x), do: pair(x, _) and wide(y) and under(x, y)
    output out
  end

  defmodule InlineEqualityGiven do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    # The reader leaves `v`, of an `int8` column, to the equality.
    relation same(v: int8, x: number), inline: true
    rule same(v, x), do: v = x

    relation out(v: number)
    rule out(v), do: pair(x, _) and same(v, x)
    output out
  end

  defmodule InlineCastUnread do
    @moduledoc false
    use Herbrand.Rules

    input pair(a: number, b: number)

    # The head holds `y` in two columns, one of them as a value of it
    # that always has one, and its body names it nowhere: the reader
    # reads neither column.
    relation cast(a: int64, b: number), inline: true
    rule cast(as(y, int64), y), do: pair(_, _)

    relation out(a: number)
    rule out(a), do: pair(a, _) and cast(_, _)
    output out
  end

  # The next three hold a variable written once in a reader, which the
  # rule module warns of (`H0613`): written `_`, each is another program
  # (the first is then `:inline_column_unnamed`'s, and the second a `_`
  # under `not`). They are compiled as they are read, the warning
  # captured, so that the suite compiles with no warning.
  @inline_column_unread """
  input pair(a: number, b: number)

  # The rule names its head's first variable nowhere, and its reader
  # has a variable there that nothing gives a value.
  relation later(a: number, b: number, c: number), inline: true
  rule later(a, b, c), do: c = b + 1

  relation out(b: number, c: number)
  rule out(y, z), do: pair(_, y) and later(x, y, z)
  output out
  """

  @inline_negation_gives """
  input pair(a: number, b: number)

  relation apart(a: number, b: number), inline: true
  rule apart(x, y), do: x != y

  # Nothing gives `y` a value, and the negation written in is `x = y`.
  relation out(a: number)
  rule out(x), do: pair(x, _) and not apart(x, y)
  output out
  """

  @inline_column_twice """
  input pair(a: number, b: number)

  # The rule's head holds `y` in two columns and its body names it
  # nowhere, and the reader has `_` in one of the two and a variable
  # nothing gives a value in the other.
  relation dup(a: number, b: number, c: number), inline: true
  rule dup(x, y, y), do: pair(x, _)

  relation out(a: number)
  rule out(a), do: pair(a, _) and dup(a, z, _)
  output out
  """

  @doc "The regressions' names."
  @spec names() :: [atom(), ...]
  def names,
    do: [
      :value_left_unlowered,
      :cast_value_compared,
      :inline_range_negated,
      :record_compared,
      :inline_column_unnamed,
      :field_apart_settled,
      :impossible_unbound,
      :range_cast_tested,
      :inline_range_widened,
      :doubling_quieted,
      :inline_apart_unread,
      :inline_apart_unbound,
      :lattice_read_widened,
      :inline_width_read,
      :inline_equality_given,
      :inline_column_unread,
      :inline_negation_gives,
      :inline_column_twice,
      :inline_cast_unread
    ]

  @doc """
  The program of the regression named, with inputs it is solved over:

    * `:value_left_unlowered` — a record written where a column holds a
      union, which the checker now refuses (`H1109`);
    * `:cast_value_compared` — a variable cast to its own type and held
      apart from a term, beside a negated atom of a value;
    * `:inline_range_negated` — an inline relation nothing reads, whose
      rule negates an inline relation that tests a range;
    * `:record_compared` — a record that holds a list, compared with a
      value of another type (a variable renamed), which the checker now
      refuses (`H1109`);
    * `:inline_column_unnamed` — an inline rule whose head holds a
      variable no literal of it names, read with `_` there: the
      checker accepts it, and the reference engine, which reads an
      inline relation from its definition, once asked the variable for
      a value nothing gives;
    * `:field_apart_settled` — a value held apart from a term with `_`,
      where an equality gives the value a term: the list read out of it
      to be compared says no type of its own, and the lowering refused
      the program for it. Found by the values' properties on the floor
      toolchain, at one seed;
    * `:impossible_unbound` — a rule a comparison of constants makes
      impossible, with a head variable no literal binds: the checker
      dropped the rule unread, as FlowLog does, and the reference
      engine refused it. The checker now refuses it (`H0614`);
    * `:range_cast_tested` — a value named a wider type and held to a
      range (`as(y, int64) = range(x, 5)`): the elaboration cast the
      range to the type the two meet at, and no reader knew a range
      under a cast. Found by the mutation property at one seed, which
      the floor toolchain's run of the suite drew;
    * `:inline_range_widened` — an inline rule whose range gives a
      variable of a wider column of its head its numbers: the same
      cast, in a rule whose reader leaves the variable to the range;
    * `:doubling_quieted` — a recursion that holds a value in the next
      twice, round a cycle of types a list's `max:` is on: the growth
      lint is quiet (`H1116` reads a bound on the cycle as one that
      may stop it), the program is accepted, and the reference engine
      ends the solve as `:value_size`, which the property took for a
      crash where it takes `:no_fixpoint` for an answer. Found by the
      mutation property at one seed in some thousands of runs;
    * `:inline_apart_unread` — a rule that reads an inline relation
      with a constant no rule of the relation has there: written in, it
      was no rule at all, so the checker read none of its literals, and
      the reference engine, which reads the rule as written, refused an
      atom of a column too many. The checker now reads the rule
      written in with the two constants held equal, and refuses the
      atom (`H0103`). Found by the mutation property at one seed in
      some thousands of runs;
    * `:inline_apart_unbound` — the same, of a variable: a rule of the
      inline relation that leaves a variable to its reader and cannot
      hold of the atom's constant, beside one that binds it. The
      reference engine refused the variable no literal of that rule
      binds, and FlowLog was never given the rule. The checker now
      refuses it (`H0614`);
    * `:lattice_read_widened` — a lattice value compared, inside the
      recursion that derives it, with an integer of a wider type. The
      read is monotone, the cast the elaboration writes round it is as
      the value, and the conversion the lowering for FlowLog writes in
      the cast's place was a function like any other to the check of
      lattice reads: the lowered program was refused (`H0703`) where
      the written one was accepted. Found by the mutation property at
      one seed in some thousands of runs;
    * `:inline_width_read` — an inline relation read with an integer
      of another type than its column's. The checker read the rule
      written in, where the two types meet, and the inline rule is
      widened once, by its columns: FlowLog refused the rule written
      in (`Int32 < Int64`). The checker now refuses the atom (`H0401`),
      as it refuses any atom's;
    * `:inline_equality_given` — an inline rule that holds a variable
      of a narrow column equal to a wider value, read by a rule that
      leaves the variable to it: the cast the elaboration wrote stood
      round the variable the equality was to give a value, and no
      engine ran the rule. The checker now refuses the equality
      (`H0414`). Both were found by reading, not by a property: no
      generator read an inline relation at another width than its
      columns' until `GenerateWidths.retyped/2`;
    * `:inline_column_unread` — a column of an inline relation that its
      rule names in no literal, read with a variable that nothing gives
      a value: the rule holds whatever its reader has there, and the
      checker accepts the reader. The reference engine held the
      reader's variable equal to the rule's, neither of which anything
      binds, and refused the rule as unsafe, where it read past a `_`
      (`:inline_column_unnamed`). Found by the mutation property once
      the programs over several integer types were among its families:
      the atom that bound the variable deleted;
    * `:inline_negation_gives` — a negated atom of an inline relation
      of tests, with a variable nothing gives a value: written in, the
      negation of `x != y` is `x = y`, an equality that gave the
      variable one, so the checker accepted the rule and FlowLog
      derived a row for every `x`, where the reference engine refused
      a negation of a variable with no value. The checker now refuses
      it (`H0602`), as it refuses any negated atom's. Found by the
      mutation property over the programs of several integer types:
      the atom that bound the variable deleted;
    * `:inline_column_twice` — a column as `:inline_column_unread`'s,
      of a variable the inline rule's head holds in two columns, read
      with `_` in one: the reference engine read past the `_`, held the
      reader's variable equal to the rule's, which it counted as named
      twice, and refused the rule as unsafe. Found by reading the fix of
      `:inline_column_unread`, which counted the `_`'s column among
      those that name the variable;
    * `:inline_cast_unread` — a column as `:inline_column_twice`'s,
      whose head has a cast of the variable (`as(y, int64)`) in one of
      the two columns: the reference engine read past a `_` only
      against a variable, held the `_` to the cast having a value, and
      refused the rule as unsafe, where the inline pass reads past a
      value that always has one. Found by the mutation property (a
      cast added to the head of `:inline_column_twice`'s shape).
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

  def program(:field_apart_settled) do
    {Herbrand.Link.link!(FieldApartSettled),
     %{"given" => [[{:unit}, []], [{:leaf, 1}, [{:unit}]]]}}
  end

  def program(:impossible_unbound),
    do: {Herbrand.Link.link!(ImpossibleUnbound), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:range_cast_tested),
    do: {Herbrand.Link.link!(RangeCastTested), %{"pair" => [[1, 2], [2, 3], [-3, 3]]}}

  def program(:inline_range_widened),
    do: {Herbrand.Link.link!(InlineRangeWidened), %{"pair" => [[1, 2], [2, 3], [-3, 3]]}}

  def program(:inline_apart_unread) do
    %IR.Program{statements: statements} = program = Herbrand.Link.link!(InlineApartUnread)

    statements =
      Enum.map(statements, fn
        %IR.Rule{heads: [%IR.Atom{relation: "out"}], body: [%IR.Atom{args: args} = pair | rest]} =
            rule ->
          %{rule | body: [%{pair | args: args ++ [%IR.Int{value: 7}]} | rest]}

        statement ->
          statement
      end)

    {%{program | statements: statements}, %{"pair" => [[1, 2], [2, 3]]}}
  end

  def program(:inline_apart_unbound),
    do: {Herbrand.Link.link!(InlineApartUnbound), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:lattice_read_widened) do
    {Herbrand.Link.link!(LatticeReadWidened),
     %{
       "edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["d", "e"]],
       "start" => [["a", 0], ["d", 10]],
       "cap" => [[3]]
     }}
  end

  def program(:inline_width_read) do
    {Herbrand.Link.link!(InlineWidthRead), %{"pair" => [[1, 2], [2, 3]], "wide" => [[2], [9]]}}
  end

  def program(:inline_equality_given),
    do: {Herbrand.Link.link!(InlineEqualityGiven), %{"pair" => [[1, 2], [300, 3]]}}

  def program(:inline_column_unread),
    do: {warned(@inline_column_unread, "x"), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:inline_negation_gives),
    do: {warned(@inline_negation_gives, "y"), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:inline_column_twice),
    do: {warned(@inline_column_twice, "z"), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:inline_cast_unread),
    do: {Herbrand.Link.link!(InlineCastUnread), %{"pair" => [[1, 2], [2, 3]]}}

  def program(:doubling_quieted),
    do: {Herbrand.Link.link!(DoublingQuieted), %{"given" => [[{:unit}], [{:leaf, 1}]]}}

  def program(:record_compared),
    do: {Herbrand.Link.link!(RecordCompared), %{"edge" => [["b", "c"]]}}

  # A rule module of `body`, compiled under a name of its own so that
  # tests beside one another never redefine it, and linked. The one
  # warning it is to give, of the variable `lone` used once, is the
  # program's point; any other diagnostic is the regression broken.
  defp warned(body, lone) do
    module = Module.concat(__MODULE__, "Warned#{System.unique_integer([:positive])}")

    source = """
    defmodule #{inspect(module)} do
      use Herbrand.Rules

    #{body}
    end
    """

    {_modules, diagnostics} =
      Code.with_diagnostics(fn -> Code.compile_string(source, "regressions.ex") end)

    expected = "the variable `#{lone}` is used once"

    warned? =
      match?([%{severity: :warning}], diagnostics) and
        String.starts_with?(hd(diagnostics).message, expected)

    if not warned?,
      do: raise("#{inspect(module)} was to warn #{expected}, alone: #{inspect(diagnostics)}")

    Herbrand.Link.link!(module)
  end
end
