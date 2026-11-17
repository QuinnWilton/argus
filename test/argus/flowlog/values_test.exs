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
  # inputs' values were given. A relation is a set, so a row the input
  # was handed twice is one row of the output.
  defp solved(held, boundary) do
    {:ok, encoded} = Herbrand.Values.encode(%{"held" => Enum.uniq(held)}, boundary)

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
    {:ok, prepared} =
      Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(Herbrand.Link.link!(Shapes)))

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
    # A record's fields are columns of their own, after what the id says
    # of the constructor: its place among the type's four, in two bits.
    assert plan.given["shape__circle__given"] ==
             {"shape", "circle", [{0, 2}, :int32, :int32, :int32]}

    assert {"shape", "named", [{2, 2}, {:value, "names"}, {:value, "shape"}, :bool]} =
             plan.given["shape__named__given"]
  end

  test "a plan says which types' given values its program takes as checked" do
    program = Herbrand.Link.link!(Shapes)
    {:ok, unchecked} = Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(program))

    {:ok, checked} =
      Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(program), values: [given: :checked])

    assert Values.checked(Hosted.plan(unchecked.boundary)) == []
    assert Values.checked(Hosted.plan(checked.boundary)) == ["corners", "names", "shape"]
    assert Values.holds?(Hosted.plan(checked.boundary))

    # A sidecar written before a plan said so is to be written again.
    path = Path.join(System.tmp_dir!(), "argus_values_#{System.unique_integer([:positive])}.dl")
    old = unchecked.boundary |> Hosted.plan() |> Map.delete(:checked)
    File.write!(Values.sidecar(path), Values.pack(old))
    on_exit(fn -> File.rm(Values.sidecar(path)) end)
    assert {:error, {:unreadable_values, _path, :malformed}} = Values.read(path)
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

  describe "halted/4" do
    setup %{plan: plan} do
      stop = fn standing ->
        %{
          relation: "kept",
          rows: 7,
          limit: 6,
          written: [],
          sizes: %{},
          standing: Map.new(standing)
        }
      end

      files = %{"herbrand__collision" => "herbrand__collision.csv", "kept" => "kept.csv"}
      unread = fn file -> flunk("read #{file}") end
      %{plan: plan, stop: stop, files: files, unread: unread}
    end

    test "a program that holds no value answers the limit, and reads nothing", ctx do
      stop = ctx.stop.([{"kept.csv", :prefix}])
      assert Values.halted(nil, stop, ctx.files, ctx.unread) == {:limitsize, "kept", 7, 6}
    end

    test "a row of the collisions the engine wrote is the collision, the first type by name",
         ctx do
      for standing <- [:whole, :prefix] do
        stop = ctx.stop.([{"herbrand__collision.csv", standing}])
        read = fn "herbrand__collision.csv" -> {:ok, [["shape"], ["names"]]} end

        assert Values.halted(ctx.plan, stop, ctx.files, read) ==
                 {:value_collision, "names", {0, 64}}
      end
    end

    test "no row of them is the limit, a type's where the relation counts one", ctx do
      stop = ctx.stop.([{"herbrand__collision.csv", :prefix}])
      none = fn "herbrand__collision.csv" -> {:ok, []} end

      assert Values.halted(ctx.plan, stop, ctx.files, none) == {:limitsize, "kept", 7, 6}

      counted = %{ctx.plan | limited: %{"kept" => "shape"}}
      assert Values.halted(counted, stop, ctx.files, none) == {:value_limit, "shape", 7, 6}
    end

    test "collisions the engine withheld, or wrote none of, are not read: the limit", ctx do
      for standing <- [[{"herbrand__collision.csv", :withheld}], []] do
        assert Values.halted(ctx.plan, ctx.stop.(standing), ctx.files, ctx.unread) ==
                 {:limitsize, "kept", 7, 6}
      end

      # A program whose solve looks for no collision has none to read.
      stop = ctx.stop.([{"herbrand__collision.csv", :prefix}])

      assert Values.halted(%{ctx.plan | collision: nil}, stop, ctx.files, ctx.unread) ==
               {:limitsize, "kept", 7, 6}
    end

    test "a file that cannot be read is the error it is", ctx do
      stop = ctx.stop.([{"herbrand__collision.csv", :whole}])
      gone = fn _file -> {:error, :enoent} end
      assert Values.halted(ctx.plan, stop, ctx.files, gone) == :enoent
    end
  end

  test "an id no constructor's row holds is refused", %{plan: plan} do
    assert_raise ArgumentError, ~r/no constructor row/, fn ->
      Values.decode(plan, %{"kept" => [["k", "12345", "1"]]})
    end
  end

  test "a row of another width than its output's is refused", %{boundary: boundary, plan: plan} do
    typed = solved([["k1", {:nothing}, 1]], boundary)
    %{"kept" => [[key, id, count]]} = rows = text(typed)

    assert {:ok, %{"kept" => [["k1", {:nothing}, "1"]]}} = Values.decode(plan, rows)

    for row <- [[key, id], [key, id, count, "more"]] do
      assert_raise ArgumentError, fn -> Values.decode(plan, %{rows | "kept" => [row]}) end
    end
  end

  describe "check_dir/2" do
    @describetag :tmp_dir

    setup do
      {:ok, prepared} =
        Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(Herbrand.Link.link!(Shapes)),
          values: [given: :checked]
        )

      %{plan: Hosted.plan(prepared.boundary)}
    end

    test "a type's given values are its own files, and no file of a type named past it",
         %{plan: plan, tmp_dir: dir} do
      assert "shape" in Values.checked(plan)
      [relation | _] = plan.held["shape"]

      # Two rows under one id, of a constructor of another type whose
      # name begins with this one's.
      File.write!(Path.join(dir, "shape__more__thing__given.facts"), "7\ta\n7\tb\n")
      assert Values.check_dir(plan, dir) == :ok

      File.write!(Path.join(dir, relation <> ".facts"), "7\ta\n7\tb\n")
      assert {:error, {:value_collision, "shape", _ids}} = Values.check_dir(plan, dir)
    end

    test "a given file that cannot be read is an error, and nothing is raised",
         %{plan: plan, tmp_dir: dir} do
      [relation | _] = plan.held["shape"]
      path = Path.join(dir, relation <> ".facts")
      File.mkdir_p!(path)

      assert {:error, {:unreadable_given, ^path, _reason}} = Values.check_dir(plan, dir)
    end
  end

  defmodule Named do
    @moduledoc """
    A program of a caller's own whose types have the names of the types
    argus holds as text, and are none of argus's.
    """
    use Herbrand.Rules

    type object :: thing(name: symbol) | nothing()
    type module :: unit(name: symbol, size: number)
    type runs :: fast() | slow(by: number)
    type func_id :: lambda(name: symbol)

    relation held(object: object, module: module, runs: runs, func: func_id), mode: :mutable
    input held
    relation kept(object: object, module: module, runs: runs, func: func_id)
    output kept

    rule kept(object: o, module: m, runs: r, func: f),
      do: held(object: o, module: m, runs: r, func: f)
  end

  test "a program's own type under a name argus spells as text is read back as its value" do
    {:ok, prepared} =
      Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(Herbrand.Link.link!(Named)))

    plan = Hosted.plan(prepared.boundary)
    row = [{:thing, "a"}, {:unit, "b", 2}, {:slow, 3}, {:lambda, "c"}]
    typed = solved([row], prepared.boundary)

    assert {:ok, %{"kept" => [^row]}} = Values.decode(plan, text(typed))
  end

  describe "handed/2" do
    alias Argus.Test.Values.{Direct, Reader, StageA, StageB}

    defmodule OtherTypes do
      use Herbrand.Rules

      include Argus.Rules.Types

      type callee :: known(mod: symbol, name: symbol) | erlang(name: symbol)
      type hop :: direct(callee: callee) | from(func: func_id, callee: callee)
    end

    defmodule OtherReader do
      use Herbrand.Rules

      include Argus.FlowLog.ValuesTest.OtherTypes

      relation reach(caller: func_id, hop: hop), mode: :mutable
      input reach
      relation names(caller: func_id, name: symbol)
      output names

      rule names(f, n), do: reach(f, {:direct, {:known, _, n}})
    end

    defp boundary(module, values \\ []) do
      {:ok, prepared} =
        Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(Herbrand.Link.link!(module)),
          values: values
        )

      prepared.boundary
    end

    # Herbrand's answer in the plan's words.
    defp theirs(from, to) do
      case Herbrand.Values.handed(from, to) do
        {:ok, handed} -> {:ok, handed}
        {:error, reason} -> {:error, reason}
      end
    end

    test "names what Herbrand names, for every pair of programs and every way to lower them" do
      modules = [StageA, StageB, Reader, Direct, OtherReader]
      lowerings = [[], [salt: 3], [bits: 16]]

      for from <- modules, to <- modules, from_values <- lowerings, to_values <- lowerings do
        {from, to} = {boundary(from, from_values), boundary(to, to_values)}
        assert Values.handed(Hosted.plan(from), Hosted.plan(to)) == theirs(from, to)
      end
    end

    test "a stage hands a reader the constructors it wrote, and no other" do
      {:ok, handed} = Values.handed(Hosted.plan(boundary(StageA)), Hosted.plan(boundary(Reader)))

      assert handed["hop__direct__given"] == "hop__direct"
      assert handed["callee__erlang__given"] == "callee__erlang"
      # The stage's outputs hold no `target`: it reads one and hands none on.
      refute is_map_key(handed, "target__aimed__given")
    end

    test "another salt, another width and another declaration are refused" do
      from = Hosted.plan(boundary(StageA))

      assert Values.handed(from, Hosted.plan(boundary(Reader, salt: 7))) ==
               {:error, {:ids, {0, 64}, {7, 64}}}

      assert Values.handed(from, Hosted.plan(boundary(Reader, bits: 12))) ==
               {:error, {:ids, {0, 64}, {0, 12}}}

      assert Values.handed(from, Hosted.plan(boundary(OtherReader))) ==
               {:error, {:declared, "callee"}}
    end
  end
end
