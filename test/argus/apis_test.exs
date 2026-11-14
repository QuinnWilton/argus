defmodule Argus.ApisTest do
  @moduledoc """
  The host's questions of the tables of calls (`Argus.Apis`) are
  answered from the facts the rules read
  (`Argus.Rules.Clientlib.ApiTables`): every fact is answered, and
  nothing else is.
  """

  use ExUnit.Case, async: true

  alias Argus.Apis
  alias Argus.Extractor.GenStarts

  # A table's facts as `{module, function, arity}` with the rest of the
  # columns, read as `Argus.Apis` reads them.
  defp facts(relation) do
    for %Herbrand.IR.Fact{relation: ^relation, args: args} <-
          Argus.Rules.Clientlib.ApiTables.__herbrand__(:ir).statements do
      [mod, name, arity | rest] = Enum.map(args, & &1.value)

      module =
        case mod do
          ":" <> erlang -> String.to_atom(erlang)
          elixir -> Module.concat([elixir])
        end

      {{module, String.to_atom(name), arity}, rest}
    end
  end

  # An arity of -1 in a table is every arity: asked here at two.
  defp concrete({mod, name, -1}), do: [{mod, name, 1}, {mod, name, 7}]
  defp concrete(call), do: [call]

  test "every sink of the sink tables is a sink, and of its own kind" do
    for relation <- ~w(atom_creation_api deserialization_api decompression_api code_execution_api),
        {call, _rest} <- facts(relation),
        call <- concrete(call) do
      assert Apis.sink?(call), inspect(call)
      assert Apis.atom_sink?(call) == (relation == "atom_creation_api")
      assert Apis.deserialization_sink?(call) == (relation == "deserialization_api")
    end

    refute Apis.sink?({String, :to_existing_atom, 1})
    refute Apis.sink?({:erlang, :binary_to_term, 3})
    refute Apis.atom_sink?({GenServer, :call, 2})
  end

  test "an element sink is a sink whose row reads no argument" do
    for {call, ["options"]} <- facts("deserialization_api"), call <- concrete(call) do
      refute Apis.element_sink?(call)
    end

    for {call, [unless]} <- facts("code_execution_api") do
      assert Apis.element_sink?(call) == (unless == "always"), inspect(call)
      assert Apis.command_call?(call) == (unless == "static_command"), inspect(call)
    end

    assert Apis.element_sink?({String, :to_atom, 1})
    assert Apis.element_sink?({Plug.Crypto, :non_executable_binary_to_term, 2})
  end

  test "a synchronous call is :call and a cast :cast, but for multi_call" do
    for {{_mod, name, _arity} = call, _rest} <- facts("sync_call_api") do
      expected = if name == :multi_call, do: nil, else: :call
      assert Apis.process_call_kind(call) == expected, inspect(call)
    end

    for {call, _rest} <- facts("async_cast_api") do
      assert Apis.process_call_kind(call) == :cast
    end

    assert Apis.process_call_kind({GenServer, :start_link, 3}) == nil
  end

  test "a higher-order call answers where its collection and its fun sit" do
    for {call, [collection, fun]} <- facts("element_call_api") do
      assert Apis.element_call(call) == {:ok, {collection, fun}}
    end

    assert Apis.element_call({Enum, :map, 2}) == {:ok, {0, 1}}
    assert Apis.element_call({:lists, :foldl, 3}) == {:ok, {2, 0}}
    assert Apis.element_call({Enum, :count, 1}) == :error
  end

  test "a :global operation answers where its node list sits, when it takes one" do
    for {call, [_operation, _retries, _default, nodes, _nodes_default]} <-
          facts("global_operation_api") do
      assert Apis.node_list_position(call) == if(nodes >= 0, do: nodes)
    end

    assert Apis.node_list_position({:global, :trans, 4}) == 2
    assert Apis.node_list_position({:global, :sync, 0}) == nil
  end

  describe "process_signal?/1" do
    test "a process flag set and an exit signal sent, and nothing else" do
      assert Apis.process_signal?({Process, :flag, 2})
      assert Apis.process_signal?({:erlang, :process_flag, 2})
      assert Apis.process_signal?({Process, :exit, 2})
      assert Apis.process_signal?({:erlang, :exit, 1})
      refute Apis.process_signal?({Process, :link, 1})
      refute Apis.process_signal?({Process, :flag, 3})
    end
  end

  test "a call that takes a monitor answers where what it monitors sits" do
    assert Apis.monitor_target({Process, :monitor, 1}) == 0
    assert Apis.monitor_target({:erlang, :monitor, 2}) == 1
    assert Apis.monitor_target({:erlang, :demonitor, 1}) == nil
  end

  describe "the starts Argus.Extractor.GenStarts reads" do
    test "a module's own start names the behaviour the table gives it" do
      {:ok, data} = BeamSpy.BeamFile.disassemble(to_string(:code.which(:bless_statem)))
      assert GenStarts.own_behaviours(data) == [:gen_statem]
      assert {:bless_statem, :gen_statem} in GenStarts.callback_modules(data)
    end
  end

  test "a raw decoder is a decoder that validates nothing" do
    for {call, [safety]} <- facts("deserialization_api"), call <- concrete(call) do
      assert Apis.raw_decoder?(call) == (safety != "validated"), inspect(call)
    end

    refute Apis.raw_decoder?({:erlang, :term_to_binary, 1})
  end

  test "the decoders whose allocation is bounded are named by their call" do
    decoders = Apis.allocation_decoders()

    assert Enum.sort(Map.keys(decoders)) ==
             Enum.sort(for {call, []} <- facts("allocation_decoder_api"), do: call)

    assert decoders[{Plug.Crypto, :safe_binary_to_term, 2}] == "Plug.Crypto.safe_binary_to_term/2"
    assert decoders[{:erlang, :binary_to_term, 1}] == ":erlang.binary_to_term/1"
  end

  test "an allocation decoder is a deserialization call at an arity it has, or Ash's wrapper" do
    listed = for {call, _} <- facts("deserialization_api"), do: call

    unlisted =
      for {{mod, name, _arity} = call, []} <- facts("allocation_decoder_api"),
          call not in listed and {mod, name, -1} not in listed,
          do: call

    # The difference the table's doc states: kept, and here so that it
    # is not widened unnoticed.
    assert Enum.sort(unlisted) == [
             {Ash.Helpers, :non_executable_binary_to_term, 1},
             {Ash.Helpers, :non_executable_binary_to_term, 2}
           ]
  end

  test "a monitor is one taken with options or without" do
    for relation <- ~w(monitor_api monitor_options_api), {call, _columns} <- facts(relation) do
      assert Apis.monitor?(call), inspect(call)
    end

    refute Apis.monitor?({Process, :demonitor, 1})
  end

  test "a monitor taken with options is a monitor_api call with one more argument" do
    plain =
      Map.new(facts("monitor_api"), fn {{mod, name, arity}, columns} ->
        {{mod, name}, {arity, columns}}
      end)

    for {{mod, name, arity}, columns} <- facts("monitor_options_api") do
      assert plain[{mod, name}] == {arity - 1, columns}
      # Not followed: only `monitor_api`'s calls have a target.
      assert Apis.monitor_target({mod, name, arity}) == nil
    end
  end

  test "an rpc whose result is followed is a row of its table" do
    for {call, []} <- facts("rpc_result_api") do
      assert Apis.rpc_result?(call), inspect(call)
    end

    refute Apis.rpc_result?({:rpc, :nb_yield, 2})
    refute Apis.rpc_result?({:erpc, :call, 2})
  end

  test "the followed rpcs are rpc_api's calls, but for the difference the table states" do
    rpcs = for {call, _columns} <- facts("rpc_api"), do: call
    followed = for {call, []} <- facts("rpc_result_api"), do: call

    # Kept as found, and here so that it is not widened unnoticed.
    assert followed -- rpcs == [{:rpc, :multicall, 2}]

    assert Enum.sort(Enum.uniq(for {mod, name, _arity} <- rpcs -- followed, do: {mod, name})) ==
             [{:erpc, :call}, {:erpc, :multicall}, {:erpc, :receive_response}, {:rpc, :nb_yield}]
  end

  test "a call whose reply is followed is a synchronous call of the table" do
    sync = for {call, _columns} <- facts("sync_call_api"), do: call

    for {call, []} <- facts("reply_call_api") do
      assert Apis.reply_call?(call), inspect(call)
      assert call in sync
    end

    refute Apis.reply_call?({:gen_statem, :call, 2})
    refute Apis.reply_call?({Agent, :get, 2})
  end

  test "a guarded call is a synchronous call or an rpc of the tables" do
    known =
      for relation <- ~w(sync_call_api rpc_api), {call, _columns} <- facts(relation), do: call

    for {call, []} <- facts("guarded_call_api") do
      assert Apis.guarded_call?(call), inspect(call)
      assert call in known
    end

    refute Apis.guarded_call?({GenStage, :call, 2})
    refute Apis.guarded_call?({:rpc, :block_call, 4})
  end
end
