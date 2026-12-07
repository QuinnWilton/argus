defmodule HerbrandTest do
  @moduledoc """
  The calls an author starts with: a program checked, solved on the
  reference engine, and a code explained, each from a module's name.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Dl.Parser
  alias Herbrand.Elaborated
  alias Herbrand.Test.CheckCases

  defmodule Reach do
    @moduledoc false
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    relation reaches(from: symbol, to: symbol)
    output reaches

    rule reaches(f, t), do: edge(f, t)

    rule reaches(f, t) do
      reaches(f, m)
      edge(m, t)
    end
  end

  defmodule Constant do
    @moduledoc false
    use Herbrand.Rules

    relation known(node: symbol)
    fact known("a")
    relation out(node: symbol)
    output out
    rule out(n), do: known(n)
  end

  defmodule Hosted do
    @moduledoc false
    use Herbrand.Program, entry: HerbrandTest.Constant
  end

  defmodule Unhosted do
    @moduledoc false
    use Herbrand.Program, entry: HerbrandTest.Constant, interface: false
  end

  defmodule Misspelt do
    @moduledoc false
    use Herbrand.Rules

    input edge(from: symbol, to: symbol)
    relation out(node: symbol)
    output out
    rule out(n), do: edg(n, _)
  end

  describe "check/2" do
    test "links a rule module and answers its program elaborated" do
      assert {:ok, %Elaborated{entry: Reach, warnings: []}} = Herbrand.check(Reach)
      assert {:ok, %Elaborated{}} = Reach |> Herbrand.Link.trace!() |> Herbrand.check()
    end

    # An option nobody reads would check the program as the default
    # says, and its writer would believe otherwise.
    test "refuses an option it does not take, naming the ones it does" do
      for call <- [
            fn -> Herbrand.check(Reach, complet: true) end,
            fn -> Herbrand.check!(Reach, complet: true) end,
            fn -> Herbrand.Check.diagnostics(Herbrand.Link.trace!(Reach), complet: true) end
          ] do
        error = assert_raise ArgumentError, call
        assert error.message =~ "a check takes no option `:complet`"
        assert error.message =~ "`:complete`"
      end
    end

    test "checks a program module as it declares, and as the options say" do
      # It reads nothing from outside, which a program an engine hosts must.
      assert {:error, [%Diagnostic{code: code}]} = Herbrand.check(Hosted)
      assert code == Codes.code(:no_live_input)
      assert {:ok, %Elaborated{}} = Herbrand.check(Unhosted)
      assert {:ok, %Elaborated{}} = Herbrand.check(Hosted, interface: false)
      assert {:error, [_]} = Herbrand.check(Constant)
    end

    test "answers rule modules that do not link as a program's faults are answered" do
      assert {:error, [%Diagnostic{severity: :error, code: code, help: help}]} =
               Herbrand.check(Misspelt)

      assert code == Codes.code(:unknown_relation)
      assert help == "did you mean `edge`?"
    end

    test "is of a rule module or a program module" do
      assert_raise ArgumentError, ~r/neither a rule module/, fn -> Herbrand.check(Enum) end
    end

    test "takes a program linked already, and one built as data" do
      linked = Herbrand.Link.trace!(Reach)
      assert {:ok, %Elaborated{} = elaborated} = Herbrand.check(linked)
      assert {:ok, %Elaborated{program: program}} = Herbrand.check(linked.program)
      assert program == elaborated.program
    end

    test "is the one `check/2`: the checker's own answers by another name" do
      # `Herbrand.Check.check/2` answered a list of diagnostics before it
      # answered a program. A caller written for the list is to fail by
      # name, not on a tuple it enumerates.
      Code.ensure_loaded!(Herbrand.Check)
      refute function_exported?(Herbrand.Check, :check, 2)
      refute function_exported?(Herbrand.Check, :check, 1)

      linked = Herbrand.Link.trace!(Reach)
      assert Herbrand.Check.elaborate(linked) == Herbrand.check(linked)
      assert Herbrand.Check.diagnostics(linked) == []
    end
  end

  describe "check!/2" do
    test "answers what `check/2` answers of a program that checks" do
      assert {:ok, elaborated} = Herbrand.check(Reach)
      assert Herbrand.check!(Reach) == elaborated
      assert Herbrand.check!(Unhosted) == elem(Herbrand.check(Unhosted), 1)
    end

    test "raises with every diagnostic of a program that is refused, and of one that does not link" do
      {:error, diagnostics} = Herbrand.check(Hosted)

      error = assert_raise Herbrand.Check.Error, fn -> Herbrand.check!(Hosted) end
      assert error.entry == Constant
      assert error.diagnostics == diagnostics
      assert error.message =~ "HerbrandTest.Constant does not check:"

      for %Diagnostic{severity: :error, code: code, message: message} <- diagnostics do
        assert error.message =~ "#{code} #{message}"
      end

      unlinked = assert_raise Herbrand.Check.Error, fn -> Herbrand.check!(Misspelt) end
      assert [%Diagnostic{code: "H0101", span: span}] = unlinked.diagnostics
      assert unlinked.message =~ "(#{span.file}:#{span.line})"
    end

    # Every case of the checker's table, as data: the two calls agree
    # on which programs check, and the exception carries the answer.
    test "raises exactly where `check/2` answers an error, over the checker's cases" do
      base = CheckCases.base()

      for {name, _errors, _warnings, source} <- CheckCases.cases() do
        program = Parser.parse_string!(base <> source).program

        case Herbrand.check(program, interface: false) do
          {:ok, elaborated} ->
            assert Herbrand.check!(program, interface: false) == elaborated, name

          {:error, diagnostics} ->
            error =
              assert_raise Herbrand.Check.Error, fn ->
                Herbrand.check!(program, interface: false)
              end

            assert {error.entry, error.diagnostics} == {nil, diagnostics}, name
            assert error.message =~ "the program does not check:", name
        end
      end
    end

    test "an exception is of a program refused" do
      assert_raise ArgumentError, ~r/a program with no error checks/, fn ->
        Herbrand.Check.Error.new(Reach, [
          %Diagnostic{severity: :warning, code: "H0311", message: "no output depends on it"}
        ])
      end
    end
  end

  describe "solve/3" do
    test "checks and solves on the reference engine, inputs named by atoms or strings" do
      expected = {:ok, %{"reaches" => [["a", "b"], ["a", "c"], ["b", "c"]]}}

      assert Herbrand.solve(Reach, %{edge: [["a", "b"], ["b", "c"]]}) == expected
      assert Herbrand.solve(Reach, %{"edge" => [["a", "b"], ["b", "c"]]}) == expected

      {:ok, elaborated} = Herbrand.check(Reach)
      assert Herbrand.solve(elaborated, %{edge: [["a", "b"], ["b", "c"]]}) == expected
    end

    test "an input named by an atom and by a string is given twice, and refused" do
      assert {:error, %Herbrand.Reference.Error{kind: :bad_input, message: message}} =
               Herbrand.solve(Reach, %{:edge => [["a", "b"]], "edge" => [["b", "c"]]})

      assert message =~ "rows are given for `edge` twice"
    end

    test "solves a program no engine could host, and one a program module declares" do
      assert Herbrand.solve(Constant, %{}) == {:ok, %{"out" => [["a"]]}}
      assert Herbrand.solve(Hosted, %{}) == {:ok, %{"out" => [["a"]]}}
    end

    test "answers the diagnostics of a program the checker refuses" do
      assert {:error, [%Diagnostic{}]} = Herbrand.solve(Misspelt, %{})
    end

    test "answers what the reference engine answers of rows that are not the program's" do
      assert {:error, %Herbrand.Reference.Error{kind: :bad_input}} =
               Herbrand.solve(Reach, %{nowhere: [["a"]]})
    end
  end

  test "explain/1 says what a code means" do
    code = Codes.code(:unknown_relation)
    assert Herbrand.explain(code) =~ "Write instead:"
    assert Herbrand.explain(code) == Codes.explain(:unknown_relation)
  end
end
