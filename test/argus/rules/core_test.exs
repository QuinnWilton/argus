defmodule Argus.Rules.CoreTest do
  @moduledoc """
  The core program held to the emitter it takes relations from
  (`Argus.Pipeline.Emit`): over a few modules, on the reference engine
  and on FlowLog, every relation it publishes has the rows the emitter
  writes for it.
  """

  use ExUnit.Case, async: true

  alias Argus.Pipeline.Disassemble
  alias Argus.Pipeline.Emit
  alias Argus.Transcript
  alias Argus.Transcript.Function
  alias Herbrand.Test.Engines

  @moduletag :tmp_dir

  # Modules that between them hold receives with and without a timeout
  # and with `after 0`, try and catch, closures, BIFs with and without a
  # fail label, sends, and every kind of call.
  @modules [
    Argus.Test.Fixtures.CallbackReceive.TimerFlush,
    Argus.Test.Fixtures.CallbackReceive.ReceiveInEach,
    Argus.Test.Fixtures.CallbackReceive.BoundedInCallback,
    Argus.Test.Fixtures.CatchShapes.NoprocOnly,
    Argus.Test.Fixtures.CatchShapes.NoprocAndShutdown,
    Argus.Test.Fixtures.ClosureModule,
    Argus.Tsv,
    :proc_lib,
    :timer
  ]

  setup_all do
    transcripts =
      for module <- @modules do
        {:ok, [path]} = Disassemble.resolve_paths([module])
        {:ok, data} = Disassemble.disassemble_path(path)
        Transcript.new(data)
      end

    inputs =
      Enum.reduce(transcripts, %{}, fn transcript, acc ->
        rows =
          transcript
          |> Argus.Edb.rows(only: Argus.Core.inputs())
          |> Map.new(fn {relation, rows} -> {Atom.to_string(relation), rows} end)

        Map.merge(acc, rows, fn _relation, left, right -> left ++ right end)
      end)

    %{transcripts: transcripts, inputs: inputs}
  end

  # The emitter's rows of the published relations over the same
  # functions, typed as the program's columns are.
  defp emitted(transcripts) do
    facts =
      for transcript <- transcripts, reduce: %{} do
        acc ->
          data = %{
            module: transcript.module,
            functions: Enum.map(transcript.functions, &Function.to_disassembled/1),
            exports: transcript.exports
          }

          Map.merge(acc, Emit.emit(data, in_process: false), fn _relation, left, right ->
            left ++ right
          end)
      end

    Map.new(Argus.Core.published(), fn relation ->
      numbers =
        for {{_name, type, _doc}, at} <- Enum.with_index(fields(relation)),
            type not in [:symbol, :instr_id, :func_id],
            do: at

      rows =
        for row <- Map.get(facts, relation, []) do
          for {value, at} <- Enum.with_index(row) do
            if at in numbers, do: String.to_integer(value), else: value
          end
        end

      {Atom.to_string(relation), rows |> Enum.uniq() |> Enum.sort()}
    end)
  end

  defp fields(relation) do
    {:ok, %{fields: fields}} = Argus.Schema.fetch(relation)
    fields
  end

  defp solved(:reference, program, inputs, _tmp), do: Engines.reference(program, inputs)
  defp solved(:flowlog, program, inputs, tmp), do: Engines.flowlog(program, inputs, tmp)

  test "the modules hold what the program's rules read" do
    # A rule over rows that are not there is held to nothing.
    emitted = emitted(for module <- @modules, do: transcript(module))

    for relation <- ~w(remote_call local_call bif_call tail_call try_start closure_def) do
      assert emitted[relation] != [], relation
    end

    assert emitted["receive_start"] |> Enum.map(&Enum.at(&1, 2)) |> Enum.uniq() |> Enum.sort() ==
             [0, 1]

    assert Enum.any?(emitted["bif_call"], &(List.last(&1) == 0))
    assert Enum.any?(emitted["bif_call"], &(List.last(&1) != 0))
  end

  defp transcript(module) do
    {:ok, [path]} = Disassemble.resolve_paths([module])
    {:ok, data} = Disassemble.disassemble_path(path)
    Transcript.new(data)
  end

  for engine <- [:reference, :flowlog] do
    @tag engine
    test "on the #{engine} engine every published relation has the emitter's rows",
         %{transcripts: transcripts, inputs: inputs, tmp_dir: tmp} do
      program = Herbrand.Link.link!(Argus.Rules.Core)
      assert {:ok, rows} = solved(unquote(engine), program, inputs, tmp)
      expected = emitted(transcripts)

      for relation <- Argus.Core.published(), name = Atom.to_string(relation) do
        assert rows[name] == expected[name], name
      end
    end
  end

  test "each published relation is declared with its schema's columns" do
    program = Herbrand.Link.link!(Argus.Rules.Core)

    for relation <- Argus.Core.published() do
      name = Atom.to_string(relation)

      assert %Herbrand.IR.Relation{fields: fields} =
               Enum.find(program.statements, &match?(%Herbrand.IR.Relation{name: ^name}, &1))

      declared =
        for %Herbrand.IR.Field{name: field, type: type} <- fields do
          {field,
           case type do
             {:named, named} -> named
             :symbol -> "symbol"
             :int32 -> "number"
           end}
        end

      schema =
        for {field, type, _doc} <- fields(relation) do
          {Atom.to_string(field), if(type == :label, do: "label", else: Atom.to_string(type))}
        end

      assert declared == schema, name
    end
  end
end
