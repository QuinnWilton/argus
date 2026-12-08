defmodule Herbrand.ProgramDigestTest do
  @moduledoc """
  A linked program's identity (`Herbrand.Program.digest/1`), held to
  what it says it covers: a program of five rule modules (an entry, a
  module it includes, one that module includes, a module of a
  component and a module of a shared relation) is written, compiled,
  edited in one module and compiled again, and the digest moves exactly
  when the edit changes a statement.

  The program module itself holds nothing of its rules, which the same
  programs show: its own digest (`module_info(:md5)`) stands through
  every edit, and what it links, checks and solves follows the edit
  with no build of it in between.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Program
  alias Herbrand.Test.Property

  # Each module's statements, by the name it has in the program. A slot
  # (`<<name>>`) is where an edit writes.
  @modules %{
    "Shared" => """
    <<shared_top>>
    relation flagged(node: symbol), shared: true
    """,
    "Walk" => """
    <<walk_top>>
    component Walk do
      relation step(from: symbol, to: symbol)
      relation reached(from: symbol, to: symbol)

      rule reached(f, t), do: step(f, t)

      rule reached(f, t) do
        reached(f, m)
        step(m, t)
      end
      <<walk_member>>
    end
    """,
    "Edges" => """
    <<edges_top>>
    @heavy <<heavy>>

    input edge(from: symbol, to: symbol, weight: number)

    @doc "<<edges_doc>>"
    relation heavy(from: symbol, to: symbol)

    rule heavy(f, t) do
      edge(f, t, w)
      w > @heavy
    end
    <<edges_bottom>>
    """,
    "Reach" => """
    <<reach_top>>
    include <<prefix>>.Edges
    include <<prefix>>.Walk

    instance walk = Walk, step: heavy
    relation far(from: symbol, to: symbol)

    rule far(<<far_from>>, t) do
      walk.reached(<<far_from>>, t)
      <<far_from>> != <<far_not>>
    end
    <<reach_bottom>>
    """,
    "Entry" => """
    <<entry_top>>
    include <<prefix>>.Shared
    include <<prefix>>.Reach

    relation out(from: symbol, to: symbol)
    output out
    limit out, <<limit>>

    rule out(f, t) do
      far(f, t)
      not flagged(f)
    end
    <<entry_bottom>>
    """
  }

  @slots %{
    "shared_top" => "",
    "walk_top" => "",
    "walk_member" => "",
    "edges_top" => "",
    "heavy" => "3",
    "edges_doc" => "Edges that weigh enough.",
    "edges_bottom" => "",
    "reach_top" => "",
    "far_from" => "f",
    "far_not" => ~S|"z"|,
    "reach_bottom" => "",
    "entry_top" => "",
    "limit" => "1000",
    "entry_bottom" => ""
  }

  # An edit that changes a statement of some module the program links:
  # the slot it writes, and what it writes there.
  defp changing do
    one_of([
      # A rule added: to the entry, to a module it includes, to one that
      # module includes, and to a component's body.
      map(symbol(), &{"entry_bottom", "rule out(f, f), do: far(f, #{&1})"}),
      map(symbol(), &{"reach_bottom", "rule far(#{&1}, t), do: heavy(#{&1}, t)"}),
      map(symbol(), &{"edges_bottom", "rule heavy(f, #{&1}), do: edge(f, #{&1}, 0)"}),
      map(symbol(), &{"walk_member", "rule reached(f, #{&1}), do: step(#{&1}, f)"}),
      # A fact, a declaration, a type and a directive added.
      map(symbol(), &{"edges_bottom", "fact heavy(#{&1}, #{&1})"}),
      constant({"reach_bottom", "relation near(from: symbol)"}),
      constant({"shared_top", "relation marked(node: symbol), shared: true"}),
      constant({"edges_top", "type node :: symbol"}),
      constant({"entry_bottom", "output far"}),
      # A constant changed: where it stands, in a limit, and where a
      # module attribute holds it.
      map(symbol(), &{"far_not", &1}),
      map(integer(1..999), &{"limit", Integer.to_string(&1)}),
      map(integer(4..99), &{"heavy", Integer.to_string(&1)}),
      # A variable renamed.
      constant({"far_from", "start"})
    ])
  end

  # An edit that changes no statement: every statement of every module
  # is the one it was, some on other lines.
  defp keeping do
    tops = ~w[shared_top walk_top edges_top reach_top entry_top]

    one_of([
      constant(nil),
      map({member_of(tops), integer(1..4)}, fn {slot, lines} ->
        {slot, String.duplicate("\n", lines)}
      end),
      map(
        {member_of(tops ++ ~w[edges_bottom reach_bottom entry_bottom walk_member]), word()},
        fn
          {slot, text} -> {slot, "# A note: #{text}."}
        end
      ),
      map(word(), &{"edges_doc", "Edges, by #{&1}."}),
      map(member_of(tops), &{&1, ~S|@moduledoc "Rules of a test."|})
    ])
  end

  defp word, do: member_of(~w[weight reach rule])
  defp symbol, do: map(member_of(~w[a b far heavy out]), &inspect/1)

  # The program with `edits` made, each in a slot of its own, compiled
  # under names of its own: the program module, and its entry.
  defp compile(edits) do
    prefix = "Herbrand.ProgramDigestTest.P#{System.unique_integer([:positive])}"
    slots = edits |> Enum.reject(&is_nil/1) |> Map.new() |> Map.put("prefix", prefix)
    slots = Map.merge(@slots, slots)

    source =
      Enum.map_join(~w[Shared Walk Edges Reach Entry], "\n", fn name ->
        body =
          Regex.replace(~r/<<([a-z_]+)>>/, @modules[name], fn _all, slot ->
            Map.fetch!(slots, slot)
          end)

        "defmodule #{prefix}.#{name} do\n  use Herbrand.Rules\n#{body}\nend\n"
      end) <>
        "defmodule #{prefix}.Program do\n  use Herbrand.Program, entry: #{prefix}.Entry\nend\n"

    {_modules, diagnostics} =
      Code.with_diagnostics(fn -> Code.compile_string(source, "digest.ex") end)

    assert diagnostics == [], source
    {Module.concat([prefix, "Program"]), Module.concat([prefix, "Entry"])}
  end

  defp digest(program) do
    assert {:ok, digest} = Program.digest(program)
    assert digest =~ ~r/\A[0-9a-f]{64}\z/
    digest
  end

  setup_all do
    {program, entry} = compile([])
    %{base: digest(program), md5: program.module_info(:md5), entry: digest(entry)}
  end

  property "an edit that changes a statement of any linked module moves the digest", ctx do
    check all(edit <- changing(), max_runs: Property.runs(40)) do
      {program, _entry} = compile([edit])
      assert digest(program) != ctx.base, inspect(edit)
    end
  end

  property "an edit that changes no statement leaves the digest standing", ctx do
    check all(edit <- keeping(), max_runs: Property.runs(40)) do
      {program, _entry} = compile([edit])
      assert digest(program) == ctx.base, inspect(edit)
    end
  end

  property "two edits are one program exactly when they write one text" do
    check all(
            first <- changing(),
            second <- changing(),
            note <- keeping(),
            max_runs: Property.runs(15)
          ) do
      {one, _} = compile([first])
      {other, _} = compile([second])
      assert digest(one) == digest(other) == (first == second), inspect({first, second})

      # A note beside the edit, where the two do not write one slot.
      if note != nil and elem(note, 0) != elem(first, 0) do
        {noted, _} = compile([first, note])
        assert digest(noted) == digest(one), inspect({first, note})
      end
    end
  end

  test "a program module, its entry, the linked program and its data are one digest", ctx do
    {program, entry} = compile([])
    {:ok, linked} = Program.link(program)

    # The program the edits are made to is one that checks.
    assert {:ok, %Herbrand.Elaborated{}} = Herbrand.check(program)

    assert digest(program) == ctx.base
    assert digest(entry) == ctx.entry
    assert ctx.entry == ctx.base
    assert digest(linked) == ctx.base
    assert digest(linked.program) == ctx.base
  end

  test "the program module's own digest stands through every edit of its rules", ctx do
    # The module's code is its options: the names differ from one
    # compile to the next here, so the digest is compared where the
    # entry's name is the same, in one module compiled twice.
    name = "Herbrand.ProgramDigestTest.Fixed#{System.unique_integer([:positive])}"

    build = fn heavy ->
      # The module as it was is let go first, as a build lets go of a
      # module it compiles again.
      rules = Module.concat([name, "Rules"])
      :code.purge(rules)
      :code.delete(rules)

      Code.compile_string("""
      defmodule #{name}.Rules do
        use Herbrand.Rules
        input edge(from: symbol, to: symbol, weight: number)
        relation heavy(from: symbol, to: symbol)
        output heavy
        rule heavy(f, t) do
          edge(f, t, w)
          w > #{heavy}
        end
      end
      """)
    end

    build.(3)

    [{program, _beam}] =
      Code.compile_string("""
      defmodule #{name}.Program do
        use Herbrand.Program, entry: #{name}.Rules
      end
      """)

    inputs = %{edge: [["a", "b", 5]]}
    md5 = program.module_info(:md5)
    before = digest(program)
    assert Herbrand.solve(program, inputs) == {:ok, %{"heavy" => [["a", "b"]]}}

    # The rule module alone is compiled again, as a build or a code
    # reloader compiles the one file that changed.
    build.(7)

    assert program.module_info(:md5) == md5
    assert digest(program) != before
    assert Herbrand.solve(program, inputs) == {:ok, %{"heavy" => []}}
    assert {:ok, prepared} = Herbrand.FlowLog.prepare(program)
    assert prepared.text =~ "7"
    refute md5 == ctx.md5
  end

  test "modules that do not link are the linker's error" do
    assert {:error, %Herbrand.Link.Error{kind: :not_rules}} = Program.digest(Enum)
  end
end
