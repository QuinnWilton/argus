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

  alias Argus.{Instr, InstrId}
  alias Argus.Pipeline.Disassemble
  alias Argus.Test.Twin
  alias Argus.Transcript.Function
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

  # The kernels' rows over the same functions, as lists.
  defp kernel_rows(modules, kernel) do
    for %{module: module, functions: functions} <- modules,
        function <- functions,
        {relation, rows} <- kernel.run(Function.from_disassembled(module, function)),
        reduce: %{} do
      acc -> Map.update(acc, relation, rows, &(rows ++ &1))
    end
    |> Map.new(fn {relation, rows} ->
      {relation, rows |> Enum.map(&Tuple.to_list/1) |> Enum.sort()}
    end)
  end

  # Every (dominator, block) pair over the blocks a function's entry
  # reaches: the kernel's tree walked up from each block. The entry is
  # the block every `idom` chain ends at.
  defp dominators(cfg) do
    up = Map.new(cfg.idom, fn [block, dominator] -> {block, dominator} end)

    entries =
      for [_block, dominator] <- cfg.idom,
          not Map.has_key?(up, dominator),
          uniq: true,
          do: dominator

    Enum.sort(
      Enum.uniq(
        for(
          block <- entries ++ Map.keys(up),
          dominator <- chain(up, block),
          do: [dominator, block]
        )
      )
    )
  end

  # Each function's entry block with itself: the block its entry label starts.
  defp entries(modules) do
    for %{module: module, functions: functions} <- modules,
        {:function, name, arity, entry, instrs} <- functions,
        at = Enum.find_index(instrs, &(&1 == {:label, entry})),
        id = InstrId.mint(InstrId.func_id(module, name, arity), at),
        do: [id, id]
  end

  defp chain(up, block) do
    case Map.fetch(up, block) do
      {:ok, dominator} -> [block | chain(up, dominator)]
      :error -> [block]
    end
  end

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

      test "the writes and parameters that reach a read are the Reaching kernel's",
           %{modules: modules, inputs: inputs, tmp_dir: tmp} do
        program = Herbrand.Link.link!(Twin.DefUse)
        assert {:ok, rows} = solved(unquote(engine), program, inputs, tmp)
        kernel = kernel_rows(modules, Argus.Kernels.Reaching)

        assert rows["reach_use"] == kernel.reaches
        assert rows["reach_param"] == kernel.reaches_param
        assert kernel.reaches != [] and kernel.reaches_param != []
      end

      test "the blocks, their edges and their dominators are the Cfg kernel's",
           %{modules: modules, inputs: inputs, tmp_dir: tmp} do
        program = Herbrand.Link.link!(Twin.Dom)
        assert {:ok, rows} = solved(unquote(engine), program, inputs, tmp)
        kernel = kernel_rows(modules, Argus.Kernels.Cfg)

        assert rows["block_of"] == kernel.block_of
        assert rows["bsucc"] == kernel.block_edge |> Enum.map(&Enum.take(&1, 2)) |> Enum.uniq()

        # A function whose entry block dominates no other block has no
        # `idom` row to find its entry by: it dominates itself.
        assert rows["dom"] == Enum.sort(Enum.uniq(dominators(kernel) ++ entries(modules)))
        assert kernel.idom != [] and kernel.back_edge != []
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
