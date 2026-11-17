defmodule Herbrand.Pass.ConstructorsTest.Chain do
  @moduledoc false
  use Herbrand.Rules

  type path :: here() | via(step: symbol, rest: path)

  relation edge(x: symbol, y: symbol), mode: :mutable
  input edge
  relation walk(to: symbol, path: path)
  relation long(to: symbol)

  rule walk(x, {:here}), do: edge(x, _)

  rule walk(y, {:via, y, p}) do
    walk(x, p)
    edge(x, y)
  end

  rule long(x), do: walk(x, {:via, _, {:via, _, _}})

  output walk
  output long
end

defmodule Herbrand.Pass.ConstructorsTest.Pairs do
  @moduledoc false
  use Herbrand.Rules

  type names :: list(symbol)
  type shape :: circle(r: number) | square(side: number)

  relation n(x: number), mode: :mutable
  input n
  relation s(x: symbol), mode: :mutable
  input s
  relation made(x: number, shape: shape)
  relation one(x: symbol, names: names)
  relation dead(x: number, shape: shape)

  rule made(x, {:circle, x}), do: n(x)
  rule made(x, {:square, x}), do: n(x)
  rule one(x, [x]), do: s(x)
  rule dead(x, {:square, x + 1}), do: n(x)

  output made
  output one
end

defmodule Herbrand.Pass.ConstructorsTest.Steps do
  @moduledoc false
  use Herbrand.Rules

  type grade :: mark(of: symbol, by: symbol)

  relation edge(x: symbol, y: symbol), mode: :mutable
  input edge
  relation first(x: symbol, grade: grade)
  relation second(x: symbol, grade: grade)
  relation third(x: symbol, grade: grade)
  relation seen(x: symbol)
  relation late(x: symbol)

  # A value of two atoms' variables is built where its rule derives: at
  # three levels here, a negation between each two.
  rule first(x, {:mark, x, y}) do
    edge(x, _)
    edge(_, y)
    x < y
  end

  rule second(x, {:mark, x, y}) do
    edge(x, _)
    edge(_, y)
    not first(x, _)
  end

  rule seen(x), do: second(_, {:mark, x, _})

  rule third(x, {:mark, x, y}) do
    edge(x, _)
    edge(_, y)
    not seen(x)
  end

  rule late(x), do: third(x, _)

  output seen
  output late
end

defmodule Herbrand.Pass.ConstructorsTest.Reach do
  @moduledoc false
  use Herbrand.Rules

  type source :: param(pos: symbol) | result(call: symbol) | pair(call: symbol, pos: symbol)

  relation call(site: symbol, from: symbol, to: symbol), mode: :mutable
  input call
  relation entry(func: symbol), mode: :mutable
  input entry
  relation reaches(func: symbol, source: source)

  rule reaches(f, {:param, f}), do: entry(f)

  # One atom binds the term's variable, and it is no part of the
  # recursion.
  rule reaches(f, {:result, c}) do
    call(c, f, g)
    reaches(g, _)
  end

  # Two atoms bind it: the one inside the recursion and one outside.
  rule reaches(f, {:param, g}) do
    reaches(g, {:result, _})
    call(_, f, g)
  end

  # No one atom binds both variables.
  rule reaches(f, {:pair, c, g}) do
    call(c, f, _)
    reaches(g, {:param, _})
  end

  # Only an atom of the recursion binds it.
  rule reaches(f, {:pair, "self", f}) do
    reaches(f, {:pair, _, _})
  end

  # The recursion takes a result and a param apart, by their fields:
  # what has their values built ahead of it.
  rule reaches(f, {:pair, c, k}) do
    reaches(f, {:result, c})
    reaches(f, {:param, k})
  end

  relation results(func: symbol, call: symbol)
  rule results(f, c), do: reaches(f, {:result, c})
  relation params(func: symbol, pos: symbol)
  rule params(f, k), do: reaches(f, {:param, k})

  output results
  output params
end

defmodule Herbrand.Pass.ConstructorsTest.Carried do
  @moduledoc false
  use Herbrand.Rules

  type source :: result(call: symbol)

  relation call(site: symbol, from: symbol, to: symbol), mode: :mutable
  input call
  relation entry(func: symbol), mode: :mutable
  input entry
  relation reaches(func: symbol, source: source)

  rule reaches(f, {:result, c}) do
    call(c, f, g)
    entry(g)
  end

  # The recursion hands a source on whole, and takes none apart.
  rule reaches(f, s) do
    call(_, f, g)
    reaches(g, s)
  end

  relation results(func: symbol, call: symbol)
  rule results(f, c), do: reaches(f, {:result, c})

  output results
end

defmodule Herbrand.Pass.ConstructorsTest.Either do
  @moduledoc false
  use Herbrand.Rules

  type mark :: seen(x: symbol) | unseen()

  relation n(x: symbol), mode: :mutable
  input n
  relation tagged(x: symbol, tag: symbol), mode: :mutable
  input tagged
  relation plain(x: symbol), mode: :mutable
  input plain
  relation kept(x: symbol, mark: mark)

  # One alternative reads the tag, the other does not.
  rule kept(x, {:seen, x}) do
    n(x)
    tagged(x, t)
    (t = "a") or plain(x)
  end

  output kept
end

defmodule Herbrand.Pass.ConstructorsTest.Never do
  @moduledoc false
  use Herbrand.Rules

  type shape :: circle(r: number) | dot()

  relation n(x: number), mode: :mutable
  input n
  relation same(x: number)
  relation other(x: number)
  relation apart(x: number)
  relation matched(x: number)
  relation kept(x: number)

  rule same(x) do
    n(x)
    v = {:dot}
    v != {:dot}
  end

  rule other(x) do
    n(x)
    {:dot} = {:circle, x}
  end

  rule apart(x) do
    n(x)
    v = {:dot}
    v != {:circle, 1}
  end

  rule matched(x) do
    n(x)
    v = {:circle, 1}
    {:circle, _} = v
  end

  rule kept(x), do: n(x)

  output same
  output other
  output apart
  output matched
  output kept
end

defmodule Herbrand.Pass.ConstructorsTest.Short do
  @moduledoc false
  use Herbrand.Rules

  type names :: list(symbol, max: 3)

  relation edge(x: symbol, y: symbol), mode: :mutable
  input edge
  relation path(at: symbol, seen: names)
  relation hit(at: symbol)
  output hit

  rule path(a, []), do: edge(a, _)

  rule path(b, [a | seen]) do
    path(a, seen)
    edge(a, b)
  end

  # The list is spelled here as constants and built there from
  # variables: the row is found only if the two ids are one.
  rule hit(x), do: path(x, ["n2", "n1"])
