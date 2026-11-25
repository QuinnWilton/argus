defmodule Herbrand.Test.DemandNegated do
  @moduledoc """
  A generator of programs that negate or count a demanded relation, for
  the property the warning of an unasked key (`H1007`,
  `:demand_negated`) stands on: a rule that reads a demanded relation
  that way at a key it does not ask for answers otherwise than it
  would of the relation with no demand, and one that asks does not.

  Every program holds the same declarations (`Menu`): inputs, a
  demanded relation `d` asked for the keys `seen` holds, and a second
  demanded relation `p` whose keys are `d`'s. What differs is which of
  `d`'s rules it keeps, which one of the menu's readers, and its
  inputs. The readers are of three sorts, told apart by the relation
  each derives:

    * `asked_…` — a rule that says in its own body that the key it
      negates or counts `d` at is asked for, in each way the checker
      reads;
    * `unasked_…` — a rule that does not;
    * `ranging_…` — a rule whose count ranges over the key: it brings
      no key to the count, counts the rows `d` holds, and is not
      warned of.

  Each program comes with its twin: the same program, demands and
  all, but that what the reader negates or counts is `d_all`, which is
  `d` with no demand. Only that one read differs, so the two answer
  alike exactly where the negation or the count did not hold for want
  of asking. (The whole program with no demand is not the twin: a rule
  that asks by a row of `d`, or of `p`, reads those rows only at the
  keys asked for, and that is what a demand is for.)

  Every rule of `d` derives a row from rows of its own key alone, so
  the demanded `d` is `d_all` at the keys asked for, and where a reader
  answers otherwise in the twin can be said from the rows of `d_all`.

  A reader that counts also comes as the warning's help would have it
  (`helped/2`): with the atom of the keys asked for written inside the
  count. That changes no answer, which is what makes it help and not
  another rule.
  """

  alias Herbrand.IR
  alias Herbrand.Link

  defmodule Menu do
    @moduledoc false
    use Herbrand.Rules

    input n(x: symbol)
    input seen(x: symbol)
    input base(x: symbol, y: symbol)

    relation d(x: symbol, y: symbol), demand: [:x]
    rule d_asked(x), do: seen(x)

    rule d(x, y), do: base(x, y)
    rule d(x, "a"), do: n(x)
    rule d(x, "b"), do: base(x, x)
    rule d(x, y), do: d(x, z) and base(z, y)
    rule d(x, y), do: base(x, z) and base(z, y)

    # The keys of `p` are the keys of `d`, and nothing else asks for it.
    relation p(x: symbol), demand: [:x]
    rule p_asked(x), do: d_asked(x)
    rule p(x), do: n(x)

    relation asked_by_keys(x: symbol)
    relation asked_by_row(x: symbol)
    relation asked_by_rule(x: symbol)
    relation asked_by_shared(x: symbol)
    relation asked_count(x: symbol, c: number)
    relation unasked_not(x: symbol)
    relation unasked_any_key(x: symbol)
    relation unasked_count(x: symbol, c: number)
    relation ranging_count(x: symbol, c: number)
    relation ranging_any_key(x: symbol, c: number)

    rule asked_by_keys(x), do: n(x) and d_asked(x) and not d(x, _)
    rule asked_by_row(x), do: d(x, "a") and not d(x, "b")
    rule asked_by_rule(x), do: seen(x) and n(x) and not d(x, _)
    rule asked_by_shared(x), do: p(x) and not d(x, _)

    rule asked_count(x, c) do
      seen(x)
      c = count(d(x, _))
    end

    rule unasked_not(x), do: n(x) and not d(x, _)
    rule unasked_any_key(x), do: n(x) and not d(_, x)

    rule unasked_count(x, c) do
      n(x)
      c = count(d(x, _))
    end

    # The key is the count's own: for each `x`, the keys `base` gives it
    # at which `d` holds a row.
    rule ranging_count(x, c) do
      n(x)
      c = count(base(x, k) and d(k, _))
    end

    rule ranging_any_key(x, c) do
      n(x)
      c = count(d(_, x))
    end

    output asked_by_keys
    output asked_by_row
    output asked_by_rule
    output asked_by_shared
    output asked_count
    output unasked_not
    output unasked_any_key
    output unasked_count
    output ranging_count
    output ranging_any_key
  end

  @type sort :: :asked | :unasked | :ranging

  @type generated :: %{
          program: IR.Program.t(),
          twin: IR.Program.t(),
          inputs: Herbrand.Reference.rows(),
          reader: String.t(),
          sort: sort()
        }

  @keys ~w[a b c d]

  @doc "The readers of the menu, each with its sort."
  @spec readers() :: [{String.t(), sort()}, ...]
  def readers do
    for %IR.Rule{heads: [%IR.Atom{relation: relation}]} <- statements(),
        sort = sort(relation),
        do: {relation, sort}
  end

  defp statements, do: Link.link!(Menu).statements

  defp sort("asked_" <> _), do: :asked
  defp sort("unasked_" <> _), do: :unasked
  defp sort("ranging_" <> _), do: :ranging
  defp sort(_other), do: nil

  # The rules of `d` a program chooses among.
  defp derivations do
    for %IR.Rule{heads: [%IR.Atom{relation: "d"}]} = rule <- statements(), do: rule
  end

  @doc "A generator of programs with one reader each, each with its twin and inputs."
  @spec program() :: StreamData.t(generated())
  def program do
    key = StreamData.member_of(@keys)
    keys = StreamData.map(StreamData.list_of(key, max_length: 4), &Enum.uniq/1)
    pairs = StreamData.map(StreamData.list_of({key, key}, max_length: 5), &Enum.uniq/1)

    inputs =
      StreamData.map({keys, keys, pairs}, fn {n, seen, base} ->
        %{
          "n" => Enum.map(n, &[&1]),
          "seen" => Enum.map(seen, &[&1]),
          "base" => Enum.map(base, fn {x, y} -> [x, y] end)
        }
      end)

    kept = StreamData.list_of(StreamData.member_of(derivations()), min_length: 1, max_length: 3)

    StreamData.map({StreamData.member_of(readers()), kept, inputs}, fn {reader, kept, inputs} ->
      build(reader, kept, inputs)
    end)
  end

  @doc "The program that keeps `kept` of the rules of `d` and the one reader, over `inputs`."
  @spec build({String.t(), sort()}, [IR.Rule.t()], Herbrand.Reference.rows()) :: generated()
  def build({reader, sort}, kept, inputs) do
    statements =
      Enum.filter(statements(), fn
        %IR.Rule{heads: [%IR.Atom{relation: "d"}]} = rule ->
          rule in kept

        %IR.Rule{heads: [%IR.Atom{relation: relation}]} ->
          sort(relation) == nil or relation == reader

        %IR.Output{relation: relation} ->
          relation == reader

        _declaration ->
          true
      end)

    %{
      program: %IR.Program{statements: statements},
      twin: %IR.Program{statements: twin(statements, reader)},
      inputs: inputs,
      reader: reader,
      sort: sort
    }
  end

  @all "d_all"

  @doc "The name of `d` with no demand, in a twin."
  @spec all() :: String.t()
  def all, do: @all

  # `d_all` declared and derived as `d` is, with no demand, and read
  # where the reader negates or counts `d`.
  defp twin(statements, reader) do
    Enum.flat_map(statements, fn
      %IR.Relation{name: "d"} = relation ->
        [relation, %{relation | name: @all, demand: nil}]

      %IR.Rule{heads: [%IR.Atom{relation: "d"} = head], body: body} = rule ->
        [rule, %{rule | heads: [%{head | relation: @all}], body: Enum.map(body, &renamed/1)}]

      %IR.Rule{heads: [%IR.Atom{relation: ^reader}], body: body} = rule ->
        [%{rule | body: Enum.map(body, &tested/1)}]

      statement ->
        [statement]
    end)
  end

  defp renamed(%IR.Atom{relation: "d"} = atom), do: %{atom | relation: @all}
  defp renamed(literal), do: literal

  # A literal with the atoms of `d` it negates or counts read of `d_all`.
  defp tested(%IR.Not{literal: literal} = negation), do: %{negation | literal: renamed(literal)}

  defp tested(%IR.Compare{right: %IR.Aggregate{body: body} = aggregate} = compare),
    do: %{compare | right: %{aggregate | body: Enum.map(body, &renamed/1)}}

  defp tested(literal), do: literal

  @doc """
  The program as the warning's help for a count would have it, or `nil`
  for a reader that counts nothing or counts `d` at no variable: the
  reader's count with the atom of the keys asked for inside it, at the
  key the count reads `d` at.
  """
  @spec helped(IR.Program.t(), String.t()) :: IR.Program.t() | nil
  def helped(%IR.Program{statements: statements} = program, reader) do
    {statements, helped?} =
      Enum.map_reduce(statements, false, fn
        %IR.Rule{heads: [%IR.Atom{relation: ^reader}], body: body} = rule, helped? ->
          {body, found?} = Enum.map_reduce(body, false, &inside/2)
          {%{rule | body: body}, helped? or found?}

        statement, helped? ->
          {statement, helped?}
      end)

    if helped?, do: %{program | statements: statements}
  end

  defp inside(%IR.Compare{right: %IR.Aggregate{body: body} = aggregate} = compare, found?) do
    case for(%IR.Atom{relation: "d", args: [%IR.Var{} = key, _]} <- body, do: key) do
      [key] ->
        asked = %IR.Atom{relation: "d_asked", args: [key]}
        {%{compare | right: %{aggregate | body: body ++ [asked]}}, true}

      _none ->
        {compare, found?}
    end
  end

  defp inside(literal, found?), do: {literal, found?}

  @doc """
  Whether `inputs` hold a key at which the reader reads `d` and that
  nothing asked for, where `d` with no demand, whose rows are `rows`,
  has a row the reader's negation or count meets: the keys at which a
  demanded `d`, holding no row, answers otherwise.
  """
  @spec unasked_key?(String.t(), Herbrand.Reference.rows(), [[String.t()]]) :: boolean()
  def unasked_key?(reader, inputs, rows) do
    n = for [x] <- inputs["n"], do: x
    seen = for [x] <- inputs["seen"], do: x

    case reader do
      # `_` for the key: the rows of `d` that end at `x` are all at keys
      # nothing asked for.
      "unasked_any_key" ->
        Enum.any?(n, fn x ->
          at = for [k, ^x] <- rows, do: k
          at != [] and Enum.all?(at, &(&1 not in seen))
        end)

      _at_the_key ->
        Enum.any?(n, fn x -> x not in seen and Enum.any?(rows, &match?([^x, _], &1)) end)
    end
  end
end
