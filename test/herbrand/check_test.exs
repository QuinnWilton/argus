defmodule Herbrand.CheckTest do
  @moduledoc """
  `Herbrand.Check` case by case: a small program, the statements added
  to it, and the codes of what the check finds.

  The cases are a table (`Herbrand.Test.CheckCases`). Where there is a
  FlowLog engine every case is given to its tool too, which accepts
  exactly those the check finds no error of FlowLog's in
  (`Herbrand.FlowLog.CheckTest`): the table is where a question about
  what FlowLog does is answered once and kept.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Dl.Parser
  alias Herbrand.IR
  alias Herbrand.Test.CheckCases

  @base CheckCases.base()
  @cases CheckCases.cases()

  defp check(source, opts \\ []) do
    Check.diagnostics(Parser.parse_string!(@base <> source).program, opts)
  end

  defp codes(diagnostics, severity) do
    for %Diagnostic{severity: ^severity, code: code} <- diagnostics,
        severity == :error or code != "H0311",
        uniq: true,
        do: code
  end

  describe "the check finds" do
    for {name, errors, warnings, source} <- @cases do
      what = if errors == [], do: "nothing wrong", else: Enum.join(errors, ", ")

      test "#{what}: #{name}" do
        found = check(unquote(source))
        assert codes(found, :error) == unquote(errors)
        assert codes(found, :warning) == unquote(warnings)
      end
    end
  end

  defp found(diagnostics, code), do: Enum.filter(diagnostics, &(&1.code == code))

  defp rule(head, body), do: %IR.Rule{heads: [head], body: body}
  defp atom(relation, args), do: %IR.Atom{relation: relation, args: args}
  defp var(name), do: %IR.Var{name: name}

  # The base program with statements no file can spell.
  defp with_statements(statements) do
    %IR.Program{statements: base} = Parser.parse_string!(@base).program
    Check.diagnostics(%IR.Program{statements: base ++ statements})
  end

  describe "a float negated" do
    defp negating(value) do
      name = "Herbrand.CheckTest.Negates#{System.unique_integer([:positive])}"

      [{module, _binary}] =
        Code.compile_string(
          """
          defmodule #{name} do
            use Herbrand.Rules
            input weight(a: symbol, w: f64, n: number)
            relation neg(a: symbol, w: f64)
            output neg
            relation whole(a: symbol, n: number)
            output whole
            rule neg(a, #{value}), do: weight(a, w, _)
            rule whole(a, -n), do: weight(a, _, n)
          end
          """,
          "negates.ex"
        )

      linked = Herbrand.Link.trace!(module)

      {:ok, elaborated} = Check.elaborate(linked, interface: false)
      elaborated
    end

    @weights %{"weight" => [["a", 1.5, 2], ["b", -0.25, -3]]}
    @negated {:ok, %{"neg" => [["a", -1.5], ["b", 0.25]], "whole" => [["a", -2], ["b", 3]]}}

    # `-w` is written `0 - w`, and which zero is meant follows from the
    # type of `w`: the elaborated program says it, so every reader after
    # the checker reads one text.
    test "is negated as a float, and a whole number as a whole number" do
      elaborated = negating("-w")

      zeros =
        for %IR.Rule{heads: [%IR.Atom{args: [_, %IR.BinOp{op: :sub, left: zero}]}]} <-
              elaborated.program.statements,
            do: zero

      assert zeros == [%IR.Float{text: "0.0"}, %IR.Int{value: 0}]

      assert Herbrand.Reference.solve(elaborated, @weights) == @negated

      assert Herbrand.Test.Answers.hosted(elaborated.program, @weights) == @negated

      assert Herbrand.FlowLog.Emit.emit(Herbrand.Pass.lower(elaborated, :flowlog).program) =~
               "0.0 - w"
    end

    test "is the same program with the float's zero written out" do
      assert Herbrand.Reference.solve(Herbrand.TestCheck.check!(negating("0.0 - w")), @weights) ==
               @negated

      assert negating("0.0 - w").program == negating("-w").program
    end
  end

  describe "two relations at fault together" do
    # Enough outputs that a map of them is no longer in its keys' order.
    @fillers Enum.map_join(1..40, fn i ->
               ".decl filler#{i}(x: number)\n.output filler#{i}\nfiller#{i}(x) :- e(x, _).\n"
             end)

    test "are named in the order they are declared, however many the program declares" do
      for {first, second} <- [{"zed_1", "zed1"}, {"zed1", "zed_1"}, {"a_1", "a1"}, {"a1", "a_1"}] do
        found =
          check(
            @fillers <>
              """
              .decl #{first}(x: number)
              .output #{first}
              #{first}(x) :- e(x, _).
              .decl #{second}(x: number)
              .output #{second}
              #{second}(x) :- e(x, _).
              """
          )

        assert [%Diagnostic{message: message}] = found(found, "H1303")
        assert message =~ "both `#{first}` and `#{second}`"
      end
    end

    test "two outputs written to one file are one fault" do
      found =
        check("""
        .decl one(x: number)
        .output one(filename="same.csv")
        one(x) :- e(x, _).
        .decl other(x: number)
        .output other(filename="same.csv")
        other(x) :- e(x, _).
        """)

      assert [%Diagnostic{message: message}] = found(found, "H1206")
      assert message =~ "two output relations are written to `same.csv`"
    end
  end

  describe "what no file can hold" do
    test "a name that is a word of FlowLog's" do
      relation = %IR.Relation{
        name: "count",
        fields: [%IR.Field{name: "sum", type: {:named, "mean"}}]
      }

      diagnostics =
        with_statements([
          %IR.TypeDecl{name: "mean", kind: :subtype, type: :int32},
          relation,
          rule(atom("count", [%IR.Cast{expr: var("max"), type: {:named, "mean"}}]), [
            atom("e", [var("max"), %IR.Wildcard{}])
          ]),
          rule(atom("out", [var("x"), var("x")]), [
            atom("count", [var("y")]),
            %IR.Compare{op: :eq, left: var("x"), right: %IR.Cast{expr: var("y"), type: :int32}}
          ])
        ])

      messages =
        for %Diagnostic{severity: :error} = found <- found(diagnostics, "H1301"),
            do: found.message

      assert Enum.sort(messages) == [
               "FlowLog's program text cannot name a column `sum`",
               "FlowLog's program text cannot name a relation `count`",
               "FlowLog's program text cannot name a type `mean`",
               "FlowLog's program text cannot name a variable `max`"
             ]

      assert [] =
               for(
                 %Diagnostic{severity: :error, code: code} <- diagnostics,
                 code != "H1301",
                 do: code
               )
    end

    test "a column named with a word of FlowLog's, wherever it stands" do
      fields = fn names -> Enum.map(names, &%IR.Field{name: &1, type: :int32}) end
      args = [var("a"), var("b"), var("c")]

      # The column in an input, in a relation derived from it and in an
      # output, first, between and last.
      for kind <- [:input, :derived, :output], at <- 0..2 do
        named = List.replace_at(~w[p q r], at, "count")
        columns = fn relation -> fields.(if relation == kind, do: named, else: ~w[p q r]) end

        diagnostics =
          with_statements([
            %IR.Relation{name: "given", fields: columns.(:input), mode: :mutable},
            %IR.Input{relation: "given"},
            %IR.Relation{name: "mid", fields: columns.(:derived)},
            %IR.Relation{name: "shown", fields: columns.(:output)},
            %IR.Output{relation: "shown"},
            rule(atom("mid", args), [atom("given", args)]),
            rule(atom("shown", args), [atom("mid", args)])
          ])

        assert [%Diagnostic{severity: :error} = found] = found(diagnostics, "H1301")
        assert found.message == "FlowLog's program text cannot name a column `count`"

        assert found.notes == [
                 "`count` is a word of FlowLog's own",
                 "the language reserves no name: this is the engine's limit"
               ]

        assert found.help == "name it otherwise: `count_`, say"
        assert codes(diagnostics, :error) == ["H1301"]
      end
    end

    test "a column named as a keyword but for its case, or with one inside it, is a column" do
      for name <- ~w[Count counted true number min_ Max] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: "mid",
              fields: [%IR.Field{name: name, type: :int32}, %IR.Field{name: "p", type: :int32}]
            },
            rule(atom("mid", [var("x"), var("y")]), [atom("e", [var("x"), var("y")])]),
            rule(atom("out", [var("x"), var("y")]), [atom("mid", [var("x"), var("y")])])
          ])

        assert {name, codes(diagnostics, :error)} == {name, []}
      end
    end

    test "a name that is no identifier" do
      diagnostics =
        with_statements([
          rule(atom("out", [var("x?"), var("?y")]), [atom("e", [var("x?"), var("?y")])])
        ])

      assert [%Diagnostic{message: message, notes: [note | _]}] = found(diagnostics, "H1301")
      assert message == "FlowLog's program text cannot name a variable `x?`"
      assert note =~ "letters"
    end

    test "a relation of two columns that FlowLog reads as a string test" do
      for name <- ~w[match contains Match] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: name,
              fields: [
                %IR.Field{name: "a", type: :int32},
                %IR.Field{name: "b", type: :int32}
              ]
            },
            rule(atom(name, [var("x"), var("y")]), [atom("e", [var("x"), var("y")])]),
            rule(atom("out", [var("x"), var("y")]), [atom(name, [var("x"), var("y")])])
          ])

        assert [%Diagnostic{severity: :error, message: message, help: help}] =
                 found(diagnostics, "H1304")

        assert message == "FlowLog's program text reads an atom of `#{name}` as its string test"
        assert help == "name it otherwise: `#{name}_`, say"
      end
    end

    test "a relation named as a string test with one column or three is a relation" do
      for fields <- [["a"], ["a", "b", "c"]], name <- ~w[match contains] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: name,
              fields: Enum.map(fields, &%IR.Field{name: &1, type: :int32})
            },
            rule(atom(name, Enum.map(fields, fn _ -> var("x") end)), [
              atom("e", [var("x"), %IR.Wildcard{}])
            ]),
            rule(atom("out", [var("x"), var("x")]), [
              atom(name, Enum.map(fields, fn _ -> var("x") end))
            ])
          ])

        assert found(diagnostics, "H1304") == []
        assert codes(diagnostics, :error) == []
      end
    end

    test "a function's name is a relation's too" do
      for name <- ~w[cat strlen substr ord to_string to_number hash] do
        diagnostics =
          with_statements([
            %IR.Relation{
              name: name,
              fields: [
                %IR.Field{name: "a", type: :int32},
                %IR.Field{name: "b", type: :int32}
              ]
            },
            rule(atom(name, [var("x"), var("y")]), [atom("e", [var("x"), var("y")])]),
            rule(atom("out", [var("x"), var("y")]), [atom(name, [var("x"), var("y")])])
          ])

        assert codes(diagnostics, :error) == []
      end
    end

    test "is no fault of a program no engine hosts" do
      %IR.Program{statements: base} = Parser.parse_string!(@base).program

      program = %IR.Program{
        statements:
          base ++
            [
              rule(atom("out", [var("count"), var("count")]), [
                atom("e", [var("count"), %IR.Wildcard{}])
              ]),
              %IR.Relation{name: "loop", fields: [%IR.Field{name: "x", type: :int32}]},
              %IR.Output{relation: "loop"},
              rule(atom("loop", [var("x")]), [atom("e", [var("x"), %IR.Wildcard{}])])
            ]
      }

      assert Enum.filter(Check.diagnostics(program, interface: false), &Diagnostic.error?/1) == []
      assert ["H1301", "H1302"] = program |> Check.diagnostics() |> codes(:error) |> Enum.sort()
    end

    test "a `_` in a head is a column nothing derives" do
      diagnostics =
        with_statements([
          rule(atom("out", [var("x"), %IR.Wildcard{}]), [atom("e", [var("x"), %IR.Wildcard{}])])
        ])

      assert [%Diagnostic{severity: :error, message: message}] = found(diagnostics, "H0604")
      assert message =~ "`_` stands in a head"
    end

    test "an aggregate of what is not a number" do
      sum = %IR.Aggregate{op: :sum, target: var("b"), body: [atom("s", [var("a"), var("b")])]}

      diagnostics =
        with_statements([
          rule(atom("outs", [var("a")]), [
            atom("s", [var("a"), %IR.Wildcard{}]),
            %IR.Compare{op: :gt, left: sum, right: %IR.Int{value: 1}}
          ])
        ])

      assert [%Diagnostic{severity: :error, message: message}] = found(diagnostics, "H0415")
      assert message == "`sum` is taken of a `symbol`, which is not a number"
    end

    test "the least string of a body is refused with what keeps one: a lattice column" do
      least = %IR.Aggregate{op: :min, target: var("b"), body: [atom("s", [var("a"), var("b")])]}

      diagnostics =
        with_statements([
          rule(atom("outs", [var("m")]), [
            atom("s", [var("a"), %IR.Wildcard{}]),
            %IR.Compare{op: :eq, left: var("m"), right: least}
          ])
        ])

      assert [%Diagnostic{message: message, help: help}] = found(diagnostics, "H0415")
      assert message == "`min` is taken of a `symbol`, which is not a number"

      assert help ==
               "an aggregate orders numbers only; a lattice column keeps the least string " <>
                 "of each group, by the strings' bytes: derive the strings into a relation " <>
                 "with a `min(symbol)` column, and read that"

      # What the help says checks, and FlowLog's text spells it.
      kept =
        Parser.parse_string!(
          @base <>
            """
            .decl first(a: symbol, b: min<symbol>)
            first(a, b) :- s(a, b).
            outs(m) :- first(_, m).
            """
        ).program

      assert Enum.filter(Check.diagnostics(kept), &Diagnostic.error?/1) == []
    end

    test "an aggregate's variable that no atom of it binds" do
      count = %IR.Aggregate{
        op: :count,
        body: [
          atom("e", [var("x"), %IR.Wildcard{}]),
          %IR.Compare{op: :gt, left: var("z"), right: %IR.Int{value: 1}}
        ]
      }

      diagnostics =
        with_statements([
          rule(atom("out", [var("x"), var("n")]), [
            atom("e", [var("x"), %IR.Wildcard{}]),
            %IR.Compare{op: :eq, left: var("n"), right: count}
          ])
        ])

      assert [%Diagnostic{message: message}] = found(diagnostics, "H0608")
      assert message == "`z` is read inside `count` and bound by no atom there"
    end
  end

  describe "a component's rule" do
    @component """
    .comp Walk {
      .decl seed(x: number)
      .decl reach(x: number, y: number)
      reach(x, z) :- seed(x).
    }
    .init one = Walk
    .init two = Walk
    one.seed(x) :- e(x, _).
    two.seed(x) :- e(x, _).
    """

    test "is reported once, whatever the number of instances it is made in" do
      assert [%Diagnostic{severity: :warning}] = found(check(@component), "H0601")
    end

    test "is in error if it is in any instance an output depends on" do
      diagnostics = check(@component <> "out(x, y) :- two.reach(x, y).\n")
      assert [%Diagnostic{severity: :error, notes: notes}] = found(diagnostics, "H0601")
      refute Enum.any?(notes, &(&1 =~ "no output depends on this rule"))
    end

    test "that no output depends on is warned of, and said to be dead" do
      assert [%Diagnostic{severity: :warning, notes: notes}] = found(check(@component), "H0601")
      assert List.last(notes) =~ "no output depends on this rule, so FlowLog does not check it"
    end

    test "names its relations as the flat program does" do
      diagnostics = check(@component <> "out(x, y) :- two.reach(x, y), one.reach(y, \"a\").\n")
      assert [%Diagnostic{message: message}] = found(diagnostics, "H0402")
      assert message == "a string is given where `one.reach.y` holds a `number`"
    end
  end

  describe "warnings" do
    test "a variable used once, outside a count" do
      diagnostics =
        check("out(x, y) :- e(x, y), e(z, _).\nout(x, n) :- e(x, _), n = count : e(x, k).\n")

      assert [%Diagnostic{severity: :warning, message: message, help: help}] =
               found(diagnostics, "H0613")

      assert message == "the variable `z` is used once in this rule"
      assert help == "write `_`, or `_z` to keep the word, or leave the field out"
    end

    test "not a head's variable an inline relation's rule leaves to its reader" do
      source = fn inline ->
        """
        defmodule Herbrand.CheckTest.Left#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          input e(x: symbol, y: symbol)
          relation origin(x: symbol, y: symbol, from: symbol)#{inline}
          rule origin(x, y, ""), do: x != "none"
          relation out(x: symbol, from: symbol)
          output out
          rule out(x, from), do: e(x, y) and origin(x, y, from)
        end
        """
      end

      compile = fn source ->
        ExUnit.CaptureIO.with_io(:stderr, fn ->
          [{module, _binary}] = Code.compile_string(source)
          module
        end)
      end

      # `y` is whatever the reader has there: the rule says nothing of it.
      {module, warned} = compile.(source.(", inline: true"))
      # Whatever tests beside this one warn of, nothing is said of this module.
      refute warned =~ inspect(module)
      assert Check.diagnostics(Herbrand.Link.trace!(module)) == []

      # A computed relation derives every column, and neither has a value.
      assert_raise CompileError, ~r/the head's variable `x` is bound by no literal/, fn ->
        compile.(source.(""))
      end
    end

    test "a relation no output depends on, unless it is an input or an output" do
      diagnostics =
        check(
          ".decl aside(x: number)\naside(x) :- e(x, _).\n.decl spare(x: number) mutable\n.input spare\n"
        )

      assert [%Diagnostic{severity: :warning, message: message}] = found(diagnostics, "H0311")
      assert message == "no output depends on relation `aside`"
    end

    test "do not make a program one with errors" do
      diagnostics = check("e(x, y) :- out(y, x).\n")
      assert [_derived_input] = found(diagnostics, "H0310")
      refute Check.errors?(diagnostics)
      assert Check.errors?(check("out(x, z) :- e(x, _).\n"))
    end
  end

  describe "help" do
    test "names the nearest relation to one that is not declared" do
      assert [%Diagnostic{message: message, help: help}] =
               found(check("out(x, y) :- e(x, y), ouy(x, y).\n"), "H0101")

      assert message == "no relation is named `ouy`"
      assert help == "did you mean `out`?"
    end

    test "is what to write instead when nothing is near" do
      assert [%Diagnostic{help: help}] = found(check(".output nowhere_at_all\n"), "H0101")
      assert help == Herbrand.Diagnostic.Codes.fix(:unknown_relation)
    end

    test "names the nearest type" do
      diagnostics = check(".type Pair = (a: symbol, b: number)\n.decl p(x: Pare)\n")
      assert [%Diagnostic{help: "did you mean `Pair`?"}] = found(diagnostics, "H0303")
    end
  end

  describe "the interface an engine needs" do
    test "is not asked of a program checked without it" do
      source = ".decl i2(x: number)\n.input i2\nout(x, x) :- i2(x).\n"
      assert [%Diagnostic{message: message}] = found(check(source), "H1202")
      assert message == "input relation `i2` is not declared `mutable`"
      assert found(check(source, interface: false), "H1202") == []
    end

    test "is at least one input and one output that something depends on" do
      program = Parser.parse_string!(".decl r(x: number)\n.output r\nr(1).\n").program

      assert [%Diagnostic{message: message, span: nil}] =
               found(Check.diagnostics(program), "H1204")

      assert message == "the program reads no input relation that anything depends on"
      assert Check.diagnostics(program, interface: false) == []
    end

    test "is no use to a program with no output at all" do
      program = Parser.parse_string!(".decl r(x: number)\nr(1).\n").program

      assert [%Diagnostic{message: "the program has no output" <> _} | _] =
               found(Check.diagnostics(program, interface: false), "H0309")
    end
  end

  test "a unit that is not a whole program is not checked" do
    named = %IR.Program{
      statements: [%IR.Fact{relation: "edge", args: {:named, [{"from", %IR.Str{value: "a"}}]}}]
    }

    assert_raise ArgumentError, ~r/`edge` names its arguments/, fn -> Check.diagnostics(named) end

    including = Parser.parse_string!(~s(.include "other.dl"\n), includes: :keep).program

    assert_raise ArgumentError, ~r/still includes "other.dl"/, fn ->
      Check.diagnostics(including)
    end
  end

  test "a program that was not linked from modules has diagnostics with no place" do
    assert [_ | _] =
             diagnostics = check("out(x, z) :- e(x, _), !e(z, z).\nout(1, \"a\") :- e(1, 1).\n")

    assert Enum.all?(diagnostics, &(&1.span == nil and &1.labels == []))
  end
end
