defmodule Herbrand.Test.GenerateDecided do
  @moduledoc """
  A generator of programs with a preference inside a recursion
  (`docs/herbrand/semantics.md`, `prefer.decided`), with their inputs,
  for properties that hold `Herbrand.Pass.Decided` to the reference
  engine, which solves such a recursion in rounds as the preference is
  written and reads no rule's shape.

  A program is read off a list of small integers, each one choice, and
  zero is always the plainest, so a failing program shrinks toward a
  good way and its fallback.

  ## What a program is

  Four inputs over strings (`start`, `clause`, `next`, `bad`); `asked`,
  which starts from `start` and is asked again from every row of
  `site`; and `site`, with a preference, whose rules all read `asked`:
  so `site` is derived inside a recursion. Each of its two to four rules
  is in one of three tiers and holds what every rule holds (the atom of
  `asked`, and perhaps one literal more) and a condition of its own, or
  none.

  ## What it covers

    * a preference by both of `site`'s first columns, by either, and by
      none;
    * two and three tiers, several rules to a tier;
    * conditions of one atom and of two, with a negation or a test, that
      name both grouping columns, one, or none, and that give the head
      its last column or leave it a constant;
    * each rule's variables named apart from every other rule's, so that
      a rule is found in another only by renaming;
    * programs that do not fit: a condition that reads the recursion, one
      tied to the rest of its rule by a variable that is no grouping
      column, and an earlier rule with no condition at all. The checker
      refuses those (`H0805`), and a property holds it to refusing them:
      a program it accepts is solved in rounds, and answers as its
      lowering does.
  """

  alias Herbrand.IR

  @values ~w[a b c]

  @type generated :: %{
          program: IR.Program.t(),
          inputs: Herbrand.Reference.rows(),
          tiers: [non_neg_integer()]
        }

  @doc "A generator of programs with their inputs, and the tiers of `site`'s rules."
  @spec program() :: StreamData.t(generated())
  def program do
    StreamData.integer(0..255)
    |> StreamData.list_of(length: 120)
    |> StreamData.map(&build/1)
  end

  @doc "The program a list of choices makes."
  @spec build([non_neg_integer()]) :: generated()
  def build(choices) do
    st = %{choices: choices}
    {inputs, st} = inputs(st)
    {by, st} = one_of(st, [["f", "s"], ["s"], ["f"], []])
    {shared, st} = pick(st, 4)
    {count, st} = pick(st, 3)

    {rules, _st} =
      Enum.map_reduce(0..(count + 1), st, fn index, st ->
        # The first rule is of the earliest tier and the second of a
        # later one, so the plainest choices still make two tiers.
        {tier, st} = if index == 0, do: {0, st}, else: pick(st, 3)
        tier = if index == 1, do: max(tier, 1), else: tier
        {condition, st} = pick(st, 11)
        {rule(index, tier, shared, condition), st}
      end)

    statements =
      [
        input("start", ~w[f s]),
        input("clause", ~w[s t]),
        input("next", ~w[t f s]),
        input("bad", ~w[t]),
        [
          decl("asked", ~w[f s]),
          %IR.Rule{
            heads: [atom("asked", [v("f"), v("s")])],
            body: [atom("start", [v("f"), v("s")])]
          },
          %IR.Rule{
            heads: [atom("asked", [v("f"), v("s")])],
            body: [
              atom("site", [wild(), wild(), v("t")]),
              atom("next", [v("t"), v("f"), v("s")])
            ]
          },
          %{decl("site", ~w[f s t]) | prefer: by},
          %IR.Output{relation: "site"},
          %IR.Output{relation: "asked"}
        ],
        rules
      ]
      |> Enum.concat()

    %{
      program: %IR.Program{statements: statements},
      inputs: inputs,
      tiers: Enum.map(rules, & &1.tier)
    }
  end

  # ---------------------------------------------------------------------------
  # Choices
  # ---------------------------------------------------------------------------

  defp pick(%{choices: [choice | rest]} = st, n), do: {rem(choice, n), %{st | choices: rest}}
  defp pick(%{choices: []} = st, _n), do: {0, st}

  defp one_of(st, options) do
    {at, st} = pick(st, length(options))
    {Enum.at(options, at), st}
  end

  defp v(name), do: %IR.Var{name: name}
  defp str(value), do: %IR.Str{value: value}
  defp atom(name, args), do: %IR.Atom{relation: name, args: args}
  defp no(atom), do: %IR.Not{literal: atom}
  defp wild, do: %IR.Wildcard{}

  defp decl(name, columns) do
    %IR.Relation{
      name: name,
      fields: for(column <- columns, do: %IR.Field{name: column, type: :symbol})
    }
  end

  defp input(name, columns),
    do: [%{decl(name, columns) | mode: :mutable}, %IR.Input{relation: name}]

  defp inputs(st) do
    Enum.reduce([{"start", 2}, {"clause", 2}, {"next", 3}, {"bad", 1}], {%{}, st}, fn
      {name, width}, {inputs, st} ->
        {count, st} = pick(st, 6)

        {rows, st} =
          Enum.map_reduce(1..count//1, st, fn _, st ->
            Enum.map_reduce(1..width, st, fn _, st -> one_of(st, @values) end)
          end)

        {Map.put(inputs, name, Enum.uniq(rows)), st}
    end)
  end

  # ---------------------------------------------------------------------------
  # A rule of `site`
  # ---------------------------------------------------------------------------

  # The rule at `index`: what every rule holds, its condition, and a head
  # that takes its last column from the condition where that gives one.
  # Its variables are its own, named for the index.
  defp rule(index, tier, shared, condition) do
    {f, s, t, n} = {v("f#{index}"), v("s#{index}"), v("t#{index}"), v("n#{index}")}
    {condition, value} = condition(condition, f, s, t, n, index)
    body = [atom("asked", [f, s])] ++ shared(shared, f, n) ++ condition
    %IR.Rule{heads: [atom("site", [f, s, value])], body: body, tier: tier}
  end

  # What every rule of the program holds beside its atom of `asked`.
  defp shared(0, _f, _n), do: []
  defp shared(1, f, _n), do: [atom("next", [wild(), f, wild()])]
  defp shared(2, f, _n), do: [no(atom("bad", [f]))]
  # A variable the rest of the rule holds, for a condition to be tied by.
  defp shared(3, f, n), do: [atom("next", [n, f, wild()])]

  # A condition, and the head's last column with it.
  defp condition(kind, f, s, t, n, index) do
    constant = str(Enum.at(~w[any own bad], rem(index, 3)))

    case kind do
      0 -> {[], constant}
      1 -> {[atom("clause", [s, t])], t}
      2 -> {[atom("bad", [f])], constant}
      3 -> {[atom("clause", [s, t]), no(atom("bad", [t]))], t}
      4 -> {[atom("clause", [s, t]), %IR.Compare{op: :ne, left: t, right: str("c")}], t}
      5 -> {[atom("bad", [t]), atom("next", [t, wild(), wild()])], constant}
      6 -> {[atom("clause", [f, t])], t}
      7 -> {[atom("clause", [s, wild()]), atom("bad", [s])], constant}
      # What does not fit: a condition that reads the recursion, and
      # one tied to the rest by a variable that is no grouping column.
      8 -> {[atom("asked", [s, f]), atom("clause", [s, t])], t}
      9 -> {[atom("clause", [n, t])], t}
      10 -> {[atom("next", [t, f, s]), no(atom("clause", [t, wild()]))], constant}
    end
  end
end
