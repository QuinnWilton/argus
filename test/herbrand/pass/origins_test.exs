defmodule Herbrand.Pass.OriginsTest do
  @moduledoc """
  Where a lowered statement came from: a linked program lowered through
  any pass keeps each statement's module, so a program that uses an
  inline relation, a `range` or a union type beside an instance of a
  component is still written as its modules' files, and the files read
  back are the lowered program.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Test.Answers

  defmodule Base do
    use Herbrand.Rules

    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
    relation weight(node: symbol, w: number), mode: :mutable
    input weight
  end

  defmodule Lib do
    use Herbrand.Rules

    include Herbrand.Pass.OriginsTest.Base

    type stop :: at(node: symbol) | nowhere()

    relation heavy(node: symbol), inline: true

    rule heavy(n) do
      weight(n, w)
      w > 10
    end

    component Walk do
      relation step(from: symbol, to: symbol), inline: true
      relation seed(node: symbol)
      relation reaches(node: symbol)
      rule reaches(n), do: seed(n)

      rule reaches(t) do
        reaches(f)
        step(f, t)
      end
    end
  end

  defmodule Entry do
    use Herbrand.Rules

    include Herbrand.Pass.OriginsTest.Lib

    instance(w = Walk)
    rule w.step(a, b), do: edge(a, b)
    rule w.seed(n), do: heavy(n)

    relation ends(node: symbol, stop: stop)

    rule ends(n, {:at, n}), do: w.reaches(n)

    rule ends(n, {:nowhere}) do
      weight(node: n)
      not w.reaches(n)
    end

    relation out(node: symbol, stopped: symbol, step: number)
    output out

    rule out(n, m, i) do
      ends(n, {:at, m})
      weight(n, w)
      i = range(0, w)
    end

    rule out(n, "", 0), do: ends(n, {:nowhere})
  end

  @features [
    inline: """
    relation step(from: symbol, to: symbol), inline: true
    rule step(a, b), do: edge(a, b)
    rule out(a, b, 0), do: step(a, b)
    """,
    range: """
    rule out(a, a, i) do
      weight(a, w)
      i = range(0, w)
    end
    """,
    union: """
    relation target(from: symbol, to: stop)
    rule target(a, {:at, b}), do: edge(a, b)
    rule out(a, b, 0), do: target(a, {:at, b})
    """
  ]

  @instance """
  instance w = Walk
  rule w.step(a, b), do: edge(a, b)
  rule w.seed(a), do: edge(from: a)
  rule out(a, a, 1), do: w.reaches(a)
  """

  @inputs %{
    "edge" => [["a", "b"], ["b", "c"], ["x", "y"]],
    "weight" => [["a", 12], ["b", 3], ["x", 2], ["z", 11]]
  }

  defp path(module), do: (module |> Module.split() |> List.last() |> Macro.underscore()) <> ".dl"

  defp write(linked, dir) do
    for {relative, text} <- Emit.files(linked, path: &path/1) do
      File.write!(Path.join(dir, relative), text)
    end
  end

  setup_all do
    %{
      linked: Link.trace!(Entry),
      lowered: Pass.lower(Herbrand.Test.Answers.check!(Link.trace!(Entry)), :flowlog)
    }
  end

  test "every statement of the lowered program has a module, and none is a component's", %{
    lowered: lowered
  } do
    assert Pass.used(lowered.program) == []
    assert tuple_size(lowered.origins.statements) == length(lowered.program.statements)

    by_module =
      lowered.program.statements
      |> Enum.zip(Tuple.to_list(lowered.origins.statements))
      |> Enum.group_by(fn {_statement, {module, _local}} -> module end)

    assert Enum.sort(Map.keys(by_module)) == [Base, Entry, Lib]

    init = Enum.find_index(Entry.__herbrand__(:ir).statements, &is_struct(&1, IR.Init))
    component = Enum.find_index(Lib.__herbrand__(:ir).statements, &is_struct(&1, IR.Component))

    # What the instance declares and derives stands at its `instance` line.
    for {statement, {module, local}} <- by_module[Entry] do
      case statement do
        %IR.Relation{name: "w__" <> _} -> assert {module, local} == {Entry, [init]}
        %IR.Rule{heads: [%IR.Atom{relation: "w__reaches"}]} -> assert local == [init]
        _other -> :ok
      end
    end

    assert Enum.any?(by_module[Entry], &match?({%IR.Relation{name: "w__reaches"}, _}, &1))

    refute Enum.any?(by_module[Lib], fn {_statement, {_module, local}} -> local == [component] end)

    # An inline relation is gone from its module, and the union type's
    # constructors are relations of the module that declares the type.
    names = fn module -> for {%IR.Relation{name: name}, _} <- by_module[module], do: name end
    refute "heavy" in names.(Lib)
    refute "w__step" in names.(Entry)
    assert Enum.any?(names.(Lib), &String.starts_with?(&1, "stop__"))
    assert Enum.any?(names.(Entry), &String.starts_with?(&1, Pass.Range.prefix()))
  end

  @tag :tmp_dir
  test "the files read back are the lowered program", %{
    linked: linked,
    lowered: lowered,
    tmp_dir: dir
  } do
    write([Herbrand.Lowered.linked(lowered, linked)], dir)
    refute File.read!(Path.join(dir, "lib.dl")) =~ ".comp"
    refute File.read!(Path.join(dir, "entry.dl")) =~ ".init"

    read = Parser.parse_file!(Path.join(dir, "entry.dl")).program
    assert read.statements == lowered.program.statements
  end

  @tag :tmp_dir
  test "the files' program answers as the written one does", %{
    linked: linked,
    lowered: lowered,
    tmp_dir: dir
  } do
    write([Herbrand.Lowered.linked(lowered, linked)], dir)
    read = Parser.parse_file!(Path.join(dir, "entry.dl")).program
    boundary = lowered.boundary
    assert {:ok, given} = Answers.given(@inputs, boundary)

    expected = Answers.reference(linked.program, @inputs)
    assert {:ok, %{"out" => [_ | _]}} = expected
    assert read |> Answers.reference(given) |> Answers.decoded(boundary) == expected
  end

  for {feature, body} <- @features, {beside, instance} <- [alone: "", "an instance": @instance] do
    @tag :tmp_dir
    test "#{feature} with #{beside} is written as its modules' files", %{tmp_dir: dir} do
      module = Module.concat(__MODULE__, Macro.camelize("#{unquote(feature)}_#{unquote(beside)}"))

      Code.compile_string("""
      defmodule #{inspect(module)} do
        use Herbrand.Rules
        include Herbrand.Pass.OriginsTest.Lib
        relation out(node: symbol, stopped: symbol, step: number)
        output out
        #{unquote(body)}
        #{unquote(instance)}
      end
      """)

      linked = Link.trace!(module)
      refute Herbrand.Check.errors?(Herbrand.Check.diagnostics(linked))
      lowered = Pass.lower(Herbrand.Test.Answers.check!(linked), :flowlog)
      write([Herbrand.Lowered.linked(lowered, linked)], dir)

      read = Parser.parse_file!(Path.join(dir, path(module))).program
      assert read.statements == lowered.program.statements

      boundary = lowered.boundary
      assert {:ok, given} = Answers.given(@inputs, boundary)

      assert read |> Answers.reference(given) |> Answers.decoded(boundary) ==
               Answers.reference(linked.program, @inputs)
    end
  end
end
