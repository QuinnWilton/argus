defmodule Herbrand.Test.GenerateSealed do
  @moduledoc """
  A generator of programs over a sealed type and a closed type, for the
  property that neither gains a value the program was not given: a
  sealed type's values are its makers', and a closed type's its
  members, in the rows an input is given too.

  Every program holds the same declarations (`Menu`): a sealed `name`
  with one maker, a subtype of it, a closed `kind`, a union and a list
  that hold names, a union and a list that hold kinds, inputs, tables
  of facts, and the maker's rules. What
  differs is which of the menu's other rules it keeps, and its inputs.
  The menu's rules are of two sorts, told apart by the relation each
  derives:

    * `out_…` — a rule that carries values of the two types from where
      they are given to where they are held, in every way the checker
      allows;
    * `forge_…` — a rule that would make a value of one from text, a
      constant or a computation outside the maker, or give the closed
      type a value by a cast or a computation, each of which the
      checker is to refuse.

  A program that keeps a `forge_…` rule is one the checker refuses, and
  the rest are accepted, so the generated programs exercise both.
  """

  alias Herbrand.IR
  alias Herbrand.Link

  defmodule Menu do
    @moduledoc false
    use Herbrand.Rules

    type name :: subtype(symbol), made_by: [made]
    type local :: subtype(name)
    type kind :: one_of("red", "green", "blue")
    type target :: named(name: name) | nowhere()
    type names :: list(name)
    type shade :: tinted(kind: kind) | plain()
    type kinds :: list(kind)

    input raw(text: symbol)
    input known(name: name)
    input tagged(name: name, kind: kind)
    input aimed(target: target)
    input painted(shade: shade)
    input mixed(kinds: kinds)

    # Tables: a fact states a constant of either type, of any relation.
    relation listed(name: name)
    facts listed: [{"listed"}, {"main"}]
    relation palette(kind: kind)
    facts palette: [{"red"}, {"green"}]
    relation pointed(target: target)
    fact pointed({:named, "pointed"})

    # The maker: text is read as a name here alone, and a rule of it may
    # write one out.
    relation made(text: symbol, name: name)
    rule made(text, as(text, name)), do: raw(text) and text != "dynamic"
    rule made("fallback", "fallback"), do: raw("dynamic")

    relation out_name(name: name)
    relation out_local(name: local)
    relation out_kind(kind: kind)
    relation out_target(target: target)
    relation out_names(names: names)
    relation out_text(text: symbol)

    rule out_name(n), do: known(n)
    rule out_name(n), do: made(_, n)
    rule out_name(n), do: listed(n)
    rule out_name(n), do: tagged(n, k) and (k = "red")
    rule out_name(n), do: tagged(n, k) and k != "green"
    rule out_name(n), do: out_target({:named, n})
    rule out_name(n), do: aimed({:named, n})
    rule out_name(n), do: pointed(t) and (t = {:named, n})
    rule out_name(n), do: known(n) and raw(n)
    rule out_name(n), do: known(n) and not listed(n)
    rule out_name(n), do: out_names([n | _])
    rule out_name(n), do: known(n) and (n = "main")
    rule out_local(as(n, local)), do: known(n) and raw(n)
    rule out_name(n), do: out_local(n)
    rule out_target({:named, n}), do: known(n)
    rule out_target({:named, n}), do: made(_, n)
    rule out_target({:nowhere}), do: raw(_)
    rule out_target(t), do: aimed(t)
    rule out_names([n]), do: listed(n)
    rule out_names([n, m]), do: known(n) and listed(m)
    rule out_kind(k), do: tagged(_, k)
    rule out_kind(k), do: palette(k)
    rule out_kind("blue"), do: raw(_)
    rule out_kind(k), do: tagged(_, k) and k != "red"
    rule out_kind(k), do: painted({:tinted, k})
    rule out_kind(k), do: mixed([k | _])
    rule out_kind(k), do: mixed([_, k | _])
    rule out_text(n), do: known(n)
    rule out_text(k), do: tagged(_, k)
    rule out_text(k), do: out_kind(k)
    rule out_text(n), do: out_name(n)
    rule out_text("seen"), do: known("main")

    relation forge_name(name: name)
    relation forge_local(name: local)
    relation forge_kind(kind: kind)
    relation forge_target(target: target)
    relation forge_names(names: names)

    rule forge_name(as(t, name)), do: raw(t)
    rule forge_name("forged"), do: raw(_)
    rule forge_name(n), do: raw(_) and (n = "forged")
    rule forge_name(t), do: raw(t)
    rule forge_name(t <> "x"), do: raw(t)
    rule forge_name(n <> "x"), do: known(n)
    rule forge_local(as(t, local)), do: raw(t)
    rule forge_local("forged"), do: raw(_)
    rule forge_target({:named, "forged"}), do: raw(_)
    rule forge_target({:named, as(t, name)}), do: raw(t)
    rule forge_target(as({:named, t}, target)), do: raw(t)
    rule forge_names(["forged"]), do: raw(_)
    rule forge_names(as([t], names)), do: raw(t)
    rule forge_kind("purple"), do: raw(_)
    rule forge_kind(k), do: raw(_) and (k = "purple")
    rule forge_kind(t), do: raw(t)

    # A closed type is given a value by no cast of text and no
    # computation, in any rule.
    relation forge_made_kind(kind: kind)

    rule forge_made_kind(as(t, kind)), do: raw(t)
    rule forge_made_kind(k <> "ish"), do: palette(k)
    rule forge_made_kind(k), do: raw(t) and k = as(t, kind)

    output out_name
    output out_local
    output out_kind
    output out_target
    output out_names
    output out_text
    output forge_name
    output forge_local
    output forge_kind
    output forge_target
    output forge_names
    output forge_made_kind
  end

  @type sort :: :out | :forge

  @type generated :: %{
          program: IR.Program.t(),
          inputs: Herbrand.Reference.rows(),
          kept: [sort()]
        }

  @members ~w[red green blue]
  @texts ~w[a main listed dynamic forged purple red x]

  @doc "The members of the closed type."
  @spec members() :: [String.t(), ...]
  def members, do: @members

  @doc "The menu's rules a program may keep, each with its sort."
  @spec menu() :: [{sort(), IR.Rule.t()}, ...]
  def menu do
    for %IR.Rule{heads: [%IR.Atom{relation: relation}]} = rule <- statements(),
        sort = sort(relation),
        do: {sort, rule}
  end

  defp statements, do: Link.link!(Menu).statements

  defp sort("out_" <> _), do: :out
  defp sort("forge_" <> _), do: :forge
  defp sort(_maker), do: nil

  @doc """
  A generator of programs with their inputs and the sorts of the rules
  each keeps. One in a few keeps a rule the checker is to refuse.
  """
  @spec program() :: StreamData.t(generated())
  def program do
    menu = menu()
    carrying = for {:out, rule} <- menu, do: {:out, rule}
    others = for {sort, rule} <- menu, sort != :out, do: {sort, rule}

    kept =
      StreamData.bind(StreamData.integer(0..9), fn
        0 -> some(carrying ++ others ++ others)
        _plain -> some(carrying)
      end)

    StreamData.map({kept, inputs()}, fn {kept, inputs} -> build(kept, inputs) end)
  end

  defp some(rules),
    do: StreamData.list_of(StreamData.member_of(rules), min_length: 1, max_length: 8)

  defp inputs do
    name = StreamData.member_of(~w[a b main given])
    # Now and then a kind that is no member, which is refused where it
    # is given to an input the program reads.
    kind =
      StreamData.frequency([
        {14, StreamData.member_of(@members)},
        {1, StreamData.constant("mauve")}
      ])

    shade =
      StreamData.one_of([StreamData.map(kind, &{:tinted, &1}), StreamData.constant({:plain})])

    target =
      StreamData.one_of([StreamData.map(name, &{:named, &1}), StreamData.constant({:nowhere})])

    rows = fn row -> StreamData.map(StreamData.list_of(row, max_length: 4), &Enum.uniq/1) end

    StreamData.fixed_map(%{
      "raw" => rows.(StreamData.map(StreamData.member_of(@texts), &[&1])),
      "known" => rows.(StreamData.map(name, &[&1])),
      "tagged" => rows.(StreamData.map({name, kind}, fn {n, k} -> [n, k] end)),
      "aimed" => rows.(StreamData.map(target, &[&1])),
      "painted" => rows.(StreamData.map(shade, &[&1])),
      "mixed" => rows.(StreamData.map(StreamData.list_of(kind, max_length: 3), &[&1]))
    })
  end

  @doc "The program that keeps `kept` of the menu's rules, over `inputs`."
  @spec build([{sort(), IR.Rule.t()}], Herbrand.Reference.rows()) :: generated()
  def build(kept, inputs) do
    # The first rule is always kept, so that an output is derived
    # whatever the others read.
    kept = Enum.uniq([hd(menu()) | kept])
    rules = for {_sort, rule} <- kept, do: rule

    statements =
      Enum.filter(statements(), fn
        %IR.Rule{heads: [%IR.Atom{relation: relation}]} = rule ->
          sort(relation) == nil or rule in rules

        _declaration ->
          true
      end)

    %{
      program: %IR.Program{statements: statements},
      inputs: inputs,
      kept: kept |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
    }
  end

  @doc """
  The values of the sealed type (`:sealed`: a `name` or its subtype) or
  of the closed type (`:closed`) that `rows` hold, in a column, a
  union's field or a list's element, by the program's declarations.
  """
  @spec held(IR.Program.t(), Herbrand.Reference.rows(), :sealed | :closed) :: [String.t()]
  def held(%IR.Program{statements: statements}, rows, which) do
    for %IR.Relation{name: relation, fields: fields} <- statements,
        row <- Map.get(rows, relation, []),
        {value, %IR.Field{type: type}} <- Enum.zip(row, fields),
        held <- values(value, type, which),
        uniq: true,
        do: held
  end

  defp values(value, {:named, name}, :sealed) when name in ["name", "local"], do: [value]
  defp values(value, {:named, "kind"}, :closed), do: [value]
  defp values({:tinted, kind}, {:named, "shade"}, :closed), do: [kind]
  defp values(kinds, {:named, "kinds"}, :closed) when is_list(kinds), do: kinds
  defp values({:named, name}, {:named, "target"}, :sealed), do: [name]
  defp values(names, {:named, "names"}, :sealed) when is_list(names), do: names
  defp values(_value, _type, _which), do: []

  @doc """
  The strings `inputs` give where the closed type is held that are no
  member of it, each with the input and the column it is given in.
  """
  @spec strays(IR.Program.t(), Herbrand.Reference.rows()) :: [
          {String.t(), String.t(), String.t()}
        ]
  def strays(%IR.Program{statements: statements}, inputs) do
    for %IR.Relation{name: relation, fields: fields} <- statements,
        row <- Map.get(inputs, relation, []),
        {value, %IR.Field{name: column, type: type}} <- Enum.zip(row, fields),
        held <- values(value, type, :closed),
        held not in @members,
        uniq: true,
        do: {relation, column, held}
  end

  @doc "The constants the program's facts state where the type is held."
  @spec stated(IR.Program.t(), :sealed | :closed) :: [String.t()]
  def stated(%IR.Program{statements: statements} = program, which) do
    rows =
      statements
      |> Enum.filter(&is_struct(&1, IR.Fact))
      |> Enum.group_by(& &1.relation, fn %IR.Fact{args: args} -> Enum.map(args, &constant/1) end)

    held(program, rows, which)
  end

  defp constant(%IR.Str{value: value}), do: value

  defp constant(%IR.Construct{constructor: name, args: args}),
    do: List.to_tuple([String.to_atom(name) | Enum.map(args, &constant/1)])
end
