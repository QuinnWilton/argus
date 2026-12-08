defmodule Herbrand.RulesArgumentsPropertyTest do
  @moduledoc """
  An expression as an argument of an atom that binds (`Herbrand.Rules`,
  "Atoms"), held to what it is written out as: the atom with a variable
  there, and the equality that holds the variable to the expression.

  A rule is generated once and written twice, with its expressions as
  arguments and with each written out by hand, in a rule's body, in an
  alternative of a disjunction and in an aggregate's body. The two are
  one program: the same statements on the same lines where the hand
  names its variables as the macro does, and the same rows on the
  reference engine whatever it names them. A variable that nothing
  binds is refused at the expression as it is written.

  The one thing the macro's equality says that the hand's does not is
  that it was an argument, and what the argument was. So an expression
  of a type its column does not hold is the argument's fault, as a
  constant's there is, and no fault of a comparison its author never
  wrote.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.Property

  @prelude """
  input b(x: number, y: number, s: symbol)
  input p(n: number, m: number)
  input q(k: symbol, n: number)
  relation out(x: number, s: symbol, total: number)
  output out
  """

  # ---------------------------------------------------------------------------
  # Rules
  # ---------------------------------------------------------------------------

  # The body's first atom binds two numbers and a string, by names that
  # are sometimes the ones the macro would give a written-out argument,
  # so that it has to give another.
  defp names do
    gen all(
          x <- member_of(~w[x value n]),
          y <- member_of(~w[y value1 k] -- [x]),
          s <- member_of(~w[s m value2] -- [x, y])
        ) do
      %{x: x, y: y, s: s}
    end
  end

  defp number(names) do
    leaf = one_of([constant(names.x), constant(names.y), map(integer(-3..3), &to_string/1)])

    tree(leaf, fn inner ->
      one_of([
        map({inner, member_of(~w[+ - *]), inner}, fn {a, op, b} -> "(#{a} #{op} #{b})" end),
        map({inner, inner}, fn {a, b} -> "rem(#{a}, #{b})" end),
        map({inner, inner}, fn {a, b} -> "min(#{a}, #{b})" end),
        map(inner, &"strlen(to_string(#{&1}))")
      ])
    end)
    |> filter(&computed?/1)
  end

  defp text(names) do
    one_of([
      map(member_of(~w[a b ab]), &~s|(#{names.s} <> "#{&1}")|),
      map(member_of(~w[a b]), &~s|("#{&1}" <> #{names.s})|),
      constant("to_string(#{names.x})"),
      constant("(to_string(#{names.y}) <> #{names.s})")
    ])
  end

  # An expression, and not a variable or a constant, which an atom takes
  # as it is.
  defp computed?(source) do
    case Code.string_to_quoted!(source) do
      {name, _meta, context} when is_atom(name) and is_atom(context) -> false
      {sign, _meta, [value]} when sign in [:-, :+] and is_integer(value) -> false
      other -> not is_integer(other)
    end
  end

  # One line of the body. Each gives the number `r<index>`, which the
  # head adds up, and holds its expressions as `{:computed, field,
  # source}`, the field `nil` for an argument given by position.
  defp item(names, index) do
    r = "r#{index}"
    e = number(names)
    t = text(names)

    one_of([
      map(e, &{:atom, "p", [{:computed, nil, &1}, r]}),
      map(e, &{:atom, "p", {:named, [{"n", {:computed, "n", &1}}, {"m", r}]}}),
      map(t, &{:atom, "q", [{:computed, nil, &1}, r]}),
      map(t, &{:atom, "q", {:named, [{"n", r}, {"k", {:computed, "k", &1}}]}}),
      map({e, e}, fn {one, other} ->
        {:both, r, {:atom, "p", [{:computed, nil, one}, {:computed, nil, other}]}}
      end),
      map({e, e}, fn {one, other} ->
        {:or,
         [{:atom, "p", [{:computed, nil, one}, r]}, {:atom, "p", [{:computed, nil, other}, r]}]}
      end),
      map(e, &{:count, r, [{:atom, "p", [{:computed, nil, &1}, "_"]}]}),
      map({t, e}, fn {key, level} ->
        counted = "c#{index}"

        {:sum, r, counted,
         [
           {:atom, "q", [{:computed, nil, key}, counted]},
           {:atom, "p", {:named, [{"m", counted}, {"n", {:computed, "n", level}}]}}
         ]}
      end)
    ])
  end

  defp rule do
    gen all(
          names <- names(),
          count <- integer(1..3),
          items <- fixed_list(for index <- 1..count, do: item(names, index))
        ) do
      %{names: names, items: items}
    end
  end

  defp rows do
    number = integer(-3..6)
    text = member_of(~w[a b ab ba 1 2 1a a1])

    fixed_map(%{
      "b" => uniq_list_of(map({number, number, text}, &Tuple.to_list/1), max_length: 5),
      "p" => uniq_list_of(map({number, number}, &Tuple.to_list/1), max_length: 8),
      "q" => uniq_list_of(map({text, number}, &Tuple.to_list/1), max_length: 8)
    })
  end

  # ---------------------------------------------------------------------------
  # The two ways a rule is written
  # ---------------------------------------------------------------------------

  # The rule's source. `namer` is `nil` for a rule with its expressions
  # as arguments, and otherwise names the variable each is written out
  # with: a function of the argument's field and the names taken.
  defp source(%{names: names, items: items}, namer) do
    taken = [names.x, names.y, names.s] ++ Enum.flat_map(items, &variables/1)

    {lines, _taken} = Enum.map_reduce(items, taken, &line(&1, namer, &2))
    total = Enum.map_join(1..length(items), " + ", &"r#{&1}")

    """
    rule out(#{names.x}, #{names.s}, #{total}) do
      b(#{names.x}, #{names.y}, #{names.s})
    #{Enum.map_join(lines, "\n", &("  " <> &1))}
    end
    """
  end

  defp variables({:atom, _relation, args}),
    do: for(name <- values(args), is_binary(name), do: name)

  defp variables({:both, r, atom}), do: [r | variables(atom)]
  defp variables({:or, atoms}), do: Enum.flat_map(atoms, &variables/1)
  defp variables({:count, r, atoms}), do: [r | Enum.flat_map(atoms, &variables/1)]
  defp variables({:sum, r, c, atoms}), do: [r, c | Enum.flat_map(atoms, &variables/1)]

  defp values({:named, named}), do: Enum.map(named, &elem(&1, 1))
  defp values(args), do: args

  defp line({:atom, _relation, _args} = atom, namer, taken), do: conjunction([atom], namer, taken)

  defp line({:both, r, atom}, namer, taken) do
    {text, taken} = conjunction([atom], namer, taken)
    {"#{text} and (#{r} = 1)", taken}
  end

  defp line({:or, atoms}, namer, taken) do
    {alternatives, taken} = Enum.map_reduce(atoms, taken, &conjunction([&1], namer, &2))
    {Enum.map_join(alternatives, " or ", &"(#{&1})"), taken}
  end

  defp line({:count, r, atoms}, namer, taken) do
    {body, taken} = conjunction(atoms, namer, taken)
    {"#{r} = count(#{body})", taken}
  end

  defp line({:sum, r, counted, atoms}, namer, taken) do
    {body, taken} = conjunction(atoms, namer, taken)
    {"#{r} = sum(#{counted}, over: #{body})", taken}
  end

  # Atoms joined by `and`, each followed by the equalities its
  # expressions are written out as.
  defp conjunction(atoms, namer, taken) do
    {literals, taken} =
      Enum.flat_map_reduce(atoms, taken, fn {:atom, relation, args}, taken ->
        {args, {equalities, taken}} = arguments(args, namer, {[], taken})
        {["#{relation}(#{args})" | Enum.reverse(equalities)], taken}
      end)

    {Enum.join(literals, " and "), taken}
  end

  defp arguments({:named, named}, namer, acc) do
    {named, acc} =
      Enum.map_reduce(named, acc, fn {field, value}, acc ->
        {value, acc} = argument(value, namer, acc)
        {"#{field}: #{value}", acc}
      end)

    {Enum.join(named, ", "), acc}
  end

  defp arguments(args, namer, acc) do
    {args, acc} = Enum.map_reduce(args, acc, &argument(&1, namer, &2))
    {Enum.join(args, ", "), acc}
  end

  defp argument({:computed, _field, source}, nil, acc), do: {source, acc}

  defp argument({:computed, field, source}, namer, {equalities, taken}) do
    name = namer.(field, taken)
    {name, {["(#{name} = #{source})" | equalities], [name | taken]}}
  end

  defp argument(plain, _namer, acc), do: {plain, acc}

  # The name the macro gives: the field's, or `value`, with the least
  # number that makes it new.
  defp documented(field, taken) do
    stem = field || "value"

    Stream.iterate(0, &(&1 + 1))
    |> Stream.map(fn
      0 -> stem
      n -> "#{stem}#{n}"
    end)
    |> Enum.find(&(&1 not in taken))
  end

  # A name no rule here writes and the macro never gives.
  defp other(_field, taken), do: "held#{length(taken)}"

  # A generated rule may name a variable once, which is a warning and
  # nothing this test is about: the diagnostics are taken and dropped.
  defp compile(source) do
    {[{module, _beam}], _diagnostics} =
      Code.with_diagnostics(fn ->
        Code.compile_string("""
        defmodule Herbrand.RulesArgumentsPropertyTest.Rules#{System.unique_integer([:positive])} do
          use Herbrand.Rules
          #{@prelude}
          #{source}
        end
        """)
      end)

    module
  end

  # ---------------------------------------------------------------------------
  # Properties
  # ---------------------------------------------------------------------------

  property "an expression as an argument is the variable and the equality, on the atom's line" do
    check all(rule <- rule(), max_runs: Property.runs(60)) do
      sugar = compile(source(rule, nil))
      hand = compile(source(rule, &documented/2))

      # The macro's equality says it was an argument, and holds the
      # argument as written: the hand's says nothing.
      {plain, written} = unmarked(sugar.__herbrand__(:ir))

      assert plain == hand.__herbrand__(:ir), source(rule, nil)
      assert {_same, []} = unmarked(hand.__herbrand__(:ir))
      assert sugar.__herbrand__(:spans) == hand.__herbrand__(:spans), source(rule, nil)

      assert Enum.sort(written) ==
               rule.items
               |> Enum.flat_map(&computed/1)
               |> Enum.map(fn {:computed, _field, text} ->
                 text |> Code.string_to_quoted!() |> Macro.to_string()
               end)
               |> Enum.sort()
    end
  end

  # A program with no equality marked as an argument, and the arguments
  # that were marked, as written.
  defp unmarked(%Herbrand.IR.Compare{argument: written} = compare) when is_binary(written) do
    {compare, found} = unmarked(%{compare | argument: nil})
    {compare, [written | found]}
  end

  defp unmarked(%module{} = struct) do
    {fields, found} = struct |> Map.from_struct() |> Map.to_list() |> unmarked()
    {struct(module, fields), found}
  end

  defp unmarked(list) when is_list(list) do
    {list, found} = list |> Enum.map(&unmarked/1) |> Enum.unzip()
    {list, Enum.concat(found)}
  end

  defp unmarked(tuple) when is_tuple(tuple) do
    {list, found} = tuple |> Tuple.to_list() |> unmarked()
    {List.to_tuple(list), found}
  end

  defp unmarked(leaf), do: {leaf, []}

  # An expression of the other column's type, in a rule's body, in an
  # alternative and in an aggregate's body.
  defp mistyped do
    gen all(
          names <- names(),
          {relation, field, expression} <-
            one_of([
              map(text(names), &{"p", "n", &1}),
              map(number(names), &{"q", "k", &1})
            ]),
          by_name? <- boolean(),
          place <- member_of([:body, :alternative, :count])
        ) do
      atom = fn other ->
        case {relation, by_name?} do
          {"p", false} -> "p(#{expression}, #{other})"
          {"p", true} -> "p(m: #{other}, n: #{expression})"
          {"q", false} -> "q(#{expression}, #{other})"
          {"q", true} -> "q(n: #{other}, k: #{expression})"
        end
      end

      literal =
        case place do
          :body -> atom.("r")
          :alternative -> "(#{atom.("r")}) or p(r, r)"
          :count -> "r = count(#{atom.("_")})"
        end

      source = """
      rule out(#{names.x}, #{names.s}, r) do
        b(#{names.x}, #{names.y}, #{names.s})
        #{literal}
      end
      """

      %{source: source, column: "#{relation}.#{field}", expression: expression}
    end
  end

  property "an expression of a type its column does not hold is the argument's fault" do
    check all(rule <- mistyped(), max_runs: Property.runs(60)) do
      module = compile(rule.source)
      assert {:error, diagnostics} = Herbrand.check(module), rule.source
      assert [diagnostic] = Enum.filter(diagnostics, &(&1.severity == :error)), rule.source

      held = if rule.column == "p.n", do: "number", else: "symbol"
      # Arithmetic over constants alone is a number of no type yet, as
      # a constant is.
      given = if held == "number", do: ["a string"], else: ["a `number`", "a number"]

      assert diagnostic.code == "H0402", rule.source

      assert diagnostic.message in for(
               given <- given,
               do: "#{given} is given where `#{rule.column}` holds a `#{held}`"
             )

      # At the argument, on the atom's line: the third of the rule, which
      # opens on the ninth of the module.
      written = rule.expression |> Code.string_to_quoted!() |> Macro.to_string()
      assert %Herbrand.Diagnostic.Span{line: 11, token: ^written} = diagnostic.span
      assert diagnostic.label == "`#{rule.column}` is a `#{held}`"
    end
  end

  test "a constant and an expression in one place are one fault" do
    refused = fn argument ->
      module =
        compile("""
        rule out(x, s, 0) do
          b(x, _, s)
          p(m: x, n: #{argument})
        end
        """)

      assert {:error, [diagnostic]} = Herbrand.check(module)
      {diagnostic.code, diagnostic.message, diagnostic.span.line}
    end

    assert refused.(~s|"a" <> s|) == refused.(~s|"a"|)
    assert refused.(~s|"a"|) == {"H0402", "a string is given where `p.n` holds a `number`", 11}
  end

  test "an equality an author wrote is a comparison still" do
    module =
      compile("""
      rule out(x, s, 0) do
        b(x, _, s)
        p(m: x, n: n)
        n = "a" <> s
      end
      """)

    assert {:error, [%{code: "H0404", message: "a `number` is compared with a `symbol`"}]} =
             Herbrand.check(module)
  end

  property "it reads the rows its equality reads, whatever the variable is named" do
    check all(rule <- rule(), inputs <- rows(), max_runs: Property.runs(60)) do
      sugar = compile(source(rule, nil))
      hand = compile(source(rule, &other/2))

      refute sugar.__herbrand__(:ir) == hand.__herbrand__(:ir)

      assert {:ok, _elaborated} = Herbrand.check(sugar), source(rule, nil)
      assert {:ok, rows} = Herbrand.solve(sugar, inputs)
      assert {:ok, rows} == Herbrand.solve(hand, inputs), source(rule, nil)
    end
  end

  # The expression's variables are read: with the atom that binds one
  # gone, the rule is refused at the expression, by the text it has.
  property "a variable of the expression that nothing binds is refused as it is written" do
    check all(
            rule <- rule(),
            stray <- member_of([:x, :y, :s]),
            max_runs: Property.runs(60)
          ) do
      unbound = "unbound"
      read = Map.fetch!(rule.names, stray)

      # Every expression reads the variable by a name the first atom
      # does not bind, and so does the head.
      renamed = %{
        names: Map.put(rule.names, stray, unbound),
        items: Enum.map(rule.items, &rename(&1, read, unbound))
      }

      source =
        String.replace(source(renamed, nil), binder(renamed.names), binder(rule.names),
          global: false
        )

      expressions =
        for item <- renamed.items,
            {:computed, _field, text} <- computed(item),
            unbound in identifiers(text),
            do: text |> Code.string_to_quoted!() |> Macro.to_string()

      cond do
        expressions != [] ->
          error = assert_raise CompileError, fn -> compile(source) end
          assert error.description =~ "is bound by no other literal"
          assert Enum.any?(expressions, &(error.description =~ "`#{unbound}` in `#{&1}`")), source

        # No expression reads it. The head does, unless it is the
        # number only the body names.
        stray == :y ->
          assert compile(source)

        true ->
          error = assert_raise CompileError, fn -> compile(source) end
          assert error.description =~ "the head's variable `#{unbound}`"
      end
    end
  end

  defp binder(names), do: "  b(#{names.x}, #{names.y}, #{names.s})\n"

  # An item with the variable `from` named `to` in its expressions.
  defp rename({:computed, field, source}, from, to),
    do: {:computed, field, String.replace(source, ~r/\b#{from}\b/, to)}

  defp rename({:named, named}, from, to),
    do: {:named, for({field, value} <- named, do: {field, rename(value, from, to)})}

  defp rename(parts, from, to) when is_list(parts), do: Enum.map(parts, &rename(&1, from, to))

  defp rename(item, from, to) when is_tuple(item),
    do: item |> Tuple.to_list() |> rename(from, to) |> List.to_tuple()

  defp rename(plain, _from, _to), do: plain

  defp computed({:atom, _relation, args}),
    do: for({:computed, _, _} = found <- values(args), do: found)

  defp computed({:both, _r, atom}), do: computed(atom)
  defp computed({:or, atoms}), do: Enum.flat_map(atoms, &computed/1)
  defp computed({:count, _r, atoms}), do: Enum.flat_map(atoms, &computed/1)
  defp computed({:sum, _r, _c, atoms}), do: Enum.flat_map(atoms, &computed/1)

  defp identifiers(source) do
    {_ast, found} =
      source
      |> Code.string_to_quoted!()
      |> Macro.prewalk([], fn
        {name, _meta, context} = node, found when is_atom(name) and is_atom(context) ->
          {node, [Atom.to_string(name) | found]}

        node, found ->
          {node, found}
      end)

    found
  end
end
