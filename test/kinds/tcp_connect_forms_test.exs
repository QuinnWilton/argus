defmodule Argus.Kinds.TcpConnectFormsTest do
  @moduledoc """
  `:gen_tcp.connect/3` with a socket address first takes its options
  second and its timeout third: a literal timeout bounds it, and its
  options say the socket's mode. With no argument that tells the form
  it is a host, a port and the options, and waits for ever.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.TcpConnectForms, as: Fixture

  setup_all do
    modules = nested(Fixture)
    %{blocking: found(modules, :blocking), mailbox: found(modules, :mailbox)}
  end

  test "a timeout third bounds the connect to a socket address", %{blocking: found} do
    refute_reports(found, Fixture.BoundedByAddress)
    refute_reports(found, Fixture.ActiveByAddress)
    refute_reports(found, Fixture.PassiveByAddress)
  end

  test ":infinity third waits for ever", %{blocking: found} do
    assert_reports(found, Fixture.ForeverByAddress, {:connect, 1}, "unbounded_wait/socket")
  end

  test "a call no argument tells the form of is a host's, and waits for ever",
       %{blocking: found} do
    assert_reports(found, Fixture.ForeverByHost, {:connect, 1}, "unbounded_wait/socket")
  end

  test "the options second make the socket active", %{mailbox: found} do
    assert_reports(
      found,
      Fixture.ActiveByAddress,
      {:handle_info, 2},
      "unhandled_info/socket/crash"
    )
  end

  test "passive options second send the server nothing", %{mailbox: found} do
    refute_reports(found, Fixture.PassiveByAddress)
  end
end
