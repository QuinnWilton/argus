defmodule Herbrand.CheckProjectTest do
  @moduledoc """
  `Herbrand.Check.project/1`: a relation of a module several programs
  include is one no output depends on only when no program reads it.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Check
  alias Herbrand.Link

  defmodule Lib do
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)

    relation sources(node: symbol)
    rule sources(f), do: edge(f, _)

    relation sinks(node: symbol)
    rule sinks(t), do: edge(_, t)

    relation loops(node: symbol)
    rule loops(n), do: edge(n, n)
  end

  defmodule Sources do
    use Herbrand.Rules

    include Herbrand.CheckProjectTest.Lib

    relation out(node: symbol)
    rule out(n), do: sources(n)
    output out

    relation aside(node: symbol)
    rule aside(n), do: sinks(n)
  end

  defmodule Sinks do
    use Herbrand.Rules

    include Herbrand.CheckProjectTest.Lib

    relation out(node: symbol)
    rule out(n), do: sinks(n)
    output out
  end

  # Two modules no program includes together, which declare one name.
  defmodule Left do
    use Herbrand.Rules

    include Herbrand.CheckProjectTest.Lib

    relation picked(node: symbol)
    rule picked(n), do: sources(n)
    output picked

    component Walk do
      relation step(from: symbol, to: symbol)
    end
  end

  defmodule Right do
    use Herbrand.Rules

    include Herbrand.CheckProjectTest.Lib

    relation other(node: symbol)

    relation pickeD(node: symbol, depth: number)
    rule pickeD(n, 0), do: sinks(n)
    output pickeD

    component Walk do
      relation step(from: symbol, to: symbol)
    end
  end

  defmodule LeftProgram do
    use Herbrand.Program, entry: Herbrand.CheckProjectTest.Left
  end

  defmodule RightProgram do
    use Herbrand.Program, entry: Herbrand.CheckProjectTest.Right
  end

  defmodule SinksProgram do
    use Herbrand.Program, entry: Herbrand.CheckProjectTest.Sinks
  end

  defmodule Exported do
    use Herbrand.Rules

    include Herbrand.CheckProjectTest.Lib

    @doc "Kept for a program outside this project."
    relation dead_ends(node: symbol), library: true

    rule dead_ends(n) do
      sinks(n)
      not sources(n)
    end

    relation out(node: symbol)
    rule out(n), do: loops(n)
    output out

    # The edges both ways, as a caller of this module reads them.
    rule edge(t, f), derives_input: true, do: edge(f, t)
    rule edge(n, n), do: out(n)
  end

  defp checked(entries) do
    for entry <- entries, into: %{} do
      linked = Link.trace!(entry)
      {entry, {Map.keys(linked.modules), Check.diagnostics(linked)}}
    end
  end

  defp unreached(diagnostics) do
    for %{code: "H0311", message: "no output depends on relation `" <> name} <- diagnostics,
        do: String.trim_trailing(name, "`")
  end

  describe "check/2 with :of" do
    # `Sources` reads half of `Lib`: the other half is unreached in this
    # program, and so is its own `aside`.
    defp unreached_at(diagnostics) do
      for(%{code: "H0311", span: span} <- diagnostics, do: {span.module, span.token})
      |> Enum.sort()
    end

    test "answers the diagnostics at the modules asked for, and no library's" do
      linked = Link.trace!(Sources)

      assert unreached_at(Check.diagnostics(linked)) == [
               {Lib, "loops"},
               {Lib, "sinks"},
               {Sources, "aside"}
             ]

      assert unreached_at(Check.diagnostics(linked, of: &(&1 == Sources))) == [{Sources, "aside"}]

      assert unreached_at(Check.diagnostics(linked, of: &(&1 == Lib))) == [
               {Lib, "loops"},
               {Lib, "sinks"}
             ]

      # By application: these modules are no application's, and argus's
      # own rule modules are `:argus_beam`'s.
      assert Check.diagnostics(linked, of: :no_such_application) == []
      assert Check.diagnostics(linked, of: [:no_such_application]) == []
    end

    # An application is whoever lists a module: `Lib` is made a
    # dependency's for one test, and the rest stay no application's.
    defp as_dependency(application, modules, fun) do
      :ok =
        :application.load(
          {:application, application,
           [description: ~c"a test's", vsn: ~c"0", modules: modules, applications: []]}
        )

      try do
        fun.()
      after
        :ok = :application.unload(application)
      end
    end

    test "by default answers the entry's own modules: its application's, or no application's" do
      linked = Link.trace!(Sources)
      everywhere = [{Lib, "loops"}, {Lib, "sinks"}, {Sources, "aside"}]

      # No module here is an application's, so all of them are the entry's own.
      assert Check.diagnostics(linked) == Check.diagnostics(linked, of: :own)
      assert unreached_at(Check.diagnostics(linked)) == everywhere

      as_dependency(:herbrand_check_project_lib, [Lib], fn ->
        assert unreached_at(Check.diagnostics(linked)) == [{Sources, "aside"}]
        assert unreached_at(Check.diagnostics(linked, of: :all)) == everywhere

        assert unreached_at(Check.diagnostics(linked, of: :herbrand_check_project_lib)) ==
                 [{Lib, "loops"}, {Lib, "sinks"}]

        assert {:ok, %Herbrand.Elaborated{warnings: warnings}} = Herbrand.check(Sources)
        assert unreached_at(warnings) == [{Sources, "aside"}]

        # The library checked for itself owns what it declares.
        assert unreached_at(Check.diagnostics(Link.trace!(Lib), interface: false)) ==
                 [{Lib, "loops"}, {Lib, "sinks"}, {Lib, "sources"}]
      end)
    end

    test "refuses what names no one's modules" do
      assert_raise ArgumentError, ~r/`of:` takes `:own`, `:all`/, fn ->
        Check.diagnostics(Link.trace!(Sources), of: ["my_app"])
      end
    end

    defmodule Faulty do
      use Herbrand.Rules

      input held(node: symbol, n: number)
      relation named(node: symbol)
      # A number where the column holds text.
      rule named(n), do: held(_, n)
    end

    defmodule Sound do
      use Herbrand.Rules
      include Herbrand.CheckProjectTest.Faulty

      relation out(node: symbol)
      output out
      rule out(n), do: named(n)
    end

    test "an error of a dependency refuses the program in one diagnostic, by default" do
      linked = Link.trace!(Sound)

      as_dependency(:herbrand_check_project_faulty, [Faulty], fn ->
        assert {:error, [%{code: "H1403"} = elsewhere]} = Herbrand.check(Sound)
        assert elsewhere.message =~ inspect(Faulty)
        assert Check.diagnostics(linked, of: :all) |> Enum.any?(&(&1.code != "H1403"))
        refute Check.diagnostics(linked, of: :all) |> Enum.any?(&(&1.code == "H1403"))
      end)
    end

    property "by default answers what `of:` the entry's application's modules does" do
      modules = [Sources, Sound, Faulty, Lib]

      check all(
              entry <- member_of([Sources, Sound]),
              dependency <- map(list_of(member_of(modules)), &Enum.uniq/1)
            ) do
        linked = Link.trace!(entry)
        own? = &(&1 in dependency == entry in dependency)

        as_dependency(:herbrand_check_project_some, dependency, fn ->
          assert Check.diagnostics(linked) == Check.diagnostics(linked, of: own?)
          assert Check.diagnostics(linked, of: :own) == Check.diagnostics(linked, of: own?)
          assert Check.elaborate(linked) == Check.elaborate(linked, of: own?)
        end)

        # Whoever the modules are, `:all` is every module's.
        assert Check.diagnostics(linked, of: :all) == Check.diagnostics(linked, of: &is_atom/1)
      end
    end

    property "answers an error wherever the program has one, whichever modules are asked for" do
      linked = Link.trace!(Sound)
      whole = Check.diagnostics(linked)
      assert Check.errors?(whole)
      refute Enum.any?(whole, &(&1.code == "H1403"))

      check all(asked <- map(list_of(member_of([Sound, Faulty, Lib])), &Enum.uniq/1)) do
        of = &(&1 in asked)
        answered = Check.diagnostics(linked, of: of)

        # The program is refused, and the answer says so.
        assert Check.errors?(answered)
        assert {:error, ^answered} = Check.elaborate(linked, of: of)

        if Faulty in asked do
          # The errors themselves, and nothing said in their place.
          refute Enum.any?(answered, &(&1.code == "H1403"))
        else
          # One diagnostic for the errors left out, naming where they are.
          assert [%{code: "H1403", span: nil} = elsewhere] =
                   Enum.filter(answered, &Check.errors?([&1]))

          assert elsewhere.message =~ inspect(Faulty)
          assert elsewhere.help =~ "with `of: :all`"
        end
      end
    end

    test "says nothing of modules left out where they hold no error" do
      linked = Link.trace!(Sources)
      refute Check.errors?(Check.diagnostics(linked))
      assert Check.diagnostics(linked, of: :no_such_application) == []

      assert {:ok, %Herbrand.Elaborated{warnings: []}} =
               Check.elaborate(linked, of: &(&1 == Nobody))
    end

    test "keeps a diagnostic that has no place" do
      # A bare program has no record of where it was written.
      program = Link.trace!(Sources).program
      assert [_ | _] = bare = Check.diagnostics(program)
      assert Enum.all?(bare, &(&1.span == nil))
      assert Check.diagnostics(program, of: :no_such_application) == bare
    end
  end

  test "one program alone warns of every library relation it does not read" do
    assert %{Sources => {[_, _], diagnostics}} = checked([Sources])
    assert unreached(diagnostics) == ~w[sinks loops aside]
    assert unreached(Check.project(checked([Sources]))[Sources]) == ~w[sinks loops aside]
  end

  test "a relation another program reads is reported in neither" do
    found = Check.project(checked([Sources, Sinks]))

    # `sinks` is what the second program is for, and `sources` the first;
    # `loops` is read by neither, and `aside` is the first program's own.
    assert unreached(found[Sources]) == ~w[loops aside]
    assert unreached(found[Sinks]) == ~w[loops]
  end

  test "a library relation is unread on purpose, in one program and in the project" do
    checked = checked([Exported])
    {_modules, diagnostics} = checked[Exported]

    refute "dead_ends" in unreached(diagnostics)
    refute "dead_ends" in unreached(Check.project(checked)[Exported])
  end

  test "a rule that says it extends an input is not warned of, and another still is" do
    {_modules, diagnostics} = checked([Exported])[Exported]

    assert [%{code: "H0310", span: %{line: line}, help: help}] =
             Enum.filter(diagnostics, &(&1.code == "H0310"))

    assert help =~ "derives_input: true"

    # The warning is of the rule that does not say so.
    assert __ENV__.file |> File.read!() |> String.split("\n") |> Enum.at(line - 1) =~
             "rule edge(n, n), do: out(n)"
  end

  test "nothing else is dropped, and a program that linked no module has no say" do
    checked = checked([Sources, Sinks])
    {modules, diagnostics} = checked[Sinks]
    other = %Herbrand.Diagnostic{severity: :error, code: "H0101", message: "elsewhere"}

    found =
      checked
      |> Map.put(Sinks, {modules, [other | diagnostics]})
      |> Map.put(:broken, {[], [other]})
      |> Check.project()

    assert other in found[Sinks]
    assert found[:broken] == [other]
    assert unreached(found[Sources]) == ~w[loops aside]
  end

  describe "a relation name two rule modules declare" do
    alias Herbrand.Diagnostic
    alias Herbrand.Program

    test "is an error at the later declaration, with the first as a label" do
      assert [%Diagnostic{severity: :error, code: "H1401"} = found] =
               Program.declared_twice([Right, Left, Lib])

      assert found.message ==
               "`pickeD` is declared by two rule modules of the project: " <>
                 "Herbrand.CheckProjectTest.Left and Herbrand.CheckProjectTest.Right"

      assert %Diagnostic.Span{module: Right, token: "pickeD", line: line} = found.span

      assert [%Diagnostic.Label{span: %Diagnostic.Span{module: Left, token: "picked"}}] =
               found.labels

      source = __ENV__.file |> File.read!() |> String.split("\n")
      assert Enum.at(source, line - 1) =~ "relation pickeD(node: symbol, depth: number)"

      text = Diagnostic.format(found)
      assert text =~ "error[H1401]"
      assert text =~ "test/herbrand/check_project_test.exs:#{line}"
    end

    test "is found by the project's check, where no program links both modules" do
      assert Program.check(LeftProgram) |> Enum.filter(&Diagnostic.error?/1) == []
      assert Program.check(RightProgram) |> Enum.filter(&Diagnostic.error?/1) == []

      assert [%Diagnostic{code: "H1401"}] =
               Program.check_project([LeftProgram, RightProgram, SinksProgram])

      assert Program.check_project([LeftProgram, SinksProgram]) == []
    end

    test "is not a module included twice, a component's member, or a module that is not rules" do
      assert Program.declared_twice([Lib, Sources, Lib]) == []

      assert Program.declared_twice([Left, Sinks, Sources, String]) |> Enum.map(& &1.span.token) ==
               ["out"]

      refute Program.declared_twice([Left, Right]) |> Enum.any?(&(&1.span.token == "step"))
    end
  end
end
