defmodule Herbrand.ClosedTypesTest do
  @moduledoc """
  Closed types (`type restart :: one_of("permanent", "transient")`): a
  subtype of `symbol` whose members the checker holds every written
  string to (`H0505`), in each place a rule or a fact can write one, and
  which is a plain subtype to everything after the checker.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Link
  alias Herbrand.Pass
  alias Herbrand.Reference

  defmodule Base do
    @moduledoc false
    use Herbrand.Rules

    type restart :: one_of("permanent", "transient", "temporary")
    type kept :: subtype(restart)
    type child :: record(name: symbol, restart: restart)
    type policy :: always(restart: restart) | never()

    input spec(name: symbol, restart: restart)
    input raw(name: symbol, text: symbol)

    relation kept(name: symbol, restart: kept)
    relation child(child: child)
    relation policy(name: symbol, policy: policy)
    relation default(restart: restart)
    relation out(name: symbol)

    fact default("permanent")

    output out
  end

  defmodule Plain do
    @moduledoc false
    use Herbrand.Rules

    type restart :: one_of("permanent", "transient", "temporary")

    input spec(name: symbol, restart: restart)
    relation out(name: symbol)
    rule out(n), do: spec(n, "permanent")
    output out
  end

  # The base's statements and the rules a source spells, as a program.
  defp program(source) do
    name = Module.concat(__MODULE__, "Case#{System.unique_integer([:positive])}")

    [{module, _binary}] =
      Code.compile_string("""
      defmodule #{inspect(name)} do
        use Herbrand.Rules
        include Herbrand.ClosedTypesTest.Base
        #{source}
      end
      """)

    Link.link!(module)
  end

  defp errors(program), do: program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)
  # The faults of the rules themselves: a program whose one rule is at
  # fault has no output anything derives, which is said too (`H1204`, `H1205`).
  defp codes(source),
    do:
      (source |> program() |> errors() |> Enum.map(& &1.code) |> Enum.uniq()) --
        ["H1204", "H1205"]

  describe "a member written where the type is held" do
    test "checks, in every place" do
      assert codes("""
             rule out(n), do: spec(n, "permanent")
             rule out(n), do: spec(n, r) and r != "temporary"
             rule out(n), do: spec(n, r) and not default(r) and not spec(n, "transient")
             rule kept(n, as("transient", kept)), do: raw(n, _)
             rule child({n, "permanent"}), do: raw(n, _)
             rule policy(n, {:always, "temporary"}), do: raw(n, _)
             rule out(n), do: policy(n, {:always, "transient"})
             rule out(n), do: policy(n, p) and p != {:always, "permanent"}
             rule out(n), do: child(c) and (c = {n, "permanent"})
             rule out(n), do: spec(n, r) and ((r = "permanent") or (r = "transient"))
             rule out(n), do: raw(n, _) and 0 < count(spec(n, "permanent"))
             fact default("transient")
             """) == []
    end

    test "a string where no closed type is held is any string" do
      assert codes("""
             rule out(n), do: raw(n, "permanet")
             rule out(n), do: raw(n, t) and t != "anything"
             """) == []
    end
  end

  describe "a string that is no member" do
    test "in a positive atom, with the member it is nearest to" do
      assert [%Diagnostic{code: "H0505", message: message, help: help, notes: [note]}] =
               errors(program(~s|rule out(n), do: spec(n, "permanet")|))

      assert message == ~s|"permanet" is no member of the closed type `restart`|
      assert help == "did you mean `permanent`?"
      assert note == ~s|`restart` is one of "permanent", "transient", "temporary"|
    end

    test "in each place a rule or a fact writes one" do
      for source <- [
            ~s|rule out(n), do: spec(n, r) and (r = "permanet")|,
            ~s|rule out(n), do: spec(n, r) and r != "permanet"|,
            ~s|rule out(n), do: spec(n, r) and "permanet" != r|,
            ~s|rule out(n), do: raw(n, _) and not spec(n, "permanet")|,
            ~s|rule out(n), do: raw(n, _) and 0 < count(spec(n, "permanet"))|,
            ~s|rule default("permanet"), do: raw(_, _)|,
            ~s|fact default("permanet")|,
            ~s|rule kept(n, as("permanet", kept)), do: raw(n, _)|,
            ~s|rule out(n), do: kept(n, "permanet")|,
            ~s|rule child({n, "permanet"}), do: raw(n, _)|,
            ~s|rule out(n), do: child(c) and (c = {n, "permanet"})|,
            ~s|rule out(n), do: child(child: {n, "permanet"})|,
            ~s|rule policy(n, {:always, "permanet"}), do: raw(n, _)|,
            ~s|rule out(n), do: policy(n, {:always, "permanet"})|,
            ~s|rule out(n), do: policy(n, p) and p != {:always, "permanet"}|,
            ~s|rule out(n), do: spec(n, r) and ((r = "permanent") or (r = "permanet"))|
          ] do
        assert codes(source) == ["H0505"], source
      end
    end
  end

  describe "a variable" do
    test "of plain `symbol` reaches the type by no cast: it could be any string" do
      assert codes("rule default(t), do: raw(_, t)") == ["H0503"]
      assert codes("rule default(as(t, restart)), do: raw(_, t)") == ["H0508"]
      assert codes(~s|rule out(n), do: raw(n, t) and (as(t, restart) = "permanent")|) == ["H0508"]
      assert codes(~s|rule default(r <> "ly"), do: spec(_, r)|) == ["H0508"]

      # A member written out is the type's own value, under a cast too, and
      # a value of the type is carried and compared as it is.
      assert codes(~s|rule default(as("transient", restart)), do: raw(_, _)|) == []
      assert codes(~s|rule out(n), do: raw(n, t) and spec(n, r) and (t = as(r, symbol))|) == []
    end
  end

  describe "the declaration" do
    test "is a subtype of `symbol` that holds its members" do
      assert %IR.TypeDecl{kind: :subtype, type: :symbol, members: members} =
               Enum.find(
                 Base.__herbrand__(:ir).statements,
                 &match?(%IR.TypeDecl{name: "restart"}, &1)
               )

      assert members == ["permanent", "transient", "temporary"]
    end

    test "says how it is written when it is not" do
      for {source, message} <- [
            {~s|type t :: one_of()|, "lists its members"},
            {~s|type t :: one_of("a", 1)|, "lists its members"},
            {~s|type t :: one_of("a", "a")|, ~s|lists `"a"` twice|}
          ] do
        assert_raise CompileError, ~r/#{Regex.escape(message)}/, fn ->
          Code.compile_string("""
          defmodule #{inspect(__MODULE__)}.Bad#{System.unique_integer([:positive])} do
            use Herbrand.Rules
            #{source}
          end
          """)
        end
      end
    end

    test "built as data, is held to the same" do
      relation = %IR.Relation{name: "r", fields: [%IR.Field{name: "x", type: :symbol}]}

      for {decl, why} <- [
            {%IR.TypeDecl{name: "t", kind: :subtype, type: :int32, members: ["a"]},
             "subtype of `number`"},
            {%IR.TypeDecl{name: "t", kind: :subtype, type: :symbol, members: []},
             "lists no members"},
            {%IR.TypeDecl{name: "t", kind: :subtype, type: :symbol, members: ["a", "a"]}, "twice"}
          ] do
        program = %IR.Program{statements: [decl, relation, %IR.Input{relation: "r"}]}

        assert [%Diagnostic{message: message}] =
                 Enum.filter(errors(program), &(&1.code == "H0506"))

        assert message =~ why
      end
    end
  end

  describe "after the checker" do
    test "the type is a `symbol`: FlowLog's text names it a subtype and no member" do
      program = program(~s|rule out(n), do: spec(n, "permanent")|)

      text =
        Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program
        |> Emit.emit()
        |> IO.iodata_to_binary()

      assert text =~ ".type restart <: symbol"
      refute text =~ "transient"
    end

    test "lowered for FlowLog the program is the one its text spells: no type lists members" do
      program = Link.link!(Plain)
      assert Pass.used(program) == [:closed]

      lowered = Pass.lower(Herbrand.TestCheck.check!(program), :flowlog).program
      assert :closed not in Pass.used(lowered)

      # Nothing but the members is different, and what the checker held
      # of the written program it has no more to hold of this one.
      restore = fn statements ->
        Enum.map(statements, fn
          %IR.TypeDecl{} = decl -> %{decl | members: nil}
          other -> other
        end)
      end

      assert lowered.statements == restore.(program.statements)
      assert errors(lowered) == []

      text = lowered |> Emit.emit() |> IO.iodata_to_binary()
      assert Herbrand.Dl.Parser.parse_string!(text).program == lowered

      # The reference engine holds closed types, and is given the program as written.
      assert Pass.lower(Herbrand.TestCheck.check!(program), :reference).program == program
    end

    test "a linked program lowered keeps each statement's module" do
      name = Module.concat(__MODULE__, "Linked#{System.unique_integer([:positive])}")

      [{module, _binary}] =
        Code.compile_string("""
        defmodule #{inspect(name)} do
          use Herbrand.Rules
          include Herbrand.ClosedTypesTest.Base
          rule out(n), do: spec(n, "permanent")
        end
        """)

      # Base holds a union too, which is lowered beside the closed type.
      linked = Link.trace!(module)
      assert :closed in Pass.used(linked.program)
      lowered = Pass.lower(Herbrand.TestCheck.check!(linked), [:instance_names, :constructors])

      assert length(lowered.program.statements) == length(linked.program.statements)
      assert lowered.origins == linked.origins
    end
  end

  describe "the rows an input is given" do
    defmodule Given do
      @moduledoc false
      use Herbrand.Rules

      type restart :: one_of("permanent", "transient", "temporary")
      type kept :: subtype(restart)
      type child :: record(name: symbol, restart: restart)
      type policy :: always(restart: restart) | as_of(child: child) | never()
      type policies :: list(policy)

      input spec(name: symbol, restart: restart)
      input held(name: symbol, restart: kept)
      input policy(name: symbol, policies: policies)
      input unread(restart: restart)

      relation out(name: symbol)
      rule out(n), do: spec(n, r) and r != "permanent"
      rule out(n), do: held(n, _)
      rule out(n), do: policy(_, [{:as_of, {n, _}} | _])
      rule out(n), do: policy(n, [{:always, _} | _])
      output out
    end

    @given %{"spec" => [], "held" => [], "policy" => [], "unread" => []}

    defp given(rows) do
      checked = Herbrand.TestCheck.check!(Link.link!(Given))
      {:ok, prepared} = Herbrand.FlowLog.prepare(checked)
      rows = Map.merge(@given, rows)
      {Reference.solve(checked, rows), Herbrand.FlowLog.inputs(prepared, rows)}
    end

    test "are read where every string a closed type holds is a member" do
      assert {{:ok, %{"out" => [["b"], ["c"], ["d"], ["e"]]}}, {:ok, _files}} =
               given(%{
                 "spec" => [["a", "permanent"], ["b", "transient"]],
                 "held" => [["c", "temporary"]],
                 "policy" => [
                   ["e", [{:always, "transient"}, {:never}]],
                   ["f", []],
                   ["g", [{:as_of, {"d", "permanent"}}]]
                 ]
               })
    end

    for {where, rows, column, type} <- [
          {"in a column of the type", %{"spec" => [["a", "permanent"], ["b", "whatever"]]},
           "column 2, `restart`, of the input `spec`", "restart"},
          {"in a column of a subtype of it", %{"held" => [["b", "whatever"]]},
           "column 2, `restart`, of the input `held`", "restart"},
          {"in a record's field in a union value",
           %{"policy" => [["b", [{:as_of, {"c", "whatever"}}]]]},
           "column 2, `policies`, of the input `policy`", "restart"},
          {"in a union value in a list",
           %{"policy" => [["b", [{:never}, {:always, "whatever"}]]]},
           "column 2, `policies`, of the input `policy`", "restart"}
        ] do
      test "are refused for a string that is no member #{where}, by input, column and string" do
        assert {{:error, %Reference.Error{kind: :bad_input, message: message}},
                {:error, {:bad_input, message}}} = given(unquote(Macro.escape(rows)))

        assert message =~ ~s|"whatever" is given in #{unquote(column)}|
        assert message =~ "no member of the closed type `#{unquote(type)}`"
        assert message =~ ~s|one of "permanent", "transient", "temporary"|
      end
    end

    test "are not read of an input no output depends on, as none of its rows is" do
      assert {{:ok, %{"out" => []}}, {:ok, _files}} = given(%{"unread" => [["whatever"]]})
    end

    test "that are no rows of the relation are refused as that, as before" do
      assert {{:error, %Reference.Error{kind: :bad_input, message: message}},
              {:error, {:bad_input, message}}} = given(%{"spec" => [["a"]]})

      assert message =~ ~s|["a"] is given as row 1 of the input `spec`|
      assert message =~ "holds 1 value where the relation has 2 columns (`name`, `restart`)"
    end
  end
end
