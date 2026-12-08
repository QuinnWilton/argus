defmodule Herbrand.RulesAttributesTest do
  @moduledoc """
  A module attribute read in a statement (`Herbrand.Rules`,
  "Expressions"), held to the constant it stands for.

  A module is generated once and written twice: with its constants
  where they stand, and with any of them read from an attribute set
  above the statement. The two are one module, statement for statement
  and line for line, wherever a statement holds a constant: a rule's
  head, an atom by position and by field, a comparison, an expression,
  a string test, an aggregate's body, a union's value and a list, a
  fact and a table of facts, a rule's tier, a limit's rows, an output's
  file, and a type's bound, its list's length and its members. An
  attribute that holds no constant, or none at all, is refused by its
  name and by what it holds.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.Property

  # A module's text with a constant wherever `<<name>>` stands. A slot
  # named twice is one constant read twice.
  @template """
  <<attributes>>
  type mark :: note(text: symbol, weight: number) | none()
  type marks :: list(mark, max: <<u2>>), bound: <<u3>>
  type grade :: one_of("z", <<s11>>)
  input b(x: number, w: f64, s: symbol, ok: bool)
  relation kept(s: symbol, n: number)
  relation marked(s: symbol, marks: marks)
  relation out(x: number, s: symbol, w: f64, ok: bool, mark: mark)
  output out, file: <<s12>>
  limit kept, <<u4>>

  fact kept(<<s1>>, <<n1>>)
  fact kept(s: <<s2>>, n: <<n2>>)
  facts kept: [{<<s1>>, <<n3>>}, {"z", <<n1>>}], marked: [{<<s3>>, [{:note, <<s2>>, <<n2>>}]}]

  rule out(x + <<n4>>, <<s4>>, <<f1>>, <<b1>>, {:note, <<s5>>, <<n5>>}) do
    b(x, w, s, <<b2>>)
    kept(s: <<s6>>, n: n)
    marked(<<s3>>, [{:note, _, <<n2>>} | _])
    x > <<n6>>
    w < <<f2>> * 2.0
    y = x * <<n7>> + n - <<n4>>
    y != -<<u1>>
    matches?(s, <<p1>>) or contains?(s, <<s7>>) or (s = <<s8>>)
    c = count(kept(<<s9>>, _) and b(_, _, _, <<b3>>))
    c >= <<n9>>
    kept(s <> <<s10>>, x + <<n10>>)
  end

  rule out(x, "late", 0.0, true, {:none}), tier: <<u5>> do
    b(x, _, _, _)
  end
  """

  @slots Regex.scan(~r/<<([a-z]+\d+)>>/, @template) |> Enum.map(&List.last/1) |> Enum.uniq()

  defp held("n" <> _), do: integer(-9..9)
  defp held("u" <> _), do: integer(0..9)
  defp held("f" <> _), do: member_of([0.0, 1.5, -0.5, 2.0e10, -1.0e-3, 100.0])
  defp held("b" <> _), do: boolean()
  defp held("p" <> _), do: member_of(["a.*", ".", "[ab]+"])
  defp held("s" <> _), do: member_of(["a", "", "ab", "two words", ~S|q"uote|, "é", "\#{x}"])

  # Each slot's constant, and whether an attribute holds it.
  defp slots do
    @slots
    |> Map.new(&{&1, tuple({held(&1), boolean()})})
    |> fixed_map()
  end

  # The module's statements. `attributes?` is whether the slots that
  # may be attributes are: where it is false every constant is written
  # where it stands, and a comment holds each attribute's line.
  defp source(slots, attributes?) do
    set =
      for name <- @slots, {value, true} <- [Map.fetch!(slots, name)] do
        if attributes?, do: "@#{name} #{inspect(value)}", else: "# #{name}"
      end

    Regex.replace(~r/<<([a-z]+\d*)>>/, @template, fn
      _all, "attributes" ->
        Enum.join(set, "\n")

      _all, name ->
        case Map.fetch!(slots, name) do
          {_value, true} when attributes? -> "@#{name}"
          {value, _attribute?} -> inspect(value)
        end
    end)
  end

  defp compile(statements) do
    Code.with_diagnostics(fn ->
      Code.compile_string(
        """
        defmodule Herbrand.RulesAttributesTest.Rules#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          #{statements}
        end
        """,
        "attributes.ex"
      )
    end)
  end

  defp compiled(statements) do
    {[{module, _beam}], diagnostics} = compile(statements)
    {module, diagnostics}
  end

  defp compile_error(statements) do
    assert_raise CompileError, fn -> compile(statements) end
  end

  property "an attribute read in a rule or a fact is the constant it holds" do
    check all(slots <- slots(), max_runs: Property.runs(60)) do
      {written, []} = compiled(source(slots, false))
      {read, diagnostics} = compiled(source(slots, true))

      # An attribute a rule reads is read: Elixir warns of none as set
      # and never used.
      assert diagnostics == [], source(slots, true)
      assert read.__herbrand__(:ir) == written.__herbrand__(:ir), source(slots, true)
      assert read.__herbrand__(:spans) == written.__herbrand__(:spans)
      assert read.__herbrand__(:digest) == written.__herbrand__(:digest)
    end
  end

  # What no constant of the language spells, as Elixir writes it.
  defp no_constant do
    one_of([
      member_of([":fast", "nil", "%{a: 1}", "{1, 2}", ~S|~c"chars"|, "1..3", "<<255>>"]),
      map(list_of(integer(), max_length: 3), &inspect/1),
      map(list_of(member_of(~w["a" :b 1.5]), max_length: 3), &"[#{Enum.join(&1, ", ")}]"),
      map(atom(:alphanumeric), &inspect/1)
    ])
    |> filter(&(&1 not in ["true", "false"]))
  end

  defp read_in do
    member_of([
      "rule out(x, @held), do: b(x)",
      "rule out(x, 1), do: b(x) and x > @held",
      "rule out(x, y), do: b(x) and c(@held, y)",
      "rule out(x, n), do: b(x) and n = count(c(x, @held))",
      "rule out(x, 1), do: b(x) and not c(x, @held)",
      "fact c(1, @held)",
      "facts c: [{1, 2}, {@held, 3}]"
    ])
  end

  property "an attribute that holds no constant is refused by its name and what it holds" do
    check all(held <- no_constant(), statement <- read_in(), max_runs: Property.runs(60)) do
      error = compile_error("@held #{held}\n#{statement}")
      {value, _binding} = Code.eval_string(held)

      assert error.line == 4
      assert error.description =~ "`@held` holds "
      assert error.description =~ "an integer, a float, a string or a boolean"

      if is_list(value) or is_map(value) or is_tuple(value) or is_atom(value),
        do: assert(error.description =~ inspect(value, limit: 5))
    end
  end

  property "an attribute that is not set is refused where it is read" do
    check all(statement <- read_in()) do
      error = compile_error("\n" <> statement)
      assert error.description =~ "`@held` is read here and is not set"
      assert error.line == 4

      # One set below the statement is not set where the statement is.
      error = compile_error("\n#{statement}\n@held 1")
      assert error.description =~ "`@held` is read here and is not set"
    end
  end

  test "an attribute is the value it holds where the statement is written" do
    {module, []} =
      compiled("""
      relation cost(kind: symbol, n: number)
      @kind "quest"
      @cost 3
      fact cost(@kind, @cost)
      @cost -4
      fact cost(@kind, @cost)
      fact cost(@kind, -@cost)
      """)

    assert Herbrand.Rules.facts(module, :cost) == [["quest", 3], ["quest", -4], ["quest", 4]]
  end

  test "a rule of a component reads the module's attributes" do
    {module, []} =
      compiled("""
      input player(who: symbol)
      input done(who: symbol, quest: symbol)
      relation earned(who: symbol, points: number)
      output earned
      @quest_cost 3

      component Scores do
        relation score(who: symbol, points: number)

        rule score(who, points) do
          player(who)
          points = @quest_cost * count(done(who, quest))
        end
      end

      instance scores = Scores
      rule earned(who, points), do: scores.score(who, points)
      """)

    inputs = %{player: [["a"], ["b"]], done: [["a", "q1"], ["a", "q2"]]}
    assert Herbrand.solve(module, inputs) == {:ok, %{"earned" => [["a", 6], ["b", 0]]}}
  end

  test "a list's refusal says what a rule reads instead, and an atom's how a name is written" do
    list = compile_error("@allowed [1, 2]\nrule out(x), do: b(x) and x = @allowed")
    assert list.description =~ "`@allowed` holds a list, `[1, 2]`"
    assert list.description =~ "state the values as facts of a relation"

    atom = compile_error("@mode :fast\nrule out(x), do: b(x, @mode)")
    assert atom.description =~ "`@mode` holds the atom `:fast`"
    assert atom.description =~ ~S|(`@mode "fast"`)|
  end

  test "a statement's option reads an attribute as the constant it holds" do
    {module, []} =
      compiled("""
      @rows 100_000
      @late 1
      @file "reached.csv"
      @size 4
      @member "permanent"
      type restart :: one_of(@member, "transient")
      type path :: list(symbol, max: @size), bound: @rows
      input b(x: number)
      relation out(x: number), prefer: [by: [:x]]
      output out, file: @file
      limit out, @rows
      rule out(x), tier: @late, do: b(x)
      """)

    statements = module.__herbrand__(:ir).statements
    assert %Herbrand.IR.Limit{relation: "out", rows: 100_000} in statements

    assert %Herbrand.IR.Output{relation: "out", params: [{"filename", "reached.csv"}]} in statements

    assert [%Herbrand.IR.Rule{tier: 1}] = for(%Herbrand.IR.Rule{} = rule <- statements, do: rule)

    assert [
             %Herbrand.IR.TypeDecl{name: "restart", members: ["permanent", "transient"]},
             %Herbrand.IR.TypeDecl{name: "path", type: {:list, :symbol, 4}, bound: 100_000}
           ] = for(%Herbrand.IR.TypeDecl{} = type <- statements, do: type)
  end

  test "an option is held to what it takes, whatever spells its value" do
    assert compile_error("@rows -1\nrelation out(x: number)\nlimit out, @rows").description =~
             "a limit is a number of rows that is not negative, not `-1`"

    assert compile_error("@rows \"many\"\nrelation out(x: number)\nlimit out, @rows").description =~
             "a limit is a number of rows"

    assert compile_error("@tier 1.5\nrule out(x), tier: @tier, do: b(x)").description =~
             "a tier is a whole number"

    assert compile_error("@rows [1]\nrelation out(x: number)\nlimit out, @rows").description =~
             "`@rows` holds a list"

    assert compile_error("relation out(x: number)\nlimit out, @rows").description =~
             "`@rows` is read here and is not set"

    # An attribute set inside a rule is no read of one.
    assert compile_error("rule out(x), do: b(x) and @held(x)").description =~
             "`@` is not a name a relation can have"
  end
end
