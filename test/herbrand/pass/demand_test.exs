defmodule Herbrand.Pass.DemandTest do
  @moduledoc """
  A demanded relation (`relation r(...), demand: [:key]`): every
  rule and fact of it is read with the demand relation's atom in its
  body, by the checker, the reference engine and the lowering, at the
  top level and in components, and a demand that does not hold together
  is said to be so where it is declared.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Pass.Demand
  alias Herbrand.Program
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Property

  defmodule Base do
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    input want(node: symbol)
    input weight(node: symbol, w: number)

    relation out(what: symbol, from: symbol, to: symbol)
    output out
  end

  # Demands as declarations: a recursion that asks as it goes, a fact,
  # a computed key, a constant key, a key the guard alone binds, a
  # preference, an inline relation, a closed type, and components.
  defmodule Declared do
    use Herbrand.Rules

    include Herbrand.Pass.DemandTest.Base

    relation asked(node: symbol)
    rule asked(n), do: want(n)

    rule asked(t) do
      asked(f)
      edge(f, t)
    end

    relation reaches(from: symbol, to: symbol), demand: [:from]
    rule reaches_asked(from), do: asked(from)
    rule reaches(f, t), do: edge(f, t)

    rule reaches(f, t) do
      edge(f, m)
      reaches(m, t)
    end

    fact reaches("b", "fact")
    fact reaches("nobody", "fact")
    rule out("reaches", f, t), do: reaches(f, t)

    # A key the head computes, and one only the guard binds.
    relation named(name: symbol, node: symbol), demand: [:name]
    rule named_asked(name), do: asked(name)
    rule named(n <> "", n), do: edge(n, _)
    rule named(n, "asked"), do: n != "c"
    rule out("named", n, m), do: named(n, m)

    # Two key columns, one given as a constant.
    type kind :: one_of("near", "far")
    relation kind_asked(kind: kind, node: symbol)
    rule kind_asked("near", n), do: want(n)

    relation hop(node: symbol, kind: kind, to: symbol), demand: [:kind, :node]
    rule hop_asked(kind, node), do: kind_asked(kind, node)
    rule hop(f, "near", t), do: edge(f, t)
    rule hop(f, "far", t), do: reaches(f, t)
    rule out("hop", f, t), do: hop(f, _, t)

    # A preference: both tiers are guarded.
    relation best(node: symbol, to: symbol), prefer: [by: [:node]], demand: [:node]
    rule best_asked(node), do: asked(node)
    rule best(n, t), do: weight(n, _) and edge(n, t)
    rule best(n, "none"), tier: 1, do: edge(_, n) or edge(n, _)
    rule out("best", n, t), do: best(n, t)

    # An inline relation: its guard is written into its reader with it.
    relation self(node: symbol, same: symbol), inline: true, demand: [:node]
    rule self_asked(node), do: asked(node)
    rule self(n, m), do: n = m
    rule out("self", n, m), do: edge(n, _) and self(n, m)

    # No row where no key is asked for.
    rule out("unasked", n, "") do
      edge(n, _)
      not reaches(n, _)
    end
  end

  # The same program with each guard written where the declaration puts
  # it.
  defmodule ByHand do
    use Herbrand.Rules

    include Herbrand.Pass.DemandTest.Base

    relation asked(node: symbol)
    rule asked(n), do: want(n)

    rule asked(t) do
      asked(f)
      edge(f, t)
    end

    relation reaches(from: symbol, to: symbol)
    rule reaches(f, t), do: asked(f) and edge(f, t)

    rule reaches(f, t) do
      asked(f)
      edge(f, m)
      reaches(m, t)
    end

    rule reaches("b", "fact"), do: asked("b")
    rule reaches("nobody", "fact"), do: asked("nobody")
    rule out("reaches", f, t), do: reaches(f, t)

    relation named(name: symbol, node: symbol)

    rule named(n <> "", n) do
      asked(key)
      key = n <> ""
      edge(n, _)
    end

    rule named(n, "asked"), do: asked(n) and n != "c"
    rule out("named", n, m), do: named(n, m)

    type kind :: one_of("near", "far")
    relation kind_asked(kind: kind, node: symbol)
    rule kind_asked("near", n), do: want(n)

    relation hop(node: symbol, kind: kind, to: symbol)
    rule hop(f, "near", t), do: kind_asked("near", f) and edge(f, t)
    rule hop(f, "far", t), do: kind_asked("far", f) and reaches(f, t)
    rule out("hop", f, t), do: hop(f, _, t)

    relation best(node: symbol, to: symbol), prefer: [by: [:node]]
    rule best(n, t), do: asked(n) and weight(n, _) and edge(n, t)

    rule best(n, "none"), tier: 1 do
      asked(n)
      edge(_, n) or edge(n, _)
    end

    rule out("best", n, t), do: best(n, t)

    relation self(node: symbol, same: symbol), inline: true

    rule self(n, m) do
      asked(n)
      n = m
    end

    rule out("self", n, m), do: edge(n, _) and self(n, m)

    rule out("unasked", n, "") do
      edge(n, _)
      not reaches(n, _)
    end
  end

  # A demand inside a component: each instance asks for its own keys.
  defmodule Walks do
    use Herbrand.Rules

    include Herbrand.Pass.DemandTest.Base

    component Walk do
      relation asked(node: symbol)
      relation step(from: symbol, to: symbol)
      relation hop(from: symbol, to: symbol), demand: [:from]
      rule hop_asked(from), do: asked(from)
      rule hop(f, t), do: step(f, t)

      rule hop(f, t) do
        hop(f, m)
        step(m, t)
      end
    end

    # A component that inherits the demand, and derives the relation too.
    component Looped, extends: Walk do
      rule hop(n, n), do: step(n, _)
    end

    # A component that makes a walk and derives its member.
    component Outer do
      relation seed(node: symbol)
      instance(inner = Walk, step: edge, asked: seed)
      rule inner.hop(n, "seed"), do: seed(n)
    end

    instance(near = Walk, step: edge, asked: want)
    instance(far = Looped, step: edge)
    instance(outer = Outer, seed: want)
    rule far.asked(n), do: edge(_, n)
    rule far.hop(n, "end"), do: edge(_, n) and not edge(n, _)

    rule out("near", f, t), do: near.hop(f, t)
    rule out("far", f, t), do: far.hop(f, t)
    rule out("outer", f, t), do: outer.inner.hop(f, t)
  end

  defmodule WalksByHand do
    use Herbrand.Rules

    include Herbrand.Pass.DemandTest.Base

    component Walk do
      relation asked(node: symbol)
      relation step(from: symbol, to: symbol)
      relation hop(from: symbol, to: symbol)
      rule hop(f, t), do: asked(f) and step(f, t)

      rule hop(f, t) do
        asked(f)
        hop(f, m)
        step(m, t)
      end
    end

    component Looped, extends: Walk do
      rule hop(n, n), do: asked(n) and step(n, _)
    end

    component Outer do
      relation seed(node: symbol)
      instance(inner = Walk, step: edge, asked: seed)
      rule inner.hop(n, "seed"), do: inner.asked(n) and seed(n)
    end

    instance(near = Walk, step: edge, asked: want)
    instance(far = Looped, step: edge)
    instance(outer = Outer, seed: want)
    rule far.asked(n), do: edge(_, n)

    rule far.hop(n, "end") do
      far.asked(n)
      edge(_, n)
      not edge(n, _)
    end

    rule out("near", f, t), do: near.hop(f, t)
    rule out("far", f, t), do: far.hop(f, t)
    rule out("outer", f, t), do: outer.inner.hop(f, t)
  end

  # Keys a head takes apart: a list by its cell, a union's value by its
  # fields, a record by its components. The guard binds what they name.
  defmodule Apart do
    use Herbrand.Rules

    include Herbrand.Pass.DemandTest.Base

    type names :: list(symbol, max: 5)
    type shape :: dot() | line(length: number) | box(width: number, height: number)
    type span :: record(from: symbol, to: symbol)

    relation joining(left: names, right: names)
    rule joining([f, t], ["end"]), do: edge(f, t)
    rule joining(rest, right), do: joining([_ | rest], right)

    relation joined(left: names, right: names, whole: names), demand: [:left, :right]
    rule joined_asked(left, right), do: joining(left, right)
    rule joined([], right, right), do: joining([], right)
    rule joined([name | rest], right, [name | whole]), do: joined(rest, right, whole)
    output joined

    relation measured(shape: shape)
    rule measured({:line, w}), do: weight(_, w)
    rule measured({:box, w, w + 1}), do: weight(_, w)
    rule measured({:dot}), do: want(_)

    relation area(shape: shape, size: number), demand: [:shape]
    rule area_asked(shape), do: measured(shape)
    rule area({:line, w}, 0), do: want(_)
    rule area({:box, w, h}, w * h), do: w > 0
    fact area({:dot}, 0)
    output area

    relation spanned(span: span)
    rule spanned({f, t}), do: edge(f, t) and want(f)

    # A key in part computed: the guard gives `t`, and the body `f`.
    relation back(span: span, by: symbol), demand: [:span]
    rule back_asked(span), do: spanned(span)
    rule back({f <> "", t}, t), do: edge(f, _)

    relation backed(from: symbol, to: symbol, by: symbol)
    output backed
    rule backed(f, t, by), do: back({f, t}, by)
  end

  defmodule ApartByHand do
    use Herbrand.Rules

    include Herbrand.Pass.DemandTest.Base

    type names :: list(symbol, max: 5)
    type shape :: dot() | line(length: number) | box(width: number, height: number)
    type span :: record(from: symbol, to: symbol)

    relation joining(left: names, right: names)
    rule joining([f, t], ["end"]), do: edge(f, t)
    rule joining(rest, right), do: joining([_ | rest], right)

    relation joined(left: names, right: names, whole: names)
    output joined
    rule joined([], right, right), do: joining([], right)

    rule joined([name | rest], right, [name | whole]) do
      joining([name | rest], right)
      joined(rest, right, whole)
    end

    relation measured(shape: shape)
    rule measured({:line, w}), do: weight(_, w)
    rule measured({:box, w, w + 1}), do: weight(_, w)
    rule measured({:dot}), do: want(_)

    relation area(shape: shape, size: number)
    output area
    rule area({:line, w}, 0), do: measured({:line, w}) and want(_)
    rule area({:box, w, h}, w * h), do: measured({:box, w, h}) and w > 0
    rule area({:dot}, 0), do: measured({:dot})

    relation spanned(span: span)
    rule spanned({f, t}), do: edge(f, t) and want(f)

    relation back(span: span, by: symbol)

    rule back({f <> "", t}, t) do
      spanned({from, t})
      from = f <> ""
      edge(f, _)
    end

    relation backed(from: symbol, to: symbol, by: symbol)
    output backed
    rule backed(f, t, by), do: back({f, t}, by)
  end

  @inputs %{
    "edge" => [["a", "b"], ["b", "c"], ["c", "d"], ["x", "y"], ["y", "x"]],
    "want" => [["b"]],
    "weight" => [["c", 1], ["x", 2]]
  }

  setup_all do
    %{
      declared: Link.trace!(Declared),
      by_hand: Link.trace!(ByHand),
      walks: Link.trace!(Walks),
      walks_by_hand: Link.trace!(WalksByHand)
    }
  end

  defp errors(program), do: program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)

  defp module(name, body) do
    module = Module.concat(__MODULE__, name)
    file = "lib/rules/#{Macro.underscore(name)}.ex"
    source = "defmodule #{inspect(module)} do\n use Herbrand.Rules\n#{body}\nend"
    Code.compile_string(source, file)
    {Link.trace!(module), %{file => source}}
  end

  defp lowered_answer(program, inputs) do
    {:ok, lowered, nil} = Answers.lowered(program)
    Answers.reference(lowered, inputs, check: false)
  end

  describe "the declaration" do
    test "is the relation of the keys asked and the key columns, in a module's IR" do
      statements = Declared.__herbrand__(:ir).statements
      declared = for %IR.Relation{demand: {_, _}} = r <- statements, do: r

      assert [
               %IR.Relation{name: "reaches", demand: {"reaches_asked", ["from"]}},
               %IR.Relation{name: "named", demand: {"named_asked", ["name"]}},
               %IR.Relation{name: "hop", demand: {"hop_asked", ["kind", "node"]}},
               %IR.Relation{name: "best", prefer: ["node"], demand: {"best_asked", ["node"]}},
               %IR.Relation{name: "self", inline: true, demand: {"self_asked", ["node"]}}
             ] = declared

      # The demanded relation declares the relation of its keys, each a
      # column of its own type, in the key's order, right after itself.
      at = Enum.find_index(statements, &match?(%IR.Relation{name: "hop"}, &1))

      assert %IR.Relation{
               name: "hop_asked",
               demand: nil,
               fields: [
                 %IR.Field{name: "kind", type: {:named, "kind"}},
                 %IR.Field{name: "node", type: :symbol}
               ]
             } = Enum.at(statements, at + 1)

      assert Herbrand.Rules.asked("hop") == "hop_asked"
    end

    test "takes a relation of no column" do
      {linked, _sources} =
        module("Switch", """
        input n(x: symbol)
        relation on()
        rule on(), do: n("on")
        relation o(x: symbol), demand: []
        rule o_asked(), do: on()
        output o
        rule o(x), do: n(x)
        """)

      assert errors(linked) == []
      assert Answers.reference(linked.program, %{"n" => [["a"]]}) == {:ok, %{"o" => []}}

      assert Answers.reference(linked.program, %{"n" => [["a"], ["on"]]}) ==
               {:ok, %{"o" => [["a"], ["on"]]}}
    end

    for {title, written} <- [
          {"a name alone", "demand: asked"},
          {"a relation named apart", "demand: asked(x)"},
          {"a column the relation does not have", "demand: [:y]"},
          {"a column twice", "demand: [:x, :x]"},
          {"another scope's relation", "demand: walk.asked(x)"},
          {"a list of what is no column's name", "demand: [asked: :x]"}
        ] do
      test "is refused as #{title}, where the module is compiled" do
        assert_raise CompileError, ~r/demand/, fn ->
          Code.compile_string("""
          defmodule Herbrand.Pass.DemandTest.Bad#{System.unique_integer([:positive])} do
            use Herbrand.Rules
            relation asked(x: symbol)
            relation o(x: symbol), #{unquote(written)}
          end
          """)
        end
      end
    end
  end

  describe "a program with demands" do
    test "checks, and answers as the one with each guard written by hand",
         %{declared: declared, by_hand: by_hand} do
      # The one warning is of the rule that reads `reaches` where no key
      # is asked for, which is what that rule is here to show.
      assert [%Diagnostic{code: "H1007", severity: :warning}] = Check.diagnostics(declared)
      assert errors(by_hand) == []

      expected = Answers.reference(by_hand.program, @inputs)
      assert {:ok, %{"out" => rows}} = expected

      # Every kind of row is there, so the comparison is of something.
      for what <- ~w[reaches named hop best self unasked],
          do: assert(Enum.any?(rows, &match?([^what, _, _], &1)), what)

      assert ["reaches", "b", "fact"] in rows
      refute ["reaches", "nobody", "fact"] in rows
      refute Enum.any?(rows, &match?(["reaches", "a", _], &1))
      assert ["unasked", "a", ""] in rows
      assert ["named", "b", "asked"] in rows
      refute ["named", "c", "asked"] in rows
      assert ["best", "b", "none"] in rows
      assert ["best", "c", "d"] in rows

      assert Answers.reference(declared.program, @inputs) == expected
    end

    test "lowered, holds each guard ahead of its rule's body and no demand",
         %{declared: declared, by_hand: by_hand} do
      lowered = Pass.lower(Herbrand.TestCheck.check!(declared), :flowlog)
      refute Demand.used?(lowered.program)

      # A guard is the first literal of its rule: an engine that joins a
      # body in the order written asks before it derives. What each
      # guard holds is the hand-written program's to say (below).
      for {relation, guard} <-
            [{"reaches", "reaches_asked"}, {"named", "named_asked"}, {"hop", "hop_asked"}] do
        assert Enum.uniq(guards(lowered.program.statements, relation)) == [guard]
      end

      assert lowered_answer(declared.program, @inputs) ==
               Answers.reference(by_hand.program, @inputs)

      # A lowered statement stands where the statement it came from was written.
      assert tuple_size(lowered.origins.statements) == length(lowered.program.statements)
    end

    test "is not written as text with a demand still on it", %{declared: declared} do
      assert_raise ArgumentError, ~r/`reaches` is demanded/, fn ->
        Emit.emit(declared.program)
      end
    end

    test "keeps what only its guards read", %{declared: declared} do
      # `want` reaches the outputs through `asked` alone, and `asked`
      # through the guards.
      only_reaches =
        Enum.reject(declared.program.statements, fn
          %IR.Rule{heads: [%IR.Atom{relation: "out", args: [%IR.Str{value: what} | _]}]} ->
            what != "reaches"

          _other ->
            false
        end)

      manifest = Program.manifest!(%IR.Program{statements: only_reaches})
      assert "want" in Enum.map(manifest.inputs, & &1.name)
      assert "asked" in Enum.map(manifest.relations, & &1.name)
    end
  end

  # The relation the first literal of each rule of `name` reads, among
  # `statements`.
  defp guards(statements, name) do
    for %IR.Rule{heads: [%IR.Atom{relation: ^name} | _], body: [first | _]} <- statements,
        do: Map.get(first, :relation)
  end

  describe "a demand in a component" do
    test "checks, and answers as the guards written by hand",
         %{walks: walks, walks_by_hand: by_hand} do
      assert Check.diagnostics(walks) == []
      assert errors(by_hand) == []

      expected = Answers.reference(by_hand.program, @inputs)
      assert {:ok, %{"out" => rows}} = expected
      assert ["near", "b", "d"] in rows
      refute Enum.any?(rows, &match?(["near", "a", _], &1))
      assert ["far", "d", "end"] in rows
      assert ["far", "x", "x"] in rows
      refute Enum.any?(rows, &match?(["far", "a", _], &1))
      assert ["outer", "b", "seed"] in rows

      assert Answers.reference(walks.program, @inputs) == expected
    end

    test "is lowered at each instance, whose relation its own demand relation guards",
         %{walks: walks, walks_by_hand: by_hand} do
      elaborated = Herbrand.TestCheck.check!(walks.program)
      assert Demand.used?(elaborated.program)

      # For an engine that takes an instance's name as it is declared.
      lowered = Pass.lower(elaborated, [:instance_names]).program
      refute Demand.used?(lowered)

      # Each guard is the first literal of its rule, and is the demand
      # relation of the instance the rule is made in: a component's
      # own, an instance it makes, and the program's instance.
      assert Enum.uniq(guards(lowered.statements, "near.hop")) == ["near.hop_asked"]
      assert Enum.uniq(guards(lowered.statements, "far.hop")) == ["far.hop_asked"]

      assert Enum.uniq(guards(lowered.statements, "outer.inner.hop")) ==
               ["outer.inner.hop_asked"]

      for_flowlog = Pass.lower(elaborated, :flowlog).program
      assert guards(for_flowlog.statements, "far__hop") == List.duplicate("far__hop_asked", 4)

      expected = Answers.reference(by_hand.program, @inputs)
      assert Answers.reference(lowered, @inputs, check: false) == expected
      assert lowered_answer(walks.program, @inputs) == expected
    end

    test "is declared on each instance's relation in the elaborated program", %{walks: walks} do
      %{program: flat} = Herbrand.TestCheck.check!(walks.program)

      assert %IR.Relation{demand: {"outer.inner.hop_asked", ["from"]}} =
               Enum.find(flat.statements, &match?(%IR.Relation{name: "outer.inner.hop"}, &1))

      # No rule holds a guard: an engine that holds demand reads the
      # declaration, and any other is given the rules lowered.
      refute Enum.any?(flat.statements, fn
               %IR.Rule{heads: [%IR.Atom{relation: "far.hop"}], body: body} ->
                 Enum.any?(body, &match?(%IR.Atom{relation: "far.hop_asked"}, &1))

               _other ->
                 false
             end)
    end

    test "guards a component's rule of a relation the scope around its instance declares" do
      {linked, _sources} =
        module("Around", """
        input n(x: symbol)
        input size(x: symbol, n: number)
        relation asked(x: symbol)
        rule asked(x), do: n(x)
        relation out(x: symbol)
        output out
        relation o(x: symbol), demand: [:x]
        rule o_asked(x), do: asked(x)
        component C do
          relation seed(x: symbol)
          rule o(x), do: seed(x)
        end
        instance c = C, seed: size_of
        relation size_of(x: symbol)
        rule size_of(x), do: size(x, _)
        rule out(x), do: o(x)
        """)

      assert errors(linked) == []
      lowered = Pass.lower(Herbrand.TestCheck.check!(linked), :flowlog).program
      assert guards(lowered.statements, "o") == ["o_asked"]

      # `o` holds what the instance derives, at the keys asked for alone.
      inputs = %{"n" => [["a"]], "size" => [["a", 1], ["b", 2]]}
      assert Answers.reference(linked.program, inputs) == {:ok, %{"out" => [["a"]]}}
      assert lowered_answer(linked.program, inputs) == {:ok, %{"out" => [["a"]]}}
    end
  end

  describe "what the program's readers are given" do
    test "is each rule with its guard after its body, and the declaration's demand", %{
      declared: declared
    } do
      flat = declared.program |> Program.instantiate() |> Demand.read()
      assert flat.unguarded == []

      assert %{demand: %{relation: "reaches_asked", spelled: "reaches_asked", columns: ["from"]}} =
               Enum.find(flat.relations, &(&1.name == "reaches"))

      bodies =
        for {%IR.Rule{heads: [%IR.Atom{relation: "reaches"}], body: body}, _origin} <- flat.rules,
            do: Enum.map(body, &(Map.get(&1, :relation) || :test))

      assert bodies == [
               ["edge", "reaches_asked"],
               ["edge", "reaches", "reaches_asked"],
               ["reaches_asked"],
               ["reaches_asked"]
             ]

      assert for({%IR.Fact{relation: "reaches"}, _} = fact <- flat.facts, do: fact) == []
    end

    test "names an instance's demand relation as the flat program does", %{walks: walks} do
      flat = walks.program |> Program.instantiate() |> Demand.read()
      assert flat.unguarded == []

      assert %{demand: %{relation: "outer.inner.hop_asked", spelled: "hop_asked"}} =
               Enum.find(flat.relations, &(&1.name == "outer.inner.hop"))
    end
  end

  # ---------------------------------------------------------------------------
  # What the checker refuses
  # ---------------------------------------------------------------------------

  @prelude """
  input n(x: symbol)
  input size(x: symbol, n: number)
  relation asked(x: symbol)
  rule asked(x), do: n(x)
  relation out(x: symbol)
  output out
  """

  @faults [
    {"a demanded relation nothing asks for", "H1001",
     """
     relation o(x: symbol), demand: [:x]
     rule o(x), do: n(x)
     rule out(x), do: o(x)
     """, 9, "`o` is demanded, and nothing asks for it", "rule o_asked(x), do: ..."},
    {"a key that is a lattice column", "H1002",
     """
     relation o(x: min(symbol)), demand: [:x]
     rule o_asked(x), do: asked(x)
     rule o(x), do: n(x)
     rule out(x), do: o(x)
     """, 9, "the key column `x` of `o` is a lattice's or a witness", "changes as a solve goes"},
    {"a demanded member that an instance gives a relation", "H1004",
     """
     component C do
       relation o(x: symbol), demand: [:x]
     end
     instance c = C, o: n, o_asked: asked
     rule out(x), do: c.o(x)
     """, 12, "the instance `c` gives the demanded relation `o` a relation",
     "write the rule `rule c.o(...), do: n(...)`"},
    {"a rule of several heads that take different guards", "H1005",
     """
     relation o(x: symbol), demand: [:x]
     rule o_asked(x), do: asked(x)
     relation p(x: symbol)
     rule [o(x), p(x)], do: n(x)
     rule out(x), do: o(x) and p(x)
     """, 12, "a rule of several heads derives the demanded relation `o`",
     "write the rule once for each head"}
  ]

  for {{title, code, body, line, message, said}, index} <- Enum.with_index(@faults) do
    test "#{title} is #{code}, where it is written" do
      {linked, sources} = module("Fault#{unquote(index)}", @prelude <> unquote(body))

      assert [%Diagnostic{code: unquote(code)} = diagnostic] = errors(linked)
      assert diagnostic.span.line == unquote(line)
      assert diagnostic.message =~ unquote(message)
      assert Diagnostic.format(diagnostic, sources: sources) =~ unquote(said)
    end
  end

  describe "the checker" do
    test "says what is left where a demand was dropped: what asks for a relation that is not demanded" do
      # The relation of the keys asked exists only by the `demand:`.
      assert_raise Link.Error, ~r/no relation `o_asked` is declared/, fn ->
        module(
          "Dropped",
          @prelude <>
            """
            relation o(x: symbol)
            rule o_asked(x), do: asked(x)
            rule o(x), do: n(x)
            rule out(x), do: o(x)
            """
        )
      end

      {:error, error} = Link.trace(Herbrand.Pass.DemandTest.Dropped)

      assert %Diagnostic{code: "H0101", help: help} = Check.link_error(error)
      assert help =~ "`o` is not demanded"
    end

    test "warns of a negation of a demanded relation where the rule does not ask, and of no other" do
      source = fn reader ->
        @prelude <>
          """
          relation o(x: symbol, y: symbol), demand: [:x]
          rule o_asked(x), do: asked(x)
          rule o(x, y), do: size(x, _) and n(y)
          relation p(x: symbol), demand: [:x]
          rule p_asked(x), do: o_asked(x)
          rule p(x), do: n(x)
          #{reader}
          """
      end

      found = fn name, reader ->
        {linked, _sources} = module(name, source.(reader))
        for %Diagnostic{code: "H1007"} = found <- Check.diagnostics(linked), do: found
      end

      warned = fn name, reader -> Enum.map(found.(name, reader), & &1.message) end

      # Nothing in the rule says `x` is asked for: where it is not, the
      # negation holds because nothing asked.
      assert warned.("Unasked", "rule out(x), do: n(x) and not o(x, _)") ==
               ["`o` is negated at a key this rule does not say is asked for"]

      assert [counted] =
               found.("UnaskedCount", """
               rule out(x) do
                 n(x)
                 c = count(o(x, _))
                 c == 0
               end
               """)

      assert counted.message == "`o` is counted at a key this rule does not say is asked for"

      # The help for a count puts the literal inside it, where it
      # changes no answer, and says what it does beside it.
      assert counted.help =~ "inside the count"
      assert counted.help =~ "count(o(...) and o_asked(x))"

      # Followed, it ends the warning.
      assert warned.("HelpedCount", """
             rule out(x) do
               n(x)
               c = count(o(x, _) and o_asked(x))
               c == 0
             end
             """) == []

      # A count that ranges over the key brings no key to it: it counts
      # the rows there are, whether the key is a variable of its own or
      # `_`.
      assert warned.("RangingCount", """
             rule out(x) do
               n(x)
               c = count(size(k, _) and o(k, x))
               c == 0
             end
             """) == []

      assert warned.("AnyKeyCount", """
             rule out(x) do
               n(x)
               c = count(o(_, x))
               c == 0
             end
             """) == []

      # A count is of one binding of the rule's variables: what asks
      # beside it asks for the key it counts at.
      assert warned.("AskedCount", """
             rule out(x) do
               asked(x)
               c = count(o(x, _))
               c == 0
             end
             """) == []

      # `_` for the key asks for nothing.
      assert [_] = warned.("AnyKey", "rule out(x), do: n(x) and not o(_, x)")

      # Asked: by the relation of the keys itself; by a row of the
      # relation at the key; by the atom a rule asks by; and by a
      # relation whose keys are the same keys.
      assert warned.("Asked", "rule out(x), do: o_asked(x) and not o(x, _)") == []
      assert warned.("Held", "rule out(x), do: o(x, \"a\") and not o(x, \"b\")") == []
      assert warned.("AskedBy", "rule out(x), do: asked(x) and not o(x, _)") == []
      assert warned.("Shared", "rule out(x), do: p(x) and not o(x, _)") == []
    end

    test "tells an asker of a wider type that the keys take the key column's type" do
      body = fn asker ->
        """
        type node :: subtype(symbol)
        input held(x: node)
        input named(x: symbol)
        relation o(x: node, y: symbol), demand: [:x]
        rule o(x, "a"), do: held(x)
        relation out(x: symbol)
        output out
        rule out(x), do: o(x, _)
        #{asker}
        """
      end

      {linked, _sources} = module("AskedWide", body.("rule o_asked(x), do: named(x)"))
      assert [%Diagnostic{code: "H0503"} = refused] = errors(linked)

      assert Enum.any?(
               refused.notes,
               &(&1 =~ "`o_asked` holds the keys asked of `o`" and &1 =~ "key column's type")
             )

      assert refused.help =~ "as(x, node)"

      # With the cast the help names, the program checks and asks.
      {linked, _sources} =
        module("AskedCast", body.("rule o_asked(as(x, node)), do: named(x)"))

      assert errors(linked) == []
    end

    test "takes an inline demand relation, and a rule that is its guard alone" do
      {linked, _sources} =
        module(
          "InlineDemand",
          @prelude <>
            """
            relation either(x: symbol), inline: true
            rule either(x), do: asked(x)
            rule either(x), do: size(x, 2)
            relation o(x: symbol, how: symbol), demand: [:x]
            rule o_asked(x), do: either(x)
            rule o(x, "size"), do: size(x, _)
            rule o(x, "all"), do: either(x)
            rule out(x <> how), do: o(x, how)
            """
        )

      assert Check.diagnostics(linked) == []
      inputs = %{"n" => [["a"]], "size" => [["a", 1], ["b", 2], ["c", 3]]}
      expected = {:ok, %{"out" => [["aall"], ["asize"], ["ball"], ["bsize"]]}}
      assert Answers.reference(linked.program, inputs) == expected
      assert lowered_answer(linked.program, inputs) == expected
    end

    test "warns of a rule that writes its relation's guard itself" do
      {linked, sources} =
        module(
          "ByHandToo",
          @prelude <>
            """
            relation o(x: symbol), demand: [:x]
            rule o_asked(x), do: asked(x)

            rule o(x) do
              o_asked(x)
              size(x, _)
            end

            rule o(y), do: o_asked(x) and size(x, _) and size(y, _)
            rule out(x), do: o(x)
            """
        )

      assert [%Diagnostic{code: "H1008", severity: :warning} = diagnostic] =
               Check.diagnostics(linked)

      assert diagnostic.span.line == 13
      assert diagnostic.message == "this rule writes the guard of `o` itself"
      assert Diagnostic.format(diagnostic, sources: sources) =~ "drop the literal"
    end

    test "says where a guard is from when a rule's fault is in it" do
      {linked, _sources} =
        module("Typed", """
        type node :: subtype(symbol)
        type other :: subtype(symbol)
        input n(x: node)
        input m(x: other)
        relation o(x: other), demand: [:x]
        rule o_asked(x), do: m(x)
        rule o(x), do: n(x)
        relation out(x: other)
        output out
        rule out(x), do: o(x)
        """)

      assert [%Diagnostic{} = diagnostic] = errors(linked)
      assert diagnostic.span.line == 9

      assert Enum.any?(
               diagnostic.notes,
               &(&1 ==
                   "`o` is declared `demand: [:x]`, so this rule is read with `o_asked(x)` in its body")
             )
    end

    test "leaves a key's variable to the guard, in the module and in the program" do
      {linked, _sources} =
        module(
          "Left",
          @prelude <>
            """
            relation o(x: symbol, y: symbol), demand: [:x]
            rule o_asked(x), do: asked(x)
            rule o(x, "one"), do: not size(x, _)
            rule out(x), do: o(x, _)
            """
        )

      assert Check.diagnostics(linked) == []

      assert Answers.reference(linked.program, %{"n" => [["a"], ["b"]], "size" => [["a", 1]]}) ==
               {:ok, %{"out" => [["b"]]}}
    end

    test "a key the head takes apart is bound by the guard, as the guard by hand binds it" do
      apart = Link.trace!(Apart)
      by_hand = Link.trace!(ApartByHand)
      assert Check.diagnostics(apart) == []
      assert errors(by_hand) == []

      assert {:ok, %{"joined" => joined, "area" => area, "backed" => back}} =
               expected = Answers.reference(by_hand.program, @inputs)

      assert [["a", "b"], ["end"], ["a", "b", "end"]] in joined
      assert [["b"], ["end"], ["b", "end"]] in joined
      assert [{:box, 2, 3}, 6] in area and [{:line, 1}, 0] in area and [{:dot}, 0] in area
      assert back == [["b", "c", "c"]]

      assert Answers.reference(apart.program, @inputs) == expected
      # Lowered for an engine, values as ids, and read back.
      assert Answers.hosted(apart.program, @inputs) == expected

      # The guard is the demand relation's atom over the key, then the
      # key taken apart, ahead of what the author wrote.
      lowered = Pass.lower(Herbrand.TestCheck.check!(apart), :flowlog)
      refute Demand.used?(lowered.program)

      assert [%IR.Rule{body: [guard, apart_at | _body]}] =
               for(
                 %IR.Rule{heads: [%IR.Atom{relation: "joined", args: [%IR.Cons{} | _]}]} = rule <-
                   Demand.lower(apart.program) |> elem(0) |> Map.fetch!(:statements),
                 do: rule
               )

      assert %IR.Atom{
               relation: "joined_asked",
               args: [%IR.Var{name: key}, %IR.Var{name: "right"}]
             } =
               guard

      assert %IR.Compare{op: :eq, left: %IR.Var{name: ^key}, right: %IR.Cons{}} = apart_at
    end

    test "warns of a guard written by hand over a key the head takes apart" do
      {linked, _sources} =
        module(
          "ApartToo",
          @prelude <>
            """
            type names :: list(symbol, max: 3)
            relation listed(names: names)
            rule listed([x, x]), do: asked(x)
            relation o(names: names, first: symbol), demand: [:names]
            rule o_asked(names), do: listed(names)

            rule o([x | rest], x) do
              o_asked([x | rest])
              size(x, _)
            end

            rule out(x), do: o(_, x)
            """
        )

      assert [%Diagnostic{code: "H1008", severity: :warning} = diagnostic] =
               Check.diagnostics(linked)

      assert diagnostic.message == "this rule writes the guard of `o` itself"

      # Another key than the head's is another question, and no fault.
      {linked, _sources} =
        module(
          "ApartOther",
          @prelude <>
            """
            type names :: list(symbol, max: 3)
            relation listed(names: names)
            rule listed([x, x]), do: asked(x)
            relation o(names: names, first: symbol), demand: [:names]
            rule o_asked(names), do: listed(names)

            rule o([x | rest], x) do
              o_asked([x, x])
              size(x, _)
              rest != []
            end

            rule out(x), do: o(_, x)
            """
        )

      assert Check.diagnostics(linked) == []
    end

    test "leaves a variable inside a key's computation to the body" do
      assert_raise CompileError, ~r/the head's variable `x` is bound by no literal/, fn ->
        module(
          "ApartComputed",
          @prelude <>
            """
            type sizes :: list(number, max: 3)
            relation sized(sizes: sizes)
            rule sized([n]), do: size(_, n)
            relation o(sizes: sizes), demand: [:sizes]
            rule o_asked(sizes), do: sized(sizes)
            rule o([x + 1 | rest]), do: rest = []
            """
        )
      end
    end

    test "still refuses a head's variable that nothing binds, the guard included" do
      assert_raise CompileError, ~r/the head's variable `y` is bound by no literal/, fn ->
        module(
          "Unbound",
          @prelude <>
            """
            relation o(x: symbol, y: symbol), demand: [:x]
            rule o_asked(x), do: asked(x)
            rule o(x, y), do: not size(x, _)
            """
        )
      end
    end

    test "reads a shared demanded relation that a program is given as an input" do
      Code.compile_string("""
      defmodule Herbrand.Pass.DemandTest.SharedLib do
        use Herbrand.Rules
        input n(x: symbol)
        relation asked(x: symbol)
        relation o(x: symbol), shared: true, demand: [:x]
        rule o_asked(x), do: asked(x)
      end

      defmodule Herbrand.Pass.DemandTest.SharedMaker do
        use Herbrand.Rules
        include Herbrand.Pass.DemandTest.SharedLib
        rule asked(x), do: n(x)
        rule o(x), do: n(x)
        output o
      end

      defmodule Herbrand.Pass.DemandTest.SharedReader do
        use Herbrand.Rules
        include Herbrand.Pass.DemandTest.SharedLib
        relation out(x: symbol)
        output out
        rule out(x), do: o(x)
      end
      """)

      maker = Link.trace!(Herbrand.Pass.DemandTest.SharedMaker)
      reader = Link.trace!(Herbrand.Pass.DemandTest.SharedReader)
      assert errors(maker) == []
      assert errors(reader) == []
      assert %IR.Relation{demand: {"o_asked", ["x"]}} = relation(maker.program, "o")
      assert %IR.Relation{demand: nil, mode: :mutable} = relation(reader.program, "o")
    end
  end

  defp relation(program, name),
    do: Enum.find(program.statements, &match?(%IR.Relation{name: ^name}, &1))

  # ---------------------------------------------------------------------------
  # Generated programs
  # ---------------------------------------------------------------------------

  # A program of one demanded relation `r` over generated inputs, with
  # a generated choice of its rules, its key column, how demand is
  # asked, and whether all of it stands in a component. `oracle/2`
  # works the same choice out in Elixir, each rule with its guard.

  defp var(name), do: %IR.Var{name: name}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}
  defp rule(head, body), do: %IR.Rule{heads: [head], body: body}
  defp int(value), do: %IR.Int{value: value}

  # The macros take a demand relation by one name; a program built as
  # data can name an instance's.
  test "a demand that names a relation of another scope is H1009, in a program built as data" do
    x = %IR.Var{name: "x"}

    program = %IR.Program{
      statements:
        input("n", ["x"]) ++
          [
            %IR.Relation{
              name: "o",
              fields: [%IR.Field{name: "x", type: :int32}],
              demand: {"walk.asked", ["x"]}
            },
            %IR.Rule{
              heads: [%IR.Atom{relation: "o", args: [x]}],
              body: [%IR.Atom{relation: "n", args: [x]}]
            },
            %IR.Output{relation: "o"}
          ]
    }

    assert [%Diagnostic{code: "H1009", message: message}] = errors(program)
    assert message =~ "a relation of another scope"
  end

  defp input(name, columns) do
    fields = for column <- columns, do: %IR.Field{name: column, type: :int32}
    [%IR.Relation{name: name, fields: fields, mode: :mutable}, %IR.Input{relation: name}]
  end

  defp generated(shape) do
    %{rules: rules, key: key, step?: step?, feedback?: feedback?, component?: component?} = shape
    pair = [%IR.Field{name: "x", type: :int32}, %IR.Field{name: "y", type: :int32}]
    {x, y, z} = {var("x"), var("y"), var("z")}

    derive =
      Enum.map(rules, fn
        :edge ->
          rule(atom("r", [x, y]), [atom("edge", [x, y])])

        :chain ->
          rule(atom("r", [x, z]), [atom("edge", [x, y]), atom("r", [y, z])])

        :back ->
          rule(atom("r", [y, x]), [atom("edge", [x, y]), %IR.Not{literal: atom("mark", [x])}])

        :next ->
          rule(atom("r", [%IR.BinOp{op: :add, left: x, right: int(1)}, y]), [atom("edge", [x, y])])

        :zero ->
          rule(atom("r", [x, int(0)]), [atom("mark", [x])])

        {:fact, a, b} ->
          %IR.Fact{relation: "r", args: [int(a), int(b)]}
      end)

    ask =
      [] ++
        if(step?,
          do: [rule(atom("asked", [y]), [atom("asked", [x]), atom("edge", [x, y])])],
          else: []
        ) ++
        if(feedback?, do: [rule(atom("asked", [y]), [atom("r", [%IR.Wildcard{}, y])])], else: [])

    members =
      [
        %IR.Relation{name: "asked", fields: [%IR.Field{name: "x", type: :int32}]},
        %IR.Relation{name: "r", fields: pair, demand: {"asked", [key]}}
      ] ++ ask ++ derive

    {scope, prefix} =
      if component? do
        {[%IR.Component{name: "C", body: members}, %IR.Init{name: "c", component: "C"}], "c."}
      else
        {members, ""}
      end

    statements =
      input("edge", ["x", "y"]) ++
        input("want", ["x"]) ++
        input("mark", ["x"]) ++
        scope ++
        [
          rule(atom(prefix <> "asked", [x]), [atom("want", [x])]),
          %IR.Relation{name: "out", fields: pair},
          %IR.Output{relation: "out"},
          rule(atom("out", [x, y]), [atom(prefix <> "r", [x, y])]),
          %IR.Relation{name: "miss", fields: [%IR.Field{name: "x", type: :int32}]},
          %IR.Output{relation: "miss"},
          rule(atom("miss", [x]), [
            atom("want", [x]),
            %IR.Not{literal: atom(prefix <> "r", [x, %IR.Wildcard{}])}
          ])
        ]

    %IR.Program{statements: statements}
  end

  # The least `asked` and `r` that hold every rule, each rule of `r`
  # with its guard.
  defp oracle(shape, inputs) do
    edge = for [x, y] <- inputs["edge"], do: {x, y}
    want = for [x] <- inputs["want"], do: x
    mark = for [x] <- inputs["mark"], into: MapSet.new(), do: x
    key = if shape.key == "x", do: 0, else: 1

    {_asked, r} = fixpoint({MapSet.new(want), MapSet.new()}, shape, edge, mark, key)

    %{
      "out" => r |> Enum.map(&Tuple.to_list/1) |> Enum.sort(),
      "miss" =>
        for(x <- Enum.uniq(want), not Enum.any?(r, &(elem(&1, 0) == x)), do: [x]) |> Enum.sort()
    }
  end

  defp fixpoint({asked, r}, shape, edge, mark, key) do
    stepped = if shape.step?, do: for({x, y} <- edge, x in asked, do: y), else: []
    fed = if shape.feedback?, do: for({_x, y} <- r, do: y), else: []
    more_asked = Enum.into(stepped ++ fed, asked)

    derived =
      Enum.flat_map(shape.rules, fn
        :edge -> edge
        :chain -> for {x, y} <- edge, {^y, z} <- r, do: {x, z}
        :back -> for {x, y} <- edge, x not in mark, do: {y, x}
        :next -> for {x, y} <- edge, do: {x + 1, y}
        :zero -> for x <- mark, do: {x, 0}
        {:fact, a, b} -> [{a, b}]
      end)

    more_r = derived |> Enum.filter(&(elem(&1, key) in more_asked)) |> Enum.into(r)

    if more_asked == asked and more_r == r,
      do: {asked, r},
      else: fixpoint({more_asked, more_r}, shape, edge, mark, key)
  end

  defp number, do: StreamData.integer(0..5)

  defp shape do
    choice =
      StreamData.one_of([
        StreamData.member_of([:edge, :chain, :back, :next, :zero]),
        StreamData.map({number(), number()}, fn {a, b} -> {:fact, a, b} end)
      ])

    StreamData.fixed_map(%{
      rules:
        StreamData.map(StreamData.list_of(choice, min_length: 1, max_length: 5), &Enum.uniq/1),
      key: StreamData.member_of(["x", "y"]),
      step?: StreamData.boolean(),
      feedback?: StreamData.boolean(),
      component?: StreamData.boolean()
    })
  end

  defp rows(width),
    do:
      StreamData.map(
        StreamData.list_of(StreamData.list_of(number(), length: width), max_length: 8),
        &Enum.uniq/1
      )

  property "the reference engine, the lowered program and the guards worked out by hand agree" do
    check all(
            shape <- shape(),
            edge <- rows(2),
            want <- rows(1),
            mark <- rows(1),
            max_runs: Property.runs(300)
          ) do
      program = generated(shape)
      inputs = %{"edge" => edge, "want" => want, "mark" => mark}
      expected = {:ok, oracle(shape, inputs)}

      assert errors(program) == []
      assert sorted(Answers.reference(program, inputs, check: false)) == expected

      # For FlowLog: guards written in, at the instance where the
      # program has one.
      lowered = Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program
      refute Demand.used?(lowered)
      assert sorted(Answers.reference(lowered, inputs, check: false)) == expected

      # For an engine that takes an instance's name as it is declared.
      assert sorted(
               Answers.reference(
                 Pass.lower(Herbrand.TestCheck.check!(program), [:instance_names]).program,
                 inputs,
                 check: false
               )
             ) ==
               expected
    end
  end

  defp sorted({:ok, rows}),
    do: {:ok, Map.new(rows, fn {name, rows} -> {name, Enum.sort(rows)} end)}

  defp sorted(other), do: other

  test "the generated programs hold every rule, key and scope, and demand that matters" do
    shapes = Property.draw(shape(), 300)

    for kind <- [:edge, :chain, :back, :next, :zero],
        do: assert(Enum.any?(shapes, &(kind in &1.rules)))

    assert Enum.any?(shapes, &Enum.any?(&1.rules, fn rule -> match?({:fact, _, _}, rule) end))
    assert Enum.count(shapes, & &1.component?) > 50
    assert Enum.count(shapes, &(&1.key == "y")) > 50
    assert Enum.count(shapes, & &1.feedback?) > 50

    # A guard that held nothing back would answer the same: on these
    # inputs the demand cuts rows a program without it derives.
    shape = %{rules: [:edge, :chain], key: "x", step?: true, feedback?: false, component?: false}
    inputs = %{"edge" => [[0, 1], [1, 2], [3, 4]], "want" => [[1]], "mark" => []}
    assert oracle(shape, inputs) == %{"out" => [[1, 2]], "miss" => []}

    assert sorted(Answers.reference(generated(shape), inputs, check: false)) ==
             {:ok, %{"out" => [[1, 2]], "miss" => []}}
  end
end
