defmodule Herbrand.ReferenceDocTest do
  @moduledoc """
  The rule language's reference (`docs/herbrand/reference.md`), held to
  the library: its examples run, and it names every statement, type,
  operator, built-in function, option and diagnostic the library has.

  Nothing is listed here. What the language has is read off the library:
  the statement macros from `Herbrand.Rules.locals_without_parens/0`,
  the words the macros take apart from their own source, the built-in
  functions from the checker's table, the options of a check and of a
  solve from their types, and the diagnostics from
  `Herbrand.Diagnostic.Codes`. A word added to the language with no
  mention in the reference fails here, and so does a code the reference
  names that the table does not hold.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Diagnostic.Codes
  alias Herbrand.Test.DocExamples

  @reference Path.expand("../../docs/herbrand/reference.md", __DIR__)
  @external_resource @reference

  # The modules the reference defines, compiled before its doctests.
  DocExamples.compile!(@reference)
  doctest_file(@reference)

  # Elixir's own syntax, which the macros match on to read a statement
  # and which is no word of the language: a variable, an alias, a call
  # through a dot, a tuple, a block, a type's `::`, an interpolation,
  # the `|` of a list's tail and of a union's constructors, a sign.
  @syntax [:_, :__aliases__, :., :{}, :__block__, :"::", :<<>>, :|, :-, :+, :when]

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

  # The map a module attribute is set to, as its keys.
  defp attribute_keys(ast, name) do
    [keys] =
      collect(ast, fn
        {:@, _, [{^name, _, [{:%{}, _, pairs}]}]} -> [Enum.map(pairs, &elem(&1, 0))]
        _other -> []
      end)

    keys
  end

  # Every word a macro matches a statement's syntax tree on: the head of
  # a call written as a pattern (`{:count, _meta, [counted]}`), and the
  # names a guard lists (`when lattice in [:min, :max]`).
  defp matched_words(ast) do
    collect(ast, fn
      {:{}, _, [word, _meta, _args]} when is_atom(word) ->
        [word]

      {:in, _, [_var, words]} when is_list(words) ->
        if Enum.all?(words, &is_atom/1), do: words, else: []

      _other ->
        []
    end) -- (@syntax ++ [nil, true, false])
  end

  # Every option a statement takes: a list a macro checks its options'
  # keys against, a lone keyword a clause matches (`[file: file]`), and
  # a key a macro pops.
  defp options(ast) do
    # Each pattern alone: a clause's patterns are themselves a list.
    lone = fn patterns ->
      Enum.flat_map(patterns, fn pattern ->
        collect(pattern, fn
          [{key, _value}] when is_atom(key) -> [key]
          _other -> []
        end)
      end)
    end

    arguments = fn
      {:when, _, [{_name, _, arguments}, _guard]} when is_list(arguments) -> arguments
      {_name, _, arguments} when is_list(arguments) -> arguments
      _other -> []
    end

    collect(ast, fn
      {:--, _, [_keys, allowed]} when is_list(allowed) ->
        Enum.filter(allowed, &is_atom/1)

      {:->, _, [patterns, _body]} ->
        lone.(patterns)

      {kind, _, [head | _body]} when kind in [:def, :defp, :defmacro] ->
        lone.(arguments.(head))

      {{:., _, [{:__aliases__, _, [:Keyword]}, :pop]}, _, [_opts, key]} when is_atom(key) ->
        [key]

      _other ->
        []
    end) -- [:do]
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
    operators = for span <- spans, [op] <- Regex.scan(~r/[=!<>+\-*\/&|]+/, span), do: op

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
      assert_written(Keyword.keys(Herbrand.Rules.locals_without_parens()), "statement")
    end

    test "every primitive type" do
      assert_written(attribute_keys(source("herbrand/rules.ex"), :primitives), "primitive type")
    end

    test "every operator, bit operation, aggregate and string test" do
      rules = source("herbrand/rules.ex")

      for attribute <- [:compare_ops, :arith_ops, :arith_calls, :aggregates, :string_constraints] do
        assert_written(attribute_keys(rules, attribute), "operator")
      end
    end

    test "every word a statement is read by" do
      # `ftoi` and `mode` are words the macros know only to say what is
      # written instead; `!` is `not`.
      words = matched_words(source("herbrand/rules.ex"))
      assert :count in words and :subtype in words and :witness in words
      assert_written(words, "word")
    end

    test "every built-in function" do
      types = source("herbrand/check/types.ex")

      assert_written(
        attribute_keys(types, :builtins) ++ attribute_keys(types, :own_type),
        "built-in function"
      )
    end

    test "every option of a statement" do
      options = options(source("herbrand/rules.ex"))

      for expected <- [:library, :demand, :made_by, :bound, :max, :over, :file, :extends, :tier],
          do: assert(expected in options)

      text = reference()

      missing = for option <- options, not String.contains?(text, "#{option}:"), do: option
      assert missing == [], "the reference names no option #{inspect(missing)}"
    end

    test "every option of a program, a check and a solve" do
      text = reference()

      options =
        read_options(source("herbrand/program.ex")) ++
          option_names(Herbrand.Check) ++ option_names(Herbrand.Reference)

      for expected <- [:entry, :lints, :complete, :of, :max_rounds],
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
