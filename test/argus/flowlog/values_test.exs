defmodule Argus.FlowLog.ValuesTest do
  @moduledoc """
  `Argus.FlowLog.Values` reads a solve back from a plan, with none of
  Herbrand's code: held here to `Herbrand.Values.decode/2` over the
  boundary the plan was made from.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.FlowLog.Hosted
  alias Argus.FlowLog.Values

  doctest Argus.FlowLog.Values

  defmodule Shapes do
    use Herbrand.Rules

    type point :: record(x: number, y: number)
    type names :: list(symbol)
    type corners :: list(point)

    type shape ::
           circle(centre: point, radius: number)
           | polygon(corners: corners)
           | named(names: names, of: shape, closed: bool)
           | nothing()

    relation held(key: symbol, shape: shape, count: number), mode: :mutable
    input held
    relation kept(key: symbol, shape: shape, count: number)
    output kept
    relation tags(key: symbol, names: names)
    output tags

    rule kept(k, s, n), do: held(k, s, n)
    rule tags(k, ns), do: held(k, {:named, ns, _, _}, _)
  end

  defp point, do: tuple({integer(-2..2), integer(0..3)})

  defp shape do
    tree(
      one_of([
        tuple({constant(:circle), point(), integer(0..3)}),
        tuple({constant(:polygon), list_of(point(), max_length: 3)}),
        constant({:nothing})
      ]),
      fn inner ->
        tuple(
          {constant(:named), list_of(member_of(["a", "b", "c"]), max_length: 2), inner, boolean()}
        )
      end
    )
  end

  defp rows do
    list_of(
      map(tuple({member_of(["k1", "k2", "k3"]), shape(), integer(0..9)}), &Tuple.to_list/1),
      max_length: 5
    )
  end

  # A solve's files for the copy program over `held`: the output's rows
  # are the input's, and each constructor's relation holds the rows the
  # inputs' values were given.
  defp solved(held, boundary) do
    {:ok, encoded} = Herbrand.Values.encode(%{"held" => held}, boundary)

    constructors =
      for {_type, constructors} <- boundary.constructors,
          %{constructor: constructor, relation: relation} <- constructors,
          relation != nil,
          into: %{} do
        {relation, Map.get(encoded, Map.fetch!(boundary.given, constructor), [])}
      end

    Map.merge(constructors, %{"kept" => encoded["held"], "herbrand__collision" => []})
  end

  defp text(rows) do
    Map.new(rows, fn {relation, rows} ->
      {relation,
       Enum.map(
         rows,
         &Herbrand.FlowLog.text(
           Enum.map(&1, fn
             true -> "true"
             false -> "false"
             value -> value
           end)
         )
       )}
    end)
  end

  setup_all do
    {:ok, prepared} = Herbrand.FlowLog.prepare(Herbrand.Link.link!(Shapes))
    %{boundary: prepared.boundary, plan: Hosted.plan(prepared.boundary)}
  end

  property "a plan reads ids back as Herbrand's own decoding does", %{
    boundary: boundary,
    plan: plan
  } do
    check all(held <- rows()) do
      typed = solved(held, boundary)
      {:ok, by_herbrand} = Herbrand.Values.decode(typed, boundary)

      assert {:ok, by_plan} = Values.decode(plan, text(typed))

      # A column outside a value is the text the engine wrote.
      expected =
        for [key, shape, count] <- by_herbrand["kept"], do: [key, shape, Integer.to_string(count)]

      assert Enum.sort(by_plan["kept"]) == Enum.sort(expected)

      assert Enum.sort(expected) ==
               Enum.sort(for [k, s, n] <- held, uniq: true, do: [k, s, "#{n}"])

      # An output whose relation was not read is not answered as empty.
      refute Map.has_key?(by_plan, "tags")
    end
  end

  test "a plan round-trips its sidecar, and holds no struct of Herbrand's", %{plan: plan} do
    dir = Path.join(System.tmp_dir!(), "argus_values_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    path = Path.join(dir, "shapes.dl")

    try do
      File.write!(Values.sidecar(path), Values.pack(plan))
      assert Values.read(path) == {:ok, plan}
    after
      File.rm_rf(dir)
    end

    refute inspect(plan, limit: :infinity, structs: false) =~ "__struct__"
    assert plan.types["corners"].list
    refute plan.types["shape"].list
    assert plan.given["shape__circle__given"] == {"shape", "circle"}
  end

  test "a collision or a bound refuses, a collision first", %{plan: plan} do
    assert Values.refused(plan, %{"herbrand__collision" => []}) == :ok

    assert Values.refused(plan, %{"herbrand__collision" => [["shape"]]}) ==
             {:error, {:value_collision, "shape", {0, 64}}}

    bounded = %{plan | bound: "herbrand__bound"}

    assert Values.refused(bounded, %{"herbrand__bound" => [["names"]]}) ==
             {:error, {:value_bound, "names"}}

    assert {:error, {:value_collision, "shape", _}} =
             Values.refused(bounded, %{
               "herbrand__bound" => [["names"]],
               "herbrand__collision" => [["shape"]]
             })

    assert Values.decode(plan, %{"herbrand__collision" => [["shape"]], "kept" => []}) ==
             {:error, {:value_collision, "shape", {0, 64}}}
  end

  test "an id no constructor's row holds is refused", %{plan: plan} do
    assert_raise ArgumentError, ~r/no constructor row/, fn ->
      Values.decode(plan, %{"kept" => [["k", "12345", "1"]]})
    end
  end
end
