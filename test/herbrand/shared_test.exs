defmodule Herbrand.SharedTest do
  @moduledoc """
  A shared relation: declared once, derived by one program and read as
  an input by every other, which the linker works out for each.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Dl.Parser
  alias Herbrand.Dl.Printer
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Program
  alias Herbrand.Program.Manifest

  defmodule Graph do
    use Herbrand.Rules

    relation raw(from: symbol, to: symbol), mode: :mutable
    input raw

    @doc "Derived once, by the program that writes it."
    relation link(from: symbol, to: symbol), shared: true

    relation ends(node: symbol), shared: true
    relation unread(node: symbol), shared: true
  end

  defmodule Producer do
    use Herbrand.Rules

    include Herbrand.SharedTest.Graph

    relation seen(node: symbol)
    rule seen(f), do: raw(f, _)

    rule link(f, t), do: raw(f, t)
    output link, file: "link.facts"

    relation last(node: symbol)
    rule last(t), do: raw(_, t)
    facts ends: [{"stop"}]
    rule ends(t), do: last(t)
    output last, file: "ends.facts"
    output seen
  end

  defmodule Reader do
    use Herbrand.Rules

    include Herbrand.SharedTest.Graph

    relation out(node: symbol)
    rule out(t), do: link(_, t)
    rule out(t), do: ends(t)
    output out
  end

  # Rules for a relation their includer declares: a fragment, which
  # includes nothing.
  defmodule Fragment do
    use Herbrand.Rules

    rule link(f, t), do: raw(f, t)
  end

  defmodule Between do
    use Herbrand.Rules

    include Herbrand.SharedTest.Fragment
  end

  defmodule ByFragment do
    use Herbrand.Rules

    include Herbrand.SharedTest.Graph

    relation seen(node: symbol)
    rule seen(f), do: raw(f, _)
    include Herbrand.SharedTest.Between
    output link, file: "link.facts"
    output seen
  end

  # Adds rows to a relation it is given, and says so.
  defmodule Extender do
    use Herbrand.Rules

    include Herbrand.SharedTest.Graph

    rule link(t, f), extends_input: true, do: link(f, t)

    relation out(node: symbol)
    rule out(t), do: link(_, t)
    output out
  end

  # Derives the relation inside a component alone.
  defmodule InComponent do
    use Herbrand.Rules

    include Herbrand.SharedTest.Graph

    component Fill do
      rule link(f, t), do: raw(f, t)
    end

    instance fill = Fill
    output link
  end

  defp relation(%IR.Program{statements: statements}, name),
    do: Enum.find(statements, &match?(%IR.Relation{name: ^name}, &1))

  defp inputs(%IR.Program{statements: statements}),
    do: for(%IR.Input{relation: name} <- statements, do: name)

  defp compile_error(body) do
    error =
      assert_raise CompileError, fn ->
        Code.compile_string("""
        defmodule Herbrand.SharedTest.Bad#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          #{body}
        end
        """)
      end

    Exception.message(error)
  end

  describe "the declaration" do
    test "holds the mark, and prints with it" do
      %IR.Program{statements: statements} = Graph.__herbrand__(:ir)

      assert [false, true, true, true] =
               for(%IR.Relation{shared: shared} <- statements, do: shared)

      assert %IR.Relation{mode: nil} = relation(Graph.__herbrand__(:ir), "link")

      # A file has no word for the mark: it is printed from the IR.
      parsed = Parser.parse_string!(".decl link(from: symbol, to: symbol)\n")
      [declared] = parsed.program.statements
      marked = %{parsed | program: %IR.Program{statements: [%{declared | shared: true}]}}

      assert Printer.print(marked, module: Herbrand.SharedTest.Printed).source =~
               "relation link(from: symbol, to: symbol), shared: true\n"
    end

    test "takes no mode, and is not a component's" do
      assert compile_error("relation r(x: symbol), shared: true, mode: :mutable") =~
               "a shared relation takes no `mode:`"

      assert compile_error("relation r(x: symbol), shared: 1") =~ "a relation's options are"

      assert compile_error("""
             component C do
               relation r(x: symbol), shared: true
             end
             """) =~ "only a top-level relation is shared"
    end
  end

  describe "in the program that derives it" do
    test "a shared relation is a derived relation, declared where it is first derived" do
      linked = Link.trace!(Producer)

      assert linked.computed == ["unread"]
      assert %IR.Relation{mode: nil, shared: true} = relation(linked.program, "link")
      refute "link" in inputs(linked.program)

      # Each declaration stands just before the fact or rule that first
      # derives its relation, and is marked as moved there.
      names =
        for {statement, index} <- Enum.with_index(linked.program.statements),
            is_map_key(linked.moved, index),
            do: {statement.name, Enum.at(linked.program.statements, index + 1)}

      assert [
               {"link", %IR.Rule{heads: [%IR.Atom{relation: "link"}]}},
               {"ends", %IR.Fact{relation: "ends"}}
             ] = names
    end

    test "a fragment's includer holds the declaration, before the include" do
      linked = Link.trace!(ByFragment)

      # The rule is `Fragment`'s, which knows nothing of the declaring
      # module, and so is `Between`: the declaration goes before the
      # include in `ByFragment`, the nearest module that includes it.
      assert [{index, {ByFragment, include}}] = Map.to_list(linked.moved)

      assert %IR.Include{unit: Between} =
               Enum.at(ByFragment.__herbrand__(:ir).statements, include)

      assert [
               %IR.Relation{name: "link", mode: nil},
               %IR.Rule{heads: [%IR.Atom{relation: "link"}]}
             ] = Enum.slice(linked.program.statements, index, 2)

      path = fn module ->
        (module |> Module.split() |> List.last() |> Macro.underscore()) <> ".dl"
      end

      files = Map.new(Emit.files([linked, Link.trace!(Reader)], path: path))

      assert files["by_fragment.dl"] =~
               ".decl link(from: symbol, to: symbol)\n.include \"between.dl\"\n"

      refute files["fragment.dl"] =~ ".decl"
      refute files["between.dl"] =~ ".decl"
    end

    test "the declaration's place in a diagnostic is where it was written" do
      linked = Link.trace!(Producer)
      [index | _] = Enum.sort(Map.keys(linked.moved))

      assert %{module: Graph, line: line} = Link.Origins.place(linked.origins, [index])

      assert __ENV__.file |> File.read!() |> String.split("\n") |> Enum.at(line - 1) =~
               "relation link(from: symbol, to: symbol), shared: true"
    end

    test "a relation derived only inside a component stays where it is declared" do
      linked = Link.trace!(InComponent)

      assert linked.moved == %{}
      assert %IR.Relation{mode: nil} = relation(linked.program, "link")
      refute "link" in linked.computed
    end
  end

  describe "in a program that does not derive it" do
    test "a shared relation is an input: mutable, with an `input` after its declaration" do
      linked = Link.trace!(Reader)

      assert linked.computed == ["link", "ends", "unread"]
      assert linked.moved == %{}
      assert %IR.Relation{mode: :mutable} = relation(linked.program, "link")

      text = Emit.emit(linked.program)

      assert text =~
               ".decl link(from: symbol, to: symbol) mutable\n.input link\n" <>
                 ".decl ends(node: symbol) mutable\n.input ends\n"

      # The added input is placed at its relation's declaration.
      index = Enum.find_index(linked.program.statements, &match?(%IR.Input{relation: "link"}, &1))

      assert Link.Origins.place(linked.origins, [index]) ==
               Link.Origins.place(linked.origins, [index - 1])
    end

    test "the program is the one a module declaring the input by hand links to" do
      by_hand =
        Parser.parse_string!("""
        .decl raw(from: symbol, to: symbol) mutable
        .input raw
        .decl link(from: symbol, to: symbol) mutable
        .input link
        .decl ends(node: symbol) mutable
        .input ends
        .decl unread(node: symbol) mutable
        .input unread
        .decl out(node: symbol)
        out(t) :- link(_, t).
        out(t) :- ends(t).
        .output out
        """).program

      assert Program.manifest!(Link.link!(Reader)) == Program.manifest!(by_hand)
      assert Check.check(Link.trace!(Reader), closed: true) == []
    end

    test "the manifest lists it like any input, and prunes one nothing reads" do
      manifest = Program.manifest!(Link.link!(Reader))
      assert Enum.map(manifest.inputs, & &1.name) == ["link", "ends"]
    end

    test "a rule that extends it leaves it an input, without a warning" do
      linked = Link.trace!(Extender)

      assert "link" in linked.computed
      assert "link" in inputs(linked.program)
      assert Check.check(linked, closed: true) == []
    end
  end

  describe "what a program publishes" do
    test "is each output written to a file an input reads, under the name a reader gives it" do
      manifest = Program.manifest!(Link.link!(Producer))

      assert Manifest.published(manifest) == [
               %{name: "link", output: "link", file: "link.facts", columns: ~w[symbol symbol]},
               %{name: "ends", output: "last", file: "ends.facts", columns: ~w[symbol]}
             ]

      # `seen` is written for whoever asked for the solve, not for a program.
      assert "seen" in Enum.map(manifest.outputs, & &1.name)
    end

    test "is what a reader's computed inputs are read from" do
      published = Program.manifest!(Link.link!(Producer)) |> Manifest.published()
      read = Program.manifest!(Link.link!(Reader)).inputs

      assert Enum.map(read, & &1.file) == Enum.map(published, & &1.file)
      assert Enum.map(read, & &1.columns) == Enum.map(published, & &1.columns)
    end
  end
end
