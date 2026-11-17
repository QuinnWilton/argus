defmodule Argus.KernelsTest do
  @moduledoc """
  The base's two kernels (`Argus.Kernels.Cfg`, `Argus.Kernels.Reaching`)
  under the kernel contract, and the control-flow kernel held to the
  graphs `Argus.Cfg.build/1` makes of the emitter's facts: the one reads
  a function's instructions, the other the rows written of them.
  """

  use ExUnit.Case, async: true

  alias Argus.Kernels
  alias Argus.Pipeline.{Disassemble, Emit}
  alias Argus.Transcript

  @modules [
    Argus.Tsv,
    Argus.InstrId,
    Argus.Test.Fixtures.CallbackReceive.TimerFlush,
    Argus.Test.Fixtures.CallbackReceive.BoundedInCallback,
    Argus.Test.Fixtures.CatchShapes.NoprocOnly,
    Argus.Test.Fixtures.ClosureModule,
    Logger.Formatter,
    GenServer,
    :gen_server,
    :lists
  ]

  defp disassembled(module) do
    {:ok, [path]} = Disassemble.resolve_paths([module])
    {:ok, data} = Disassemble.disassemble_path(path)
    data
  end

  # A module as disassembled and as its transcript has it.
  defp both(module) do
    data = disassembled(module)
    transcript = Transcript.new(data)
    functions = Enum.map(transcript.functions, &Transcript.Function.to_disassembled/1)
    [data, %{data | functions: functions}]
  end

  @control ~w(instruction next jump branch select_branch label_at bs_start try_start bif_call
              function_def function_entry)a

  describe "Argus.Kernels.Cfg" do
    test "a function's graph is the one Argus.Cfg.build/1 makes of its facts" do
      for module <- @modules, data <- both(module) do
        from_facts =
          data |> Emit.emit() |> Map.take(@control) |> Argus.Facts.decode() |> Argus.Cfg.build()

        assert Kernels.Cfg.module(data) == from_facts, inspect(module)
        assert map_size(from_facts) == length(data.functions)
      end
    end

    test "the instructions that branch are the ones the emitter writes a branch fact for" do
      for module <- @modules, data <- both(module) do
        branches = data |> Emit.emit() |> Map.get(:branch, []) |> Enum.map(&hd/1)
        assert Enum.sort(Kernels.Cfg.branch_sites(data)) == Enum.sort(branches)
      end
    end

    test "build_for/3 gives one function's graph, and nil for a function the module lacks" do
      data = disassembled(Argus.Tsv)

      assert Argus.Cfg.build_for(data, :encode, 1) ==
               Map.fetch!(Kernels.Cfg.module(data), {"encode", 1})

      assert Argus.Cfg.build_for(data, :no_such_function, 3) == nil
    end

    test "a loop has a back edge to the block that dominates it, and its blocks an idom" do
      function = receive_loop()
      rows = Kernels.Cfg.run(function)
      id = &Argus.InstrId.mint("Loop:wait/0", &1)

      assert {id.(0), "Loop:wait/0", id.(1)} in rows.block
      assert {id.(2), id.(2)} in rows.block_of
      assert {id.(3), id.(2)} in rows.block_of

      # loop_rec branches to the wait block; wait jumps back to the loop.
      assert {id.(2), id.(6), "branch_fail"} in rows.block_edge
      assert {id.(6), id.(2), "jump"} in rows.block_edge
      assert rows.back_edge == [{id.(6), id.(2)}]
      assert {id.(6), id.(2)} in rows.idom
      assert {id.(4), id.(2)} in rows.idom

      # Nothing dominates the entry, and no block of the function comes
      # after the one that returns.
      refute Enum.any?(rows.idom, fn {block, _dominator} -> block == id.(2) end)
      refute Enum.any?(rows.ipdom, fn {block, _post} -> block == id.(4) end)
      assert {id.(2), id.(4)} in rows.ipdom
    end

    test "transfer/1 names the labels the instruction table names, over real modules" do
      # The table (`Argus.Instr.targets/1`) and `transfer/1` are two
      # readings of where control goes: an instruction one has and the
      # other lacks is a graph with an edge reaching definitions do not
      # follow, or the other way round.
      for module <- Argus.Test.FixtureSpread.spread(),
          {:function, name, arity, _entry, instrs} <- disassembled(module).functions,
          instr <- instrs do
        labels =
          case Kernels.Cfg.transfer(instr) do
            nil -> []
            {:select, arms} -> Enum.map(arms, &elem(&1, 1))
            {_kind, 0} -> []
            {_kind, label} -> [label]
          end

        assert MapSet.new(labels) == MapSet.new(Argus.Instr.targets(instr)),
               "#{inspect(module)}.#{name}/#{arity}: #{inspect(instr)}"
      end
    end

    test "transfer/1 refuses a select arm that is not a value and a label" do
      assert_raise ArgumentError, ~r/arm is not a value and a label/, fn ->
        Kernels.Cfg.transfer({:select_val, {:x, 0}, {:f, 3}, {:list, [{:atom, :a}, :oops]}})
      end
    end

    test "transfer/1 reads a fail label of 0 as none" do
      assert Kernels.Cfg.transfer({:get_map_elements, {:f, 0}, {:x, 0}, {:list, []}}) == nil

      assert Kernels.Cfg.transfer({:get_map_elements, {:f, 7}, {:x, 0}, {:list, []}}) ==
               {:branch, 7}

      assert Kernels.Cfg.transfer({:bif, :self, :nofail, [], {:x, 0}}) == {:fail, 0}
      assert Kernels.Cfg.transfer({:move, {:x, 0}, {:x, 1}}) == nil

      assert Kernels.Cfg.transfer(
               {:select_val, {:x, 0}, {:f, 3},
                {:list, [{:atom, :a}, {:f, 4}, {:integer, 2}, {:f, 5}]}}
             ) == {:select, [{"_fail", 3}, {":a", 4}, {"2", 5}]}
    end
  end

  # receive x -> x end, by hand: the loop, the message's clause, the wait.
  defp receive_loop do
    Transcript.Function.from_disassembled(
      Loop,
      {:function, :wait, 0, 2,
       [
         {:label, 1},
         {:func_info, {:atom, Loop}, {:atom, :wait}, 0},
         {:label, 2},
         {:loop_rec, {:f, 3}, {:x, 0}},
         :remove_message,
         :return,
         {:label, 3},
         {:wait, {:f, 2}}
       ]}
    )
  end

  describe "the kernel contract" do
    for kernel <- [Kernels.Cfg, Kernels.Reaching] do
      test "#{inspect(kernel)} declares what it writes" do
        kernel = unquote(kernel)
        assert kernel.grain() == :function
        assert kernel.requires() == []
        assert kernel.tables() == []

        declared =
          for %Herbrand.IR.Relation{} = relation <-
                kernel.relations().__herbrand__(:ir).statements,
              into: %{},
              do: {String.to_atom(relation.name), length(relation.fields)}

        results =
          for function <- Transcript.new(disassembled(Argus.Tsv)).functions,
              do: kernel.run(function, %{}, %{})

        # Every relation is answered for every function, with rows or none.
        for result <- results do
          assert Enum.sort(Map.keys(result)) == Enum.sort(Map.keys(declared))
        end

        rows = for result <- results, {relation, rows} <- result, row <- rows, do: {relation, row}
        assert rows != []

        for {relation, row} <- rows do
          assert tuple_size(row) == Map.fetch!(declared, relation)
          assert Enum.all?(Tuple.to_list(row), &(is_binary(&1) or is_integer(&1)))
        end
      end

      test "#{inspect(kernel)} gives the same rows in another process" do
        kernel = unquote(kernel)
        functions = Transcript.new(disassembled(Argus.InstrId)).functions
        run = fn -> Enum.map(functions, &kernel.run(&1, %{}, %{})) end

        here = run.()
        assert Task.await(Task.async(run)) == here
        assert run.() == here
      end
    end

    test "the kernels' relations are inputs of a program that reads them" do
      defmodule Reads do
        use Herbrand.Rules

        include Argus.Relations.Cfg
        include Argus.Relations.Reaching

        relation looped(block: instr_id)
        output looped
        rule looped(b), do: back_edge(_, b)

        relation fed(use: instr_id)
        output fed

        rule fed(u) do
          reaches(use: u, def: d)
          block_of(d, b)
          idom(b, _)
        end
      end

      program = Herbrand.Link.link!(Reads)
      assert Enum.filter(Herbrand.Check.diagnostics(program), &Herbrand.Diagnostic.error?/1) == []

      inputs = Enum.map(Herbrand.Program.manifest!(program).inputs, & &1.name)
      assert Enum.sort(inputs) == ~w(back_edge block_of idom reaches)
    end
  end
end
