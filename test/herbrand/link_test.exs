defmodule Herbrand.LinkTest do
  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link

  defmodule Edges do
    use Herbrand.Rules

    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
    relation call(id: symbol, caller: symbol, callee: symbol, arity: number)
  end

  defmodule Reach do
    use Herbrand.Rules

    include Herbrand.LinkTest.Edges

    component Backward do
      relation seed(func: symbol, target: symbol)
      relation reaches(func: symbol, target: symbol, depth: min(number))
      relation decides(func: symbol)
      rule reaches(f, t, 0), do: seed(f, t)
      rule decides(f), do: reaches(func: f)
    end

    component Walk, extends: Backward do
      rule reaches(f, t, d + 1) do
        edge(from: f, to: g)
        reaches(func: g, target: t, depth: d)
      end
    end

    # Nothing instantiates this one, and it reads what no module declares.
    component Unused do
      relation found(func: symbol)
      rule found(f), do: nowhere(func: f, kind: "k")
    end

    component Runs do
      instance walk = Walk
      relation started(func: symbol)
      rule walk.seed(f, f), do: started(f)
    end
  end

  defmodule Main do
    use Herbrand.Rules

    include Herbrand.LinkTest.Reach
    include Herbrand.LinkTest.Edges

    # Shadowed inside the component by a relation of another shape.
    relation decides(func: symbol, site: symbol, kind: symbol, arity: number)

    instance walk = Walk
    instance runs = Runs

    relation out(func: symbol, target: symbol, n: number)

    rule walk.seed(f, t), do: call(caller: f, callee: t)

    rule out(func: f, target: t <> "!", n: n) do
      runs.walk.reaches(func: f, target: t)
      not walk.decides(t)
      decides(func: f, kind: "k") or (call(callee: t) and (n = 1))
      n = count(call(caller: f))
    end

    fact runs.started("main")
    fact decides(func: "f", site: "s", kind: "k", arity: 2)
    facts decides: [{"g", "s", "k", 3}]
    output out
    limit runs.walk.reaches, 10
  end

  @dl """
  .decl edge(from: symbol, to: symbol) mutable
  .input edge
  .decl call(id: symbol, caller: symbol, callee: symbol, arity: number)
  .comp Backward {
    .decl seed(func: symbol, target: symbol)
    .decl reaches(func: symbol, target: symbol, depth: min<number>)
    .decl decides(func: symbol)
    reaches(f, t, 0) :- seed(f, t).
    decides(f) :- reaches(f, _, _).
  }
  .comp Walk : Backward {
    reaches(f, t, d + 1) :- edge(f, g), reaches(g, t, d).
  }
  .comp Runs {
    .init walk = Walk
    .decl started(func: symbol)
    walk.seed(f, f) :- started(f).
  }
  .decl decides(func: symbol, site: symbol, kind: symbol, arity: number)
  .init walk = Walk
  .init runs = Runs
  .decl out(func: symbol, target: symbol, n: number)
  walk.seed(f, t) :- call(_, f, t, _).
  out(f, cat(t, "!"), n) :-
    runs.walk.reaches(f, t, _),
    !walk.decides(t),
    (decides(f, _, "k", _) ; call(_, _, t, _), n = 1),
    n = count : call(_, f, _, _).
  runs.started("main").
  decides("f", "s", "k", 2).
  decides("g", "s", "k", 3).
  .output out
  .limitsize runs.walk.reaches(n=10)
  """

  defp link_error(source) do
    name = "Herbrand.LinkTest.Bad#{System.unique_integer([:positive])}"

    [{module, _}] =
      Code.compile_string(
        """
        defmodule #{name} do
          use Herbrand.Rules
          relation wide(a: symbol, b: symbol, c: symbol, d: symbol)
          relation pair(a: symbol, b: symbol)
          #{source}
        end
        """,
        "bad_rules.ex"
      )

    assert {:error, %Link.Error{} = error} = Link.link(module)
    assert error.module == module
    assert error.file == "bad_rules.ex"
    assert Exception.message(error) =~ "bad_rules.ex:#{error.line}: "
    assert Exception.message(error) =~ inspect(module)
    error
  end

  describe "a linked program" do
    test "is the program the same rules make as one file" do
      assert Link.link!(Main) == Parser.parse_string!(@dl).program
    end

    test "can be written, and the modules it came from cannot" do
      text = Emit.emit(Link.link!(Main))
      assert Parser.parse_string!(text).program == Link.link!(Main)

      assert_raise ArgumentError, ~r/still includes Herbrand.LinkTest.Reach/, fn ->
        Emit.emit(Main.__herbrand__(:ir))
      end

      assert_raise ArgumentError, ~r/names its arguments \(func\)/, fn ->
        Emit.emit(%IR.Program{
          statements: Enum.reject(Reach.__herbrand__(:ir).statements, &is_struct(&1, IR.Include))
        })
      end
    end

    test "splices each module once, where it is first included" do
      statements = Link.link!(Main).statements

      assert [%IR.Relation{name: "edge"}, %IR.Input{}, %IR.Relation{name: "call"} | _] =
               statements

      assert length(for %IR.Relation{name: "edge"} <- statements, do: :edge) == 1
    end

    test "leaves out a component nothing instantiates, and keeps an inherited one" do
      names = for %IR.Component{name: name} <- Link.link!(Main).statements, do: name
      assert names == ["Backward", "Walk", "Runs"]
    end

    test "resolves a name shadowed inside a component to the component's" do
      [backward | _] = for %IR.Component{} = c <- Link.link!(Main).statements, do: c

      assert %IR.Rule{heads: [%IR.Atom{relation: "decides", args: [_]}]} =
               List.last(backward.body)
    end
  end

  describe "a traced program" do
    alias Herbrand.Link.Linked
    alias Herbrand.Link.Origins

    test "is the linked program, with its entry and every module's digest" do
      assert {:ok, %Linked{} = linked} = Link.trace(Main)
      assert linked.program == Link.link!(Main)
      assert linked.entry == Main
      assert Enum.sort(Map.keys(linked.modules)) == [Edges, Main, Reach]
      assert linked.modules[Edges] == Edges.__herbrand__(:digest)
      assert {:ok, digests} = Link.digests(Main)
      assert digests == linked.modules
    end

    test "says where each statement was written, through an include" do
      %Linked{program: program, origins: origins} = Link.trace!(Main)
      file = Main.__herbrand__(:file)

      # The first statement is the one `Edges` starts with.
      assert %{module: Edges, file: ^file, line: 12} = Origins.place(origins, [0])

      out =
        Enum.find_index(program.statements, &match?(%IR.Rule{heads: [%{relation: "out"}]}, &1))

      assert %{module: Main, line: 66, until: 66} = Origins.place(origins, [out])
      assert %{module: Main, line: 68} = Origins.place(origins, [out, {:body, 1}])

      assert %{module: Main, line: 69} =
               Origins.place(origins, [out, {:body, 2}, {:alt, 1}, {:body, 0}])
    end

    test "says where a component's rule and the instance it is made in were written" do
      %Linked{program: program, origins: origins} = Link.trace!(Main)

      walk = Enum.find_index(program.statements, &match?(%IR.Component{name: "Walk"}, &1))
      assert %{module: Reach, line: 31} = Origins.place(origins, [walk, 0])
      assert %{module: Reach, line: 33} = Origins.place(origins, [walk, 0, {:body, 1}])

      init = Enum.find_index(program.statements, &match?(%IR.Init{name: "walk"}, &1))
      assert %{module: Main, line: 59} = Origins.place(origins, [init])
    end

    test "has no place for what is not in the program" do
      %Linked{program: program, origins: origins} = Link.trace!(Main)
      assert Origins.place(origins, [length(program.statements)]) == nil
      assert Origins.place(origins, []) == nil
      assert %Linked{origins: nil, entry: nil} = Linked.new(program)
    end

    test "is not made of modules that do not link" do
      assert {:error, %Link.Error{kind: :not_rules}} = Link.trace(Enum)
      assert {:error, %Link.Error{kind: :not_rules, module: Enum}} = Link.digests(Enum)
    end
  end

  describe "errors name the module and line" do
    test "a module that is no rule module" do
      assert {:error, %Link.Error{kind: :not_rules, module: Enum}} = Link.link(Enum)

      [{module, _}] =
        Code.compile_string("""
        defmodule Herbrand.LinkTest.IncludesEnum do
          use Herbrand.Rules
          include Herbrand.LinkTest.Nowhere
        end
        """)

      assert {:error, %Link.Error{kind: :not_rules, module: ^module} = error} = Link.link(module)
      assert error.message =~ "includes Herbrand.LinkTest.Nowhere, which is not a rule module"
    end

    test "a module of a stale build, with what to recompile" do
      # A rule module keeps its statements as the IR's structs were when
      # it was compiled: one compiled against another IR says another
      # shape, or none.
      [{stale, _}] =
        Code.compile_string("""
        defmodule Herbrand.LinkTest.Stale do
          def __herbrand__(:shape), do: "the structs of another build"
          def __herbrand__(:file), do: "lib/stale.ex"
        end
        """)

      [{older, _}] =
        Code.compile_string("""
        defmodule Herbrand.LinkTest.Older do
          def __herbrand__(:file), do: "lib/older.ex"
        end
        """)

      [{includer, _}] =
        Code.compile_string("""
        defmodule Herbrand.LinkTest.IncludesStale do
          use Herbrand.Rules
          include Herbrand.LinkTest.Stale
        end
        """)

      for {entry, module, file} <- [
            {stale, stale, "lib/stale.ex"},
            {older, older, "lib/older.ex"},
            {includer, stale, "lib/stale.ex"}
          ] do
        assert {:error, %Link.Error{kind: :stale, module: ^module, file: ^file} = error} =
                 Link.link(entry)

        assert error.message =~ "#{inspect(module)} was compiled against another build"
        assert error.message =~ "its build is stale"
        assert error.message =~ "mix compile --force"
      end

      assert includer.__herbrand__(:shape) == Herbrand.IR.shape()
    end

    test "the IR's shape is of every struct the IR has" do
      {:ok, modules} = :application.get_key(Application.get_application(Herbrand.IR), :modules)

      structs =
        for module <- modules,
            match?("Elixir.Herbrand.IR." <> _struct, Atom.to_string(module)),
            Code.ensure_loaded?(module) and function_exported?(module, :__struct__, 0),
            do: module

      assert structs != []
      assert Enum.sort(Herbrand.IR.structs()) == Enum.sort(structs)
    end

    test "a relation two modules declare, with both declarations" do
      Code.compile_string(
        """
        defmodule Herbrand.LinkTest.Library do
          use Herbrand.Rules, library: true

          relation other(x: symbol), mode: :mutable
          relation size(x: symbol, n: number), mode: :mutable
        end
        """,
        "lib/library.ex"
      )

      [{module, _}] =
        Code.compile_string(
          """
          defmodule Herbrand.LinkTest.Collides do
            use Herbrand.Rules
            include Herbrand.LinkTest.Library

            relation size(x: symbol)
          end
          """,
          "lib/collides.ex"
        )

      assert {:error, %Link.Error{kind: :unresolved, relation: "size"} = error} =
               Link.link(module)

      # At the declaration the entry's author wrote.
      assert {error.file, error.line} == {"lib/collides.ex", 5}

      assert error.message =~
               "relation `size` is declared twice: in Herbrand.LinkTest.Library " <>
                 "(lib/library.ex:5) and in Herbrand.LinkTest.Collides (lib/collides.ex:5)"

      assert error.message =~ "rename one, or include less of the other's module"
    end

    test "a circular include" do
      Code.compile_string("""
      defmodule Herbrand.LinkTest.CycleA do
        use Herbrand.Rules
        include Herbrand.LinkTest.CycleB
      end

      defmodule Herbrand.LinkTest.CycleB do
        use Herbrand.Rules

        include Herbrand.LinkTest.CycleA
      end
      """)

      assert {:error, %Link.Error{kind: :circular_include} = error} =
               Link.link(Herbrand.LinkTest.CycleA)

      assert error.module == Herbrand.LinkTest.CycleB
      assert error.line == 9

      assert error.message =~
               "CycleA includes Herbrand.LinkTest.CycleB includes Herbrand.LinkTest.CycleA"
    end

    test "an unknown relation" do
      error = link_error("rule pair(a, b), do: nowhere(a, b)")
      assert %{kind: :unknown_relation, relation: "nowhere", line: 5} = error
      assert %{name: "nowhere", candidates: ["wide", "pair"]} = error
      assert error.detail == "no relation `nowhere` is declared where this is read"
      assert link_error("output nowhere").kind == :unknown_relation
      assert link_error("fact walk.seed(1)").kind == :unknown_relation
    end

    test "an unknown field, on the literal's own line" do
      error =
        link_error("""
        rule pair(a, b) do
          pair(a, b)
          wide(a: a, e: b)
        end
        """)

      assert %{kind: :unknown_field, relation: "wide", line: 7} = error
      assert error.message =~ "has no field `e`; its fields are `a`, `b`, `c`, `d`"
      assert %{name: "e", candidates: ["a", "b", "c", "d"]} = error
    end

    test "the wrong number of positional arguments" do
      error = link_error("rule pair(a, b), do: pair(a, b) and pair(a)")
      assert %{kind: :arity, relation: "pair"} = error
      assert error.message =~ "has 2 columns and is given 1 by position"
      assert link_error("fact pair(1)").kind == :arity
    end

    test "a positional atom over a relation wider than three columns" do
      error = link_error("rule pair(a, b), do: wide(a, b, _, _)")
      assert %{kind: :positional_too_wide, relation: "wide"} = error
      assert error.message =~ "name the fields"
      assert link_error("rule wide(a, b, a, b), do: pair(a, b)").kind == :positional_too_wide
    end

    test "a head or a fact that leaves a field out" do
      error = link_error("rule wide(a: a, b: b), do: pair(a, b)")
      assert %{kind: :incomplete, relation: "wide"} = error
      assert error.message =~ "leaves out `c`, `d`"
      assert link_error(~S|fact wide(a: "x")|).kind == :incomplete
    end

    test "an atom inside a count and inside a disjunction" do
      assert link_error("rule pair(a, b), do: pair(a, b) and (b = count(wide(e: a)))").kind ==
               :unknown_field

      assert link_error("rule pair(a, b), do: pair(a, b) and (pair(a) or pair(a, b))").kind ==
               :arity
    end

    test "components that do not hold together name the entry module alone" do
      [{module, _}] =
        Code.compile_string("""
        defmodule Herbrand.LinkTest.NoComponent do
          use Herbrand.Rules
          instance walk = Nowhere
        end
        """)

      assert {:error, %Link.Error{kind: :unresolved, relation: "Nowhere"} = error} =
               Link.link(module)

      assert error.module == module
      assert error.message =~ "no component is named `Nowhere`"
    end
  end
end
