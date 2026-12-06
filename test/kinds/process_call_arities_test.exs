defmodule Argus.Kinds.ProcessCallAritiesTest.Rules do
  @moduledoc "The supervisor calls the arguments stage names, by the function making each."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.Arguments

  relation waits(func: func_id, api: module_name, operation: symbol)
  output waits

  rule waits(f, a, o), do: supervisor_call(func: f, api: a, operation: o)
end

defmodule Argus.Kinds.ProcessCallAritiesTest do
  @moduledoc """
  `:erlang.exit/3` is the exit signal `exit/2` is, and `:erlang.link/2`
  the link `link/1` is; `PartitionSupervisor.stop/1,2,3` waits on the
  supervisor it names; what a spawn with options or `node/1` answers is
  never `nil`; and a catch-all around `:erlang.exit/3`,
  `:erlang.link/2` or `:gen.stop/1,3` alone takes a peer's failure.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ProcessCallArities, as: Fixture

  setup_all do
    modules = nested(Fixture)

    %{
      failure: found(modules, :failure),
      mailbox: found(modules, :mailbox),
      rows: rows(modules, __MODULE__.Rules)
    }
  end

  describe ":erlang.exit/3" do
    test "killing a child its supervisor owns is reported", %{failure: found} do
      assert_reports(found, Fixture.Kills, {:handle_cast, 2}, "orphan_process/exit")
    end

    test "with reason :normal kills nothing", %{failure: found} do
      refute_reports(found, Fixture.Nudges, "orphan_process")
    end
  end

  describe ":erlang.link/2" do
    test "watches the spawn it links to; a spawn left alone is an orphan", %{failure: found} do
      assert kinds(found, Fixture.Watched, {:linked, 0}) == []
      assert_reports(found, Fixture.Watched, {:unwatched, 0}, "orphan_process/spawn")
    end

    test "in a server that traps exits brings an :EXIT its handle_info/2 must take",
         %{mailbox: found} do
      assert_reports(found, Fixture.TrapsLinked, {:handle_cast, 2}, "unhandled_info/sent/crash")
    end

    test "a server that links to nothing is sent none", %{mailbox: found} do
      refute_reports(found, Fixture.TrapsUnlinked)
    end
  end

  describe "PartitionSupervisor.stop/1,2,3" do
    test "waits on the supervisor; a count of partitions waits on none", %{rows: rows} do
      assert Enum.sort(rows_of(rows, "waits", Fixture.Stops)) ==
               for(
                 arity <- 1..3,
                 do: [func(Fixture.Stops, :stop, arity), "PartitionSupervisor", "stop"]
               )
    end
  end

  describe "a lookup compared with an answer that is never nil" do
    test "of a spawn with options, or a process's node, is no use of a missing name",
         %{failure: found} do
      refute_reports(found, Fixture.ComparedWithStarted)
    end

    test "compared with what a caller hands, it is", %{failure: found} do
      assert_reports(found, Fixture.ComparedWithHanded, {:same?, 1}, "unchecked_result/whereis")
    end
  end

  describe "a catch-all around a call on a peer" do
    test "alone takes the peer's failure", %{failure: found} do
      refute_reports(found, Fixture.GuardsPeer)
    end

    test "around the program's own work too is reported", %{failure: found} do
      assert_reports(found, Fixture.GuardsOwnWork, {:stop, 2}, "unhandled_failure/rescue")
    end
  end
end
