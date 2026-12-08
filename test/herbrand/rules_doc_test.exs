defmodule Herbrand.RulesDocTest do
  @moduledoc """
  The examples in `Herbrand.Rules`' documentation, held to the library:
  each compiles, and links and checks as a program.

  The documentation shows whole modules and fragments of them (a
  declaration and its rules, a few literals, a few terms). A fragment
  means something only beside the declarations it reads, so each has a
  setting here: the statements that make it a whole module, and
  nothing of the example itself, which is read from the documentation.
  An example with no setting fails, so one added to the documentation
  is held or the test says so; and a setting whose example the
  documentation no longer shows fails too.
  """

  use ExUnit.Case, async: true

  # A setting by the first line of its example: the module's text with
  # the example where `<<example>>` stands, or `:whole` for an example
  # that is modules already. `before:` is text compiled first (a module
  # the example includes) and `after:` text compiled last (a program
  # that includes a library the example shows); `entry:` names the
  # module checked where it is not the one the setting makes; and
  # `check: false`, with why, is for an example that is no statement.
  @settings %{
    "defmodule Atlas.Reach do" => %{
      before: """
      defmodule Atlas.Edges do
        use Herbrand.Rules
        input edge(from: symbol, to: symbol)
      end
      """,
      in: :whole,
      entry: Atlas.Reach
    },
    "n = count(edge(from: f, to: t))" => %{
      in: """
      input edge(from: symbol, to: symbol)
      input employee(dept: symbol, wage: number)
      input breaks(site: symbol, kind: symbol, other: symbol)
      input type_order(type: symbol, rank: number)
      input joined(site: symbol, last: number)
      input scope(func: symbol, dept: symbol, site: symbol, kind: symbol)
      relation shown(
                 func: symbol,
                 n: number,
                 total: number,
                 usual: f64,
                 first: number,
                 last: number
               )

      output shown

      rule shown(func: f, n: n, total: total, usual: usual, first: first, last: last) do
        scope(func: f, dept: d, site: site, kind: kind)
        <<example>>
      end
      """
    },
    "relation value(of: symbol, coins: f64)" => %{
      in: """
      input recipe(of: symbol)
      input ingredient(of: symbol, item: symbol, quantity: number)
      input sells(item: symbol, price: f64)
      output value
      <<example>>
      """
    },
    "@quest_cost 3" => %{
      in: """
      input player(who: symbol)
      input done(who: symbol, quest: symbol)
      relation earned(who: symbol, points: number)
      output earned
      <<example>>
      """
    },
    "# Past this the closure does not finish in the time a solve has." => %{
      in: """
      input edge(from: symbol, to: symbol)
      relation calls(from: symbol, to: symbol)
      relation reaches(from: symbol, to: symbol)
      output reaches
      rule calls(f, t), do: edge(f, t)
      rule reaches(f, t), do: calls(f, t)

      rule reaches(f, t) do
        reaches(f, m)
        calls(m, t)
      end

      <<example>>
      """
    },
    "relation next_level(level: number, next: number)" => %{
      in: """
      input level_xp(level: number, xp: number)
      relation top_level(level: number)
      output top_level
      <<example>>
      """
    },
    "defmodule Atlas.Shared do" => %{
      in: :whole,
      # A module of shared relations is a library: the program that
      # derives the relation includes it.
      after: """
      defmodule Atlas.Calls do
        use Herbrand.Rules
        include Atlas.Shared
        input call(caller: symbol, callee: symbol)
        output call_edge
        rule call_edge(f, g), do: call(f, g)
      end
      """,
      entry: Atlas.Calls
    },
    "@doc \"A call `f` makes itself, by where the call is.\"" => %{
      in: """
      input call(func: symbol, site: symbol, callee: symbol)
      relation recursive(func: symbol)
      output recursive
      <<example>>
      rule own_call(f, s), do: call(f, s, f)
      rule recursive(f), do: own_call(f, _)
      """
    },
    "relation wait_site(func: symbol, mod: symbol, site: symbol)," => %{
      in: """
      input sync_site(func: symbol, mod: symbol, site: symbol)
      input waits_on(func: symbol, mod: symbol)
      <<example>>
      output wait_site
      """
    },
    "relation nearest(root: symbol, func: symbol, depth: min(number), via: witness(symbol))" => %{
      in: """
      input root(node: symbol)
      input call_edge(caller: symbol, callee: symbol)
      <<example>>
      output nearest
      """
    },
    "type context ::" => %{
      in: """
      <<example>>
      input entry(function: symbol, coefficient: number)
      relation reached(context: context, size: size)
      output reached
      rule reached({:canonical, f}, {c, [f]}), do: entry(f, c)
      """
    },
    "type factors :: list(symbol, max: 6)        # at most six elements" => %{
      in: """
      <<example>>
      input entry(function: symbol)
      relation reached(context: context, factors: factors)
      output reached
      rule reached({:canonical, f}, [f]), do: entry(f)
      """
    },
    "{:called, site, caller}       # the constructor, then its fields in order" => %{
      # Terms with no column around them have no type to be checked at:
      # each is compiled as the value of an equality.
      check: false,
      each: """
      rule holds(value) do
        seen(value)
        value = <<example>>
      end
      """
    },
    "rule depth({:called, site, caller}, d + 1) do" => %{
      in: """
      type context :: canonical(function: symbol) | called(site: symbol, caller: context)
      type names :: list(symbol)
      input active(context: context)
      input named(list: symbol, names: names)
      relation depth(context: context, depth: number)
      relation second(list: symbol, name: symbol)
      output depth
      output second
      rule depth({:canonical, f}, 0), do: active({:canonical, f})
      <<example>>
      """
    },
    "rule moves(site, source) do" => %{
      in: """
      type source :: param(index: number) | held(name: symbol)
      input reads(site: symbol, source: source)
      relation moves(site: symbol, source: source)
      output moves
      <<example>>
      """
    },
    "relation known(size: size, value: number), inline: true" => %{
      in: """
      type factors :: list(symbol)
      type size :: record(coefficient: number, factors: factors)
      input compared(left: number, right: number)
      relation demand(left: size, right: size)
      relation fits(left: size, right: size)
      output fits
      rule demand({a, []}, {b, []}), do: compared(a, b)
      <<example>>
      """
    },
    "relation site_request(func: func_id, site: instr_id, mod: symbol)," => %{
      in: """
      type func_id :: subtype(symbol)
      type instr_id :: subtype(symbol)
      input call_site(func: func_id, site: instr_id, mod: symbol)
      input handler(func: func_id)
      relation requested(func: func_id, mod: symbol)
      output requested
      rule requested(f, m), do: handler(f) and site_request(f, _, m)
      <<example>>
      """
    },
    "rule names_spelled_asked(axes), do: sizes_spelled_asked(axes)" => %{
      in: """
      type axes :: list(symbol)
      input wanted(axes: axes)
      input sized(axes: axes, text: symbol)
      relation sizes_spelled(axes: axes, text: symbol), demand: [:axes]
      relation names_spelled(axes: axes, text: symbol), demand: [:axes]
      relation spelled(axes: axes, sizes: symbol, names: symbol)
      output spelled
      rule sizes_spelled(a, t), do: sized(a, t)
      rule names_spelled(a, t), do: sized(a, t)
      rule sizes_spelled_asked(a), do: wanted(a)
      rule spelled(a, s, n), do: wanted(a) and sizes_spelled(a, s) and names_spelled(a, n)
      <<example>>
      """
    },
    "relation appended(left: names, right: names, whole: names)," => %{
      in: """
      type names :: list(symbol, max: 8)
      input joins(left: names, right: names)
      relation joined(left: names, right: names, whole: names)
      output joined
      rule appended_asked(l, r), do: joins(l, r)
      rule appended_asked(rest, r), do: appended_asked([_ | rest], r)
      rule appended([], r, r), do: appended_asked([], r)
      rule joined(l, r, w), do: joins(l, r) and appended(l, r, w)
      <<example>>
      """
    },
    "component Reach do" => %{
      in: """
      input calls(from: symbol, to: symbol)
      input entry(node: symbol)
      relation reached(node: symbol)
      output reached
      rule reached(n), do: walk.reaches(n)
      <<example>>
      """
    }
  }

  # The indented code of the documentation, each block without its
  # indentation: lines indented after a blank line, up to the next line
  # that is not. A list's item is indented so too, and opens with a
  # bullet; the lines an item runs on to follow no blank line.
  defp examples do
    {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(Herbrand.Rules)

    doc
    |> String.split("\n")
    |> blocks(:text, [])
    |> Enum.map(fn lines ->
      lines
      |> Enum.reverse()
      |> Enum.drop_while(&(&1 == ""))
      |> Enum.reverse()
      |> Enum.join("\n")
    end)
    |> Enum.reject(&String.starts_with?(String.trim_leading(&1), "* "))
  end

  defp blocks([], _state, found), do: found |> Enum.map(&Enum.reverse/1) |> Enum.reverse()

  # `state` is `:blank` after a blank line, `:code` inside a block, and
  # `:text` anywhere else.
  defp blocks([line | rest], state, found) do
    cond do
      String.trim(line) == "" and state == :code ->
        [open | closed] = found
        blocks(rest, :code, [["" | open] | closed])

      String.trim(line) == "" ->
        blocks(rest, :blank, found)

      String.starts_with?(line, "    ") and state == :code ->
        [open | closed] = found
        blocks(rest, :code, [[String.replace_prefix(line, "    ", "") | open] | closed])

      String.starts_with?(line, "    ") and state == :blank ->
        blocks(rest, :code, [[String.replace_prefix(line, "    ", "")] | found])

      true ->
        blocks(rest, :text, found)
    end
  end

  defp key(example), do: example |> String.split("\n") |> hd()

  # A fragment's variables are often named once (a term shown alone),
  # which the macros warn of: the warnings are an example's to make, and
  # are not printed.
  defp compile!(source, example) do
    {compiled, _warnings} =
      Code.with_diagnostics(fn ->
        Code.compile_string(source, "lib/herbrand/rules.ex (#{key(example)})")
      end)

    compiled
  rescue
    error in CompileError ->
      flunk("the example `#{key(example)}` does not compile: #{error.description}\n\n#{source}")
  end

  defp module(body) do
    """
    defmodule Herbrand.RulesDocTest.Example#{System.unique_integer([:positive])} do
      use Herbrand.Rules
    #{body |> String.split("\n") |> Enum.map_join("\n", &("  " <> &1))}
    end
    """
  end

  defp placed(setting, example) do
    # The example at the indentation of the line that names it.
    setting
    |> String.split("\n")
    |> Enum.map_join("\n", fn line ->
      case String.split(line, "<<example>>") do
        [indent, ""] ->
          example |> String.split("\n") |> Enum.map_join("\n", &(indent <> &1))

        [_plain] ->
          line
      end
    end)
  end

  defp sources(example, %{in: :whole} = setting),
    do: List.wrap(setting[:before]) ++ [example] ++ List.wrap(setting[:after])

  defp sources(example, %{each: each}) do
    for line <- String.split(example, "\n") do
      module("input seen(value: symbol)\nrelation holds(value: symbol)\n" <> placed(each, line))
    end
  end

  defp sources(example, %{in: body}), do: [module(placed(body, example))]

  # The documentation says which functions a rule calls, and that there
  # are no others: it names each one the checker knows
  # (`Herbrand.Vocabulary`), so a function added is one it says.
  test "the documentation names every function of the language" do
    {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(Herbrand.Rules)

    functions =
      Map.keys(Herbrand.Vocabulary.functions()) ++
        Map.keys(Herbrand.Vocabulary.own_type_functions())

    # A function is named in backticks, or by a call of it.
    missing =
      for function <- functions, not (doc =~ ~r/(`|\b)#{function}(\(|`)/), do: function

    assert missing == [], "`Herbrand.Rules` names no function #{inspect(missing)}"
  end

  test "every example of the documentation has a setting, and every setting an example" do
    shown = Enum.map(examples(), &key/1)
    assert shown != []
    unheld = shown -- Map.keys(@settings)
    assert unheld == [], "examples of `Herbrand.Rules` held by no test: #{inspect(unheld)}"

    stale = Map.keys(@settings) -- shown
    assert stale == [], "settings whose example is no longer shown: #{inspect(stale)}"
  end

  defp settings, do: @settings

  for {first, setting} <- @settings do
    held = if setting[:check] == false, do: "compiles", else: "compiles, links and checks"

    test "the example `#{String.slice(first, 0, 60)}` #{held}" do
      first = unquote(first)
      setting = Map.fetch!(settings(), first)
      example = Enum.find(examples(), &(key(&1) == first))
      assert example, "`Herbrand.Rules` shows no example that opens `#{first}`"

      modules =
        for source <- sources(example, setting),
            {module, _binary} <- compile!(source, example),
            do: module

      on_exit(fn ->
        for module <- modules do
          :code.purge(module)
          :code.delete(module)
        end
      end)

      rules = Enum.filter(modules, &Herbrand.Rules.rules?/1)
      assert rules != []

      # The program checked: the module the setting names, or the one it makes.
      for module <- List.wrap(setting[:entry] || rules), setting[:check] != false do
        errors =
          case Herbrand.check(module, interface: false) do
            {:ok, _elaborated} -> []
            {:error, diagnostics} -> Enum.filter(diagnostics, &Herbrand.Diagnostic.error?/1)
          end

        assert errors == [],
               "the example `#{first}` does not check:\n" <>
                 Enum.map_join(errors, "\n", &"  #{&1.code} #{&1.message}")
      end
    end
  end
end
