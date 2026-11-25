defmodule Herbrand.TypeParametersTest do
  @moduledoc """
  A component's type parameters (`type node`), as a rule module writes
  them: what the statements hold, what an instance's relations are
  typed at, and what is refused. That a parameter given a type is that
  type is held of generated programs by
  `Herbrand.InvariantsPropertyTest`.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Test.Answers

  defmodule Walks do
    use Herbrand.Rules

    type name :: subtype(symbol)

    input calls(from: name, to: name)
    input weight(node: name, w: number)

    component Reach do
      type node, default: name
      type carried

      relation edge(from: node, to: node)
      relation seed(node: node, what: carried)
      relation reaches(node: node, what: carried)
      rule reaches(n, w), do: seed(n, w)

      rule reaches(t, w) do
        reaches(f, w)
        edge(f, t)
      end
    end

    # A component gives the walk it makes a type of its own scope: its
    # own parameter.
    component Twice do
      type what

      instance(inner = Reach[carried: what], edge: calls)
      relation out(node: name, what: what)
      rule out(n, w), do: inner.reaches(n, w)
    end

    instance(heavy = Reach[carried: number], edge: calls, seed: weight)
    instance(named = Twice[what: name])
    rule named.inner.seed(n, n), do: calls(n, _)

    relation out(node: name, w: number)
    output out
    rule out(n, w), do: heavy.reaches(n, w)

    relation from(node: name, start: name)
    output from
    rule from(n, s), do: named.out(n, s)
  end

  defp relation(program, name),
    do: Enum.find(program.statements, &match?(%IR.Relation{name: ^name}, &1))

  defp types(program, name), do: Enum.map(relation(program, name).fields, & &1.type)

  test "a parameter is a type with no type of its own, and an instance holds the types it gives" do
    statements = Walks.__herbrand__(:ir).statements
    %IR.Component{body: body} = Enum.find(statements, &match?(%IR.Component{name: "Reach"}, &1))

    assert [
             %IR.TypeDecl{name: "node", kind: :param, type: {:named, "name"}},
             %IR.TypeDecl{name: "carried", kind: :param, type: nil}
           ] = for(%IR.TypeDecl{} = decl <- body, do: decl)

    assert %IR.Init{types: [{"carried", :int32}], bindings: [{"edge", "calls"}, _seed]} =
             Enum.find(statements, &match?(%IR.Init{name: "heavy"}, &1))
  end

  test "an instance's relations hold what it gave, its default, and its own scope's types" do
    linked = Link.trace!(Walks)
    assert Check.diagnostics(linked) == []
    {:ok, %{program: program}} = Check.check(linked)

    # Each parameter is an alias the instance declares.
    aliases =
      for %IR.TypeDecl{kind: :alias, name: name, type: type} <- program.statements,
          into: %{},
          do: {name, type}

    assert aliases["heavy.node"] == {:named, "name"}
    assert aliases["heavy.carried"] == :int32
    assert aliases["named.what"] == {:named, "name"}
    # The type a component gives is read in the component's instance.
    assert aliases["named.inner.carried"] == {:named, "named.what"}

    assert types(program, "heavy.reaches") == [{:named, "heavy.node"}, {:named, "heavy.carried"}]

    inputs = %{"calls" => [["a", "b"], ["b", "c"]], "weight" => [["a", 3]]}

    assert Answers.reference(linked.program, inputs) ==
             {:ok,
              %{
                "out" => [["a", 3], ["b", 3], ["c", 3]],
                "from" => [["a", "a"], ["b", "a"], ["b", "b"], ["c", "a"], ["c", "b"]]
              }}
  end

  test "a value of another type than the instance gave is a type error, at the rule" do
    source = """
    defmodule Herbrand.TypeParametersTest.Mistyped do
      use Herbrand.Rules

      include Herbrand.TypeParametersTest.Walks

      instance other = Reach[carried: number], edge: calls
      rule other.seed(n, n), do: calls(n, _)
    end
    """

    Code.compile_string(source, "lib/rules/mistyped.ex")
    {:ok, linked} = Link.trace(Module.concat(__MODULE__, "Mistyped"))

    assert [%Diagnostic{code: "H0414", message: message}] =
             Enum.filter(Check.diagnostics(linked), &Diagnostic.error?/1)

    assert message =~ "where `other.seed.what` holds a `number`"
  end

  test "a rule module is printed with its parameters and what its instances give" do
    # A file's text has no word for either, so its statements are given them.
    parsed =
      Herbrand.Dl.Parser.parse_string!(
        """
        .decl calls(from: symbol, to: symbol) mutable
        .input calls
        .comp Reach {
          .type node = symbol
          .type carried = symbol
          .decl edge(from: node, to: node)
          .decl seen(n: node, c: carried)
        }
        .init heavy = Reach
        """,
        includes: :keep
      )

    held =
      Enum.map(parsed.program.statements, fn
        %IR.Component{body: [node, carried | members]} = component ->
          %{
            component
            | body: [%{node | kind: :param}, %{carried | kind: :param, type: nil} | members]
          }

        %IR.Init{} = init ->
          %{init | types: [{"carried", :int32}], bindings: [{"edge", "calls"}]}

        statement ->
          statement
      end)

    module = Module.concat(__MODULE__, "Printed")

    %{source: printed} =
      Herbrand.Dl.Printer.print(%{parsed | program: %IR.Program{statements: held}},
        module: module
      )

    assert printed =~ "type node, default: symbol\n"
    assert printed =~ "type carried\n"
    assert printed =~ "instance heavy = Reach[carried: number], edge: calls\n"

    # What is printed is those statements again.
    Code.compile_string(printed)
    assert module.__herbrand__(:ir).statements == held
  end

  test "FlowLog's text is not written of a parameter: a program is lowered first" do
    assert_raise ArgumentError, ~r/`node` is a type parameter.*lower the program first/s, fn ->
      Emit.emit(%IR.Program{statements: Walks.__herbrand__(:ir).statements})
    end

    lowered = Herbrand.Pass.lower(Herbrand.TestCheck.check!(Link.trace!(Walks)), :flowlog)
    text = Emit.emit(lowered.program)
    assert text =~ ".type heavy__carried = number\n"
    assert text =~ ".decl heavy__reaches(node: heavy__node, what: heavy__carried)\n"
  end

  test "what the statements refuse where they are written" do
    for {body, said} <- [
          {"type node, limit: 3", "a type parameter is declared `type name`"},
          {"instance w = Reach[:node]", "as `Component[parameter: type]`"},
          {"instance w = Reach[node: symbol, node: number]",
           "gives the type parameter `node` a type twice"},
          {"instance w = Reach[node: min(number)]", "is a column's lattice, not a type"}
        ] do
      source = """
      defmodule Herbrand.TypeParametersTest.Unwritten do
        use Herbrand.Rules
        #{body}
      end
      """

      assert_raise CompileError, ~r/#{Regex.escape(said)}/, fn -> Code.compile_string(source) end
    end
  end
end
