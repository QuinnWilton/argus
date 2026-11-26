defmodule Herbrand.VocabularyTest do
  @moduledoc """
  The language's table of its own words (`Herbrand.Vocabulary`), held
  to the macros that read it: a statement refuses an option the table
  does not give it and names every one it does, the formatter's list
  is the table's, and the macros take apart no word the table lacks.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Vocabulary

  doctest Herbrand.Vocabulary

  # A statement of each thing that takes options, written with the
  # options given: the place an author would write them.
  @written %{
    use: {:module, "use Herbrand.Rules<<options>>"},
    type: {:body, "type made :: subtype(symbol)<<options>>"},
    type_parameter: {:body, "component Walk do\n  type node<<options>>\nend"},
    relation: {:body, "relation held(x: symbol)<<options>>"},
    input: {:body, "input given(x: symbol)<<options>>"},
    output: {:body, "relation held(x: symbol)\noutput held<<options>>"},
    rule: {:body, "rule held(x)<<options>>, do: given(x)"},
    component: {:body, "component Walk<<options>> do\nend"},
    program: {:module, "use Herbrand.Program, entry: Some.Rules<<options>>"}
  }

  # The forms inside a statement, whose option is part of how the form
  # is written: each is refused where its statement reads it.
  @inside [:prefer, :list, :aggregate]

  defp compile_error(owner, options) do
    {where, text} = Map.fetch!(@written, owner)
    written = String.replace(text, "<<options>>", ", " <> options)
    name = "Herbrand.VocabularyTest.Written#{System.unique_integer([:positive])}"

    source =
      case where do
        :module -> "defmodule #{name} do\n#{written}\nend"
        :body -> "defmodule #{name} do\nuse Herbrand.Rules\n#{written}\nend"
      end

    assert_raise(CompileError, fn -> Code.compile_string(source, "written.ex") end).description
  end

  # A name no statement takes as an option.
  defp stray do
    gen all(
          first <- member_of(Enum.to_list(?a..?z)),
          rest <- string([?a..?z, ?_], max_length: 10),
          name = String.to_atom(<<first>> <> rest),
          name not in for(option <- Vocabulary.options(), do: option.name),
          # Elixir's own words cannot stand as a key written bare.
          name not in [
            :do,
            :end,
            :fn,
            :and,
            :or,
            :not,
            :in,
            :when,
            nil,
            true,
            false,
            :after,
            :else,
            :catch,
            :rescue
          ]
        ) do
      name
    end
  end

  test "everything that takes options is written here, or is a form inside a statement" do
    owners = for option <- Vocabulary.options(), uniq: true, do: option.of
    assert Enum.sort(owners -- @inside) == Enum.sort(Map.keys(@written))

    statements = for statement <- Vocabulary.statements(), do: statement.name
    assert (owners -- @inside) -- [:use, :type_parameter, :program | statements] == []
  end

  property "an option a statement does not take is refused, with every option it takes" do
    check all(owner <- member_of(Map.keys(@written)), stray <- stray()) do
      message = compile_error(owner, "#{stray}: true")
      assert message =~ "`#{stray}:`"

      for option <- Vocabulary.options(owner) do
        shown = if owner == :program, do: "`#{option.name}:`", else: "`#{option.written}`"
        assert message =~ shown, "#{owner} refused `#{stray}:` without naming #{shown}"
      end
    end
  end

  test "an option given twice is refused by name" do
    assert compile_error(:relation, "private: true, private: true") =~ "not `private:` twice"
    assert compile_error(:rule, "tier: 1, tier: 2") =~ "not `tier:` twice"
  end

  test "the formatter's list is the table's" do
    assert Herbrand.Rules.locals_without_parens() == Vocabulary.locals_without_parens()

    for %{name: name, arities: arities} <- Vocabulary.statements(), arity <- arities do
      assert macro_exported?(Herbrand.Rules, name, arity), "no statement #{name}/#{arity}"
    end
  end

  # The one place the macros' source is read: a word a macro takes a
  # statement apart by (`{:count, _meta, [counted]}`, `when lattice in
  # [:min, :max]`) is a word of the language, so the table holds it.
  test "the macros take a statement apart by no word the table lacks" do
    source = Herbrand.Rules.module_info(:compile)[:source] |> List.to_string()

    {_ast, matched} =
      source |> File.read!() |> Code.string_to_quoted!() |> Macro.prewalk([], &matched/2)

    # Elixir's own syntax: a variable, an alias, a call through a dot, a
    # tuple, a block, a type's `::`, an interpolation, the `|` of a
    # list's tail and of a union's constructors, a sign, the equality.
    syntax = [:_, :__aliases__, :., :{}, :__block__, :"::", :<<>>, :|, :-, :+, :when, :=]

    known =
      for(form <- Vocabulary.forms(), do: form.word) ++
        Map.keys(Vocabulary.comparisons()) ++
        Map.keys(Vocabulary.arithmetic()) ++
        Map.keys(Vocabulary.arithmetic_functions()) ++
        Map.keys(Vocabulary.aggregates()) ++ Map.keys(Vocabulary.string_tests())

    words = Enum.uniq(matched) -- (syntax ++ [nil, true, false])
    assert :count in words and :subtype in words and :witness in words
    assert words -- known == []
  end

  defp matched({:{}, _, [word, _meta, _args]} = node, found) when is_atom(word),
    do: {node, [word | found]}

  defp matched({:in, _, [_var, words]} = node, found) when is_list(words) do
    if Enum.all?(words, &is_atom/1), do: {node, words ++ found}, else: {node, found}
  end

  defp matched(node, found), do: {node, found}
end
