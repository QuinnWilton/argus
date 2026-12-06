defmodule Argus.Kinds.ModuleSupervisorStartTest.Rules do
  @moduledoc "The module each start of a server is read as running."
  use Herbrand.Rules

  include Argus.Rules.Layer2

  relation starts(func: func_id, kind: symbol, runs: runs)
  output starts

  rule starts(f, k, r), do: process_start(func: f, kind: k, runs: r)
end

defmodule Argus.Kinds.ModuleSupervisorStartTest do
  @moduledoc """
  `Supervisor.start_link/2` handed a callback module starts a process
  that runs it; handed a list of children it names no module, and is
  not followed.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.ModuleSupervisorStart, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "a callback module first is the module the started process runs", %{rows: rows} do
    assert [[_func, "server", runs]] = rows_of(rows, "starts", Fixture.ByModule)
    assert runs == inspect(Fixture.Tree)
  end

  test "a list of children first starts nothing the host follows", %{rows: rows} do
    assert rows_of(rows, "starts", Fixture.ByChildren) == []
  end
end
