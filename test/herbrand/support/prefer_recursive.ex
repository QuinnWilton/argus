defmodule Herbrand.Test.PreferRecursive do
  @moduledoc """
  A generator of programs with a preference that a recursion derives or
  does not, for the property the refusal of one (`H0805`,
  `:prefer_in_recursion`) stands on: which rows of a relation with a
  preference stand is decided from tiers that are complete, and inside
  a recursion that derives the relation none is.

  Every program holds the same declarations (`Menu`): inputs, the
  relation `site` with a preference, a rule of each of three tiers, and
  the relation `asked` that `site`'s rules read. What differs is which
  of `site`'s rules a program keeps, and how `asked` is derived:

    * `:none` — from the inputs alone;
    * `:beside` — by a recursion of its own that reads nothing of
      `site`: the preference lies above it, and stands;
    * `:direct` — from `site` itself, so `site` is derived inside the
      recursion;
    * `:through` — from `site` by way of a relation between them, a
      recursion of three relations.

  The first two are programs the checker accepts and every lowering
  runs. The last two it refuses, however few of `site`'s rules are
  kept, and for nothing else.

  Each refused program has a twin, the program an author writes in its
  place: `site` with no preference, and each later tier's rule holding
  the negation of what sets the earlier tiers apart, which lies below
  the recursion (`clause`, an input). The twin is accepted and runs.
  """

  alias Herbrand.IR
  alias Herbrand.Link

  defmodule Menu do
    @moduledoc false
    use Herbrand.Rules

    input start(f: symbol, s: symbol)
    input clause(s: symbol, t: symbol)
    input next(t: symbol, f: symbol, s: symbol)

    relation asked(f: symbol, s: symbol), library: true
    relation hop(f: symbol, s: symbol), library: true

    relation site(f: symbol, s: symbol, t: symbol), prefer: [by: [:f, :s]]
    output site

    rule site(f, s, t), do: asked(f, s) and clause(s, t)
    rule site(f, s, "own"), tier: 1, do: asked(f, s) and clause(f, _)
    rule site(f, s, "any"), tier: 2, do: asked(f, s)

    # How `asked` is derived, each rule of one way by the relation of
    # its name: the way's rules are kept and the others' left out.
    relation none(f: symbol, s: symbol), library: true
    relation beside(f: symbol, s: symbol), library: true
    relation direct(f: symbol, s: symbol), library: true
    relation through(f: symbol, s: symbol), library: true

    rule asked(f, s), do: start(f, s)

    rule beside(f, s), do: asked(g, _) and next(g, f, s)
    rule direct(f, s), do: site(_, _, t) and next(t, f, s)
    rule hop(f, s), do: site(_, _, t) and next(t, f, s)
    rule through(f, s), do: hop(f, s)
  end

  @type way :: :none | :beside | :direct | :through

  @type generated :: %{
          program: IR.Program.t(),
          twin: IR.Program.t(),
          inputs: Herbrand.Reference.rows(),
          way: way(),
          tiers: [non_neg_integer()]
        }

  @ways [:none, :beside, :direct, :through]
  @keys ~w[a b c any own]

  @doc "The ways `asked` is derived."
  @spec ways() :: [way(), ...]
  def ways, do: @ways

  @doc "Whether the way puts `site` inside a recursion that derives it."
  @spec recursive?(way()) :: boolean()
  def recursive?(way), do: way in [:direct, :through]

  defp statements, do: Link.link!(Menu).statements

  @doc "A generator of programs, each with its twin and inputs."
  @spec program() :: StreamData.t(generated())
  def program do
    key = StreamData.member_of(@keys)
    pairs = StreamData.map(StreamData.list_of({key, key}, max_length: 5), &Enum.uniq/1)
    triples = StreamData.map(StreamData.list_of({key, key, key}, max_length: 5), &Enum.uniq/1)

    inputs =
      StreamData.map({pairs, pairs, triples}, fn {start, clause, next} ->
        %{
          "start" => Enum.map(start, &Tuple.to_list/1),
          "clause" => Enum.map(clause, &Tuple.to_list/1),
          "next" => Enum.map(next, &Tuple.to_list/1)
        }
      end)

    tiers =
      StreamData.map(
        StreamData.list_of(StreamData.member_of([0, 1, 2]), min_length: 1, max_length: 3),
        &(&1 |> Enum.uniq() |> Enum.sort())
      )

    StreamData.map({StreamData.member_of(@ways), tiers, inputs}, fn {way, tiers, inputs} ->
      build(way, tiers, inputs)
    end)
  end

  @doc "The program that derives `asked` the `way` named and keeps `site`'s rules of `tiers`."
  @spec build(way(), [non_neg_integer()], Herbrand.Reference.rows()) :: generated()
  def build(way, tiers, inputs) do
    ways = Enum.map(@ways, &Atom.to_string/1)
    kept = Atom.to_string(way)

    statements =
      Enum.flat_map(statements(), fn
        %IR.Relation{name: name} = relation ->
          if name in ways, do: [], else: [relation]

        %IR.Rule{heads: [%IR.Atom{relation: "site"}], tier: tier} = rule ->
          if tier in tiers, do: [rule], else: []

        %IR.Rule{heads: [%IR.Atom{relation: "hop"}]} = rule ->
          if way == :through, do: [rule], else: []

        # A way's rule is a rule of `asked`.
        %IR.Rule{heads: [%IR.Atom{relation: ^kept} = head]} = rule ->
          [%{rule | heads: [%{head | relation: "asked"}]}]

        %IR.Rule{heads: [%IR.Atom{relation: name}]} = rule ->
          if name in ways, do: [], else: [rule]

        statement ->
          [statement]
      end)

    %{
      program: %IR.Program{statements: statements},
      twin: %IR.Program{statements: twin(statements)},
      inputs: inputs,
      way: way,
      tiers: tiers
    }
  end

  # The program with no preference: a rule of a later tier holds the
  # negation of what sets each earlier tier the program keeps apart.
  defp twin(statements) do
    tiers =
      for %IR.Rule{heads: [%IR.Atom{relation: "site"}], tier: tier} <- statements, do: tier

    wild = %IR.Wildcard{}
    not_clause = fn key -> %IR.Not{literal: %IR.Atom{relation: "clause", args: [key, wild]}} end

    Enum.map(statements, fn
      %IR.Relation{name: "site"} = relation ->
        %{relation | prefer: nil}

      %IR.Rule{heads: [%IR.Atom{relation: "site", args: [f, s, _t]}], tier: tier, body: body} =
          rule ->
        # Tier 0 derives a row of a group where `clause` holds of its
        # site, and tier 1 where it holds of its function.
        earlier =
          for {before, key} <- [{0, s}, {1, f}], before < tier, before in tiers do
            not_clause.(key)
          end

        %{rule | tier: 0, body: body ++ earlier}

      statement ->
        statement
    end)
  end
end