end

defmodule Herbrand.Pass.ConstructorsTest do
  @moduledoc """
  `Herbrand.Pass.Constructors`: what union values and lists are
  rewritten to, as FlowLog text, and what a solve of the rewritten
  program answers when two values share an id. That the rewritten
  program means the same is held elsewhere (`Herbrand.ValuesPropertyTest`,
  `Herbrand.ValuesSouffleTest`, and the conformance suite, which FlowLog
  runs lowered).
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.FlowLog.Engine
  alias Herbrand.Check
  alias Herbrand.Conformance.Bounds
  alias Herbrand.Conformance.Values, as: Cases
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Pass.Constructors
  alias Herbrand.Pass.ConstructorsTest.Chain
  alias Herbrand.Pass.ConstructorsTest.Pairs
  alias Herbrand.Pass.ConstructorsTest.Short
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Engines
  alias Herbrand.Values

  defp lowered(module, opts \\ []) do
    %{program: lowered} = Constructors.lowered(Link.link!(module), opts)
    Emit.emit(lowered)
  end

  # The rule of the text whose head begins `head`, to its closing dot.
  defp rule(text, head) do
    lines =
      text
      |> String.split("\n")
      |> Enum.drop_while(&(not String.starts_with?(&1, head)))

    if lines == [], do: flunk("no rule begins #{inspect(head)} in:\n#{text}")
    {body, [last | _]} = Enum.split_while(lines, &(not String.ends_with?(&1, ".")))
    Enum.join(body ++ [last], "\n")
  end

  describe "a term" do
    test "built in a head is its hash with its constructor's place, and its row is built beside the rule's own" do
      text = lowered(Cases.Equal)

      assert text =~ ".type shape <: uint64\n"
      assert text =~ ".decl shape__circle(id: shape, r: number)\n"

      # `circle` is the first of the type's three constructors: two bits
      # say which, and the hash keeps the rest.
      # No recursion takes a circle apart, so none is built ahead of its
      # rule: each rule that holds one derives its row with its own.
      assert rule(text, "made(\"a\"") == """
             made("a", circle), shape__circle(circle, x) :-
               n(x),
               circle = as((hash("shape.circle", as(x, number)) band 18446744073709551612 bor 0), shape).\
             """

      assert rule(text, "made(\"b\"") =~ ~s|made("b", circle), shape__circle(circle, x) :-|
      refute text =~ "\nshape__circle(id, r) :-"
    end

    test "built from what no one atom binds is built where the rule derives, its row beside the rule's own" do
      assert rule(lowered(Chain), "walk(y, via)") == """
             walk(y, via), path__via(via, y, p) :-
               walk(x, p),
               edge(x, y),
               via = as((hash("path.via", y, as(p, path)) band 18446744073709551614 bor 1), path).\
             """
    end

    test "of constants has its id computed here, the id `Herbrand.Values.id/2` gives" do
      program = Link.link!(Cases.Equal)
      dot = Values.id({:dot}, Values.type(program, "shape"))
      text = lowered(Cases.Equal)

      # Its row is a fact: it is the one value whatever the rule binds,
      # and no head of constants rides on the rule's body.
      assert rule(text, "made(\"d\"") == """
             made("d", #{dot}) :-
               n(_).\
             """

      assert text =~ "\nshape__dot(#{dot}).\n"
    end

    test "built in a recursion that takes such values apart, from one atom's variables, is built outside it, for each row of the atom" do
      text = lowered(Herbrand.Pass.ConstructorsTest.Reach)

      # The rule in the recursion computes the id and derives its own
      # row alone.
      assert rule(text, "reaches(f, result)") == """
             reaches(f, result) :-
               call(c, f, g),
               reaches(g, _),
               result = as((hash("source.result", c) band 18446744073709551612 bor 1), source).\
             """

      # The value's row is built from the atom alone: for every call,
      # whether or not its callee is reached.
      assert rule(text, "source__result(") == """
             source__result(id, call) :-
               call(call, _, _),
               id = as((hash("source.result", call) band 18446744073709551612 bor 1), source).\
             """

      # Of two atoms that bind the variable the one outside the
      # recursion builds, and the two rules that build a `param` build
      # it by a rule each: their atoms differ.
      builders =
        text
        |> String.split("\n\n")
        |> Enum.filter(&String.starts_with?(&1, "source__param(id, pos) :-"))
        |> Enum.map(&(&1 |> String.split("\n") |> Enum.at(1) |> String.trim()))

      assert Enum.sort(builders) == ["call(_, _, pos),", "entry(pos),"]

      # A term no one atom binds is built where its rule derives, and so
      # is one that only an atom of the recursion binds: its rows are
      # the recursion's own.
      assert rule(text, "reaches(f, pair), source__pair(pair, c, g)") =~
               "reaches(g, param),"

      assert rule(text, ~s|reaches(f, pair1), source__pair(pair1, "self", f)|) =~
               "reaches(f, pair),"

      refute text =~ "\nsource__pair("

      # The answer is the definition's: a value built for a call nothing
      # reaches is a row no relation's value stands for.
      program = Link.link!(Herbrand.Pass.ConstructorsTest.Reach)

      inputs = %{
        "call" => [["c1", "f", "g"], ["c2", "h", "k"], ["c3", "e", "f"]],
        "entry" => [["g"]]
      }

      expected = Answers.reference(program, inputs)

      assert {:ok,
              %{"results" => [["e", "c3"], ["f", "c1"]], "params" => [["e", "f"], ["g", "g"]]}} =
               expected

      {:ok, lowered, boundary} = Answers.lowered(program)
      {:ok, given} = Answers.given(inputs, boundary)
      {:ok, rows} = Answers.reference(lowered, given, check: false)
      assert Answers.decoded({:ok, rows}, boundary) == expected
    end

    test "built in a recursion that takes no such value apart is built where its rule derives" do
      text = lowered(Herbrand.Pass.ConstructorsTest.Carried)

      # The recursion hands a source on whole. Built ahead, a result would
      # be a row for every call; built with its rule, for the calls of an
      # entry alone. Its relation is read after the recursion.
      assert rule(text, "reaches(f, result)") == """
             reaches(f, result), source__result(result, c) :-
               call(c, f, g),
               entry(g),
               result = as(hash("source.result", c), source).\
             """

      refute text =~ "\nsource__result(id, call) :-"

      program = Link.link!(Herbrand.Pass.ConstructorsTest.Carried)

      inputs = %{
        "call" => [["c1", "f", "g"], ["c2", "h", "k"], ["c3", "e", "f"]],
        "entry" => [["g"]]
      }

      expected = Answers.reference(program, inputs)
      assert {:ok, %{"results" => [["e", "c1"], ["f", "c1"]]}} = expected

      {:ok, lowered, boundary} = Answers.lowered(program)
      {:ok, given} = Answers.given(inputs, boundary)
      {:ok, rows} = Answers.reference(lowered, given, check: false)
      assert Answers.decoded({:ok, rows}, boundary) == expected
    end

    test "in a rule with an `or` leaves no variable named once: what only another alternative read is `_`" do
      text = lowered(Herbrand.Pass.ConstructorsTest.Either)

      rules =
        text
        |> String.split("\n\n")
        |> Enum.filter(&String.starts_with?(&1, "kept(x, seen)"))

      # Each alternative is a rule of its own. `t` is read where it is
      # compared, and in the other it would be named once, which a rule
      # module printed back from this text warns of.
      assert [first, second] = rules
      assert first =~ "tagged(x, t),"
      assert first =~ ~s|t = "a"|
      assert second =~ "tagged(x, _),"
      assert second =~ "plain(x),"
    end

    test "of a type that limits its values, and a list, is built where its rule derives" do
      # A row is counted where values are counted, so none is built
      # that the rule does not derive.
      text = lowered(Bounds.Trail)
      assert rule(text, ~s|went("n1", |) =~ ~r/went\("n1", \d+\), trail__start\(\d+, "n1"\) :-/

      short = lowered(Short)
      assert rule(short, "path(b, list)") =~ "path(b, list), names__cons(list, a, seen) :-"
    end

    test "taken apart is an atom of its constructor's relation, and one that reads no field a test of the id" do
      assert rule(lowered(Chain), "long(") == """
             long(x) :-
               walk(x, via),
               path__via(via, _, via1),
               as(via1, uint64) band 1 = 1.\
             """
    end

    test "spelled in the body and again in the head is the one id, and builds nothing" do
      text = lowered(Herbrand.Test.SpikeRules)

      assert rule(text, "context_depth(called, depth + 1)") == """
             context_depth(called, depth + 1) :-
               invocation(context, site, _, called),
               context__called(called, site, context),
               !forwarding_site(site),
               context_depth(context, depth).\
             """
    end

    test "that is only compared is its hash or its id, and its rule reads no relation for it" do
      text = lowered(Cases.Total)
      spike = Link.link!(Herbrand.Test.SpikeRules)
      opaque = Values.id({:opaque, ""}, Values.type(spike, "value"))

      assert rule(text, "unequal(") == """
             unequal(x) :-
               made(_, v),
               n(x),
               v != as((hash("shape.circle", as(x, number)) band 18446744073709551612 bor 0), shape).\
             """

      assert rule(lowered(Herbrand.Test.SpikeRules), "known_out(") == """
             known_out(name) :-
               value_of(name, value),
               value != #{opaque}.\
             """
    end

    test "that is only compared is a row of its constructor's compared terms, held against the constructor's rows" do
      text = lowered(Cases.Total)
      spike = lowered(Herbrand.Test.SpikeRules)

      opaque =
        Values.id({:opaque, ""}, Values.type(Link.link!(Herbrand.Test.SpikeRules), "value"))

      # A computed term: a row for each binding of the rule's body, the
      # comparison itself left out.
      assert text =~ ".decl shape__circle__compared(id: shape, r: number)\n"

      assert rule(text, "shape__circle__compared(") == """
             shape__circle__compared(compared, x) :-
               made(_, _),
               n(x),
               compared = as((hash("shape.circle", as(x, number)) band 18446744073709551612 bor 0), shape).\
             """

      assert text =~ """
             herbrand__collision("shape") :-
               shape__circle__compared(id, one),
               shape__circle(id, other),
               one != other.
             """

      # A term of constants: a fact.
      assert spike =~ "\nvalue__opaque__compared(#{opaque}, \"\").\n"

      assert spike =~ """
             herbrand__collision("value") :-
               value__opaque__compared(id, one),
               value__opaque(id, other),
               one != other.
             """

      # A term of a constructor that nothing builds or gives, compared
      # with values alone, has nothing to be held apart from.
      refute text =~ "shape__square__compared"
    end

    test "of a negated atom or a count is read through a relation of the atom's variables" do
      text = lowered(Cases.Negated)

      assert text =~ ".decl herbrand__where1(a0: number)\n"

      assert rule(text, "herbrand__where1(") == """
             herbrand__where1(y) :-
               made(_, square),
               shape__square(square, y).\
             """

      assert rule(text, "below(") =~ "!herbrand__where1(y)."

      # A term of constants is its id, and needs no relation.
      assert rule(text, "unseen(") =~ ~r/!made\("c", \d+\)\./

      counted = lowered(Cases.Counted)
      assert rule(counted, "circles(") =~ "k = count : herbrand__where0(t, r)."
      assert rule(counted, "any_circle(") =~ "k = count : herbrand__where1(t)."
    end

    test "that is a variable's value by `=` is the term wherever the variable stands" do
      assert rule(lowered(Cases.Built), "twice(") == """
             twice(x, square, square), shape__square(square, x) :-
               n(x),
               square = as((hash("shape.square", as(x, number)) band 18446744073709551612 bor 1), shape).\
             """
    end

    test "of a list of records lays the record's fields in the cell's columns" do
      text = lowered(Cases.Records)

      assert text =~ ".decl axes__cons(id: axes, size: number, name: symbol, tail: axes)\n"

      assert rule(text, "first_axis(") == """
             first_axis(t, s, nm) :-
               shaped(t, list),
               axes__cons(list, s, nm, _).\
             """
    end
  end

  describe "a constructor's relations" do
    test "are one where one level builds its rows" do
      text = lowered(Cases.Equal)
      assert text =~ ".decl shape__circle(id: shape, r: number)\n"
      refute text =~ "__at"
      refute text =~ "__upto"
    end

    test "are one for each level that builds, and a rule reads the union up to its own" do
      text = lowered(Cases.Levels)

      for name <-
            ~w[shape__circle__at0 shape__circle__at1 shape__circle__at2 shape__circle__upto1 shape__circle] do
        assert text =~ ".decl #{name}(id: shape, r: number)\n"
      end

      # A value is built at the level of the rule that derives it:
      # `seed`'s circles before any negation, `late`'s after one, and
      # `again`'s after two.
      assert rule(text, "seed(") =~ "seed(\"a\", circle), shape__circle__at0(circle, x) :-"
      assert rule(text, "late(") =~ "late(\"b\", circle), shape__circle__at1(circle, x) :-"
      assert rule(text, "again(") =~ "again(\"c\", circle), shape__circle__at2(circle, x) :-"

      # A rule reads what was built up to its own level.
      assert rule(text, "has_circle(") =~ "shape__circle__at0(circle, x)."
      assert rule(text, "herbrand__where0(") =~ "shape__circle__upto1(circle, x)."

      assert rule(text, "shape__circle__upto1(") == """
             shape__circle__upto1(id, r) :-
               shape__circle__at0(id, r).\
             """

      assert rule(text, "shape__circle(") == """
             shape__circle(id, r) :-
               shape__circle__upto1(id, r).\
             """
    end

    test "are joined level by level where three levels build" do
      text = lowered(Herbrand.Pass.ConstructorsTest.Steps)

      for name <-
            ~w[grade__mark__at0 grade__mark__at1 grade__mark__at2 grade__mark__upto1 grade__mark] do
        assert text =~ ".decl #{name}(id: grade, of: symbol, by: symbol)\n"
      end

      # After one negation: both levels, and it builds into its own.
      assert rule(text, "second(") =~ "second(x, mark), grade__mark__at1(mark, x, y) :-"
      assert rule(text, "seen(") =~ "grade__mark__upto1(mark, x, _)."

      assert rule(text, "grade__mark__upto1(") == """
             grade__mark__upto1(id, of, by) :-
               grade__mark__at0(id, of, by).\
             """
    end

    test "count a read of a lattice from outside its recursion as a level" do
      text = lowered(Cases.Settled)

      # The rule that reads the lattice's final value builds a level
      # later than the lattice's own stratum, and beside its own row: no
      # value is built from a lattice's rows at the lattice's level.
      assert rule(text, "tagged(x, circle)") =~ "shape__circle__at1(circle, d) :-"
      assert text =~ ~r/\nshape__circle__at0\(\d+, 0\)\.\n/
      assert rule(text, "tagged_out(") =~ "shape__circle(circle, d)."

      assert Check.diagnostics(elem(Constructors.lower(Link.link!(Cases.Settled)), 0),
               interface: false
             ) == []
    end

    test "hold a fact's values as facts" do
      text = lowered(Cases.Facts)
      program = Link.link!(Cases.Facts)
      path = Values.type(program, "path")
      here = Values.id({:here}, path)
      via = Values.id({:via, "s", {:here}}, path)

      assert text =~ "known(\"x\", #{via}).\n"
      assert text =~ "path__here(#{here}).\n"
      # Two facts hold `{:here}`, and it is built once.
      assert length(String.split(text, "path__here(#{here}).\n")) == 2
      assert text =~ "path__via(#{via}, \"s\", #{here}).\n"
    end

    test "are not built by a rule no output depends on, which is left out" do
      text = lowered(Pairs)
      refute text =~ "\ndead("
      assert text =~ ".decl dead(x: number, shape: shape)\n"
      # Its square of `x + 1` is built by nothing.
      refute text =~ "x + 1"
    end
  end

  describe "the lowered program" do
    test "declares every id's type first, whatever record names it" do
      text = lowered(Cases.Forward)
      [first, second | _] = String.split(text, "\n")
      assert [first, second] == [".type labels <: uint64", ".type label <: uint64"]
      assert text =~ ".type sized = (n: number, labels: labels)\n"
    end

    test "outputs the constructors an output's values reach, and the collisions" do
      text = lowered(Chain)
      assert text =~ ".output path__here\n"
      assert text =~ ".output path__via\n"
      assert text =~ ".output herbrand__collision\n"

      # No output holds a value: only the collisions are added.
      plain = lowered(Cases.Arguments)
      refute plain =~ ".output shape__"
      assert plain =~ ".output herbrand__collision\n"
    end

    test "names an instance's relations with `__`, and the boundary keeps their names" do
      program = Link.link!(Cases.Instances)
      text = lowered(Cases.Instances)

      assert text =~ ".decl one__wrapped(shape: shape)\n"
      assert text =~ ".output one__wrapped(filename=\"one.wrapped.csv\")\n"
      refute text =~ ".comp"

      boundary = Constructors.lowered(program, []).boundary
      assert {"one__wrapped", [{:named, "shape"}]} = boundary.outputs["one.wrapped"]
      assert {"both", [:int32]} = boundary.outputs["both"]
    end

    test "says where each statement came from, an instance's where the instance is made" do
      program = Link.link!(Chain)
      {lowered, sources} = Constructors.lower(program)
      assert length(sources) == length(lowered.statements)

      for {statement, source} <- Enum.zip(lowered.statements, sources) do
        written = Enum.at(program.statements, source)

        case statement do
          %IR.Rule{heads: [%IR.Atom{relation: "walk"} | _]} ->
            assert match?(%IR.Rule{heads: [%IR.Atom{relation: "walk"}]}, written)

          %IR.Relation{name: "path__" <> _} ->
            assert match?(%IR.TypeDecl{name: "path"}, written)

          %IR.TypeDecl{name: "path"} ->
            assert match?(%IR.TypeDecl{name: "path"}, written)

          _other ->
            :ok
        end
      end

      # What an instance declares and derives came from its `instance`
      # line; no statement came from a component.
      program = Link.link!(Cases.Instances)
      {lowered, sources} = Constructors.lower(program)
      assert length(sources) == length(lowered.statements)

      for {statement, source} <- Enum.zip(lowered.statements, sources) do
        written = Enum.at(program.statements, source)
        refute is_struct(written, IR.Component)

        case statement do
          %IR.Relation{name: "one__" <> _} -> assert %IR.Init{name: "one"} = written
          %IR.Rule{heads: [%IR.Atom{relation: "one__" <> _} | _]} -> assert is_struct(written)
          _other -> :ok
        end
      end
    end

    test "is a program the checker accepts, with no value left in it" do
      for module <- [Chain, Pairs, Cases.Records, Cases.Levels, Cases.Negated, Cases.Counted] do
        lowered = Pass.lower(Herbrand.Test.Answers.check!(Link.link!(module)), :flowlog).program
        assert Pass.used(lowered) == []
        assert Check.errors?(Check.diagnostics(lowered)) == false, inspect(module)
        assert Pass.lower(Herbrand.Test.Answers.check!(lowered), :flowlog).program == lowered
      end
    end

    test "is the written one for an engine that holds values, and for a program with none" do
      program = Link.link!(Chain)
      assert Pass.lower(Herbrand.Test.Answers.check!(program), :reference).program == program
      assert :constructors in Pass.used(program)
      refute :constructors in Pass.features(:flowlog)

      plain = Herbrand.Conformance.program(hd(Herbrand.Conformance.cases([:recursion])))
      assert Pass.lower(Herbrand.Test.Answers.check!(plain), :flowlog).program == plain
    end

    @tag :flowlog
    test "leaves out a rule whose terms of constants can never agree" do
      text = lowered(Herbrand.Pass.ConstructorsTest.Never)

      # No comparison of constants is written for an engine to fold away.
      refute text =~ "\nsame("
      refute text =~ "\nother("
      assert rule(text, "apart(") == "apart(x) :-\n  n(x)."
      # `_` beside a constant asks nothing of it.
      assert rule(text, "matched(") == "matched(x) :-\n  n(x)."

      # An output nothing derives is one an engine may not write, and is
      # read back with no rows.
      program = Link.link!(Herbrand.Pass.ConstructorsTest.Never)
      inputs = %{"n" => [[1], [2]]}

      rows = [[1], [2]]

      expected =
        {:ok, %{"same" => [], "other" => [], "apart" => rows, "matched" => rows, "kept" => rows}}

      assert Answers.reference(program, inputs) == expected
      assert Engines.flowlog(program, inputs) == expected
    end

    test "gives each constructor an input's values reach an input of its own, at level 0" do
      text = lowered(Cases.Given)

      assert text =~ ".decl given(tag: symbol, shape: shape) mutable"

      for constructor <- ~w[circle square dot] do
        assert text =~ ".input shape__#{constructor}__given"
      end

      assert text =~ ".decl shape__circle__given(id: shape, r: number) mutable"

      assert rule(text, "shape__circle(id, r)") ==
               "shape__circle(id, r) :-\n  shape__circle__given(id, r)."

      assert rule(text, "radius(") ==
               "radius(t, r) :-\n  given(t, circle),\n  shape__circle(circle, r)."

      # A type no input's column reaches is given nothing.
      refute text =~ "path__via__given"
      refute text =~ "names__cons__given"
    end
  end

  describe "ids" do
    test "take a salt, and every id of the program changes with it" do
      plain = lowered(Chain)
      salted = lowered(Chain, salt: 1)

      assert plain =~ ~s|hash("path.via", y, as(p, path))|
      assert salted =~ ~s|hash(1, "path.via", y, as(p, path))|

      program = Link.link!(Chain)
      here = &Values.id({:here}, Values.type(program, "path", salt: &1))
      assert plain =~ "walk(x, #{here.(0)})"
      assert salted =~ "walk(x, #{here.(1)})"
      assert here.(0) != here.(1)
    end

    test "kept to a few bits keep that many of the hash's, above the constructor's place" do
      # `via` is the second of two constructors: one bit says which.
      assert lowered(Chain, bits: 3) =~
               ~s|as((hash("path.via", y, as(p, path)) band 14 bor 1), path)|

      # A type's only constructor says nothing, and its id is the hash's
      # low bits.
      assert lowered(Herbrand.Pass.ConstructorsTest.Steps, bits: 3) =~
               ~s|as((hash("grade.mark", x, y) band 7), grade)|
    end
  end

  describe "a collision" do
    # Each engine's answer for a program lowered with these options: the
    # reference engine's on the lowered program, and FlowLog's.
    defp answers(module, inputs, values) do
      program = Link.link!(module)
      {:ok, lowered, boundary} = Answers.lowered(program, values)
      {:ok, given} = Answers.given(inputs, boundary)

      %{
        written: Answers.reference(program, inputs),
        reference: lowered |> Answers.reference(given) |> Answers.decoded(boundary),
        flowlog: Engines.flowlog(program, inputs, values: values)
      }
    end

    # The least salt at which no two of `values` share an id, or at which
    # some two do.
    defp salt(program, type, values, bits, collide?) do
      Enum.find(0..10_000, fn salt ->
        ids = Enum.map(values, &Values.id(&1, Values.type(program, type, salt: salt, bits: bits)))
        (length(Enum.uniq(ids)) < length(ids) or 0 in ids) == collide?
      end)
    end

    @tag :flowlog
    test "of two values of one constructor is the solve's answer, and another salt's solve has none" do
      program = Link.link!(Pairs)
      inputs = %{"n" => [[1], [2], [3]], "s" => []}
      circles = for [x] <- inputs["n"], do: {:circle, x}
      squares = for [x] <- inputs["n"], do: {:square, x}

      # Ids of four bits: a salt at which two circles share one, and one
      # at which no two shapes do.
      colliding = salt(program, "shape", circles, 4, true)
      clean = salt(program, "shape", circles ++ squares, 4, false)

      assert %{written: {:ok, rows}, reference: refused, flowlog: refused} =
               answers(Pairs, inputs, bits: 4, salt: colliding)

      assert refused == {:collision, "shape"}

      # The retry: the same program, lowered with another salt.
      assert %{reference: {:ok, ^rows}, flowlog: {:ok, ^rows}} =
               answers(Pairs, inputs, bits: 4, salt: clean)

      assert rows["made"] ==
               Enum.sort(for(c <- circles ++ squares, do: [elem(c, 1), c]))
    end

    @tag :flowlog
    test "of two constructors of one type cannot be: an id says its constructor" do
      program = Link.link!(Pairs)
      inputs = %{"n" => [[1]], "s" => []}

      # One bit of the hash, and no salt at which a circle and a square
      # share an id.
      refute Enum.any?(0..1_000, fn salt ->
               type = Values.type(program, "shape", salt: salt, bits: 1)
               Values.id({:circle, 1}, type) == Values.id({:square, 1}, type)
             end)

      assert %{written: {:ok, rows}, reference: {:ok, rows}, flowlog: {:ok, rows}} =
               answers(Pairs, inputs, bits: 1)

      # No relation of the type's ids is made to look for one.
      refute lowered(Pairs, bits: 1) =~ "shape__ids"
    end

    @tag :flowlog
    test "of a list's cell with the empty list is found too" do
      program = Link.link!(Pairs)
      inputs = %{"n" => [], "s" => [["a"]]}

      empty =
        Enum.find(0..10_000, fn salt ->
          Values.id(["a"], Values.type(program, "names", salt: salt, bits: 3)) == 0
        end)

      assert %{written: {:ok, %{"one" => [["a", ["a"]]]}}, reference: refused, flowlog: refused} =
               answers(Pairs, inputs, bits: 3, salt: empty)

      assert refused == {:collision, "names"}
    end
  end

  describe "a collision among values an input gives" do
    # The least salt at which two of `values` share an id of `bits`
    # bits, and the least at which no two do.
    defp salts(program, type, values, bits) do
      shared? = fn salt ->
        ids = Enum.map(values, &Values.id(&1, Values.type(program, type, salt: salt, bits: bits)))
        length(Enum.uniq(ids)) < length(ids)
      end

      {Enum.find(0..10_000, shared?), Enum.find(0..10_000, &(not shared?.(&1)))}
    end

    @tag :flowlog
    test "of two given values is the solve's answer, and another salt's solve has none" do
      program = Link.link!(Cases.Given)
      circles = for r <- 1..3, do: {:circle, r}

      inputs = %{
        "n" => [],
        "edge" => [],
        "given" => for({:circle, r} = c <- circles, do: ["c#{r}", c])
      }

      {colliding, clean} = salts(program, "shape", circles, 4)

      assert %{written: {:ok, rows}, reference: refused, flowlog: refused} =
               answers(Cases.Given, inputs, bits: 4, salt: colliding)

      assert refused == {:collision, "shape"}
      assert rows == %{"radius" => [["c1", 1], ["c2", 2], ["c3", 3]]}

      assert %{reference: {:ok, ^rows}, flowlog: {:ok, ^rows}} =
               answers(Cases.Given, inputs, bits: 4, salt: clean)
    end

    @tag :flowlog
    test "of a given value with one a rule builds is found too" do
      program = Link.link!(Cases.GivenBuilt)
      given = {:via, "t", {:here}}
      built = {:via, "s", {:here}}
      inputs = %{"n" => [], "edge" => [["s", "x"]], "given" => [["a", {:here}], ["b", given]]}

      # The rule builds `built` around the given `{:here}`, and two more
      # values around `given`: only the first two need share an id.
      across =
        Enum.find(0..10_000, fn salt ->
          type = Values.type(program, "path", salt: salt, bits: 6)
          ids = Enum.map([{:here}, given, built, {:via, "s", given}], &Values.id(&1, type))
          Enum.at(ids, 1) == Enum.at(ids, 2) and length(Enum.uniq(ids)) == 3
        end)

      assert %{written: {:ok, _rows}, reference: refused, flowlog: refused} =
               answers(Cases.GivenBuilt, inputs, bits: 6, salt: across)

      assert refused == {:collision, "path"}
    end

    @tag :flowlog
    test "of a given list's cell with the empty list is found too" do
      program = Link.link!(Cases.GivenLists)
      inputs = %{"n" => [], "edge" => [], "listed" => [["a", ["a"]]]}

      empty =
        Enum.find(0..10_000, fn salt ->
          Values.id(["a"], Values.type(program, "names", salt: salt, bits: 3)) == 0
        end)

      assert %{written: {:ok, _rows}, reference: refused, flowlog: refused} =
               answers(Cases.GivenLists, inputs, bits: 3, salt: empty)

      assert refused == {:collision, "names"}
    end
  end

  describe "a bound over values an input gives" do
    test "counts given values with built ones in the relation the type's limit is on" do
      program = Link.link!(Bounds.GivenTrail)
      text = lowered(Bounds.GivenTrail)

      assert text =~ ".limitsize trail__ids(n=4)"

      assert rule(text, "trail__start(id, at)") ==
               "trail__start(id, at) :-\n  trail__start__given(id, at)."

      assert Herbrand.Lowered.stop(
               Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog),
               "trail__ids"
             ) ==
               {:bound, "trail"}
    end

    @tag :flowlog
    test "is one answer of the reference engine, of it on the lowered program, and of FlowLog" do
      deep = {:step, "n3", {:step, "n2", {:start, "n1"}}}

      for {edges, expected} <- [
            {[["n3", "n4"]], {:ok, %{"went" => [["n3", deep], ["n4", {:step, "n4", deep}]]}}},
            {[["n3", "n4"], ["n4", "n5"]], {:bound, "trail"}}
          ] do
        inputs = %{"n" => [], "edge" => edges, "from" => [["n3", deep]]}

        # FlowLog stops at the limit of the relation that counts, which
        # the pass reads back as the type; the reference engine, solving
        # the lowered program, stops at the same limit.
        assert %{written: ^expected, flowlog: ^expected, reference: lowered} =
                 answers(Bounds.GivenTrail, inputs, [])

        case expected do
          {:ok, _rows} -> assert lowered == expected
          {:bound, _type} -> assert {:limit, %{relation: "trail__" <> _, limit: 4}} = lowered
        end
      end
    end
  end

  describe "a bound" do
    test "on a list's length is its length in its id, tested where the list is built" do
      text = lowered(Bounds.Walk)

      assert rule(text, "path(b, list), names__cons(list, a, seen)") == """
             path(b, list), names__cons(list, a, seen) :-
               path(a, seen),
               edge(a, b),
               length = (as(seen, uint64) band 255) + 1,
               length <= 3,
               list = as((hash("names", a, as(seen, names)) band #{Values.length_mask()} bor length), names).\
             """

      assert rule(text, ~s|herbrand__bound("names")|) == """
             herbrand__bound("names") :-
               path(a, seen),
               edge(a, _),
               length = (as(seen, uint64) band 255) + 1,
               length > 3.\
             """

      assert text =~ ".output herbrand__bound"

      assert Constructors.lowered(Link.link!(Bounds.Walk), []).boundary.bound ==
               Constructors.bound()

      assert Constructors.lowered(Link.link!(Chain), []).boundary.bound == nil
    end

    test "on a list whose length the rule knows is tested here, and no engine asks" do
      text = lowered(Bounds.Tagged)

      # Two elements are within the bound of two, and three are not.
      assert rule(text, "tagged(item), tags__cons(list, b, 0)") =~ "bor 2), tags)"
      refute text =~ "length"

      assert rule(text, ~s|herbrand__bound("tags")|) == """
             herbrand__bound("tags") :-
               edge(name, a),
               edge(name, b),
               edge(name, c),
               a < b,
               b < c.\
             """

      refute text =~ "tags__cons(list2"
    end

    test "on a type's values is a limit on the relation that counts them" do
      program = Link.link!(Bounds.Trail)
      text = lowered(Bounds.Trail)

      assert text =~ ".limitsize trail__ids(n=4)"
      assert rule(text, ~s|trail__ids(id, "step")|) =~ "trail__step(id, _, _)"

      assert Herbrand.Lowered.stop(
               Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog),
               "trail__ids"
             ) ==
               {:bound, "trail"}

      assert Herbrand.Lowered.stop(
               Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog),
               "went"
             ) == {:limit, "went"}

      # Nothing is counted in a solve that finds two values under one
      # id, and the output of bounds reads the count.
      assert rule(text, ~s|trail__ids(id, "step")|) =~ "!herbrand__collision(_)."

      assert rule(text, ~s|herbrand__bound("trail")|) == """
             herbrand__bound("trail") :-
               trail__ids(id, one),
               trail__ids(id, other),
               one != other.\
             """
    end

    test "on values a recursion builds is counted inside the recursion" do
      program = Link.link!(Bounds.Trail)
      text = lowered(Bounds.Trail)

      # The value is built by a rule of its own, and the rule that holds
      # it reads it back: its relation is in the recursion.
      assert rule(text, "trail__step(step, b, how)") == """
             trail__step(step, b, how) :-
               went(a, how),
               edge(a, b),
               step = as((hash("trail.step", b, as(how, trail)) band 18446744073709551614 bor 1), trail).\
             """

      assert rule(text, "went(b, step)") =~ "  trail__step(step, b, how)."
      assert text =~ ".limitsize trail__step(n=4)"

      assert Herbrand.Lowered.stop(
               Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog),
               "trail__step"
             ) ==
               {:bound, "trail"}

      # A rule outside the recursion builds its value beside its row.
      assert rule(text, ~s|went("n1", |) =~ ~r/went\("n1", \d+\), trail__start\(\d+, "n1"\) :-/
      refute text =~ ".limitsize trail__start"
    end

    test "makes a term of constants of a limited type a head, built where the rule's body holds" do
      text = lowered(Bounds.Said)
      assert rule(text, "said(x, ") =~ ~r/said\(x, (\d+)\), flag__yes\(\1\) :-\n  n\(x\)\./
    end

    test "computes a head's values in the body of a rule that builds a bounded value" do
      text = lowered(Bounds.Boxed)

      assert rule(text, "boxed(box, value)") =~ "value = to_number(text)"
    end

    test "leaves a program with no bound as it was lowered before" do
      text = lowered(Chain)
      refute text =~ "limitsize"
      refute text =~ "herbrand__bound"
      refute text =~ "length"
    end

    @tag :flowlog
    test "has FlowLog compute the id a list of constants is given here" do
      program = Link.link!(Short)
      inputs = %{"edge" => [["n1", "n2"], ["n2", "n3"]]}
      id = Values.id(["n2", "n1"], Values.type(program, "names"))

      assert Values.length_of(id) == 2
      assert lowered(Short) =~ "path(x, #{id})"
      assert Answers.reference(program, inputs) == {:ok, %{"hit" => [["n3"]]}}
      assert Engines.flowlog(program, inputs) == {:ok, %{"hit" => [["n3"]]}}
    end

    @tag :flowlog
    test "leaves two lists of one length to collide, and none of two lengths" do
      # Nine bits are the length's eight and one of the hash's: of three
      # lists of one element, two share an id.
      inputs = %{"n" => [], "edge" => [["n1", "n2"], ["n2", "n3"], ["n3", "n4"]]}

      assert %{reference: refused, flowlog: refused} =
               answers(Bounds.Walk, inputs, bits: 9)

      assert refused == {:collision, "names"}

      # With every bit the length's, a list's id is its length.
      one = %{"n" => [], "edge" => [["n1", "n2"]]}
      rows = {:ok, %{"path" => [["n1", []], ["n2", ["n1"]]]}}

      assert %{written: ^rows, reference: ^rows, flowlog: ^rows} =
               answers(Bounds.Walk, one, bits: 8)
    end

    @tag :flowlog
    test "keeps a relation held to its limit when its only rule matches no value" do
      text = lowered(Bounds.Kept)
      assert text =~ "sized(x) :-\n  sized(x)."

      inputs = %{"n" => [[1]], "edge" => []}

      assert Answers.reference(Link.link!(Bounds.Kept), inputs) ==
               {:limit, %{relation: "sized", limit: 1}}

      assert Engines.flowlog(Link.link!(Bounds.Kept), inputs) ==
               {:limit, %{relation: "sized", limit: 1}}
    end
  end

  describe "an incremental solve" do
    @describetag :flowlog
    @describetag :parity
    @describetag :tmp_dir

    # Constructor rows are derived rows: an engine that keeps its
    # dataflow retracts the rows of values an input's change unbuilds,
    # as it retracts any row, and answers as a solve from scratch does.
    property "agrees with a solve from scratch, and with the definition, after every commit",
             %{tmp_dir: tmp} do
      program = Link.link!(Chain)
      {:ok, lowered, boundary} = Answers.lowered(program)
      path = Path.join(tmp, "chain.dl")
      File.write!(path, Emit.emit(lowered))
      {:ok, built} = Argus.FlowLog.engine(path, engine: :generic, progress: false)
      manifest = Herbrand.Program.manifest!(lowered)

      # Edges only run forward, so that a walk ends.
      nodes = ~w(a b c d e)

      every_edge =
        for from <- 0..3, to <- (from + 1)..4, do: [Enum.at(nodes, from), Enum.at(nodes, to)]

      # Up to six different edges in any order: the first few of the edges
      # sorted by a key drawn for each. Drawing edges one at a time until
      # six differ can run out of tries, since there are only ten.
      edges =
        gen all(
              count <- integer(0..6),
              keys <- list_of(integer(), length: length(every_edge))
            ) do
          every_edge
          |> Enum.zip(keys)
          |> Enum.sort_by(&elem(&1, 1))
          |> Enum.take(count)
          |> Enum.map(&elem(&1, 0))
        end

      start = fn ->
        {:ok, engine} =
          Engine.start_link(
            executable: built.executable,
            args: built.args,
            digest: built.digest,
            workers: 1
          )

        engine
      end

      read = fn dir, held ->
        for %{name: name, file: file, columns: columns} <- manifest.outputs,
            File.exists?(Path.join(dir, file)),
            into: held do
          rows =
            Path.join(dir, file)
            |> File.read!()
            |> Argus.Tsv.decode()
            |> Enum.map(&Herbrand.FlowLog.typed(&1, columns))

          {name, Enum.sort(rows)}
        end
      end

      check all(
              steps <- list_of(edges, min_length: 2, max_length: 5),
              max_runs: 15
            ) do
        run = Path.join(tmp, "run-#{System.unique_integer([:positive])}")
        kept = start.()

        Enum.reduce(Enum.with_index(steps), %{}, fn {edges, i}, held ->
          facts = Path.join(run, "facts-#{i}")
          File.mkdir_p!(facts)
          file = Path.join(facts, "edge.facts")
          File.write!(file, Argus.Tsv.encode(edges))

          out = Path.join(run, "kept-#{i}")
          File.mkdir_p!(out)
          {:ok, _commit} = Engine.commit(kept, out, %{"edge" => file}, %{}, 60_000)
          held = read.(out, held)

          fresh = start.()
          scratch = Path.join(run, "fresh-#{i}")
          File.mkdir_p!(scratch)

          {:ok, _solved} =
            Engine.commit(fresh, scratch, %{"edge" => file}, %{}, 60_000)

          Engine.stop(fresh)

          assert held == read.(scratch, %{}), "commit #{i} of #{inspect(steps)}"

          assert Answers.decoded({:ok, held}, boundary) ==
                   Answers.reference(program, %{"edge" => edges}),
                 "commit #{i} of #{inspect(steps)}"

          held
        end)

        Engine.stop(kept)
        File.rm_rf!(run)
      end
    end

    # A list past its bound is a row of an output, and a row is
    # retracted as any other: the engine that answered the bound answers
    # rows again once its input no longer builds the list.
    test "answers rows again after a commit that takes a list back under its bound",
         %{tmp_dir: tmp} do
      program = Link.link!(Bounds.Walk)
      {:ok, lowered, boundary} = Answers.lowered(program)
      path = Path.join(tmp, "walk.dl")
      File.write!(path, Emit.emit(lowered))
      {:ok, built} = Argus.FlowLog.engine(path, engine: :generic, progress: false)
      manifest = Herbrand.Program.manifest!(lowered)

      {:ok, engine} =
        Engine.start_link(
          executable: built.executable,
          args: built.args,
          digest: built.digest,
          workers: 1
        )

      chain = fn count -> for i <- 1..count//1, do: ["n#{i}", "n#{i + 1}"] end

      steps = [
        chain.(3),
        chain.(4),
        chain.(3),
        chain.(5),
        [["a", "b"], ["b", "a"]],
        chain.(1),
        []
      ]

      answers =
        steps
        |> Enum.with_index()
        |> Enum.map_reduce(%{}, fn {edges, i}, held ->
          facts = Path.join(tmp, "facts-#{i}")
          out = Path.join(tmp, "out-#{i}")
          File.mkdir_p!(facts)
          File.mkdir_p!(out)
          file = Path.join(facts, "edge.facts")
          File.write!(file, Argus.Tsv.encode(edges))
          {:ok, _commit} = Engine.commit(engine, out, %{"edge" => file}, %{}, 60_000)

          held =
            for %{name: name, file: file, columns: columns} <- manifest.outputs,
                File.exists?(Path.join(out, file)),
                into: held do
              rows = out |> Path.join(file) |> File.read!() |> Argus.Tsv.decode()
              {name, rows |> Enum.map(&Herbrand.FlowLog.typed(&1, columns)) |> Enum.sort()}
            end

          {Answers.decoded({:ok, held}, boundary), held}
        end)
        |> elem(0)

      Engine.stop(engine)

      expected = Enum.map(steps, &Answers.reference(program, %{"n" => [], "edge" => &1}))
      assert answers == expected

      assert Enum.map(answers, &elem(&1, 0)) == [:ok, :bound, :ok, :bound, :bound, :ok, :ok]
    end

    # A type's limit is a limit of the engine's, and an engine a limit
    # stopped is done: its host starts another for the inputs that
    # follow.
    test "is stopped at a type's limit as at any limit, and a new engine answers rows",
         %{tmp_dir: tmp} do
      program = Link.link!(Bounds.Trail)
      {:ok, lowered, boundary} = Answers.lowered(program)
      path = Path.join(tmp, "trail.dl")
      File.write!(path, Emit.emit(lowered))
      {:ok, built} = Argus.FlowLog.engine(path, engine: :generic, progress: false)

      start = fn ->
        {:ok, engine} =
          Engine.start_link(
            executable: built.executable,
            args: built.args,
            digest: built.digest,
            workers: 1
          )

        engine
      end

      commit = fn engine, edges, name ->
        facts = Path.join(tmp, "facts-#{name}")
        out = Path.join(tmp, "out-#{name}")
        File.mkdir_p!(facts)
        File.mkdir_p!(out)
        file = Path.join(facts, "edge.facts")
        File.write!(file, Argus.Tsv.encode(edges))
        {Engine.commit(engine, out, %{"edge" => file}, %{}, 60_000), out}
      end

      chain = fn count -> for i <- 1..count//1, do: ["n#{i}", "n#{i + 1}"] end
      kept = start.()

      assert {{:stopped, %{relation: relation, limit: 4} = stop}, _out} =
               commit.(kept, chain.(4), "over")

      assert Herbrand.Lowered.stop(
               Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog),
               relation
             ) == {:bound, "trail"}

      # The relation that counts the type's values is past its limit
      # outside any recursion: every output stands whole, the output of
      # collisions among them, and holds no row.
      assert stop.standing["herbrand__collision.csv"] == :whole
      assert stop.sizes["herbrand__collision.csv"] == 0
      assert {{:error, _stopped}, _out} = commit.(kept, chain.(3), "after")
      Engine.stop(kept)

      fresh = start.()
      assert {{:ok, _commit}, out} = commit.(fresh, chain.(3), "fresh")
      Engine.stop(fresh)

      rows =
        for %{name: name, file: file, columns: columns} <-
              Herbrand.Program.manifest!(lowered).outputs,
            File.exists?(Path.join(out, file)),
            into: %{} do
          rows = out |> Path.join(file) |> File.read!() |> Argus.Tsv.decode()
          {name, rows |> Enum.map(&Herbrand.FlowLog.typed(&1, columns)) |> Enum.sort()}
        end

      assert Answers.decoded({:ok, rows}, boundary) ==
               Answers.reference(program, %{"n" => [], "edge" => chain.(3)})
    end
  end
end
