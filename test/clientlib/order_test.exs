defmodule Argus.Clientlib.OrderTest do
  @moduledoc """
  clientlib/order.dl's `runs_after`, over the block facts the pipeline
  derives (`site_block`, `block_flow`): the shapes it must order, and
  agreement with `Argus.Cfg.Function.precedes?/3`, the reading of the
  graph the extractors order effects by, from every call and receive to
  every call, receive and branch in the fixture and in a real library
  module: the pipeline emits only the sites such an order takes part in,
  and the check is over the instructions, not over what it emitted.
  """
  use ExUnit.Case, async: true
  @moduletag :flowlog

  alias Argus.{Cfg, InstrId, Pipeline}
  alias Argus.Test.Files
  alias Argus.Test.Fixtures.Order

  @modules [Order, GenServer, :gen_server]

  defmodule Rules do
    @moduledoc false
    use Herbrand.Rules

    include Argus.Rules.Base
    include Argus.Rules.Clientlib.Order

    instance order = RunsAfter
    rule order.asked(a), do: site_block(id: a, kind: "call")
    rule order.asked(a), do: site_block(id: a, kind: "receive")

    relation runs_after(before: symbol, after: symbol)
    output runs_after
    rule runs_after(a, z), do: order.runs_after(a, z)

    relation site(id: symbol, kind: symbol)
    output site
    rule site(a, k), do: site_block(id: a, kind: k)

    # Every instruction of the kinds site_block holds, emitted or not.
    relation instruction_of(id: symbol, kind: symbol)
    output instruction_of
    rule instruction_of(id, "call"), do: local_call(id: id)
    rule instruction_of(id, "call"), do: remote_call(id: id)
    rule instruction_of(id, "receive"), do: receive_start(id: id)
    rule instruction_of(id, "branch"), do: branch(id, _)

    relation callee(id: symbol, func: symbol)
    output callee

    rule callee(id, func),
      do: remote_call(id: id, mod: "Argus.Test.Fixtures.Order.Steps", func: func)

    relation receive_site(id: symbol)
    output receive_site
    rule receive_site(id), do: site_block(id: id, kind: "receive")
  end

  # One solve every test reads: the shapes are the fixture's own rows,
  # which the library modules beside it do not move.
  setup_all do
    %{results: runs_after(@modules, Files.tmp_dir!("argus_order"))}
  end

  # Every call and receive is asked about (a branch is never asked of),
  # so the rows are the whole relation.
  defp runs_after(modules, tmp_dir) do
    facts_dir = Path.join(tmp_dir, "facts")
    {:ok, _} = Pipeline.run(modules, facts_dir)

    {:ok, results} = Argus.FlowLog.solve(Herbrand.Link.link!(Rules), {:facts, facts_dir})
    results
  end

  describe "the shapes" do
    setup %{results: results} do
      name = Map.new(results["callee"], fn [id, func] -> {id, func} end)

      pairs =
        for [a, z] <- results["runs_after"],
            Map.has_key?(name, a) and Map.has_key?(name, z),
            into: MapSet.new(),
            do: {name[a], name[z]}

      %{pairs: pairs, results: results, name: name}
    end

    test "a straight path runs each call after the ones before it", %{pairs: pairs} do
      assert {"first", "second"} in pairs
      assert {"first", "third"} in pairs
      assert {"second", "third"} in pairs
      refute {"second", "first"} in pairs
      refute {"third", "first"} in pairs
    end

    test "two arms of a branch: neither after the other, the join after both", %{pairs: pairs} do
      refute {"left", "right"} in pairs
      refute {"right", "left"} in pairs
      assert {"left", "join"} in pairs
      assert {"right", "join"} in pairs
      refute {"join", "left"} in pairs
    end

    test "a later clause of the function never runs after an earlier one", %{pairs: pairs} do
      refute {"clause_one", "clause_two"} in pairs
      refute {"clause_two", "clause_one"} in pairs
    end

    test "a try's handler does not run after what the try covers", %{pairs: pairs} do
      refute {"covered", "handler"} in pairs
      refute {"handler", "covered"} in pairs
    end

    test "a receive's clause and what follows it run after the receive, not before",
         %{results: results, name: name} do
      [[recv]] = Enum.filter(results["receive_site"], fn [id] -> id =~ "Order:waits/0#" end)

      after_recv = for [^recv, z] <- results["runs_after"], Map.has_key?(name, z), do: name[z]
      assert Enum.sort(after_recv) == ["after_receive", "in_clause"]

      refute Enum.any?(results["runs_after"], fn [a, z] ->
               z == recv and Map.get(name, a) in ["in_clause", "after_receive"]
             end)
    end
  end

  test "agrees with Cfg.Function.precedes?/3 from every call and receive", %{results: results} do
    ordered = MapSet.new(results["runs_after"], fn [a, z] -> {a, z} end)
    emitted = MapSet.new(results["site"], fn [id, kind] -> {id, kind} end)
    instructions = MapSet.new(results["instruction_of"], fn [id, kind] -> {id, kind} end)

    # Nothing but those kinds, each row its instruction's kind.
    assert MapSet.subset?(emitted, instructions)

    for module <- @modules do
      {:ok, typed} = Pipeline.extract([module], format: :typed)
      cfgs = Cfg.build(typed)

      sites =
        for {id, kind} <- instructions,
            {:ok, %InstrId{} = site} = InstrId.parse(id),
            site.module == inspect(module),
            Map.has_key?(cfgs, InstrId.fa(site)),
            do: {site, kind}

      by_function = Enum.group_by(sites, fn {site, _} -> InstrId.fa(site) end)
      assert by_function != %{}

      for {fa, sites} <- by_function,
          {a, kind} <- sites,
          kind in ["call", "receive"],
          {z, _} <- sites do
        expected = Cfg.Function.precedes?(Map.fetch!(cfgs, fa), a.idx, z.idx)
        actual = MapSet.member?(ordered, {InstrId.format(a), InstrId.format(z)})

        assert actual == expected,
               "#{InstrId.format(a)} -> #{InstrId.format(z)}: runs_after says #{actual}, " <>
                 "precedes? says #{expected}"
      end
    end
  end
end
