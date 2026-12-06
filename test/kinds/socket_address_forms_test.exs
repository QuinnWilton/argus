defmodule Argus.Kinds.SocketAddressFormsTest do
  @moduledoc """
  `:gen_tcp.connect/2` opens a socket as the longer arities do: it
  waits for ever, its options say the socket's mode, and what it
  answers is a handle to close. `:socket.open/1` opens one too, and a
  socket handed to `:socket.getopt/3`, `:socket.setopt/4` or
  `:inet.send/2` is still its opener's to close.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SocketAddressForms, as: Fixture

  setup_all do
    modules = nested(Fixture)

    %{
      blocking: found(modules, :blocking),
      mailbox: found(modules, :mailbox),
      failure: found(modules, :failure)
    }
  end

  test "a connect to a socket address in handle_call/3 waits for ever", %{blocking: found} do
    assert_reports(found, Fixture.ReconnectsByAddress, {:connect, 1}, "unbounded_wait/socket")
  end

  test "a connect with a timeout does not", %{blocking: found} do
    refute_reports(found, Fixture.ReconnectsBounded)
  end

  test "a socket connected active to an address sends its close to a server with no clause for it",
       %{mailbox: found} do
    assert_reports(
      found,
      Fixture.ActiveByAddress,
      {:handle_info, 2},
      "unhandled_info/socket/crash"
    )
  end

  test "one connected passive sends nothing", %{mailbox: found} do
    refute_reports(found, Fixture.PassiveByAddress)
  end

  for {name, arity} <- [connected: 1, opened: 2, read_option: 1, set_option: 1, sent: 3] do
    test "#{name}/#{arity} leaves its socket open where the next step fails", %{failure: found} do
      assert_reports(found, Fixture.Leaks, {unquote(name), unquote(arity)}, "resource_dropped")
    end
  end

  test "a socket closed where the next step fails is not dropped", %{failure: found} do
    refute_reports(found, Fixture.Closes)
  end
end
