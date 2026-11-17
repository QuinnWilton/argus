defmodule Herbrand.ValuesHandedTest do
  @moduledoc """
  `Herbrand.Values.handed/2` and `refused/2`: one lowered program's
  outputs as another's inputs, held to the two programs solved as they
  are written with the values themselves handed over.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Herbrand.Test.Answers
  alias Herbrand.Values

  defmodule Types do
    use Herbrand.Rules

    type where :: at(site: symbol) | nowhere() | never(why: symbol)
    type origin :: of_site(where: where) | of_param(pos: number)
  end

  defmodule Stage do
    use Herbrand.Rules
    include Herbrand.ValuesHandedTest.Types

    relation seen(func: symbol, site: symbol), mode: :mutable
    input seen
    relation given(func: symbol, origin: origin), mode: :mutable
    input given

    relation placed(func: symbol, where: where)
    output placed
    relation from(func: symbol, origin: origin)
    output from

    rule placed(f, {:at, s}), do: seen(f, s)
    rule placed(f, {:nowhere}), do: given(f, {:of_param, _})
    rule placed(f, w), do: given(f, {:of_site, w})
    rule from(f, {:of_site, w}), do: placed(f, w)
    rule from(f, o), do: given(f, o)
  end

  defmodule Reader do
    use Herbrand.Rules
    include Herbrand.ValuesHandedTest.Types

    relation placed(func: symbol, where: where), mode: :mutable
    input placed
    relation from(func: symbol, origin: origin), mode: :mutable
    input from
    relation own(func: symbol, where: where), mode: :mutable
    input own

    relation site(func: symbol, site: symbol)
    output site
    relation unplaced(func: symbol)
    output unplaced
    relation both(func: symbol, where: where)
    output both
    relation wrapped(func: symbol, origin: origin)
    output wrapped

    rule site(f, s), do: placed(f, {:at, s})
    rule site(f, s), do: from(f, {:of_site, {:at, s}})
    rule unplaced(f), do: placed(f, {:nowhere})

    rule both(f, w) do
      placed(f, w)
      own(f, w)
    end

    rule wrapped(f, {:of_site, w}), do: own(f, w)
  end

  defp program(module), do: Herbrand.Link.link!(module)

  defp lowered(module, values \\ []) do
    {:ok, lowered, boundary} = Answers.lowered(program(module), values)
    {lowered, boundary}
  end

  # The reader's lowered inputs from the stage's lowered outputs: each
  # relation the reader reads under its own name, each constructor's
  # rows from the output `handed/2` names, with the reader's own given
  # rows beside them.
  defp hand(stage_rows, stage_boundary, reader_boundary, own) do
    {:ok, handed} = Values.handed(stage_boundary, reader_boundary)
    {:ok, given} = Values.encode(own, reader_boundary)

    relations =
      for {name, {relation, _types}} <- stage_boundary.outputs, into: %{} do
        {lowered, _types, _read?} = Map.fetch!(reader_boundary.inputs, name)
        {lowered, Map.get(stage_rows, relation, [])}
      end

    Enum.reduce(handed, Map.merge(given, relations), fn {input, output}, rows ->
      Map.update(
        rows,
        input,
        Map.get(stage_rows, output, []),
        &(&1 ++ Map.get(stage_rows, output, []))
      )
    end)
  end

  defp name, do: member_of(["f", "g", "h"])
  defp site, do: member_of(["s1", "s2"])

  defp where,
    do:
      one_of([
        map(site(), &{:at, &1}),
        constant({:nowhere}),
        map(site(), &{:never, &1})
      ])

  defp origin, do: one_of([map(where(), &{:of_site, &1}), map(integer(0..2), &{:of_param, &1})])

  defp inputs do
    fixed_map(%{
      "seen" => list_of(map(tuple({name(), site()}), &Tuple.to_list/1), max_length: 4),
      "given" => list_of(map(tuple({name(), origin()}), &Tuple.to_list/1), max_length: 4),
      "own" => list_of(map(tuple({name(), where()}), &Tuple.to_list/1), max_length: 4)
    })
  end

  test "names the output that holds each constructor the reader is given" do
    {_stage, from} = lowered(Stage)
    {_reader, to} = lowered(Reader)

    assert Values.handed(from, to) ==
             {:ok,
              %{
                "where__at__given" => "where__at",
                "where__nowhere__given" => "where__nowhere",
                "where__never__given" => "where__never",
                "origin__of_site__given" => "origin__of_site",
                "origin__of_param__given" => "origin__of_param"
              }}
  end

  property "the reader over what the stage hands it answers as over the values themselves" do
    {stage, from} = lowered(Stage)
    {reader, to} = lowered(Reader)

    check all(inputs <- inputs()) do
      stage_inputs = Map.take(inputs, ["seen", "given"])
      own = Map.take(inputs, ["own"])

      {:ok, written} = Answers.reference(program(Stage), stage_inputs)
      expected = Answers.reference(program(Reader), Map.merge(written, own))

      {:ok, given} = Values.encode(stage_inputs, from)
      {:ok, stage_rows} = Answers.reference(stage, given, check: false)
      assert Values.refused(stage_rows, from) == :ok

      answer =
        reader
        |> Answers.reference(hand(stage_rows, from, to, own), check: false)
        |> Answers.decoded(to)

      assert answer == expected
    end
  end

  test "a reader's ids are another program's only under one salt and one width" do
    {_stage, from} = lowered(Stage)
    {_reader, salted} = lowered(Reader, salt: 7)
    {_reader, narrow} = lowered(Reader, bits: 12)

    assert Values.handed(from, salted) == {:error, {:ids, {0, 64}, {7, 64}}}
    assert Values.handed(from, narrow) == {:error, {:ids, {0, 64}, {0, 12}}}
  end

  defmodule OtherTypes do
    use Herbrand.Rules

    type where :: at(site: symbol, index: number) | nowhere() | never(why: symbol)
  end

  defmodule OtherReader do
    use Herbrand.Rules
    include Herbrand.ValuesHandedTest.OtherTypes

    relation placed(func: symbol, where: where), mode: :mutable
    input placed
    relation site(func: symbol, site: symbol)
    output site

    rule site(f, s), do: placed(f, {:at, s, _})
  end

  test "a constructor the two programs declare apart is refused" do
    {_stage, from} = lowered(Stage)
    {_reader, to} = lowered(OtherReader)
    assert Values.handed(from, to) == {:error, {:declared, "where"}}
  end

  defmodule ReorderedTypes do
    use Herbrand.Rules

    type where :: nowhere() | at(site: symbol) | never(why: symbol)
  end

  defmodule ReorderedReader do
    use Herbrand.Rules
    include Herbrand.ValuesHandedTest.ReorderedTypes

    relation placed(func: symbol, where: where), mode: :mutable
    input placed
    relation site(func: symbol, site: symbol)
    output site

    rule site(f, s), do: placed(f, {:at, s})
  end

  test "a type whose constructors the two programs declare in another order is refused" do
    # An id says its constructor by its place among the type's, so the
    # same value is another id to the reader.
    {_stage, from} = lowered(Stage)
    {_reader, to} = lowered(ReorderedReader)
    assert Values.handed(from, to) == {:error, {:declared, "where"}}

    stage = Values.type(program(Stage), "where")
    reader = Values.type(program(ReorderedReader), "where")
    assert Values.id({:at, "s"}, stage) != Values.id({:at, "s"}, reader)
  end

  defmodule Names do
    use Herbrand.Rules

    type names :: list(symbol)
    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
    relation path(names: names)
    output path

    rule path([a, b]), do: edge(a, b)
  end

  defmodule BoundedNames do
    use Herbrand.Rules

    type names :: list(symbol, max: 3)
    relation path(names: names), mode: :mutable
    input path
    relation first(name: symbol)
    output first

    rule first(a), do: path([a | _])
  end

  defmodule LongerNames do
    use Herbrand.Rules

    type names :: list(symbol, max: 5)
    relation edge(from: symbol, to: symbol), mode: :mutable
    input edge
    relation path(names: names)
    output path

    rule path([a, b, a, b]), do: edge(a, b)
  end

  test "a list type the two programs bound differently is refused" do
    # A bounded list's id holds its length in its low byte, and an
    # unbounded one's holds bits of its hash there: the same list is
    # another id to the reader, and the length the reader reads off the
    # stage's id is no length.
    {_stage, from} = lowered(Names)
    {_reader, to} = lowered(BoundedNames)
    assert Values.handed(from, to) == {:error, {:declared, "names"}}
    assert Values.handed(to, to) == {:ok, %{}}

    stage = Values.type(program(Names), "names")
    reader = Values.type(program(BoundedNames), "names")
    assert Values.id(["a", "b"], stage) != Values.id(["a", "b"], reader)

    # Under two bounds a list has one id, and one within the greater
    # bound may be past the lesser, which no solve of the reader counts.
    {_longer, longer} = lowered(LongerNames)
    assert Values.handed(longer, to) == {:error, {:declared, "names"}}
  end

  test "a solve that found a collision has nothing to hand on" do
    {stage, from} = lowered(Stage, bits: 1)

    inputs = %{"seen" => [["f", "s1"], ["f", "s2"], ["g", "s3"], ["g", "s4"]], "given" => []}
    {:ok, given} = Values.encode(inputs, from)
    {:ok, rows} = Answers.reference(stage, given, check: false)

    assert {:collision, type} = Values.refused(rows, from)
    assert type in ["where", "origin"]
    assert Values.decode(rows, from) == Values.refused(rows, from)

    # Of two types that collide the first by name is answered, in
    # whatever order the engine wrote the rows that say so.
    both = [["where"], ["origin"]]

    for order <- [both, Enum.reverse(both)] do
      assert Values.refused(%{from.collision => order}, from) == {:collision, "origin"}
    end
  end
end
