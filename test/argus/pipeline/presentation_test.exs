defmodule Argus.Pipeline.PresentationTest do
  @moduledoc """
  A module is read two ways, and each is held to what it says
  (`Argus.Pipeline.Forwarders`, "Two readings of a module, kept apart").

  As compiled, every function of the BEAM file has its facts and each
  instruction is the file's at its index: what a reader that joins
  facts to a disassembly of its own relies on. As the analyses read it,
  with a straight-line private helper read where it is called, nothing
  is silently absent: the relation `inlined` names each function left
  out and each instruction that stands for one, and leads back to the
  file's own indexes.

  Held over programs written to have such helpers and none of them
  written for this test: the kinds fixtures with every call of another
  module moved into a helper (`Argus.Test.Morph.extract_calls/3`, a
  helper of each of its shapes in turn), and scenarios drawn by the
  run's seed, planted and repaired (`Argus.Test.Scenarios`).
  """

  use ExUnit.Case, async: true

  alias Argus.Pipeline
  alias Argus.Pipeline.Forwarders
  alias Argus.Test.{Metamorphic, Morph, Scenarios}

  @moduletag timeout: 300_000

  setup_all do
    dir = Metamorphic.suite_dir!("argus_presentation")

    morphed =
      Metamorphic.build(Metamorphic.families(), "Presented", dir, fn _family, source ->
        Morph.extract_calls(source)
      end)

    seed = ExUnit.configuration()[:seed]

    scenarios =
      Scenarios.build(
        for(analysis <- Scenarios.analyses(), s <- Scenarios.slice(analysis, seed), do: s),
        dir: dir
      )

    beams = morphed.beams ++ scenarios.program.beams
    {:ok, compiled} = Pipeline.extract(beams, format: :typed)
    {:ok, presented} = Pipeline.extract(beams, format: :typed, inline_helpers: true)

    files =
      for beam <- beams do
        {:ok, data} = BeamSpy.BeamFile.disassemble(File.read!(beam))
        data
      end

    %{files: files, compiled: compiled, presented: presented}
  end

  defp functions(data),
    do:
      for(
        {:function, name, arity, _, instrs} <- data.functions,
        into: %{},
        do: {{name, arity}, instrs}
      )

  defp op(instr) when is_atom(instr), do: Atom.to_string(instr)
  defp op(instr), do: instr |> elem(0) |> Atom.to_string()

  # Each function's instruction rows in index order, by module, name
  # and arity as the facts spell them.
  defp instructions(facts) do
    facts.instruction
    |> Enum.group_by(&{&1.id.module, &1.id.func, &1.id.arity})
    |> Map.new(fn {key, rows} -> {key, Enum.sort_by(rows, & &1.id.idx)} end)
  end

  defp key(module, {name, arity}), do: {inspect(module), Atom.to_string(name), arity}

  test "as compiled, every function of the file has its facts, each instruction at its index", %{
    files: files,
    compiled: compiled
  } do
    rows = instructions(compiled)
    assert Map.get(compiled, :inlined, []) == []

    for data <- files, {function, instrs} <- functions(data) do
      read = rows |> Map.get(key(data.module, function), []) |> Enum.map(& &1.op)

      assert read == Enum.map(instrs, &op/1),
             "#{inspect(data.module)} #{inspect(function)} is not read as the file holds it"
    end
  end

  test "as presented, a function left out is named, and the record leads back to the file", %{
    files: files
  } do
    some =
      for data <- files, presented = Forwarders.present(data), presented.inlined != %{} do
        file = functions(data)
        kept = functions(presented)

        named =
          for {_function, origins} <- presented.inlined,
              {_index, helper, _helper_index, _depth, _at} <- origins,
              into: MapSet.new(),
              do: helper

        # Nothing is silently absent: a function of the file is a
        # function still, or the helper of an instruction somewhere.
        for {function, _instrs} <- file, not is_map_key(kept, function) do
          assert MapSet.member?(named, function),
                 "#{inspect(data.module)} #{inspect(function)} is left out and named nowhere"
        end

        for {function, instrs} <- kept do
          origins = Map.get(presented.inlined, function, [])
          at = Map.new(origins, fn {index, _helper, _helper_index, _depth, at} -> {index, at} end)

          # The way back: with each run of a helper's instructions made
          # the one call the file holds there, the function is the
          # file's.
          restored =
            instrs
            |> Enum.with_index()
            |> Enum.map(fn {instr, index} ->
              case at do
                %{^index => at} -> {:call_at, at}
                _ -> instr
              end
            end)
            |> Enum.dedup()
            |> Enum.map(fn
              {:call_at, at} -> file |> Map.fetch!(function) |> Enum.at(at)
              instr -> instr
            end)

          assert restored == Map.fetch!(file, function),
                 "#{inspect(data.module)} #{inspect(function)} does not lead back to the file"

          # At depth 0 the instruction is the helper's own at the index
          # said, or the call the caller makes in place of the helper's
          # last. Deeper, the index is of the helper's call of the next.
          for {index, helper, helper_index, depth, _at} <- origins do
            mine = Enum.at(instrs, index)
            its = file |> Map.fetch!(helper) |> Enum.at(helper_index)

            held? =
              if depth == 0,
                do: mine == its or (ends?(its) and ends?(mine)),
                else: match?({:call_only, _, {_, _, _}}, its)

            assert held?,
                   "#{inspect(data.module)} #{inspect(function)}##{index} is not " <>
                     "#{inspect(helper)}##{helper_index}: #{inspect(mine)} for #{inspect(its)}"
          end
        end

        data.module
      end

    # The programs do hold such helpers, or this checks nothing.
    assert length(some) > 10
  end

  # A call, or what ends a function: a helper's last instruction, and
  # what a caller does in its place.
  defp ends?(instr) when is_tuple(instr) do
    elem(instr, 0) in [
      :call,
      :call_only,
      :call_last,
      :call_ext,
      :call_ext_only,
      :call_ext_last,
      :deallocate
    ]
  end

  defp ends?(instr), do: instr == :return

  test "the analyses' facts say what was presented, at lines the callers' calls are written at",
       %{
         files: files,
         compiled: compiled,
         presented: presented
       } do
    expected =
      for data <- files,
          {function, origins} <- Forwarders.present(data).inlined,
          {index, helper, helper_index, depth, at} <- origins,
          into: MapSet.new() do
        {key(data.module, function), index, key(data.module, helper), helper_index, depth, at}
      end

    got =
      for row <- presented.inlined, into: MapSet.new() do
        {:ok, helper} = Argus.InstrId.parse_func(row.helper)

        {{row.instr.module, row.instr.func, row.instr.arity}, row.instr.idx,
         {helper.module, helper.func, helper.arity}, row.idx, row.depth, row.at}
      end

    assert got == expected
    assert MapSet.size(got) > 0

    defined = MapSet.new(presented.function_def, & &1.func)
    for row <- presented.inlined, do: refute(MapSet.member?(defined, row.helper))

    # A helper's instruction stands at the line of the call it is read
    # at: a line of the caller's source, which is where a finding at it
    # points.
    line = fn facts ->
      Map.new(facts.line_info, &{{&1.id.module, &1.id.func, &1.id.arity, &1.id.idx}, &1.line})
    end

    {before, now} = {line.(compiled), line.(presented)}

    for row <- presented.inlined do
      %{module: module, func: func, arity: arity, idx: idx} = row.instr

      assert Map.get(now, {module, func, arity, idx}) ==
               Map.get(before, {module, func, arity, row.at})
    end
  end
end
