defmodule Herbrand.Pass.BindTest do
  @moduledoc """
  What an instance gives its members (`instance walk = Walk, edge:
  calls`): a binding is the rule it stands for, to the checker, to the
  reference engine and to every lowering, and a binding at fault is
  said to be so at the instance, of the binding.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Pass.Instantiate
  alias Herbrand.Test.Answers

  defmodule Lib do
    use Herbrand.Rules

    relation calls(from: symbol, to: symbol), mode: :mutable
    input calls
    relation entry(node: symbol), mode: :mutable
    input entry
    relation skipped(from: symbol, to: symbol), mode: :mutable
    input skipped

    relation near(from: symbol, to: symbol), inline: true

    rule near(f, t) do
      calls(f, t)
      f != t
    end

    component Walk do
      relation edge(from: symbol, to: symbol)
      relation cut(from: symbol, to: symbol)
      relation seed(node: symbol)
      relation reaches(node: symbol)
      relation degree(node: symbol, n: number)
      rule reaches(n), do: seed(n)

      rule reaches(t) do
        reaches(f)
        edge(f, t)
        not cut(f, t)
      end

      rule degree(n, count(edge(n, _))), do: reaches(n)
    end

    # A walk that makes a walk of its own and gives it its relations.
    component Twice do
      relation edge(from: symbol, to: symbol)
      relation seed(node: symbol)
      relation none(from: symbol, to: symbol)
      relation reaches(node: symbol)
      instance(inner = Walk, edge: edge, seed: seed, cut: none)
      rule reaches(n), do: inner.reaches(n)
    end

    relation out(walk: symbol, node: symbol, n: number)
    output out
  end

  # Every member given at the instance.
  defmodule Given do
    use Herbrand.Rules

    include Herbrand.Pass.BindTest.Lib

    instance(walk = Walk, edge: calls, seed: entry, cut: skipped)
    rule out("walk", n, d), do: walk.degree(n, d)

    # A member that has a rule of its own beside what it is given, an
    # inline relation given, and a member given another instance's.
    instance(all = Walk, edge: near, seed: entry, cut: walk.cut)
    rule all.seed(n), do: calls(n, _)
    rule out("all", n, d), do: all.degree(n, d)

    instance(twice = Twice, edge: calls, seed: walk.reaches)
    rule out("twice", n, 0), do: twice.reaches(n)
  end

  # The same program with each binding written as its rule.
  defmodule Ruled do
    use Herbrand.Rules

    include Herbrand.Pass.BindTest.Lib

    instance(walk = Walk)
    rule walk.edge(f, t), do: calls(f, t)
    rule walk.seed(n), do: entry(n)
    rule walk.cut(f, t), do: skipped(f, t)
    rule out("walk", n, d), do: walk.degree(n, d)

    instance(all = Walk)
    rule all.edge(f, t), do: near(f, t)
    rule all.seed(n), do: entry(n)
    rule all.cut(f, t), do: walk.cut(f, t)
    rule all.seed(n), do: calls(n, _)
    rule out("all", n, d), do: all.degree(n, d)

    component Twice2 do
      relation edge(from: symbol, to: symbol)
      relation seed(node: symbol)
      relation none(from: symbol, to: symbol)
      relation reaches(node: symbol)
      instance(inner = Walk)
      rule inner.edge(f, t), do: edge(f, t)
      rule inner.seed(n), do: seed(n)
      rule inner.cut(f, t), do: none(f, t)
      rule reaches(n), do: inner.reaches(n)
    end

    instance(twice = Twice2)
    rule twice.edge(f, t), do: calls(f, t)
    rule twice.seed(n), do: walk.reaches(n)
    rule out("twice", n, 0), do: twice.reaches(n)
  end

  @inputs %{
    "calls" => [["a", "b"], ["b", "c"], ["b", "d"], ["d", "d"], ["x", "y"]],
    "entry" => [["a"]],
    "skipped" => [["b", "d"]]
  }

  setup_all do
    %{given: Link.trace!(Given), ruled: Link.trace!(Ruled)}
  end

  test "an instance holds its bindings in the order written", %{given: given} do
    inits = for %IR.Init{} = init <- given.program.statements, do: init

    assert [
             %IR.Init{
               name: "walk",
               component: "Walk",
               bindings: [{"edge", "calls"}, {"seed", "entry"}, {"cut", "skipped"}]
             },
             %IR.Init{name: "all", bindings: [{"edge", "near"}, _, {"cut", "walk.cut"}]},
             %IR.Init{name: "twice"}
           ] = inits
  end

  test "the program checks, and answers as the one with each binding written as its rule",
       %{given: given, ruled: ruled} do
    assert Check.diagnostics(given) == []
    assert Check.diagnostics(ruled) == []

    expected = Answers.reference(ruled.program, @inputs)
    assert {:ok, %{"out" => [_ | _] = rows}} = expected
    assert Enum.any?(rows, &match?(["twice", _, _], &1))
    assert Answers.reference(given.program, @inputs) == expected
  end

  test "an engine that holds components is given each binding as its rule", %{given: given} do
    # No inline relation, so nothing instantiates the components.
    program = %{given.program | statements: Enum.map(given.program.statements, &computed/1)}
    lowered = Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program

    assert Enum.any?(lowered.statements, &is_struct(&1, IR.Component))
    refute Pass.Bind.used?(lowered)

    assert for(%IR.Init{name: "walk"} = init <- lowered.statements, do: init) ==
             [%IR.Init{name: "walk", component: "Walk"}]

    # The rule stands after its instance, in the scope that makes it:
    # the top level, and the body of the component.
    assert [%IR.Init{name: "walk"}, edge | _] =
             Enum.drop_while(lowered.statements, &(not match?(%IR.Init{name: "walk"}, &1)))

    assert copies?(edge, "walk.edge", "calls")

    %IR.Component{body: body} =
      Enum.find(lowered.statements, &match?(%IR.Component{name: "Twice"}, &1))

    assert [%IR.Init{name: "inner"}, inner | _] =
             Enum.drop_while(body, &(not match?(%IR.Init{name: "inner"}, &1)))

    assert copies?(inner, "inner.edge", "edge")

    assert Answers.reference(lowered, @inputs) == Answers.reference(given.program, @inputs)
  end

  test "instantiated, a member a binding alone fills is read as the relation it is given",
       %{given: given} do
    lowered = Pass.lower(Herbrand.TestCheck.check!(given), :flowlog)
    names = for %IR.Relation{name: name} <- lowered.program.statements, do: name

    # `walk`'s three members are gone, and `twice.inner`'s with them.
    for gone <- ~w[walk__edge walk__seed walk__cut all__edge all__cut twice__edge twice__seed],
        do: refute(gone in names)

    for gone <- ~w[twice__inner__edge twice__inner__seed], do: refute(gone in names)

    # A member with a rule beside its binding keeps both, and a member
    # nothing fills is itself.
    assert "all__seed" in names
    assert "twice__none" in names

    # A reader of such a member reads the relation it was given: no
    # copy is derived, in a body, a negation or a count.
    assert reads(lowered.program, "walk__reaches") == [
             {:negative, "skipped"},
             {:positive, "calls"},
             {:positive, "entry"},
             {:positive, "walk__reaches"}
           ]

    assert {:aggregate, "calls"} in reads(lowered.program, "walk__degree")
    assert {:positive, "entry"} in reads(lowered.program, "all__seed")
    assert {:positive, "walk__reaches"} in reads(lowered.program, "twice__inner__reaches")

    assert Answers.reference(lowered.program, @inputs) ==
             Answers.reference(given.program, @inputs)

    # What a binding's rule became stands at its instance's line.
    init = Enum.find_index(Given.__herbrand__(:ir).statements, &match?(%IR.Init{name: "all"}, &1))

    assert {%IR.Rule{}, {Given, [^init]}} =
             lowered.program.statements
             |> Enum.zip(Tuple.to_list(lowered.origins.statements))
             |> Enum.find(fn {statement, _origin} ->
               match?(
                 %IR.Rule{
                   heads: [%IR.Atom{relation: "all__seed"}],
                   body: [%IR.Atom{relation: "entry"}]
                 },
                 statement
               )
             end)
  end

  test "instantiated as the definition, every binding keeps its rule", %{given: given} do
    flat = Instantiate.run!(given.program)
    names = for %IR.Relation{name: name} <- flat.statements, do: name
    assert "walk.edge" in names
    assert "twice.inner.seed" in names

    read = given.program |> Instantiate.traced!(bindings: :read) |> elem(0)
    refute "walk.edge" in for(%IR.Relation{name: name} <- read.statements, do: name)
    assert Answers.reference(read, @inputs) == Answers.reference(flat, @inputs)
  end

  test "members given one another keep their rules" do
    program =
      module("Ring", """
      relation n(x: symbol), mode: :mutable
      input n
      component Pair do
        relation left(x: symbol)
        relation right(x: symbol)
        relation both(x: symbol)
        rule both(x) do
          left(x)
          right(x)
        end
      end
      instance p = Pair, left: q.left, right: n
      instance q = Pair, left: p.left, right: n
      relation out(x: symbol)
      output out
      rule out(x), do: p.both(x)
      rule out(x), do: q.right(x)
      """)

    read = program |> Instantiate.traced!(bindings: :read) |> elem(0)
    names = for %IR.Relation{name: name} <- read.statements, do: name
    assert "p.left" in names and "q.left" in names
    refute "p.right" in names

    inputs = %{"n" => [["a"]]}
    assert Answers.reference(read, inputs) == Answers.reference(program, inputs)
    assert Answers.reference(program, inputs) == {:ok, %{"out" => [["a"]]}}
  end

  test "a member with a lattice column, an output or a limit keeps its rule" do
    program =
      module("Kept", """
      relation n(x: symbol, d: number), mode: :mutable
      input n
      component Least do
        relation given(x: symbol, d: min(number))
        relation shown(x: symbol, d: number)
        relation capped(x: symbol, d: number)
        relation least(x: symbol, d: number)
        output shown
        limit capped, 100
        rule least(x, d) do
          given(x, d)
          shown(x, _)
          capped(x, _)
        end
      end
      instance l = Least, given: n, shown: n, capped: n
      relation out(x: symbol, d: number)
      output out
      rule out(x, d), do: l.least(x, d)
      """)

    assert Check.diagnostics(program) |> Enum.filter(&Diagnostic.error?/1) == []
    read = program |> Instantiate.traced!(bindings: :read) |> elem(0)
    names = for %IR.Relation{name: name} <- read.statements, do: name
    assert Enum.all?(~w[l.given l.shown l.capped], &(&1 in names))

    inputs = %{"n" => [["a", 3], ["a", 1], ["b", 2]]}
    assert {:ok, %{"out" => [["a", 1], ["b", 2]]}} = Answers.reference(program, inputs)
    assert Answers.reference(read, inputs) == Answers.reference(program, inputs)
  end

  # What each faulty binding's one error is: its code, the line it is
  # at, and words of its message and of its label, notes or help.
  @faults [
    {"a member the component does not declare", "edges: calls",
     {"H140", "the component `Walk` declares no relation `edges`", "edge"}},
    {"a relation that is not declared", "edge: call",
     {"H141", "no relation is named `call`", "the instance `w` gives its `edge` this relation"}},
    {"a relation of another width", "edge: entry",
     {"H142", "`edge` of the component `Walk` has 2 columns and `entry` has 1 column",
      "column for column"}},
    {"a member the component derives", "reaches: entry",
     {"H143", "the component `Walk` derives its `reaches` itself", "adds rows"}},
    {"a relation of another type", "edge: weight",
     {"H019", "a `number` is derived where `w.edge.to` holds a `symbol`",
      "which is the rule `w.edge(...) :- weight(...)`"}}
  ]

  for {{title, binding, {code, message, said}}, index} <- Enum.with_index(@faults) do
    test "#{title} is said of the binding, at the instance" do
      source = """
      defmodule Herbrand.Pass.BindTest.Fault#{unquote(index)} do
        use Herbrand.Rules

        include Herbrand.Pass.BindTest.Lib

        relation weight(node: symbol, w: number), mode: :mutable
        input weight

        instance w = Walk,
          #{unquote(binding)}

        rule w.seed(n), do: entry(n)
        rule out("w", n, 0), do: w.reaches(n)
        rule out("w", n, w), do: weight(n, w)
      end
      """

      file = "lib/rules/fault#{unquote(index)}.ex"
      Code.compile_string(source, file)
      {:ok, linked} = Link.trace(Module.concat(__MODULE__, "Fault#{unquote(index)}"))

      assert [%Diagnostic{code: unquote(code)} = diagnostic] =
               Enum.filter(Check.diagnostics(linked), &Diagnostic.error?/1)

      assert diagnostic.span.line == 9
      assert diagnostic.message =~ unquote(message)
      assert Diagnostic.format(diagnostic, sources: %{file => source}) =~ unquote(said)
    end
  end

  test "a member is given a relation once, by name" do
    for {options, said} <- [
          {"edge: calls, edge: near", "gives the member `edge` a relation twice"},
          {"[:edge]", "as `member: relation`"},
          {"edge: 1", "expected a relation's name"}
        ] do
      source = """
      defmodule Herbrand.Pass.BindTest.Unwritten do
        use Herbrand.Rules
        instance w = Walk, #{options}
      end
      """

      assert_raise CompileError, ~r/#{Regex.escape(said)}/, fn -> Code.compile_string(source) end
    end
  end

  # Whether a rule copies `from` into `to`, column for column.
  defp copies?(%IR.Rule{heads: [head], body: [%IR.Atom{} = read]}, to, from),
    do: head.relation == to and read.relation == from and head.args == read.args

  defp copies?(_other, _to, _from), do: false

  # How the rules of `name` read each relation they read.
  defp reads(%IR.Program{statements: statements}, name) do
    Enum.sort(
      for %IR.Rule{heads: heads, body: body} <- statements,
          Enum.any?(heads, &(&1.relation == name)),
          read <- IR.body_references(body) ++ IR.head_references(heads),
          uniq: true,
          do: read
    )
  end

  # A relation as a computed one: `inline:` taken off.
  defp computed(%IR.Relation{} = relation), do: %{relation | inline: false}
  defp computed(statement), do: statement

  defp module(name, body) do
    module = Module.concat(__MODULE__, name)
    Code.compile_string("defmodule #{inspect(module)} do\n use Herbrand.Rules\n#{body}\nend")
    Link.trace!(module).program
  end
end
