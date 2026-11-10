defmodule Herbrand.FlowLog.NamesTest do
  @moduledoc """
  `Herbrand.FlowLog.Names` held to FlowLog itself: each word FlowLog
  refuses as a name, and words it takes, are judged as its tool judges
  them.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.FlowLog.Names
  alias Herbrand.IR
  alias Herbrand.Test.Engines
  alias Herbrand.Test.Oracle

  # Every word Rust reserves or has reserved, in any edition, beside
  # words it only reads specially in places, and FlowLog's own.
  @words ~w[
    abstract as async await become box break const continue crate do dyn else enum extern
    false final fn for gen if impl in let loop macro match mod move mut override priv pub
    ref return self static struct super trait true try type typeof unsafe unsized use
    virtual where while yield
    union default auto raw safe macro_rules
    overridable append mutable count sum min max mean
    edge number symbol cat strlen
  ]

  defp program(relation) do
    """
    .decl e(x: number) mutable
    .input e
    .decl #{relation}(x: number)
    .output #{relation}
    #{relation}(x) :- e(x).
    """
  end

  describe "names" do
    test "a word of FlowLog's is no name, but for a variable written with `?`" do
      for word <- ~w[as fn overridable static append mutable True False count sum min max mean] do
        assert Names.keyword?(word)
        refute Names.spellable?(word)
        refute Names.spellable?("walk." <> word)
        refute Names.variable?(word)
        assert Names.variable?("?" <> word)
      end

      refute Names.keyword?("true")
      assert Names.spellable?("counted") and Names.spellable?("walk.reach")
    end

    test "a name is letters, digits and `_`, after a letter or one `_` and a letter" do
      for name <- ~w[x _x x1 X_y a_ ab__c], do: assert(Names.spellable?(name), name)
      for name <- ~w[_ __x _1 1x x? x-y é a..b] ++ [""], do: refute(Names.spellable?(name), name)
      refute Names.variable?("?1")
    end

    test "a relation of two columns named as a string test is read as the test" do
      assert Names.string_test("match", 2) == "match"
      assert Names.string_test("contains", 2) == "contains"
      assert Names.string_test("Match", 2) == "match"
      assert Names.string_test("walk.contains", 2) == "contains"
      assert Names.string_test("match", 1) == nil
      assert Names.string_test("match", 3) == nil
      assert Names.string_test("matches", 2) == nil
      assert Names.string_test("cat", 2) == nil
    end

    test "an output's field is its name in lower case" do
      assert Names.output_keyword("loop") == "loop"
      assert Names.output_keyword("Loop") == "loop"
      assert Names.output_keyword("walk.loop") == nil
      assert Names.output_keyword("loops") == nil
    end

    test "a relation's type is its name in Pascal case" do
      assert Names.type_alias("call_edge") == "CallEdge"
      assert Names.type_alias("call__edge") == "CallEdge"
      assert Names.type_alias("_call_Edge_") == "CallEdge"
      assert Names.type_alias("x_1") == "X1"
      assert Names.type_alias("self") == "Self"
      assert Names.type_alias("walk.reach") == "Walk·reach"
    end
  end

  describe "against FlowLog" do
    @describetag :flowlog
    @describetag :tmp_dir

    # FlowLog accepts the text and solves another program: the reason
    # the checker refuses the name and does not leave it to the engine.
    test "FlowLog reads an atom of a relation named `match` as its string test", %{tmp_dir: dir} do
      text = """
      .decl s(a: symbol, b: symbol) mutable
      .input s
      .decl match(a: symbol, b: symbol)
      .decl out(a: symbol, b: symbol)
      .output out
      match(a, b) :- s(a, b).
      out(a, b) :- s(a, b), match(a, b).
      """

      # Herbrand's own parser reads the text as FlowLog does, so the
      # program meant is made of the one it reads.
      read = Parser.parse_string!(text).program

      meant = %{
        read
        | statements:
            Enum.map(read.statements, fn
              %IR.Rule{body: [first, %IR.StringConstraint{} = test]} = rule ->
                atom = %IR.Atom{relation: "match", args: [test.left, test.right]}
                %{rule | body: [first, atom]}

              other ->
                other
            end)
      }

      assert Emit.emit(meant) == Emit.emit(read)
      inputs = %{"s" => [["a", "a"], ["a", "b"]]}

      assert Engines.reference(meant, inputs, check: false) ==
               {:ok, %{"out" => [["a", "a"], ["a", "b"]]}}

      path = Path.join(dir, "match.dl")
      File.write!(path, text)

      assert Engines.flowlog_file(path, meant, inputs, dir, timeout: 30_000) ==
               {:ok, %{"out" => [["a", "a"]]}}

      assert "H062" in for(
               %{severity: :error, code: code} <- Herbrand.Check.check(meant),
               do: code
             )
    end

    test "an output of each word is refused by FlowLog if and only if it is here", %{tmp_dir: dir} do
      tool = Oracle.tool()

      disagreements =
        @words
        |> Task.async_stream(
          fn word ->
            text = program(word)
            flowlog = Oracle.flowlog(tool, text, Path.join(dir, word <> ".dl"))

            herbrand =
              if Names.spellable?(word),
                do: Oracle.herbrand(Parser.parse_string!(text).program),
                else: {:reject, ["unspellable"]}

            {word, match?({:reject, _}, flowlog), match?({:reject, _}, herbrand)}
          end,
          timeout: 120_000
        )
        |> Enum.flat_map(fn
          {:ok, {_word, same, same}} -> []
          {:ok, differing} -> [differing]
        end)

      assert disagreements == []
    end
  end
end
