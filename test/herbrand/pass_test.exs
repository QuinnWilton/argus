defmodule Herbrand.PassTest do
  @moduledoc """
  `Herbrand.Pass`: which passes an engine needs, in what order they run,
  and that a linked program lowered keeps each statement's module, so
  that it can still be written as its modules' files.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Conformance
  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass

  @text """
  .decl w(x: symbol, v: number) mutable
  .input w
  .comp Least {
    .decl lo(x: symbol, v: min<number>, why: symbol)
    lo(x, v, "given") :- w(x, v).
  }
  .init a = Least
  .decl site(x: symbol, why: symbol)
  .output site
  site(x, why) :- a.lo(x, _, why).
  site(x, "") :- w(x, _).
  """

  defp program do
    Conformance.mark(Parser.parse_string!(@text).program,
      witness: %{"lo" => ["why"]},
      prefer: %{"site" => ["x"]},
      tiers: %{"site" => [0, 1]}
    )
  end

  @modules [
    {"lib/pass_test/sites.ex",
     ~S"""
     defmodule Herbrand.PassTest.Sites do
       use Herbrand.Rules

       input call(func: symbol, site: symbol)
       input func(func: symbol)

       relation site(func: symbol, at: symbol), prefer: [by: [:func]]

       rule site(f, s), do: call(f, s)
     end
     """},
    {"lib/pass_test/report.ex",
     ~S"""
     defmodule Herbrand.PassTest.Report do
       use Herbrand.Rules

       include Herbrand.PassTest.Sites

       rule site(f, ""), tier: 1, do: func(f)

       relation first(func: symbol, len: min(number), at: witness(symbol))
       output first

       rule first(f, strlen(s), s), do: site(f, s)
     end
     """}
  ]

  setup_all do
    for {file, source} <- @modules, do: Code.compile_string(source, file)
    %{linked: Link.trace!(Herbrand.PassTest.Report)}
  end

  test "an engine holds the features it names, and the reference engine every one" do
    assert Pass.features(:flowlog) == []

    assert Enum.sort(Pass.features(:reference)) ==
             Enum.sort(Enum.map(Pass.passes(), & &1.feature()))
  end

  test "a program's features are found once it is elaborated, an instance's too" do
    assert Pass.used(Herbrand.TestCheck.check!(program())) == [:instance_names, :witness, :prefer]
    assert Pass.used(Parser.parse_string!(".decl a(x: symbol)\n.output a\n").program) == []

    # A component's statements are no program's until an instance makes them.
    assert_raise ArgumentError, ~r/holds a component or an instance/, fn ->
      Pass.used(program())
    end
  end

  test "only the passes an engine needs run, and a program that needs none is itself" do
    elaborated = Herbrand.TestCheck.check!(program())
    refute Enum.any?(elaborated.program.statements, &is_struct(&1, IR.Component))
    assert Pass.lower(elaborated, :reference).program == elaborated.program

    lowered = Pass.lower(elaborated, :flowlog).program
    assert Pass.used(lowered) == []
    assert "a__lo__value" in for(%IR.Relation{name: name} <- lowered.statements, do: name)

    # An engine that takes an instance's name as it is declared keeps it.
    dotted = Pass.lower(elaborated, [:instance_names]).program
    assert Pass.used(dotted) == [:instance_names]
    assert "a.lo__value" in for(%IR.Relation{name: name} <- dotted.statements, do: name)

    assert Pass.lower(Herbrand.TestCheck.check!(lowered), :flowlog).program == lowered
  end

  test "a lowered program that would declare a relation twice is refused by name" do
    # The checker refuses a relation named as lowering names another's
    # parts (`H1115`). Unchecked, the two would be one relation to an
    # engine, of both their rows.
    twice =
      Conformance.mark(
        Parser.parse_string!("""
        .decl w(x: symbol, v: number) mutable
        .input w
        .decl lo(x: symbol, v: min<number>, why: symbol)
        .output lo
        lo(x, v, "given") :- w(x, v).
        .decl lo__value(x: symbol)
        .output lo__value
        lo__value(x) :- w(x, _).
        """).program,
        witness: %{"lo" => ["why"]}
      )

    assert "H1115" in for(d <- Herbrand.Check.diagnostics(twice, interface: false), do: d.code)

    # No pass takes a program the checker has not answered, and the
    # preparation checks one first.
    assert_raise ArgumentError,
                 ~r/takes an elaborated program.*Herbrand\.check\(program\)/s,
                 fn ->
                   Pass.lower(twice, :flowlog)
                 end

    assert {:error, diagnostics} = Herbrand.FlowLog.prepare(twice, interface: false)
    assert "H1115" in for(d <- diagnostics, do: d.code)

    unchecked = Herbrand.Elaborated.unchecked(twice)

    assert_raise Pass.Error, ~r/declares the relation `lo__value` twice/, fn ->
      Pass.lower(unchecked, :flowlog)
    end

    assert {:error, {:unlowered, message}} = Herbrand.FlowLog.prepare(unchecked)
    assert message =~ "`lo__value` twice"

    # A program no pass touches is returned as it is, whatever it declares.
    plain = Parser.parse_string!(".decl p(x: number)\n.decl p(x: number)\n").program
    assert Pass.lower(Herbrand.Elaborated.unchecked(plain), :flowlog).program == plain
  end

  test "FlowLog's text is not written from a program that has not been lowered" do
    assert_raise ArgumentError, ~r/has a witness column.*lower the program first/s, fn ->
      Emit.emit(program())
    end

    witnessed =
      Pass.lower(Herbrand.TestCheck.check!(program()), [:instance_names, :prefer]).program

    refute Pass.Witness.used?(witnessed)

    assert_raise ArgumentError, ~r/`site` has a preference/, fn -> Emit.emit(witnessed) end

    assert Emit.emit(Pass.lower(Herbrand.TestCheck.check!(program()), :flowlog).program) =~
             "site__tier1"
  end

  describe "a linked program" do
    test "checks as written and is lowered with every statement in its module", %{linked: linked} do
      assert Herbrand.Check.diagnostics(linked) == []

      lowered = Pass.lower(Herbrand.TestCheck.check!(linked), :flowlog)
      assert Pass.used(lowered.program) == []
      assert tuple_size(lowered.origins.statements) == length(lowered.program.statements)

      by_module =
        lowered.program.statements
        |> Enum.zip(Tuple.to_list(lowered.origins.statements))
        |> Enum.group_by(fn {_statement, {module, _local}} -> module end, &elem(&1, 0))

      declared = fn module ->
        for %IR.Relation{name: name} <- by_module[module], do: name
      end

      assert "site__tier0" in declared.(Herbrand.PassTest.Sites)
      assert "site__tier1" in declared.(Herbrand.PassTest.Sites)
      assert "first__value" in declared.(Herbrand.PassTest.Report)

      assert Enum.any?(by_module[Herbrand.PassTest.Report], fn
               %IR.Rule{heads: [%IR.Atom{relation: "site__tier1"}]} -> true
               _other -> false
             end)
    end

    test "is written as its modules' files, each holding what its statements became", %{
      linked: linked
    } do
      path = fn module ->
        (module |> Module.split() |> List.last() |> Macro.underscore()) <> ".dl"
      end

      files =
        Map.new(
          Emit.files(
            [
              Herbrand.Lowered.linked(
                Pass.lower(Herbrand.TestCheck.check!(linked), :flowlog),
                linked
              )
            ],
            path: path
          )
        )

      assert files["sites.dl"] =~ ".decl site__any0(func: symbol)\n"
      assert files["sites.dl"] =~ "site__tier0(f, s) :-\n  call(f, s).\n"
      assert files["report.dl"] =~ ~s|.include "sites.dl"\n|
      assert files["report.dl"] =~ ~s|site__tier1(f, "") :-\n  func(f).\n|
      assert files["report.dl"] =~ ".decl first__least_at(func: symbol, at: min<symbol>)\n"
      refute files["report.dl"] =~ "site__any0(func"
    end

    test "is lowered for an engine by its program module" do
      Code.compile_string("""
      defmodule Herbrand.PassTest.Program do
        use Herbrand.Program, entry: Herbrand.PassTest.Report, interface: false
      end
      """)

      assert Herbrand.Program.check(Herbrand.PassTest.Program) == []
      assert {:ok, lowered} = Herbrand.Program.lower(Herbrand.PassTest.Program, :flowlog)
      assert Pass.used(lowered.program) == []
      assert {:ok, as_written} = Herbrand.Program.lower(Herbrand.PassTest.Program, :reference)
      assert Pass.used(as_written.program) == [:witness, :prefer]
    end

    test "is not written as files before it is lowered", %{linked: linked} do
      assert_raise ArgumentError, ~r/lower the program first/, fn ->
        Emit.files([linked], path: fn module -> inspect(module) <> ".dl" end)
      end
    end
  end
end
