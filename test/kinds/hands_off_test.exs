defmodule Argus.Kinds.HandsOffTest do
  @moduledoc """
  A server that opens a port or connects an active TLS socket and has
  no clause for what it sends is reported, and one that hands it to
  another process is not: where it is opened, in the function a closure
  that opens it is written in, or by a call that runs the handoff on
  each of several.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.HandsOff, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :mailbox)}
  end

  test "a port the server keeps sends it data no clause takes", %{found: found} do
    assert_reports(found, Fixture.KeepsPort, {:init, 1}, "unhandled_info/sent/crash")
  end

  test "a port connected to another process sends the server nothing", %{found: found} do
    refute_reports(found, Fixture.HandsPortOff)
  end

  test "ports a closure opens are the server's, unless the function it is written in hands them off",
       %{found: found} do
    assert kinds(found, Fixture.KeepsPortsOfClosure) == ["unhandled_info/sent/crash"]
    refute_reports(found, Fixture.OpensInClosure)
  end

  test "a handoff handed by name to a call that runs it on each port", %{found: found} do
    refute_reports(found, Fixture.HandsEachPortOff)
  end

  test "a TLS socket the server keeps closes with a message no clause takes", %{found: found} do
    assert_reports(found, Fixture.KeepsTls, {:handle_info, 2}, "unhandled_info/socket/crash")
  end

  test "a TLS socket handed to another process, alone or each of several", %{found: found} do
    refute_reports(found, Fixture.HandsTlsOff)
    refute_reports(found, Fixture.HandsEachTlsOff)
  end
end
