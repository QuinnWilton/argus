defmodule Argus.ExtractorRelationsTest do
  @moduledoc """
  Every extractor declares the relations it emits, and every one of them
  exists in the schema and is read by a rule. Twelve relations had
  accumulated that no rule read — extracted on every run, versioned,
  digested — before anything asked this question.
  """

  use ExUnit.Case, async: true

  alias Argus.{Analysis, Schema}

  defp extractors do
    Analysis.builtin_analysis_modules()
    |> Enum.flat_map(& &1.extractors())
    |> Enum.uniq()
  end

  defp source(extractor) do
    extractor
    |> Module.split()
    |> Enum.map_join("/", &Macro.underscore/1)
    |> then(&File.read!("lib/#{&1}.ex"))
  end

  # A table-driven extractor names its relation through a variable, so
  # no literal appears at the call site: the source scan is blind to it,
  # and the declaration stands on its own (the other two tests still hold
  # it to the schema and the rules). Dependence hands each relation to a
  # helper that emits one row per source, which the scan cannot see into,
  # and the argument extractor's rows are its kernel's.
  @table_driven %{
    Argus.Extractors.EctoSchema => [:schema_field, :redacted_field],
    Argus.Extractors.Arguments => :declared,
    Argus.Extractors.Dependence => :declared
  }

  defp emitted_in_source(extractor) do
    case Map.get(@table_driven, extractor, []) do
      :declared ->
        MapSet.new(extractor.relations())

      extra ->
        ~r/add_fact\(\s*(?:[^,:()]+,\s*)*:([a-z_0-9]+)/
        |> Regex.scan(source(extractor))
        |> MapSet.new(fn [_, name] -> String.to_atom(name) end)
        |> MapSet.union(MapSet.new(extra))
    end
  end

  # The rules of every program argus ships, without its directives. A
  # program's file is the program whole: it declares every fact relation
  # its entry module includes, read or not, so a relation's name in a
  # declaration says nothing of a rule that reads it.
  # Every program's rules, the design review's among them: its rules
  # read argus's facts as the built-in analyses' do.
  defp rules_source do
    Enum.map_join(Argus.Rules.entries(), "\n", fn entry ->
      entry |> Argus.Rules.path() |> Argus.RuleTree.path() |> File.read!() |> rules_of()
    end) <> "\n" <> File.read!("lib/argus/design/rules.ex")
  end

  defp rules_of(text) do
    text
    |> String.split("\n")
    |> Enum.reject(&String.starts_with?(&1, "."))
    |> Enum.join("\n")
  end

  defp read?(rules, relation), do: Regex.match?(~r/(?<![\w.])#{relation}\(/, rules)

  # The checks below have teeth: a relation is not read for being
  # declared and loaded, and the rules read are every program's.
  test "a relation is read by a rule that names it, not by its declaration" do
    rules =
      rules_of("""
      .decl declared(x: symbol) mutable
      .input declared
      .decl out(x: symbol)
      out(x) :-
        named(x).
      .output out
      """)

    refute read?(rules, :declared)
    assert read?(rules, :named)

    shipped = rules_source()
    assert File.read!(Argus.RuleTree.path("stage0.dl")) =~ ~r/^\.decl remote_call\(/m
    refute shipped =~ ~r/^\s*\.[a-z]/m
    assert shipped =~ ~r/^[a-z_][a-z0-9_]*\(.*\) :-$/m
    assert read?(shipped, :remote_call)
  end

  # A prior relation has no extractor; the questions fill it. The same
  # discipline applies: a question names a schema relation, and a rule
  # reads every prior relation the schema declares.
  test "every prior relation is filled by a question and read by a rule" do
    filled = Argus.Priors.questions() |> Enum.map(& &1.relation()) |> MapSet.new()
    declared = Schema.layer_3() |> Enum.map(& &1.name) |> MapSet.new()
    rules = rules_source()

    assert filled == declared,
           "questions fill #{inspect(filled)}, the schema declares #{inspect(declared)}"

    for relation <- declared do
      assert read?(rules, relation), "no rule reads #{relation}"
    end
  end

  test "every declared relation is in the schema" do
    names = MapSet.new(Schema.names())

    for extractor <- extractors(), relation <- extractor.relations() do
      assert MapSet.member?(names, relation),
             "#{inspect(extractor)} declares #{relation}, which Argus.Schema does not define"
    end
  end

  test "every declared relation is read by some rule" do
    rules = rules_source()

    unread =
      for extractor <- extractors(),
          relation <- extractor.relations(),
          not read?(rules, relation),
          do: {extractor, relation}

    assert unread == [],
           "extracted on every run and read by nothing:\n" <>
             Enum.map_join(unread, "\n", fn {e, r} -> "  #{inspect(e)} -> #{r}" end)
  end

  test "the declaration matches what the source emits" do
    for extractor <- extractors() do
      declared = MapSet.new(extractor.relations())
      emitted = emitted_in_source(extractor)

      assert MapSet.equal?(declared, emitted),
             "#{inspect(extractor)}: declared #{inspect(MapSet.to_list(declared))}, " <>
               "source emits #{inspect(MapSet.to_list(emitted))}"
    end
  end
end
