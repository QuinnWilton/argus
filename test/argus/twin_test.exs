defmodule Argus.TwinTest do
  @moduledoc """
  The host's reading of a function held to the rules that specify it
  (`Argus.Test.Twin`): the semantics table read by rules gives the
  registers `Argus.Instr` gives, per-block reaching definitions give
  `Argus.Instr.Reaching`'s, and "reachable while avoiding" gives
  `Argus.Cfg`'s dominators. Each program is solved on the reference
  engine and on FlowLog over a few small modules.
  """

  use ExUnit.Case, async: true

  alias Argus.{Cfg, Instr, InstrId}
  alias Argus.Instr.Reaching
  alias Argus.Pipeline.Disassemble
  alias Argus.Test.Twin
  alias Herbrand.Test.Engines

  @moduletag :tmp_dir

  # Small modules that between them hold receives with and without a
  # timeout, try and catch, binary matching and construction, maps,
  # closures and select tables.
  @modules [
    Argus.Test.Fixtures.CallbackReceive.TimerFlush,
    Argus.Test.Fixtures.CallbackReceive.ReceiveInEach,
    Argus.Test.Fixtures.CallbackReceive.BoundedInCallback,
    Argus.Test.Fixtures.CatchShapes.NoprocOnly,
    Argus.Test.Fixtures.CatchShapes.NoprocAndShutdown,
    Argus.Test.Fixtures.ClosureModule,
    Argus.Tsv
  ]

  setup_all do
    modules =
      for module <- @modules do
        {:ok, [path]} = Disassemble.resolve_paths([module])
        {:ok, data} = Disassemble.disassemble_path(path)
        data
      end

    inputs =
      Enum.reduce(modules, %{}, fn data, acc ->
        Map.merge(acc, Twin.rows(data), fn _relation, left, right -> left ++ right end)
      end)

    %{modules: modules, inputs: inputs}
  end

  # Every function's instructions with their ids.
  defp instructions(modules) do
    for %{module: module, functions: functions} <- modules,
        {:function, name, arity, _entry, instrs} <- functions,
        func = InstrId.func_id(module, name, arity),
        {instr, idx} <- Enum.with_index(instrs),
        do: {func, idx, instr, instrs}
  end

  defp host_registers(modules, read) do
    for {func, idx, instr, _instrs} <- instructions(modules),
        {kind, n} <- Enum.uniq(read.(instr)),
        do: [InstrId.mint(func, idx), Atom.to_string(kind), n]
  end

  defp host_successors(modules) do
    for {func, idx, instr, instrs} <- instructions(modules),
        labels = Instr.labels(instrs),
        next =
          if(Instr.falls_through?(instr) and idx + 1 < length(instrs), do: [idx + 1], else: []),
        jumps = for(label <- Instr.targets(instr), at = Map.get(labels, label), at != nil, do: at),
        to <- Enum.uniq(next ++ jumps),
        do: [InstrId.mint(func, idx), InstrId.mint(func, to)]
  end

  defp host_reaching(modules) do
    for %{module: module, functions: functions} <- modules,
        {source, register, use} <- Reaching.uses(module, functions),
        reduce: {[], []} do
      {writes, params} ->
        {kind, n} = split_register(register)

        case source do
          {:param, k} -> {writes, [[InstrId.format(use), n, k] | params]}
          write -> {[[InstrId.format(use), kind, n, InstrId.format(write)] | writes], params}
        end
    end
  end

  defp split_register("fr" <> n), do: {"fr", String.to_integer(n)}
  defp split_register(<<kind::binary-size(1), n::binary>>), do: {kind, String.to_integer(n)}

  # Every (dominator, block) pair over the blocks a function's entry
  # reaches, a block named by its first instruction: the dominator tree
  # walked up from each block.
  defp host_dominators(modules) do
    for %{module: module} = data <- modules,
        {{name, arity}, fun} <- cfgs(data),
        func = InstrId.func_id(module, name, arity),
        block <- Enum.uniq([fun.entry | Map.keys(fun.idom)]),
        dominator <- chain(fun, block),
        do: [first(func, fun, dominator), first(func, fun, block)]
  end

  defp cfgs(data) do
    data
    |> Argus.Pipeline.Emit.emit()
    |> Map.take(Argus.Pipeline.typed_relations())
    |> Argus.Facts.decode()
    |> Cfg.build()
  end

  defp chain(fun, block) when block == fun.entry, do: [block]
  defp chain(fun, block), do: [block | chain(fun, Map.fetch!(fun.idom, block))]

  defp first(func, fun, block),
    do: InstrId.mint(func, elem(Map.fetch!(fun.blocks, block).range, 0))

  defp solved(:reference, program, inputs, _tmp), do: Engines.reference(program, inputs)
  defp solved(:flowlog, program, inputs, tmp), do: Engines.flowlog(program, inputs, tmp)

  for engine <- [:reference, :flowlog] do
    describe "on the #{engine} engine" do
      if engine == :flowlog, do: @describetag(:flowlog)

      test "the table's reads, writes and successors are Argus.Instr's",
           %{modules: modules, inputs: inputs, tmp_dir: tmp} do
        program = Herbrand.Link.link!(Twin.Flow)
        assert {:ok, rows} = solved(unquote(engine), program, inputs, tmp)

        assert rows["defs"] == Enum.sort(host_registers(modules, &Instr.defs/1))
        assert rows["uses"] == Enum.sort(host_registers(modules, &Instr.uses/1))
        assert rows["succ"] == Enum.sort(host_successors(modules))
        assert rows["defs"] != [] and rows["uses"] != [] and rows["succ"] != []
      end

      test "the writes and parameters that reach a read are Argus.Instr.Reaching's",
           %{modules: modules, inputs: inputs, tmp_dir: tmp} do
        program = Herbrand.Link.link!(Twin.DefUse)
        assert {:ok, rows} = solved(unquote(engine), program, inputs, tmp)
        {writes, params} = host_reaching(modules)

        assert rows["reach_use"] == Enum.sort(writes)
        assert rows["reach_param"] == Enum.sort(params)
        assert writes != [] and params != []
      end

      test "the blocks that dominate a block are Argus.Cfg's",
           %{modules: modules, inputs: inputs, tmp_dir: tmp} do
        program = Herbrand.Link.link!(Twin.Dom)
        assert {:ok, rows} = solved(unquote(engine), program, inputs, tmp)

        assert rows["dom"] == Enum.sort(Enum.uniq(host_dominators(modules)))
        assert rows["dom"] != []
      end
    end
  end

  test "the fixtures hold the instructions the rules have a rule of their own for",
       %{modules: modules} do
    ops =
      for {_func, _idx, instr, _instrs} <- instructions(modules),
          into: MapSet.new(),
          do: Argus.Transcript.Layout.op(instr)

    for op <-
          [:trim, :bs_match, :loop_rec, :wait_timeout, :try, :select_val, :make_fun3] ++
            [:get_map_elements, :put_map_assoc, :gc_bif, :call_last] do
      assert op in ops, "no fixture module holds a #{op}"
    end
  end
end
