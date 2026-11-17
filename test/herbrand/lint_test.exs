defmodule Herbrand.LintTest do
  @moduledoc """
  A project's lints: named by its programs, handed the linked programs
  with where each statement was written, and run with the check.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Lint
  alias Herbrand.Program

  defmodule Edges do
    use Herbrand.Rules

    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
    relation banned(from: symbol), mode: :mutable
    input banned
  end

  defmodule Clean do
    use Herbrand.Rules

    include Herbrand.LintTest.Edges

    relation out(node: symbol, width: number)

    rule out(t, n) do
      edge(f, t)
      n = strlen(f <> to_string(1))
    end

    output out
  end

  defmodule Reads do
    use Herbrand.Rules

    include Herbrand.LintTest.Edges

    relation out(node: symbol)
    rule out(t), do: edge(_, t)

    rule out(f) do
      edge(f, _)
      not banned(f)
    end

    component Inner do
      relation found(node: symbol), library: true
      rule found(f), do: banned(f) or edge(f, f)
    end

    instance inner = Inner
    output out
  end

  # Flags every rule that reads `banned`, at the rule.
  defmodule NoBanned do
    @behaviour Herbrand.Lint

    @impl true
    def program(%{linked: linked, name: name}) do
      for {%IR.Rule{} = rule, index} <- Enum.with_index(linked.program.statements),
          "banned" in Lint.reads(rule) do
        %Diagnostic{
          severity: :error,
          code: "T001",
          message: "`#{name}` reads `banned`",
          span: Lint.span(linked, [index], "banned"),
          help: "read `edge`"
        }
      end
    end
  end

  # Says, of the programs together, which were handed to it.
  defmodule Together do
    @behaviour Herbrand.Lint

    @impl true
    def project(programs) do
      [
        %Diagnostic{
          severity: :warning,
          code: "T002",
          message: programs |> Enum.map(& &1.name) |> Enum.sort() |> Enum.join(" ")
        }
      ]
    end

    @impl true
    def fingerprint, do: :persistent_term.get({__MODULE__, :fingerprint}, 1)
  end

  defmodule CleanProgram do
    use Herbrand.Program,
      entry: Herbrand.LintTest.Clean,
      lints: [Herbrand.LintTest.NoBanned, Herbrand.LintTest.Together]
  end

  defmodule ReadsProgram do
    use Herbrand.Program,
      entry: Herbrand.LintTest.Reads,
      name: "reads",
      lints: [Herbrand.LintTest.NoBanned, Herbrand.LintTest.Together]
  end

  defmodule Unlinted do
    use Herbrand.Program, entry: Herbrand.LintTest.Reads
  end

  defmodule Broken do
    use Herbrand.Rules

    include Herbrand.LintTest.Edges

    relation out(node: symbol)
    rule out(t), do: banned(t) and edge(t, 1)
    output out
  end

  defmodule BrokenProgram do
    use Herbrand.Program,
      entry: Herbrand.LintTest.Broken,
      lints: [Herbrand.LintTest.NoBanned, Herbrand.LintTest.Together]
  end

  defmodule NoLint do
    @moduledoc false
    def programs(_program), do: []
  end

  defmodule Misnamed do
    use Herbrand.Program,
      entry: Herbrand.LintTest.Clean,
      lints: [Herbrand.LintTest.NoBaned, Herbrand.LintTest.NoLint, Herbrand.LintTest.NoBanned]
  end

  describe "a program's lints" do
    test "that check nothing are an error, where they would be skipped without a word" do
      assert [unloaded, callbackless] = Program.check(Misnamed)

      assert %Diagnostic{severity: :error, code: "H161", message: message} = unloaded
      assert message =~ "Herbrand.LintTest.NoBaned"
      assert message =~ "is no module that can be loaded"

      assert %Diagnostic{severity: :error, code: "H161", message: message} = callbackless
      assert message =~ "Herbrand.LintTest.NoLint"
      assert message =~ "neither `program/1` nor `project/1`"

      assert Program.check(CleanProgram) == []
    end

    test "are the modules it names, in full" do
      assert CleanProgram.__herbrand_program__().lints == [NoBanned, Together]
      assert Unlinted.__herbrand_program__().lints == []

      assert_raise CompileError, ~r/`lints:` takes a list of modules/, fn ->
        Code.compile_string("""
        defmodule Herbrand.LintTest.Bad#{System.unique_integer([:positive])} do
          use Herbrand.Program, entry: Herbrand.LintTest.Clean, lints: Some.Lint
        end
        """)
      end
    end

    test "find nothing in a clean program" do
      assert Program.check(CleanProgram) == []
    end

    test "run with the program's check, each diagnostic at the rule at fault" do
      assert [
               %Diagnostic{
                 code: "T001",
                 message: "`reads` reads `banned`",
                 span: span,
                 help: help
               }
             ] =
               Program.check(ReadsProgram)

      assert help == "read `edge`"
      assert %Diagnostic.Span{module: Reads, token: "banned", line: line} = span

      source = __ENV__.file |> File.read!() |> String.split("\n")
      assert Enum.at(source, line - 1) =~ "rule out(f) do"

      text = Diagnostic.format(hd(Program.check(ReadsProgram)))
      assert text =~ "error[T001]: `reads` reads `banned`"
      assert text =~ "test/herbrand/lint_test.exs:#{line}"
    end

    test "do not run for a program that does not name them, or one with an error" do
      assert Program.check(Unlinted) == []

      assert [%Diagnostic{code: code}] = Program.check(BrokenProgram)
      assert String.starts_with?(code, "H")
    end
  end

  describe "the lints of the programs together" do
    test "are each handed, once, the programs that name them and link" do
      # The fixtures' modules each declare an `out` of their own, which
      # the project's check says too (`H160`): this is of the lints.
      lints = fn programs ->
        programs |> Program.check_project() |> Enum.reject(&(&1.code == "H160"))
      end

      assert [%Diagnostic{code: "T002", message: "clean_program reads"}] =
               lints.([CleanProgram, ReadsProgram, Unlinted])

      assert lints.([Unlinted]) == []
    end
  end

  describe "what a lint reads a program with" do
    test "the relations and functions of a rule, through every literal" do
      linked = Link.trace!(Reads)

      [first, second] = for %IR.Rule{} = rule <- linked.program.statements, do: rule
      assert Lint.reads(first) == ["edge"]
      assert Lint.reads(second) == ["edge", "banned"]

      [%IR.Component{body: body}] =
        for %IR.Component{} = component <- linked.program.statements, do: component

      [inner] = for %IR.Rule{} = rule <- body, do: rule
      assert Lint.reads(inner) == ["banned", "edge"]

      [rule] = for %IR.Rule{} = rule <- Link.link!(Clean).statements, do: rule
      # `a <> b` is FlowLog's `cat`.
      assert Lint.calls(rule) == ["strlen", "cat", "to_string"]
    end

    test "where a statement was written, and none for a program with no record of it" do
      linked = Link.trace!(Reads)
      index = Enum.find_index(linked.program.statements, &match?(%IR.Rule{}, &1))

      assert Lint.written_in(linked, 0) == Edges
      assert Lint.written_in(linked, index) == Reads
      assert %Diagnostic.Span{module: Reads, token: nil} = Lint.span(linked, [index])

      bare = Link.Linked.new(linked.program)
      assert Lint.written_in(bare, 0) == nil
      assert Lint.span(bare, [index], "edge") == nil
    end

    test "a lint's identity is its code and its fingerprint" do
      assert {md5, nil} = Lint.identity(NoBanned)
      assert md5 == NoBanned.module_info(:md5)

      assert {_md5, 1} = one = Lint.identity(Together)
      :persistent_term.put({Together, :fingerprint}, 2)
      on_exit(fn -> :persistent_term.erase({Together, :fingerprint}) end)

      assert {_md5, 2} = other = Lint.identity(Together)
      assert one != other
      assert Lint.identity(Herbrand.LintTest.Nowhere) == nil
    end
  end

  describe "copies/1" do
    defmodule Copies do
      @moduledoc false
      use Herbrand.Rules

      relation edge(from: symbol, to: symbol), mode: :mutable
      input edge
      relation limited(node: symbol)

      # Only copies, and is read.
      relation step(from: symbol, to: symbol)
      rule step(a, b), do: edge(a, b)

      relation self_loop(node: symbol)
      rule self_loop(a), do: edge(a, a)
      rule self_loop("root"), do: edge("root", _)

      # Copies, and is not one: each for its own reason.
      relation filtered(from: symbol, to: symbol)
      rule filtered(a, b), do: edge(a, b) and a != b

      relation joined(from: symbol, to: symbol)
      rule joined(a, c), do: edge(a, b) and edge(b, c)

      relation made(from: symbol, to: symbol)
      rule made(a, a <> "!"), do: edge(a, _)

      relation absent(node: symbol)
      rule absent(a), do: edge(a, _)

      relation counted(node: symbol)
      rule counted(a), do: edge(a, _)

      relation unread(node: symbol)
      rule unread(a), do: edge(a, _)

      relation kept(node: symbol), library: true
      rule kept(a), do: edge(a, _)

      relation written(node: symbol), inline: true
      rule written(a), do: edge(a, _)

      relation given(node: symbol)
      rule given(a), do: edge(a, _)
      fact given("root")

      relation later(node: symbol), prefer: [by: [:node]]
      rule later(a), tier: 1, do: edge(a, _)

      relation nearest(node: symbol, depth: min(number))
      rule nearest(a, 0), do: edge(a, _)

      # A ring of copies is no copy of anything.
      relation ring_a(node: symbol)
      relation ring_b(node: symbol)
      rule ring_a(a), do: ring_b(a)
      rule ring_b(a), do: ring_a(a)

      rule limited(a), do: edge(a, _)
      limit limited, 10

      relation out(from: symbol, to: symbol)

      rule out(a, b) do
        step(a, b)
        self_loop(a)
        filtered(a, _)
        joined(a, _)
        made(a, _)
        not absent(b)
        0 < count(counted(a))
        kept(a)
        written(a)
        given(a)
        later(a)
        nearest(a, _)
        ring_a(a)
        limited(a)
      end

      output out
    end

    test "names the relations that only copy, with what each copies" do
      linked = Link.trace!(Copies)

      assert [
               %{relation: "step", from: ["edge"], index: step},
               %{relation: "self_loop", from: ["edge"]}
             ] = Lint.copies(linked)

      assert %IR.Relation{name: "step"} = Enum.at(linked.program.statements, step)
      assert Lint.copies(linked.program) == Lint.copies(linked)
    end

    test "each is a relation the checker takes as inline, and the program answers the same" do
      linked = Link.trace!(Copies)
      names = for copy <- Lint.copies(linked), do: copy.relation

      inlined = %{
        linked.program
        | statements:
            Enum.map(linked.program.statements, fn
              %IR.Relation{name: name} = relation ->
                %{relation | inline: name in names or relation.inline}

              other ->
                other
            end)
      }

      errors =
        &(&1 |> Herbrand.Check.diagnostics() |> Enum.filter(fn d -> Diagnostic.error?(d) end))

      assert errors.(linked.program) == []
      assert errors.(inlined) == []

      rows = %{"edge" => [["a", "a"], ["a", "b"], ["root", "root"], ["b", "c"]]}

      assert Herbrand.Reference.solve(Herbrand.Test.Answers.check!(inlined), rows) ==
               Herbrand.Reference.solve(Herbrand.Test.Answers.check!(linked.program), rows)
    end
  end
end
