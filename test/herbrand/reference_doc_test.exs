defmodule Herbrand.ReferenceDocTest do
  @moduledoc """
  The rule language's reference (`docs/herbrand/reference.md`), held to
  the library: its examples run, and it names every statement, type,
  operator, built-in function, option and diagnostic the library has.

  Nothing is listed here. What the language has is read off the
  library's own table of its words (`Herbrand.Vocabulary`, which the
  statement macros and the checker read too): its statements, options,
  primitive types, operators, forms and built-in functions. The options
  of a check and of a solve are read from their types, the compiler's
  switches from its source, and the diagnostics from
  `Herbrand.Diagnostic.Codes`. A word added to the language with no
  mention in the reference fails here, and so does a code the reference
  names that the table does not hold.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Test.DocExamples
  alias Herbrand.Vocabulary

  @reference Path.expand("../../docs/herbrand/reference.md", __DIR__)
  @external_resource @reference

  # The modules the reference defines, compiled before its doctests.
  DocExamples.compile!(@reference)
  doctest_file(@reference)

  # A word the reference spells otherwise, and why.
  @spelled %{
    # FlowLog's name for concatenation; a rule writes the operator.
    "cat" => "<>",
    # Elixir's other spelling of `not`.
    "!" => "not"
  }

  defp source(relative) do
    root = Herbrand.module_info(:compile)[:source] |> List.to_string() |> Path.dirname()
    root |> Path.join(relative) |> File.read!() |> Code.string_to_quoted!()
  end

  defp collect(ast, fun) do
    {_ast, found} = Macro.prewalk(ast, [], fn node, acc -> {node, fun.(node) ++ acc} end)
    Enum.uniq(found)
  end

  # The atoms of a module's `option` type.
  defp option_names(module) do
    {:ok, types} = Code.Typespec.fetch_types(module)

    [{:type, _, :union, members}] =
      for {:type, {:option, definition, []}} <- types, do: definition

    for {:type, _, :tuple, [{:atom, _, name}, _value]} <- members, do: name
  end

  # The options a module reads of the keyword list it is given.
  defp read_options(ast) do
    collect(ast, fn
      {{:., _, [{:__aliases__, _, [:Keyword]}, read]}, _, [{:opts, _, _}, key | _default]}
      when read in [:get, :fetch!, :fetch] and is_atom(key) ->
        [key]

      _other ->
        []
    end)
  end

  defp reference, do: File.read!(@reference)

  # What the reference writes as code, a table's escaped bars put back.
  defp code_spans do
    for [_, span] <- Regex.scan(~r/`([^`\n]+)`/, reference()),
        do: String.replace(span, "\\|", "|")
  end

  # The names and the operators the reference writes as code.
  defp written do
    spans = code_spans()

    names = for span <- spans, [name] <- Regex.scan(~r/[A-Za-z_][A-Za-z0-9_]*\??/, span), do: name
    operators = for span <- spans, [op] <- Regex.scan(~r/[=!<>+\-*\/&|@]+/, span), do: op

    MapSet.new(names ++ operators)
  end

  defp assert_written(words, what) do
    written = written()

    missing =
      for word <- words,
          text = to_string(word),
          Map.get(@spelled, text, text) not in written,
          do: text

    assert missing == [],
           "docs/herbrand/reference.md names no #{what} `#{Enum.join(missing, "`, `")}`: " <>
             "say what each is, where an author would look for it"
  end

  describe "the reference names" do
    test "every statement" do
      assert_written(for(statement <- Vocabulary.statements(), do: statement.name), "statement")
    end

    test "every primitive type" do
      assert_written(Map.keys(Vocabulary.primitives()), "primitive type")
    end

    test "every operator, bit operation, aggregate and string test" do
      for table <- [
            Vocabulary.comparisons(),
            Vocabulary.arithmetic(),
            Vocabulary.arithmetic_functions(),
            Vocabulary.aggregates(),
            Vocabulary.string_tests()
          ] do
        assert_written(Map.keys(table), "operator")
      end
    end

    test "every other word a statement is read by" do
      words = for form <- Vocabulary.forms(), do: form.word
      assert :count in words and :subtype in words and :witness in words
      assert_written(words, "word")
    end

    test "every built-in function" do
      assert_written(
        Map.keys(Vocabulary.functions()) ++ Map.keys(Vocabulary.own_type_functions()),
        "built-in function"
      )
    end

    test "every option of a statement and of a program" do
      options = for option <- Vocabulary.options(), uniq: true, do: option.name

      for expected <- [:library, :demand, :made_by, :bound, :max, :over, :file, :extends, :tier],
          do: assert(expected in options)

      text = reference()

      missing = for option <- options, not String.contains?(text, "#{option}:"), do: option
      assert missing == [], "the reference names no option #{inspect(missing)}"
    end

    test "every option of a check and of a solve" do
      text = reference()
      options = option_names(Herbrand.Check) ++ option_names(Herbrand.Reference)

      for expected <- [:complete, :of, :max_rounds],
          do: assert(expected in options)

      missing = for option <- options, not String.contains?(text, "#{option}:"), do: option
      assert missing == [], "the reference names no option #{inspect(missing)}"
    end

    test "every switch of the compiler" do
      text = reference()
      switches = read_options(source("mix/tasks/compile.herbrand.ex"))
      assert :force in switches

      for switch <- switches do
        flag = "--" <> String.replace(to_string(switch), "_", "-")
        assert text =~ flag, "the reference names no switch #{flag}"
      end
    end

    test "every diagnostic's code and family, and no code the table does not hold" do
      text = reference()

      for entry <- Codes.all() do
        assert text =~ "`#{entry.code}`", "the reference names no #{entry.code} (#{entry.name})"
        assert text =~ "| #{entry.family} |", "the reference names no family #{entry.family}"
      end

      held = MapSet.new(Codes.all(), & &1.code)

      for [code] <- Regex.scan(~r/H\d{4}/, text) do
        assert code in held, "the reference names #{code}, which is no diagnostic"
      end
    end

    test "a warning as a warning" do
      text = reference()

      for %{severity: :warning, code: code} <- Codes.all() do
        assert text =~ ~r/`#{code}`[^,|]*\(warning\)/,
               "#{code} is a warning, and is not said to be"
      end
    end
  end

  describe "the reference's examples" do
    test "are all code that runs: every fence names its language" do
      blocks = DocExamples.blocks(@reference)
      assert Enum.all?(blocks, &(&1.language in ["elixir", "sh", "text"]))
      assert Enum.any?(blocks, &DocExamples.doctest?(&1.code))
    end
  end
end
