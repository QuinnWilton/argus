defmodule Herbrand.CheckDialectTest do
  @moduledoc """
  What `Herbrand.Check` says of ranges, inline relations and the
  functions between numeric types, and where it says it: at the
  construct the author wrote, for a fault that writing an inline
  relation into its reader makes too.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Link

  # Each case: what it shows, its module, and the module's source.
  @cases [
    {"a range in a head", "RangeHead",
     """
     defmodule Herbrand.CheckDialectTest.RangeHead do
       use Herbrand.Rules

       input n(x: number)
       relation out(x: number, y: number)
       output out

       rule out(x, bshl(1, range(0, x))) do
         n(x)
       end
     end
     """},
    {"an inline relation that is an output", "InlineOutput",
     """
     defmodule Herbrand.CheckDialectTest.InlineOutput do
       use Herbrand.Rules

       input n(x: number)
       relation small(x: number), inline: true
       output small
       relation kept(x: number)
       output kept

       rule small(x) do
         n(x)
         x < 3
       end

       rule kept(x), do: n(x)
     end
     """},
    {"an inline relation that reads itself through another", "InlineCycle",
     """
     defmodule Herbrand.CheckDialectTest.InlineCycle do
       use Herbrand.Rules

       input n(x: number)
       relation even(x: number), inline: true
       relation odd(x: number), inline: true
       relation out(x: number)
       output out

       fact even(0)

       rule even(x) do
         odd(y)
         x = y + 1
       end

       rule odd(x) do
         even(y)
         x = y + 1
       end

       rule out(x) do
         n(x)
         even(x)
       end
     end
     """},
    {"a negated inline relation whose rule needs its reader", "InlineNegated",
     """
     defmodule Herbrand.CheckDialectTest.InlineNegated do
       use Herbrand.Rules

       input n(x: number)
       relation small(x: number), inline: true
       relation out(x: number)
       output out

       rule small(x) do
         n(y)
         x < y
       end

       rule out(x) do
         n(x)
         not small(x)
       end
     end
     """},
    {"a negated inline relation of tests with a column no value is given", "InlineNegatedBlank",
     """
     defmodule Herbrand.CheckDialectTest.InlineNegatedBlank do
       use Herbrand.Rules

       input n(x: number)
       relation under(x: number, y: number), inline: true
       relation out(x: number)
       output out

       rule under(x, y), do: x < y

       rule out(x) do
         n(x)
         not under(x, _)
       end
     end
     """},
    {"a reader that gives an inline rule's variable no value", "InlineReader",
     """
     defmodule Herbrand.CheckDialectTest.InlineReader do
       use Herbrand.Rules

       input n(x: number)
       relation between(x: number, y: number), inline: true
       relation out(x: number, y: number)
       output out

       rule between(x, y), do: x < y

       rule out(x, y) do
         n(x)
         between(x, y)
       end
     end
     """},
    {"a reader's own fault where no rule of the inline relation fits its atom", "InlineApart",
     """
     defmodule Herbrand.CheckDialectTest.InlineApart do
       use Herbrand.Rules

       input n(x: number, y: number)
       relation one(x: number, y: number), inline: true
       relation out(x: number)
       output out
       relation kept(x: number)
       output kept

       fact one(1, 5)

       rule out(x) do
         n(x, _)
         x = "three"
         one(x, 0)
       end

       rule kept(x), do: n(x, _)
     end
     """},
    {"a variable left to an inline rule that cannot hold of the atom's constant",
     "InlineApartUnbound",
     """
     defmodule Herbrand.CheckDialectTest.InlineApartUnbound do
       use Herbrand.Rules

       input n(x: number)
       relation pick(x: number, k: number), inline: true
       relation out(x: number)
       output out

       rule pick(x, 2), do: n(x)
       rule pick(x, 1), do: x < 3

       rule out(x), do: pick(x, 2)
     end
     """},
    {"an integer of another type than an inline relation's column, at the atom", "InlineWidth",
     """
     defmodule Herbrand.CheckDialectTest.InlineWidth do
       use Herbrand.Rules

       input n(x: number)
       input w(y: int64)
       relation under(a: number, b: number), inline: true
       relation out(x: number)
       output out

       rule under(a, b), do: a < b

       rule out(x) do
         n(x)
         w(y)
         under(x, y)
       end
     end
     """},
    {"an inline rule's equality that would give a head's variable a value its column lacks",
     "InlineGiven",
     """
     defmodule Herbrand.CheckDialectTest.InlineGiven do
       use Herbrand.Rules

       input n(x: number)
       relation eq(v: int8, x: number), inline: true
       relation out(v: number)
       output out

       rule eq(v, x), do: v = x

       rule out(v) do
         n(x)
         eq(v, x)
       end
     end
     """},
    {"a negated inline test of a variable nothing gives a value", "InlineNegationGives",
     """
     defmodule Herbrand.CheckDialectTest.InlineNegationGives do
       use Herbrand.Rules

       input n(x: number)
       relation apart(x: number, y: number), inline: true
       relation out(x: number)
       output out

       rule apart(x, y), do: x != y

       rule out(x) do
         n(x)
         not apart(x, y)
       end
     end
     """},
    {"a type error inside an inline relation's rule, where it is written", "InlineTyped",
     """
     defmodule Herbrand.CheckDialectTest.InlineTyped do
       use Herbrand.Rules

       input n(x: number)
       relation named(x: number), inline: true
       relation out(x: number)
       output out

       rule named(x) do
         n(x)
         x = "three"
       end

       rule out(x) do
         n(x)
         named(x)
       end
     end
     """},
    {"a relation named as a range's relations are", "RangeReserved",
     """
     defmodule Herbrand.CheckDialectTest.RangeReserved do
       use Herbrand.Rules

       input n(x: number)
       relation herbrand__range0(x: number)
       output herbrand__range0

       rule herbrand__range0(v) do
         n(x)
         v = range(0, x)
       end
     end
     """},
    {"min of a number and a float", "Mixed",
     """
     defmodule Herbrand.CheckDialectTest.Mixed do
       use Herbrand.Rules

       input n(x: number, y: f64)
       relation out(x: number)
       output out

       rule out(min(x, y)) do
         n(x, y)
       end
     end
     """},
    {"trunc of an integer", "Whole",
     """
     defmodule Herbrand.CheckDialectTest.Whole do
       use Herbrand.Rules

       input n(x: number, y: f64)
       relation out(x: number)
       output out

       rule out(trunc(x)) do
         n(x, _)
       end
     end
     """}
  ]

  # What each case's one error is: its code, the line it is at, and
  # words of its message and of its notes or help.
  @expected %{
    "RangeHead" => {"H0905", 8, "`range` stands in a head", "bind a variable first"},
    "InlineOutput" =>
      {"H0901", 5, "the inline relation `small` is an output", "is never computed"},
    "InlineNegated" =>
      {"H0904", 9, "a rule of the inline relation `small` does not stand alone",
       "is read by a negation or an aggregate"},
    "InlineNegatedBlank" =>
      {"H0904", 9, "a rule of the inline relation `under` does not stand alone",
       "gives every column a value"},
    "InlineReader" => {"H0601", 11, "the head's variable `y` is bound by no literal", "binds"},
    "InlineApart" => {"H0404", 15, "a `number` is compared with a `symbol`", "never equal"},
    "InlineApartUnbound" =>
      {"H0614", 12, "the head's variable `x` is bound by no literal of the body",
       "an inline relation's rule comes to"},
    "InlineWidth" => {"H0401", 15, "field types disagree", "`y` is a `number` here (`under.b`)"},
    "InlineGiven" =>
      {"H0414", 9, "a `number` is derived where `eq.v` holds a `int8`", "v = to_int8(x)"},
    "InlineNegationGives" =>
      {"H0602", 13, "`y` is read by the negated atom `apart` and bound by no positive atom", nil},
    "InlineTyped" => {"H0404", 11, "a `number` is compared with a `symbol`", "never equal"},
    "RangeReserved" =>
      {"H1115", 5, "`herbrand__range0` has a name that lowering a range makes", "herbrand__"},
    "Mixed" => {"H0411", 8, "`min` is given a `number` and a `f64`", "to_float(n)"},
    "Whole" => {"H0411", 8, "`trunc` is given a `number` and takes a float", nil}
  }

  defp errors(entry, source) do
    file = "lib/rules/#{Macro.underscore(entry)}.ex"
    Code.compile_string(source, file)
    {:ok, linked} = Link.trace(Module.concat(__MODULE__, entry))
    {Enum.filter(Check.diagnostics(linked), &Diagnostic.error?/1), %{file => source}}
  end

  for {title, entry, source} <- @cases, is_map_key(@expected, entry) do
    test title do
      {errors, sources} = errors(unquote(entry), unquote(source))
      {code, line, message, said} = Map.fetch!(@expected, unquote(entry))

      assert [%Diagnostic{code: ^code} = diagnostic] = errors
      assert diagnostic.span.line == line
      assert diagnostic.message =~ message

      if said do
        rendered = Diagnostic.format(diagnostic, sources: sources)
        assert rendered =~ said
      end
    end
  end

  test "each inline relation of a cycle is named, with the path back to it" do
    {_title, entry, source} = List.keyfind(@cases, "InlineCycle", 1)
    {errors, _sources} = errors(entry, source)

    assert [
             %Diagnostic{code: "H0903", message: "the inline relation `even` reads itself"} = even,
             %Diagnostic{code: "H0903", message: "the inline relation `odd` reads itself"}
           ] = errors

    assert "it reads `odd`, which reads `even`" in even.notes
  end

  test "an inline relation that checks draws no warning for being read nowhere but inline" do
    source = """
    defmodule Herbrand.CheckDialectTest.Clean do
      use Herbrand.Rules

      input n(x: number, y: number)
      relation less(x: number, y: number), inline: true
      relation out(x: number, y: number)
      output out

      rule less(x, y), do: x < y

      rule out(x, y) do
        n(x, y)
        less(x, y)
      end
    end
    """

    Code.compile_string(source, "lib/rules/clean.ex")
    {:ok, linked} = Link.trace(Herbrand.CheckDialectTest.Clean)
    assert Check.diagnostics(linked) == []
  end

  test "an inline rule's values are of its head's columns, where only its reader binds them" do
    source = """
    defmodule Herbrand.CheckDialectTest.Given do
      use Herbrand.Rules

      type names :: list(symbol)
      type sized :: record(n: number, names: names)
      type held :: whole(sized: sized) | none()

      input n(x: number)
      relation holds(held: held)
      relation named(held: held, size: number), inline: true
      relation bare(sized: sized, size: number), inline: true
      relation out(size: number)
      output out

      rule holds({:whole, {x, []}}), do: n(x)

      rule named(held, size) do
        held = {:whole, {size, names}}
        names != []
      end

      rule bare(sized, size) do
        sized = {size, names}
        names = []
      end

      rule out(size) do
        holds(held)
        named(held, size)
      end

      rule out(size) do
        holds({:whole, sized})
        bare(sized, size)
      end
    end
    """

    Code.compile_string(source, "lib/rules/given.ex")
    {:ok, linked} = Link.trace(Herbrand.CheckDialectTest.Given)
    assert Check.diagnostics(linked) == []
  end
end
