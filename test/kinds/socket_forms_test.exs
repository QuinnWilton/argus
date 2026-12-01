defmodule Argus.Kinds.SocketFormsTest.Rules do
  @moduledoc "What the arguments stage says of each socket call's mode and wait."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.Arguments

  relation mode(func: func_id, transport: symbol, mode: symbol, param: number)
  output mode
  relation wait(func: func_id, api: func_id, timeout: symbol, param: number)
  output wait

  rule mode(func: f, transport: t, mode: m, param: k),
    do: socket_active(func: f, transport: t, mode: m, param: k)

  rule wait(func: f, api: a, timeout: t, param: k),
    do: socket_wait(func: f, api: a, timeout: t, param: k)
end

defmodule Argus.Kinds.SocketFormsTest do
  @moduledoc """
  What a socket call's arguments say of its mode and its wait, where the
  call's form or its option list decides: the two forms of
  `:ssl.connect/3`, an `:active` count, a mode handed in, and an option
  the code does not show after an entry that says the mode.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SocketForms, as: Fixture

  setup_all do
    %{rows: rows([Fixture], __MODULE__.Rules)}
  end

  # What the one call in `name/arity` says: {transport, mode, parameter}.
  defp mode(rows, name, arity) do
    function = func(Fixture, name, arity)
    for [^function, transport, mode, param] <- rows["mode"], do: {transport, mode, param}
  end

  # How long it waits: {timeout, parameter}.
  defp wait(rows, name, arity) do
    function = func(Fixture, name, arity)
    for [^function, _api, timeout, param] <- rows["wait"], do: {timeout, param}
  end

  describe ":ssl.connect/3" do
    test "with a literal timeout upgrades a socket: its second argument is the options",
         %{rows: rows} do
      assert mode(rows, :upgrade_bounded, 1) == [{"ssl", "true", "-1"}]
      assert wait(rows, :upgrade_bounded, 1) == [{"bounded", "-1"}]
    end

    test "with literal options second upgrades too, and waits as long as it is handed",
         %{rows: rows} do
      assert mode(rows, :upgrade_timeout_handed_in, 2) == [{"ssl", "once", "-1"}]
      assert wait(rows, :upgrade_timeout_handed_in, 2) == [{"param", "1"}]
    end

    test "with a host and a port takes its options third, and waits for ever", %{rows: rows} do
      assert mode(rows, :connect_by_host, 1) == [{"ssl", "false", "-1"}]
      assert wait(rows, :connect_by_host, 1) == [{"infinity", "-1"}]
    end

    test "with no argument that tells the form says nothing of the wait", %{rows: rows} do
      assert wait(rows, :connect_unknown_form, 3) == [{"dynamic", "-1"}]
    end
  end

  describe "a wait's timeout" do
    test "looked up where the call is made says nothing; spelled, it bounds the wait",
         %{rows: rows} do
      assert wait(rows, :recv_timeout_looked_up, 2) == [{"dynamic", "-1"}]
      assert wait(rows, :recv_bounded, 1) == [{"bounded", "-1"}]
    end
  end

  describe "an :active entry" do
    test "of a positive count is a mode of its own, and of zero is passive", %{rows: rows} do
      assert mode(rows, :counted, 1) == [{"inet", "n", "-1"}]
      assert mode(rows, :counted_none, 1) == [{"inet", "false", "-1"}]
    end

    test "of a value handed in decides nothing", %{rows: rows} do
      assert mode(rows, :mode_handed_in, 2) == [{"inet", "dynamic", "-1"}]
    end

    test "before an option the code does not show is not the last word", %{rows: rows} do
      assert mode(rows, :passive_then_unknown, 2) == [{"inet", "dynamic", "-1"}]
      assert mode(rows, :active_then_unknown, 2) == [{"inet", "dynamic_active", "-1"}]
    end
  end

  describe "an :active entry's value that is no mode" do
    test "decides nothing", %{rows: rows} do
      assert mode(rows, :mode_misspelled, 1) == [{"inet", "dynamic", "-1"}]
    end
  end

  describe "options joined with ++" do
    test "may be active when a spelled part turns the mode on, one join down or two",
         %{rows: rows} do
      assert mode(rows, :joined_active, 2) == [{"inet", "dynamic_active", "-1"}]
      assert mode(rows, :joined_twice, 3) == [{"inet", "dynamic_active", "-1"}]
    end

    test "say nothing when the spelled part leaves the socket passive", %{rows: rows} do
      assert mode(rows, :joined_passive, 2) == [{"inet", "dynamic", "-1"}]
    end
  end

  describe ":ssl.handshake/2" do
    test "waits as long as its second argument says when that is no option list",
         %{rows: rows} do
      assert wait(rows, :handshake_timeout_handed_in, 2) == [{"param", "1"}]
    end

    test "waits for ever when its second argument is the options", %{rows: rows} do
      assert wait(rows, :handshake_options, 1) == [{"infinity", "-1"}]
    end
  end
end
