defmodule Argus.FindingHeadsTest do
  @moduledoc """
  Every row shape a rule can emit renders through a real builder clause.

  The shapes are read off the Datalog programs argus ships
  (`Argus.RuleTree.path/1`: an analysis's file is its program whole, the
  library's rules with its own), not listed by hand: each
  rule head of an output relation fixes some columns to literals
  (`blocks_on_peer(mod, "init", callee, "call", "unknown", "", "",
  "conditional")`), and every combination of those literals — with the
  remaining columns either one of the alternatives the column's doc
  declares (`"rescue | erpc_transport | rpc"`) or a placeholder — must
  reach a `finding/2` (or `evidence/2`) clause that renders it — and an
  error-severity finding must say what to do (`help`). A new head whose
  literals no clause matches fails here rather than in a user's project,
  where it would be reported with its raw columns.
  """

  use ExUnit.Case, async: true

  alias Argus.Analysis

  # Placeholder values a free column of text takes, all at once per
  # attempt: a builder that needs digits, an instruction ID or an empty
  # site renders under at least one of them. A column of a number takes
  # an integer (`text_column/2`).
  @fillers ["M:f/1#3", "M:f/1", "M", "", "dynamic", "3"]

  # A free column of a union type takes a value of each of the type's
  # constructors (`samples/1`), each with every filler: read from the
  # schema's types, so a type an output comes to hold needs no list here.

  # A free column the program declares a function's takes a function's
  # ID under every filler: a builder may write the function as a reader
  # does (`Argus.Findings.api_name/2`), which no other text allows.
  @function "M:f/1"

  for mod <- Analysis.builtin_analysis_modules(),
      function_exported?(mod, :finding, 2) do
    @mod mod

    test "#{inspect(mod)}: every head's row shape renders" do
      source = program(@mod)
      heads = heads(source)
      functions = function_columns(source)

      for relation <- @mod.output_relations() do
        name = Atom.to_string(relation.name)
        shapes = Map.get(heads, name, [])
        assert shapes != [], "#{relation.name} is an output with no rule head in its program"

        # A re-tier relation's rows move the analysis's findings and
        # render nothing of their own (Argus.Findings.Tooling).
        for shape <- shapes,
            not Map.has_key?(relation, :retier),
            row <- expand(relation, shape, Map.get(functions, name, [])) do
          assert_renders(@mod, relation, row)
        end
      end
    end
  end

  test "the head parser reads literals, placeholders and expressions" do
    source = """
    // blocks_on_peer(x, "commented") :- nothing.
    .decl blocks_on_peer(a: symbol)
    blocks_on_peer(mod, "init", cat(api, ".", op), "") :-
      thing(mod, "not, a head").
    fact("a", "b").
    """

    assert heads_in(source) == %{
             "blocks_on_peer" => [[:free, {:lit, "init"}, :free, {:lit, ""}]],
             "fact" => [[{:lit, "a"}, {:lit, "b"}]]
           }
  end

  test "a head that builds a value is read beside the value's own rows" do
    source = """
    .decl found(site: instr_id, api: func_id, kind: symbol)
    found(site, mfa, "cmd"), func_id__mfa__at2(mfa, m, "cmd", a) :-
      call(site, m, a).
    """

    assert heads_in(source) == %{"found" => [[:free, :free, {:lit, "cmd"}]]}
    assert function_columns(source) == %{"found" => [1]}
  end

  # ── Rendering ───────────────────────────────────────────────────────

  defp assert_renders(mod, relation, row_template) do
    # Every column of one type takes the same value in an attempt, and
    # the types a row holds take theirs in every combination.
    types = for {:sample, type} <- row_template, uniq: true, do: type

    attempts =
      for filler <- @fillers, chosen <- cartesian(Enum.map(types, &samples/1)) do
        values = Map.new(Enum.zip(types, chosen))

        row =
          Enum.map(row_template, fn
            :free -> filler
            {:sample, type} -> Map.fetch!(values, type)
            {:constant, value} -> value
            value -> value
          end)

        {row, render(mod, relation, row)}
      end

    rendered = for {_row, {:ok, attrs}} <- attempts, do: attrs

    if rendered == [] do
      flunk(
        "#{inspect(mod)}.#{relation.name}: no clause renders #{inspect(row_template)}:\n" <>
          Enum.map_join(attempts, "\n", fn {row, {:error, e}} ->
            "  #{inspect(row)} → #{Exception.format_banner(:error, e)}"
          end)
      )
    end

    # An error says what to do about it.
    for %{severity: :error} = attrs <- rendered do
      assert attrs.help != [],
             "#{inspect(mod)}.#{relation.name} is an error with no help: #{attrs.title}"
    end

    for attrs <- rendered, module <- modules(attrs), module != nil do
      name = module |> Atom.to_string() |> String.replace_prefix("Elixir.", "")

      refute String.contains?(name, [":", "/"]),
             "#{inspect(mod)}.#{relation.name} invented module #{inspect(module)}"
    end
  end

  defp render(mod, relation, row) do
    builder = if Map.has_key?(relation, :evidence), do: :evidence, else: :finding
    {:ok, apply(mod, builder, [relation.name, row])}
  rescue
    e -> {:error, e}
  end

  defp modules(%{related: related} = attrs),
    do: [attrs.module | Enum.map(related, & &1.module)]

  defp modules(frame), do: [frame.module]

  # A head's template rows: a literal stays, an enumerated column takes
  # each alternative its doc declares, anything else is `:free`.
  defp expand(relation, shape, functions) do
    relation.fields
    |> Enum.zip(shape)
    |> Enum.with_index()
    |> Enum.map(fn {column, index} ->
      if index in functions and elem(column, 1) == :free,
        do: [@function],
        else: alternatives_of(column)
    end)
    |> cartesian()
  end

  defp alternatives_of(column) do
    case column do
      # A head writes a value as the id the lowering computed: a number
      # for a constructor with no field, a variable for any other. A type
      # host code holds as text is handed to a builder as text, and is a
      # column of text here.
      {{_name, {:value, type}, _doc} = field, written} ->
        cond do
          Argus.Values.spelled?(type) -> text_column(field, written)
          written == :free -> [{:sample, type}]
          true -> [constant(type, elem(written, 1))]
        end

      {field, written} ->
        text_column(field, written)
    end
  end

  # A number is an integer in a row, a literal one as the head wrote it.
  defp text_column({_name, :number, _doc}, {:lit, value}), do: [String.to_integer(value)]
  defp text_column(_field, {:lit, value}), do: [value]
  defp text_column({_name, :number, _doc}, :free), do: [3]
  defp text_column({_name, _kind, doc}, :free), do: alternatives(doc) || [:free]

  # The value of the type a head wrote as a constant: the constructor
  # with no field whose id it is, or any value of the type where the
  # lowering wrote an id this cannot read back.
  defp constant(type, id) do
    declared = Argus.Values.declared([])

    found =
      Enum.find(samples(type), fn value ->
        tuple_size(value) == 1 and
          Integer.to_string(Argus.Values.id(value, type, declared)) == id
      end)

    if found, do: {:constant, found}, else: {:sample, type}
  end

  # A value of each constructor of a schema type, its fields filled by
  # their kinds: what a builder is handed for a column of the type.
  defp samples(type) do
    types = Map.new(Argus.Schema.types(), &{&1.name, &1.constructors})
    for constructor <- Map.fetch!(types, type), do: sample(constructor, types, [type])
  end

  defp sample(%{name: name, fields: fields}, types, within) do
    List.to_tuple([name | Enum.map(fields, fn {_field, kind} -> field(kind, types, within) end)])
  end

  defp field(:instr_id, _types, _within), do: "M:f/1#3"
  defp field(:module_name, _types, _within), do: "M"
  defp field(:symbol, _types, _within), do: ":name"
  defp field(kind, _types, _within) when kind in [:number, :int64, :label], do: 0
  defp field(:func_id, _types, _within), do: "M:f/1"
  defp field({:value, :func_id}, _types, _within), do: "M:f/1"

  # A value inside a value: of the first constructor that holds none of
  # the types around it, so a type that holds itself ends. A type host
  # code holds as text (a module, an object) is that text inside a value
  # too, which is what a builder is handed.
  defp field({:value, type}, types, within) do
    value =
      types
      |> Map.fetch!(type)
      |> Enum.find(fn %{fields: fields} ->
        not Enum.any?(fields, fn {_field, kind} ->
          match?({:value, inner} when inner == type, kind) or
            (match?({:value, _inner}, kind) and elem(kind, 1) in within)
        end)
      end)
      |> sample(types, [type | within])

    if Argus.Values.spelled?(type), do: Argus.Values.spelling(type, value), else: value
  end

  defp cartesian([]), do: [[]]
  defp cartesian([values | rest]), do: for(v <- values, tail <- cartesian(rest), do: [v | tail])

  # A doc that opens with "rescue | erpc_transport | rpc" declares the
  # values a column takes (the prose after them says when); a doc in
  # prose does not.
  defp alternatives(doc) do
    case Regex.run(~r/^[a-z_]+(?: \| [a-z_]+)+(?=$|[ ,;])/, doc) do
      [run] -> String.split(run, " | ")
      nil -> nil
    end
  end

  # ── Reading rule heads ──────────────────────────────────────────────

  # The text of an analysis's program.
  defp program(mod) do
    mod.rules()
    |> Argus.Rules.path()
    |> Argus.RuleTree.path()
    |> File.read!()
  end

  defp heads(source) do
    source
    |> heads_in()
    |> written()
    |> Map.new(fn {name, shapes} -> {name, Enum.uniq(shapes)} end)
  end

  # The columns of each relation the program declares a function's
  # (`func_id`), by their positions from 0.
  defp function_columns(source) do
    for [_all, name, columns] <- Regex.scan(~r/^\.decl ([a-z_][a-z0-9_]*)\(([^)]*)\)/m, source),
        into: %{} do
      positions =
        for {column, index} <- Enum.with_index(String.split(columns, ",")),
            String.ends_with?(String.trim(column), ": func_id"),
            do: index

      {name, positions}
    end
  end

  # A relation with a preference is written out as one relation a tier
  # (`name__tier0`, `Herbrand.Pass.Prefer`), which hold the heads its
  # rules wrote, and the relation itself only copies their rows through
  # variables. The shapes of its rows are the tiers' heads.
  defp written(heads) do
    tiers =
      for {name, shapes} <- heads,
          [_, relation] <- [Regex.run(~r/^(.+)__tier[0-9]+$/, name)],
          reduce: %{} do
        acc -> Map.update(acc, relation, shapes, &(&1 ++ shapes))
      end

    Map.merge(heads, tiers)
  end

  defp heads_in(source) do
    source
    |> String.replace(~r{//[^\n]*}, "")
    |> statements()
    |> Enum.flat_map(fn statement ->
      case Regex.run(~r/^([a-z_][a-z0-9_]*)\(/, statement) do
        [prefix, name] ->
          {args, rest} =
            args(
              binary_part(statement, byte_size(prefix), byte_size(statement) - byte_size(prefix))
            )

          rest = String.trim_leading(rest)

          # A head that builds a value is followed by the rows of the
          # value it builds, heads of the same rule.
          if String.starts_with?(rest, [":-", ".", ","]) or rest == "",
            do: [{name, args}],
            else: []

        nil ->
          []
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # Statements begin at column 0 (bodies are indented) and are not
  # directives.
  defp statements(source) do
    source
    |> String.split(~r/\n(?=[a-z_])/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == "" or String.starts_with?(&1, ".")))
  end

  # The top-level arguments of a head, after its opening paren, and what
  # follows the closing one.
  defp args(text), do: args(text, 0, "", [], false)

  defp args(<<?", rest::binary>>, depth, cur, acc, false),
    do: args(rest, depth, cur <> "\"", acc, true)

  defp args(<<?", rest::binary>>, depth, cur, acc, true),
    do: args(rest, depth, cur <> "\"", acc, false)

  defp args(<<c, rest::binary>>, depth, cur, acc, true),
    do: args(rest, depth, cur <> <<c>>, acc, true)

  defp args(<<?(, rest::binary>>, depth, cur, acc, false),
    do: args(rest, depth + 1, cur <> "(", acc, false)

  defp args(<<?), rest::binary>>, 0, cur, acc, false),
    do: {Enum.reverse([arg(cur) | acc]), rest}

  defp args(<<?), rest::binary>>, depth, cur, acc, false),
    do: args(rest, depth - 1, cur <> ")", acc, false)

  defp args(<<?,, rest::binary>>, 0, cur, acc, false),
    do: args(rest, 0, "", [arg(cur) | acc], false)

  defp args(<<c, rest::binary>>, depth, cur, acc, false),
    do: args(rest, depth, cur <> <<c>>, acc, false)

  defp arg(text) do
    case Regex.run(~r/^"([^"]*)"$/, String.trim(text)) do
      [_, literal] -> {:lit, literal}
      nil -> :free
    end
  end
end
