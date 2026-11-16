defmodule Argus.Kinds.RpcAnswersTest do
  @moduledoc """
  An rpc with no timeout is reported unless what it runs on the peer
  cannot wait on a process of the program's: a vetted function, or a
  closure every call of which is bounded.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.RpcAnswers, as: Fixture

  @kind "unbounded_wait/rpc"

  setup_all do
    %{found: found(nested(Fixture), :blocking)}
  end

  test "a named function that answers from the file system is not", %{found: found} do
    refute_reports(found, Fixture.FileOnPeer)
    assert_reports(found, Fixture.ReadOnPeer, {:read, 2}, @kind)
  end

  test "a closure that asks a server which bounds its own wait is not", %{found: found} do
    refute_reports(found, Fixture.AppsOnPeer)
    assert_reports(found, Fixture.AppsWithinOnPeer, {:apps, 2}, @kind)
  end

  test "a closure whose own rpc has a timeout is not", %{found: found} do
    refute_reports(found, Fixture.RelaysWithin)
  end

  test "a closure that applies a function it was handed is", %{found: found} do
    assert_reports(found, Fixture.AppliesHanded, {:run, 2}, @kind)
  end
end
