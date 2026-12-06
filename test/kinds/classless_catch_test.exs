defmodule Argus.Kinds.ClasslessCatchTest do
  @moduledoc """
  A handler clause that names a reason and tests no class takes that
  reason of every class: a rule that asks what a handler of exits, or of
  errors, names is answered by it as by a clause that names the class.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ClasslessCatch, as: Fixture

  setup_all do
    modules = nested(Fixture)

    %{
      failure: found(modules, :failure),
      races: found(modules, :races),
      blocking: found(modules, :blocking),
      shutdown: found(modules, :shutdown)
    }
  end

  describe "a clause of no class that names :badarg" do
    test "takes the badarg of a lookup's nil", %{failure: found} do
      assert_reports(found, Fixture.NilUse, {:memory, 0}, "unchecked_result/whereis")
      refute_reports(found, Fixture.NilUseCaught, "unchecked_result")
    end

    test "takes the loser's outcome of a name claimed after a lookup", %{races: found} do
      assert_reports(found, Fixture.Claim, {:claim, 1}, "registry_race/start")
      refute_reports(found, Fixture.ClaimCaught, "registry_race")
    end
  end

  describe "a clause of no class that names {:noproc, _}" do
    test "guards a call to a sibling from terminate/2", %{shutdown: found} do
      kind = "teardown_touches_sibling/terminate"

      assert_reports(found, Fixture.Farewell.Watchman, {:terminate, 2}, kind)
      refute_reports(found, Fixture.FarewellCaught.Watchman, "teardown_touches_sibling")
    end

    test "is a catch of :noproc that leaves the peer's own stops", %{blocking: found} do
      kind = "partial_noproc_catch"

      assert_reports(found, Fixture.PeerNoprocAlone, {:sync_with_parent, 1}, kind)
      refute_reports(found, Fixture.PeerNoprocAndNormal, kind)
    end
  end

  describe "a clause of no class around an :erpc call" do
    test "unwraps the remote exception, and takes the transport failure it names",
         %{failure: found} do
      kind = "unhandled_failure/erpc_transport"

      assert_reports(found, Fixture.RemoteUnwrapped, {:get, 2}, kind)
      refute_reports(found, Fixture.RemoteTransportTaken, "unhandled_failure")
    end
  end
end
