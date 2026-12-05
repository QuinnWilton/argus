defmodule Argus.Kernels.Cfg do
  @moduledoc false

  # The control-flow kernel: a function's basic blocks, typed edges,
  # dominator and post-dominator trees, read from its instructions.
  #
  # `graph/1` is what host code walks (an `Argus.Cfg.Function`), built
  # from the transcript with no fact written and read back in between.
  # `run/3` is the same graph as rows of `Argus.Relations.Cfg`, for rules.
  #
  # Dominance is host code because as rules it is unaffordable: every pair
  # of blocks "reachable while avoiding" one another, to derive a tree.
  # Those rules are in the test suite (`Argus.Test.Twin.Dom`) and this
  # kernel is held to their rows.
  #
  # ## Where control goes
  #
  # `transfer/1` reads one instruction: a jump, a branch with its fail
  # label, a select with its arms, the fail label of a BIF or a binary
  # match, the handler of a `try`. `Argus.Pipeline.Emit` writes what it
  # answers as the `jump`, `branch`, `select_branch` and `bs_start` facts
  # (and reads the same operands for `bif_call` and `try_start`), which
  # `Argus.Cfg.build/1` builds the same graphs from. Its labels are the
  # ones the instruction table names (`Argus.Instr.targets/1`), which a
  # test holds it to over real modules, so an instruction the table
  # gains and this does not is found.

  @behaviour Argus.Kernel

  alias Argus.Cfg
  alias Argus.Instr
  alias Argus.InstrId
  alias Argus.Pipeline.Emit
  alias Argus.Transcript

  @typedoc """
  How an instruction passes control other than by falling through: a
  jump to a label; a branch (a test's, a map instruction's, a receive's
  other edge) or a fail label (a BIF's, a binary match's), 0 for none; a
  select's arms, each value as the facts spell it and `"_fail"` for its
  fail label; the handler of a `try` or `catch`.
  """
  @type transfer ::
          {:jump, non_neg_integer()}
          | {:branch, non_neg_integer()}
          | {:fail, non_neg_integer()}
          | {:select, [{String.t(), non_neg_integer()}]}
          | {:handler, non_neg_integer()}

  @impl Argus.Kernel
  def grain, do: :function

  @impl Argus.Kernel
  def relations, do: Argus.Relations.Cfg

  @impl Argus.Kernel
  def requires, do: []

  @impl Argus.Kernel
  def tables, do: []

  @doc """
  The graph of a function as rows of `Argus.Relations.Cfg`: a block
  named by its first instruction.
  """
  @impl Argus.Kernel
  @spec run(Transcript.Function.t(), map(), Argus.Kernel.rows()) :: Argus.Kernel.rows()
  def run(%Transcript.Function{} = function, _required \\ %{}, _tables \\ %{}) do
    func = InstrId.func_id(function.module, function.name, function.arity)
    graph = graph(function)
    name = fn block -> InstrId.mint(func, elem(Map.fetch!(graph.blocks, block).range, 0)) end

    %{
      block:
        for {id, block} <- graph.blocks do
          {name.(id), func, InstrId.mint(func, elem(block.range, 1))}
        end,
      block_of:
        for {id, %{range: {first, last}}} <- graph.blocks, idx <- first..last//1 do
          {InstrId.mint(func, idx), name.(id)}
        end,
      block_edge:
        for {id, block} <- graph.blocks, {to, kind} <- block.succs, uniq: true do
          {name.(id), name.(to), edge_kind(kind)}
        end,
      idom: for({block, dominator} <- graph.idom, do: {name.(block), name.(dominator)}),
      ipdom:
        for {block, postdominator} <- graph.ipdom, block != :exit, postdominator != :exit do
          {name.(block), name.(postdominator)}
        end,
      back_edge:
        for {id, block} <- graph.blocks,
            {to, _kind} <- block.succs,
            Cfg.Function.dominates?(graph, to, id),
            uniq: true do
          {name.(id), name.(to)}
        end
    }
  end

  defp edge_kind({:select_arm, _value}), do: "select_arm"
  defp edge_kind(kind) when is_atom(kind), do: Atom.to_string(kind)

  @doc "The control-flow graph of one function of a transcript."
  @spec graph(Transcript.Function.t()) :: Cfg.Function.t()
  def graph(%Transcript.Function{name: name, arity: arity, entry: entry, instructions: instrs}) do
    last = length(instrs) - 1

    empty = %{
      ops: %{},
      labels: %{},
      jumps: %{},
      branches: %{},
      fails: %{},
      handlers: %{},
      falls: %{},
      selects: %{},
      entry_label: entry
    }

    {read, _idx} =
      Enum.reduce(instrs, {empty, 0}, fn instr, {acc, idx} ->
        acc = %{acc | ops: Map.put(acc.ops, idx, Atom.to_string(Transcript.Layout.op(instr)))}

        acc =
          case instr do
            {:label, label} -> %{acc | labels: Map.put(acc.labels, label, idx)}
            _ -> acc
          end

        acc =
          if idx < last and Instr.falls_through?(instr),
            do: %{acc | falls: Map.put(acc.falls, idx, true)},
            else: acc

        {transferred(acc, idx, transfer(instr)), idx + 1}
      end)

    Cfg.assemble({InstrId.name(name), arity}, read)
  end

  # A label of 0 is no label: the instruction has a fail operand and
  # nowhere to fail to.
  defp transferred(acc, _idx, nil), do: acc
  defp transferred(acc, idx, {:jump, label}), do: %{acc | jumps: Map.put(acc.jumps, idx, label)}

  defp transferred(acc, _idx, {kind, 0}) when kind in [:branch, :fail], do: acc

  defp transferred(acc, idx, {:branch, label}),
    do: %{acc | branches: Map.put(acc.branches, idx, label)}

  defp transferred(acc, idx, {:fail, label}), do: %{acc | fails: Map.put(acc.fails, idx, label)}

  defp transferred(acc, idx, {:handler, label}),
    do: %{acc | handlers: Map.put(acc.handlers, idx, label)}

  # The arms in the order the decoded `select_branch` facts gave them
  # (last written first), which is the order a walk of the graph visits
  # a select's successors in.
  defp transferred(acc, idx, {:select, arms}),
    do: %{acc | selects: Map.put(acc.selects, idx, Enum.reverse(arms))}

  @doc """
  The graphs of every function of a module given as module data (`%{module:
  ..., functions: ...}`, its functions as the disassembler prints them),
  by `{name, arity}`, the name a string.
  """
  @spec module(%{
          required(:module) => module(),
          required(:functions) => list(),
          optional(any()) => any()
        }) ::
          %{{String.t(), non_neg_integer()} => Cfg.Function.t()}
  def module(%{module: module, functions: functions}) do
    for {:function, name, arity, _entry, _instrs} = function <- functions, into: %{} do
      {{InstrId.name(name), arity},
       graph(Transcript.Function.from_disassembled(module, function))}
    end
  end

  @doc """
  The ids of the instructions of a module that branch, as `Argus.Pipeline.Emit`
  writes a `branch` fact for each: what the pipeline's block order reads
  when those facts are not written.
  """
  @spec branch_sites(%{
          required(:module) => module(),
          required(:functions) => list(),
          optional(any()) => any()
        }) :: [String.t()]
  def branch_sites(%{module: module, functions: functions}) do
    for {:function, name, arity, _entry, instrs} <- functions,
        func = InstrId.func_id(module, name, arity),
        {instr, idx} <- Enum.with_index(instrs),
        match?({:branch, _}, transfer(instr)),
        do: InstrId.mint(func, idx)
  end

  @doc "How `instr` passes control other than by falling through, or nil when it does not."
  @spec transfer(Instr.instr()) :: transfer() | nil
  def transfer({:jump, {:f, target}}), do: {:jump, target}
  def transfer({:loop_rec_end, {:f, label}}), do: {:jump, label}
  def transfer({:wait, {:f, label}}), do: {:jump, label}

  def transfer({select, _src, {:f, fail}, {:list, arms}})
      when select in [:select_val, :select_tuple_arity] do
    fail_arm = if fail != 0, do: [{"_fail", fail}], else: []

    # An arm in a shape nobody knows is refused, not skipped: an edge
    # left out silently is a graph that looks whole.
    {:select,
     fail_arm ++
       Enum.map(Enum.chunk_every(arms, 2), fn
         [value, {:f, target}] ->
           {Emit.spell_operand(value), target}

         arm ->
           raise ArgumentError, "a #{select} arm is not a value and a label: #{inspect(arm)}"
       end)}
  end

  # A test in any of the shapes the disassembler prints one in; an OTP 29
  # native-record test names its subject bare.
  def transfer({:test, _name, {:f, fail}, args}) when is_list(args), do: {:branch, fail}
  def transfer({:test, _name, {:f, fail}, _src, {:list, _fields}}), do: {:branch, fail}
  def transfer({:test, _name, {:f, fail}, _live, args}) when is_list(args), do: {:branch, fail}

  def transfer({:test, _name, {:f, fail}, _live, args, _dst}) when is_list(args),
    do: {:branch, fail}

  def transfer({:test, :is_record, fail, src}) when not is_list(src), do: branch(fail)
  def transfer({:test, :is_record, fail, _src, _module, _name}), do: branch(fail)
  def transfer({:test, :is_record_accessible, fail, _src, _scope}), do: branch(fail)
  def transfer({:test, :get_record_field, fail, _src, _id, _field, _dst}), do: branch(fail)

  # The instructions with a fail label that is not a test's.
  def transfer({:get_map_elements, fail, _src, _pairs}), do: branch(fail)

  def transfer({put_map, fail, _src, _dst, _live, _pairs})
      when put_map in [:put_map_assoc, :put_map_exact],
      do: branch(fail)

  def transfer({:bs_create_bin, fail, _alloc, _live, _unit, _dst, _segments}), do: branch(fail)
  def transfer({:get_record_elements, fail, _src, _pairs}), do: branch(fail)
  def transfer({:put_record, fail, _id, _src, _dst, _pairs}), do: branch(fail)

  # A receive: loop_rec branches to the wait block on an empty mailbox,
  # wait_timeout back to the loop on a message.
  def transfer({:loop_rec, {:f, fail}, _dst}), do: {:branch, fail}
  def transfer({:wait_timeout, {:f, label}, _timeout}), do: {:branch, label}

  def transfer({:bif, _name, fail, _args, _dst}), do: {:fail, label(fail)}
  def transfer({:gc_bif, _name, fail, _live, _args, _dst}), do: {:fail, label(fail)}
  def transfer({:bs_start_match4, fail, _live, _src, _dst}), do: {:fail, label(fail)}
  def transfer({:bs_match, fail, _ctx, _commands}), do: {:fail, label(fail)}

  def transfer({op, _reg, {:f, handler}}) when op in [:try, :catch], do: {:handler, handler}
  def transfer(_instr), do: nil

  # An instruction that may fail to a label branches only when it has
  # one: `{:f, 0}` is none.
  defp branch({:f, label}) when is_integer(label) and label != 0, do: {:branch, label}
  defp branch(_no_label), do: nil

  defp label({:f, label}) when is_integer(label), do: label
  defp label(_no_label), do: 0
end
