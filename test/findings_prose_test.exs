defmodule Argus.FindingsProseTest do
  @moduledoc """
  Names in a finding's prose are written for a reader, not copied from
  the facts.
  """

  use ExUnit.Case, async: true

  alias Argus.Findings

  describe "call_name/1" do
    test "spells a callee the way a reader writes it" do
      assert Findings.call_name("GenServer:call/2") == "GenServer.call/2"
      assert Findings.call_name(":gen_statem:call/3") == ":gen_statem.call/3"
      assert Findings.call_name(":ets:update_counter/3") == ":ets.update_counter/3"
    end

    test "leaves anything else alone" do
      assert Findings.call_name(":erlang.binary_to_atom/1") == ":erlang.binary_to_atom/1"
      assert Findings.call_name("Oban.Queue.Producer") == "Oban.Queue.Producer"
      assert Findings.call_name("dynamic") == "dynamic"
    end
  end

  describe "api_name/2" do
    test "spells the function a call calls as a reader writes it, whatever its name" do
      assert Findings.api_name(":gen_tcp:connect/3") == ":gen_tcp.connect/3"
      assert Findings.api_name("File:open!/2") == "File.open!/2"
      assert Findings.api_name("Kernel:++/2") == "Kernel.++/2"
      assert Findings.api_name("M:-run/1-fun-0-/1") == "M.-run/1-fun-0-/1"
    end

    test "leaves the arity out where the sentence is about every arity" do
      assert Findings.api_name("System:cmd/3", arity: false) == "System.cmd"
      assert Findings.api_name(":erlang:open_port/2", arity: false) == ":erlang.open_port"
    end

    test "refuses what is no function's ID" do
      for text <- [":gen_tcp.connect/3", "System.cmd", "dynamic", ""] do
        assert_raise ArgumentError, ~r/is no function's ID/, fn -> Findings.api_name(text) end
      end
    end

    test "is the text a finding's prose keeps" do
      name = Findings.api_name(":gen_tcp:connect/3")
      assert Argus.Findings.Names.plain("calls #{name} here") == "calls :gen_tcp.connect/3 here"
    end
  end

  describe "titles name what they are about as a reader writes it" do
    test "a convention's callee keeps its module" do
      attrs =
        Argus.Analyses.Failure.finding(:inconsistent_handling, [
          "Supavisor.DbHandler:run/2",
          "Supavisor.DbHandler:run/2#4",
          ":gen_statem:call/3",
          "exception_guarded",
          "3",
          "1",
          "",
          "exit",
          "none",
          ""
        ])

      assert attrs.title == "Call made bare where other call sites catch its exit"
    end

    test "an unredacted field reads as a field access, not Mod.:field" do
      attrs =
        Argus.Analyses.Exposure.finding(:unredacted_secret, [
          "MyApp.User",
          ":password_hash",
          "password",
          "unaware",
          "redact"
        ])

      assert attrs.title == "Secret field printed by inspect/1"
      assert attrs.at_label == "password_hash declared without redact: true"
      # The source anchor still names the field as the schema spells it.
      assert attrs.at_source == ":password_hash"
    end
  end

  describe "rpc_api/1" do
    test "names the function an rpc variant stands for" do
      assert Findings.rpc_api("rpc") == ":rpc.call"
      assert Findings.rpc_api("multicall") == ":rpc.multicall"
      assert Findings.rpc_api("erpc") == ":erpc.call"
      assert Findings.rpc_api("erpc_multicall") == ":erpc.multicall"
      assert Findings.rpc_api("block_call") == ":rpc.block_call"
      assert Findings.rpc_api("yield") == ":rpc.yield"
      assert Findings.rpc_api("nb_yield") == ":rpc.nb_yield"
      assert Findings.rpc_api("erpc_receive") == ":erpc.receive_response"
      assert Findings.rpc_api("other") == "other"
    end
  end

  describe "spans" do
    test "a finding and a related frame can close a span at a second instruction" do
      attrs =
        Findings.new(:warning, "T", "D.",
          at: Findings.at_instr("M:f/1#3"),
          to: Findings.at_instr("M:f/1#9"),
          related: [
            Findings.related("guarded by this catch", Findings.at_instr("M:g/0#1"),
              to: Findings.at_instr("M:g/0#7")
            ),
            Findings.related("plain", Findings.at_instr("M:g/0#2"))
          ]
        )

      assert attrs.to_instr.idx == 9
      assert [%{to_instr: %{idx: 7}}, %{to_instr: nil}] = attrs.related
      assert Findings.new(:warning, "T", "D.").to_instr == nil
    end

    test "a block names what a consumer with the source closes the span by" do
      attrs = Findings.new(:warning, "T", "D.", to_block: :guard)
      assert attrs.to_block == :guard
      assert Findings.new(:warning, "T", "D.").to_block == nil

      related = Findings.related("r", Findings.at_instr("M:f/1#3"), to_block: :receive)
      assert related.to_block == :receive

      assert_raise ArgumentError, ~r/:to_block must be one of/, fn ->
        Findings.new(:warning, "T", "D.", to_block: :try)
      end

      assert_raise ArgumentError, ~r/:to_block must be one of/, fn ->
        Findings.related("r", Findings.at_instr("M:f/1#3"), to_block: "catch")
      end
    end

    test "a frame can name the source fragment that carries its line" do
      frame = Findings.related("r", Findings.at_instr("M:f/1#3"), at_source: "receive")
      assert frame.at_source == "receive"
      assert Findings.related("r", Findings.at_instr("M:f/1#3")).at_source == nil

      assert_raise ArgumentError, ~r/:at_source must be a non-empty string/, fn ->
        Findings.related("r", Findings.at_instr("M:f/1#3"), at_source: "")
      end
    end
  end

  describe "compiler-generated function names" do
    defmodule Closures do
      @behaviour Argus.Analysis

      def name, do: :closures
      def description, do: "test"
      # Never solved: the test hands this analysis its rows.
      def rules, do: __MODULE__.Rules
      def extractors, do: []

      def output_relations do
        [
          %{
            name: :closure_row,
            fields: [{:func, :symbol, "f"}],
            key: [:func],
            doc: "test relation"
          }
        ]
      end

      def finding(:closure_row, [func]) do
        Findings.new(:info, "#{func} starts a child", "#{func} does it. #{func} again.",
          at: Findings.at_func(func),
          at_label: "in #{func}",
          help: ["look at #{func}"],
          related: [Findings.related("from #{func}", Findings.at_func(func))]
        )
      end
    end

    test "are rendered as the function the closure was written in, everywhere" do
      fun = "Redix.Cluster.Manager:-ensure_connections/2-fun-0-/2"
      [finding] = Findings.build(Closures, %{"closure_row" => [[fun]]})

      plain = "an anonymous function in Redix.Cluster.Manager.ensure_connections/2"
      assert finding.title == "An #{String.slice(plain, 3..-1//1)} starts a child"

      assert finding.detail ==
               "An #{String.slice(plain, 3..-1//1)} does it. An #{String.slice(plain, 3..-1//1)} again."

      assert finding.at_label == "in #{plain}"
      assert finding.help == ["look at #{plain}"]
      assert [%{label: "from " <> ^plain}] = finding.related

      # The anchor keeps the real name: it is what the line table knows.
      assert finding.mfa == {Redix.Cluster.Manager, :"-ensure_connections/2-fun-0-", 2}
    end

    test "other generated shapes and plain names" do
      [finding] =
        Findings.build(Closures, %{"closure_row" => [["M:-run/1-lists^map/1-0-/1"], ["M:run/1"]]})
        |> Enum.sort_by(& &1.title)
        |> Enum.take(1)

      assert finding.title == "An anonymous function in M.run/1 starts a child"
    end

    test "function IDs read as calls; instruction IDs and other colons are left alone" do
      for {facts, prose} <- [
            {"Madrigal.Wait:await_downfall/2", "Madrigal.Wait.await_downfall/2"},
            {":gen_server:call/3", ":gen_server.call/3"},
            {"M:f/0#4", "M:f/0#4"},
            {"{:erpc, :noconnection}", "{:erpc, :noconnection}"},
            {":erpc.call/4", ":erpc.call/4"},
            {"via:Registry", "via:Registry"}
          ] do
        [finding] = Findings.build(Closures, %{"closure_row" => [[facts]]})
        assert finding.title == "#{prose} starts a child", facts
      end
    end
  end
end
