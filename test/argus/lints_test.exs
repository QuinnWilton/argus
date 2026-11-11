defmodule Argus.LintsTest do
  @moduledoc """
  argus's lints over the linked programs (`Argus.Lints`,
  `Argus.Lints.Closure`): each on a fixture that breaks its rule and on
  one that keeps it, and all of them on the programs argus ships.
  """

  use ExUnit.Case, async: true

  alias Argus.Lints
  alias Argus.Lints.Closure
  alias Herbrand.Diagnostic
  alias Herbrand.Link

  # ── A003: an analysis's own closure over the call graph ─────────────

  # In an analysis's module: a closure over `call_edge` on its own head,
  # one over `closure_def` inside a component, and the reads that are
  # allowed (the call graph without recursion, recursion without it).
  defmodule Elixir.Argus.Rules.Analyses.LintsTestRecursion do
    use Herbrand.Rules

    include Argus.Rules.Base
    include Argus.Rules.Staged.Stage0

    relation reach(from: symbol, to: symbol)
    rule reach(f, g), do: call_edge(f, g)

    rule reach(f, g) do
      call_edge(f, m)
      reach(m, g)
    end

    relation chain(from: symbol, to: symbol)
    rule chain(f, g), do: reach(f, g)

    rule chain(f, g) do
      chain(f, m)
      reach(m, g)
    end

    component Owned do
      relation owns(func: symbol, closure: symbol)

      rule owns(f, c) do
        owns(f, p) or closure_def(f, c)
        closure_def(p, c)
      end
    end

    instance owned = Owned
    output chain
    output owned.owns
  end

  # The same closure in a library module, where it belongs.
  defmodule Library do
    use Herbrand.Rules

    include Argus.Rules.Base
    include Argus.Rules.Staged.Stage0

    relation reach(from: symbol, to: symbol)
    rule reach(f, g), do: call_edge(f, g)

    rule reach(f, g) do
      call_edge(f, m)
      reach(m, g)
    end

    output reach
  end

  # ── A004: a functor that aborts the program ─────────────────────────

  defmodule Partial do
    use Herbrand.Rules

    include Argus.Rules.Base

    relation arity(func: symbol, arity: number)

    rule arity(f, n) do
      function_def(func: f, name: name)
      n = to_number(name)
    end

    relation prefix(func: symbol, head: symbol)
    rule prefix(f, substr(f, 0, 1)), do: function_def(func: f)

    relation named(func: symbol, name: symbol)
    rule named(f, to_string(n)), do: function_def(func: f, arity: n)

    output arity
    output prefix
    output named
  end

  # ── A005: an in-process-only relation read ──────────────────────────

  defmodule Steps do
    use Herbrand.Rules

    include Argus.Rules.Base

    relation op(func: symbol, op: symbol)
    rule op(f, o), do: function_def(func: f, name: o)
    rule op(f, o), do: instruction(func: f, op: o)
    output op

    # Reads one too, and no output depends on it: FlowLog prunes it.
    relation flow(from: symbol, to: symbol), library: true
    rule flow(a, b), do: next(a, b)
  end

  # ── A006: a schema relation declared by hand ────────────────────────

  defmodule ByHand do
    use Herbrand.Rules

    relation function_def(func: symbol, mod: symbol), mode: :mutable
    input function_def

    relation mine(func: symbol), mode: :mutable
    input mine

    relation out(func: symbol)
    rule out(f), do: function_def(func: f) and mine(f)
    output out
  end

  defp program(entry, name \\ nil) do
    %{
      module: entry,
      name: name || entry |> Module.split() |> List.last() |> Macro.underscore(),
      entry: entry,
      linked: Link.trace!(entry)
    }
  end

  defp line_text(%Diagnostic{span: %Diagnostic.Span{file: file, line: line}}),
    do: file |> File.read!() |> String.split("\n") |> Enum.at(line - 1) |> String.trim()

  describe "A003, an analysis recursing over the call graph" do
    test "is found at each rule that reads the call graph and its own head" do
      found = Lints.program(program(Argus.Rules.Analyses.LintsTestRecursion))

      assert [
               %Diagnostic{code: "A003", severity: :error, help: help} = over_calls,
               %Diagnostic{code: "A003"} = over_closures
             ] = found

      assert over_calls.message == "`reach` recurses over `call_edge` in an analysis"
      assert line_text(over_calls) == "rule reach(f, g) do"
      assert over_calls.span.token == "reach"
      assert help =~ "reach component"

      assert over_closures.message == "`owns` recurses over `closure_def` in an analysis"
      assert line_text(over_closures) == "rule owns(f, c) do"
    end

    test "is not found in a library module, which is where such a closure is written" do
      assert Lints.program(program(Library)) == []
    end
  end

  describe "A004, a partial functor" do
    test "is found at each rule that calls one, in a head or a body" do
      assert [body, head] = Lints.program(program(Partial))

      assert %Diagnostic{code: "A004", severity: :error} = body
      assert body.message =~ "calls `to_number`"
      assert line_text(body) == "rule arity(f, n) do"
      assert body.help =~ "column"

      assert head.message =~ "calls `substr`"
      assert line_text(head) == "rule prefix(f, substr(f, 0, 1)), do: function_def(func: f)"
    end
  end

  describe "A005, an in-process-only relation" do
    test "is found for a program that reads one, at the rule that does" do
      assert [%Diagnostic{code: "A005", severity: :error} = found] =
               Lints.project([program(Steps)])

      assert found.message ==
               "the `steps` program reads `instruction`, which only the in-process passes read"

      assert line_text(found) == "rule op(f, o), do: instruction(func: f, op: o)"
      assert found.help =~ "stop reading it"
    end

    test "is not found for a rule no output depends on, nor for a program that reads none" do
      # `next` is read by a rule FlowLog prunes: the program does not read it.
      refute Enum.any?(Lints.project([program(Steps)]), &(&1.message =~ "`next`"))
      assert Lints.project([program(Library)]) == []
    end
  end

  describe "A006, a schema relation declared by hand" do
    test "is found at the declaration, and a relation of the module's own is not" do
      assert [%Diagnostic{code: "A006", severity: :error} = found] =
               Lints.project([program(ByHand)])

      assert found.message ==
               "`function_def` is a relation of Argus.Schema, declared here by hand"

      assert line_text(found) ==
               "relation function_def(func: symbol, mod: symbol), mode: :mutable"

      assert found.help =~ "Argus.Rules.Base"
    end

    test "is not found for the generated declarations" do
      assert Lints.project([program(Library)]) == []
    end
  end

  # ── The closure check ───────────────────────────────────────────────

  defmodule Shared do
    use Herbrand.Rules

    relation raw(from: symbol, to: symbol), mode: :mutable
    input raw

    relation link(from: symbol, to: symbol), shared: true
    relation ends(node: symbol), shared: true
    relation depth(node: symbol, n: number), shared: true
  end

  # The first stage: writes `link` and `ends`.
  defmodule First do
    use Herbrand.Rules

    include Argus.LintsTest.Shared

    rule link(f, t), do: raw(f, t)
    rule ends(t), do: link(_, t)
    output link, file: "link.facts"
    output ends, file: "ends.facts"
  end

  # Runs in its place, and forgets `ends`.
  defmodule FirstFallback do
    use Herbrand.Rules

    include Argus.LintsTest.Shared

    rule link(f, t), do: raw(f, t)
    rule ends(t), do: link(_, t)
    output link, file: "link.facts"
    output ends
  end

  # The second stage: reads the first's `link`, derives `depth` and
  # keeps it to itself.
  defmodule Second do
    use Herbrand.Rules

    include Argus.LintsTest.Shared

    relation far(node: symbol)
    rule depth(t, 1), do: link(_, t)
    rule far(t), do: depth(t, _)
    output far, file: "far.facts"
  end

  defmodule Reader do
    use Herbrand.Rules

    include Argus.LintsTest.Shared

    relation out(node: symbol)
    rule out(t), do: link(_, t) and ends(t)
    output out
  end

  # Reads `depth`, which the second stage derives and does not write.
  defmodule DeepReader do
    use Herbrand.Rules

    include Argus.LintsTest.Shared

    relation out(node: symbol)
    rule out(t), do: depth(t, _)
    output out
  end

  # A first stage that reads what the second writes.
  defmodule Early do
    use Herbrand.Rules

    include Argus.LintsTest.Shared

    relation far(node: symbol), mode: :mutable
    input far

    rule link(f, t), do: raw(f, t) and far(f)
    rule ends(t), do: link(_, t)
    output link, file: "link.facts"
    output ends, file: "ends.facts"
  end

  @facts MapSet.new(["raw"])

  describe "the closure check" do
    test "finds nothing where every input is a fact or an earlier stage's" do
      programs = [program(First), program(Second), program(Reader)]
      assert Closure.check(programs, [first: [First], second: [Second]], @facts) == []
    end

    test "A001 names the program, the relation, and the stage that derives it unwritten" do
      programs = [program(First), program(Second), program(DeepReader)]

      assert [%Diagnostic{code: "A001", severity: :error} = found] =
               Closure.check(programs, [first: [First], second: [Second]], @facts)

      assert found.message ==
               "the `deep_reader` program reads `depth`, which is not a fact relation and " <>
                 "which no stage before it publishes"

      assert found.notes == [
               "the `second` program (Argus.LintsTest.Second) derives a relation of this " <>
                 "name and does not write it to `depth.facts`"
             ]

      assert line_text(found) == "relation depth(node: symbol, n: number), shared: true"
      assert found.help =~ "depth.facts"
    end

    test "A001 names the stage that publishes the relation too late" do
      programs = [program(Early), program(Second)]

      assert [%Diagnostic{code: "A001"} = found] =
               Closure.check(programs, [first: [Early], second: [Second]], @facts)

      assert found.message =~ "the `early` program reads `far`"
      assert found.notes == ["stage `second` publishes it, and does not run before this program"]
    end

    test "A001 says so when no stage derives the relation, and a fact relation is none" do
      programs = [program(Reader)]

      assert [link, ends] = Closure.check(programs, [], @facts)
      assert link.message =~ "reads `link`"
      assert ends.message =~ "reads `ends`"
      assert link.notes == ["no stage derives a relation of this name"]

      assert Closure.check(programs, [], MapSet.new(~w[raw link ends])) == []
    end

    test "A002 holds a stage's later programs to what its first publishes" do
      programs = [program(First), program(FirstFallback), program(Reader)]

      assert [%Diagnostic{code: "A002", severity: :error} = found] =
               Closure.check(programs, [first: [First, FirstFallback]], @facts)

      assert found.message ==
               "the `first_fallback` program does not publish what `first` does, in whose " <>
                 "place it runs (stage `first`)"

      assert found.notes == ["it does not write `ends.facts`"]
      assert found.span.module == FirstFallback
    end
  end

  # ── A007: the primitive relations ───────────────────────────────────

  # An analysis that reads an instruction-level relation.
  defmodule ReadsPrimitive do
    use Herbrand.Rules

    include Argus.Rules.Edb

    relation ops(op: symbol)
    rule ops(op), do: instr(op: op)
    output ops
  end

  # A program in the core program's place that reads something else too.
  defmodule CoreReadsMore do
    use Herbrand.Rules

    include Argus.Rules.Edb

    relation raw(op: symbol), mode: :mutable
    input raw

    relation ops(op: symbol)

    rule ops(op) do
      instr(op: op)
      raw(op)
    end

    output ops
  end

  describe "A007, the primitive relations" do
    @primitive MapSet.new(Argus.Edb.relations(), &Atom.to_string/1)

    test "is found for a program other than the core program that reads one" do
      assert [%Diagnostic{code: "A007", severity: :error} = found] =
               Closure.primitive_reads([program(ReadsPrimitive), program(Reader)], @primitive)

      assert found.message ==
               "the `reads_primitive` program reads `instr`, a primitive relation only the " <>
                 "core program reads"

      assert line_text(found) =~ "relation instr(id: instr_id, func: func_id, op: symbol)"
      assert found.help =~ "Argus.Rules.Core"
    end

    test "is found for the core program where it reads anything else" do
      assert [%Diagnostic{code: "A007", severity: :error} = found] =
               Closure.core_reads(program(CoreReadsMore), @primitive)

      assert found.message == "the core program reads `raw`, which is not a primitive relation"
      assert line_text(found) == "relation raw(op: symbol), mode: :mutable"
    end

    test "is not found for the core program argus ships, which reads nothing else" do
      core = program(Argus.Rules.core())
      assert Closure.core_reads(core, @primitive) == []

      # And every input it reads is one `Argus.Edb` writes for it.
      assert Argus.Core.inputs() -- Argus.Edb.relations() == []
      assert Argus.Core.inputs() != []
    end

    test "stands between every other program argus ships and the primitive relations" do
      others =
        for module <- Argus.Programs.modules(),
            %{entry: entry, name: name} = module.__herbrand_program__(),
            entry != Argus.Rules.core() do
          %{module: module, name: name, entry: entry, linked: Link.trace!(entry)}
        end

      assert Closure.primitive_reads(others, @primitive) == []
    end
  end

  describe "argus's own programs" do
    test "each names the lints" do
      for module <- Argus.Programs.modules() do
        assert module.__herbrand_program__().lints == [Lints, Closure]
      end
    end

    test "keep every rule: no lint finds a fault in any of them, alone or together" do
      programs =
        for module <- Argus.Programs.modules() do
          %{entry: entry, name: name} = module.__herbrand_program__()
          %{module: module, name: name, entry: entry, linked: Link.trace!(entry)}
        end

      assert Enum.flat_map(programs, &Lints.program/1) == []
      assert Lints.project(programs) == []
      assert Closure.project(programs) == []
    end

    test "a stage that stops writing a relation its readers declare fails the closure check" do
      # The core program reads no stage and no fact: the check of what
      # the others read is over the others (`Closure.project/1`).
      programs =
        for module <- Argus.Programs.modules(),
            %{entry: entry, name: name} = module.__herbrand_program__(),
            entry != Argus.Rules.core() do
          %{module: module, name: name, entry: entry, linked: Link.trace!(entry)}
        end

      # Stage 0 as it would be with `call_tag`'s output forgotten.
      forgetful =
        Enum.map(programs, fn
          %{entry: Argus.Rules.Stage0, linked: linked} = program ->
            statements =
              Enum.reject(
                linked.program.statements,
                &match?(%Herbrand.IR.Output{relation: "call_tag"}, &1)
              )

            %{program | linked: Link.Linked.new(%{linked.program | statements: statements})}

          program ->
            program
        end)

      schema = MapSet.new(Argus.Schema.names(), &Atom.to_string/1)
      found = Closure.check(forgetful, Argus.Rules.stages(), schema)

      assert found != []
      assert Enum.all?(found, &(&1.code == "A001" and &1.message =~ "reads `call_tag`"))

      assert Enum.all?(
               found,
               &(&1.notes == [
                   "the `stage0` program (Argus.Rules.Stage0) derives a relation of this name " <>
                     "and does not write it to `call_tag.facts`"
                 ])
             )
    end
  end
end
