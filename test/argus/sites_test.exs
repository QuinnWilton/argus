defmodule Argus.SitesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.InstrId
  alias Argus.Sites

  doctest Argus.Sites

  # Names an ID's text is hard to read back: a separator inside, a
  # generated closure, the atom `nil`, an empty name.
  defp name do
    one_of([
      member_of([:run, nil, :"", :"-run/1-fun-0-", :"weird#name", :"a:b", :"x/2", :"#1"]),
      atom(:alphanumeric)
    ])
  end

  defp module_name do
    member_of([Demo, Demo.Inner, :lists, :"my-mod", :"Elixir.Demo.lower", :gleam@dynamic])
  end

  defp functions do
    uniq_list_of(tuple({name(), integer(0..3)}), max_length: 6)
    |> bind(fn keys ->
      keys
      |> Enum.map(fn {name, arity} ->
        tuple({constant(name), constant(arity), integer(0..25)})
      end)
      |> fixed_list()
    end)
  end

  defp modules do
    # Six names to draw up to four different ones from: with the default
    # ten tries a run of repeats gives up now and then, at some seed.
    uniq_list_of(module_name(), min_length: 1, max_length: 4, max_tries: 1_000)
    |> bind(fn names ->
      names |> Enum.map(&tuple({constant(&1), functions()})) |> fixed_list()
    end)
  end

  defp routed(modules) do
    tables =
      Map.new(modules, fn {module, functions} -> {module, Sites.table(module, functions)} end)

    fences =
      for {module, table} <- tables, fence = Sites.fence(table), fence != nil, do: {fence, module}

    Sites.routed(fences, &Map.fetch(tables, &1))
  end

  property "a program's tables find every instruction, as the ID's parts" do
    check all(modules <- modules()) do
      sites = routed(modules)

      for {module, functions} <- modules,
          {name, arity, count} <- functions,
          index <- 0..(count - 1)//1 do
        func = InstrId.func_id(module, name, arity)
        id = InstrId.mint(func, index)

        assert {:ok,
                %InstrId{
                  module: inspect(module),
                  func: InstrId.name(name),
                  arity: arity,
                  idx: index
                }} ==
                 Sites.fetch(sites, id)

        assert Sites.func_of(sites, id) == {:ok, func}
        assert Sites.fetch(sites, id) == Sites.fetch(Sites.spelled(), id)
      end
    end
  end

  property "an instruction past a function's last, or of a function not listed, is not found" do
    check all(modules <- modules(), absent <- name()) do
      sites = routed(modules)

      for {module, functions} <- modules do
        for {name, arity, count} <- functions do
          assert Sites.fetch(sites, InstrId.mint(InstrId.func_id(module, name, arity), count)) ==
                   :error
        end

        unless Enum.any?(functions, &match?({^absent, 9, _}, &1)) do
          assert Sites.fetch(sites, InstrId.mint(InstrId.func_id(module, absent, 9), 0)) == :error
        end
      end
    end
  end

  property "a fence holds every ID of its module" do
    check all(module <- module_name(), functions <- functions()) do
      table = Sites.table(module, functions)
      ids = table |> Sites.instructions() |> Enum.map(&elem(&1, 0))

      case Sites.fence(table) do
        nil -> assert ids == []
        {least, greatest} -> assert {least, greatest} == Enum.min_max(ids)
      end
    end
  end

  test "what is no instruction's ID is not found" do
    sites = Sites.of_table(Sites.table(Demo, [{:run, 1, 12}]))

    for text <- [
          "",
          "dynamic",
          "Demo",
          "Demo:run/1",
          "Demo:run/1#",
          "Demo:run/1#12",
          "Demo:run/1#1/1.0"
        ] do
      assert Sites.fetch(sites, text) == :error
    end
  end

  test "a table that cannot be read holds no ID, and the next one is asked" do
    table = Sites.table(Demo, [{:run, 1, 3}])
    fence = Sites.fence(table)

    sites =
      Sites.routed([{fence, :lost}, {fence, :kept}], fn
        :lost -> :error
        :kept -> {:ok, table}
      end)

    assert {:ok, %InstrId{idx: 2}} = Sites.fetch(sites, "Demo:run/1#2")
  end
end
