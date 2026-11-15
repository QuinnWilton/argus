defmodule Argus.Kinds.MulticallFormsTest.Rules do
  @moduledoc "The remote function each rpc names, as the arguments stage reads it."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.Arguments

  relation names(func: func_id, target: symbol)
  output names

  rule names(f, t) do
    rpc_target(i, t)
    remote_call(id: i, caller: f)
  end
end

defmodule Argus.Kinds.MulticallFormsTest do
  @moduledoc """
  `:rpc.multicall/4` over a list of nodes names its module second and
  waits for ever, and is reported as an unbounded wait; with a timeout
  last it names its module first, and is not.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MulticallForms, as: Fixture

  setup_all do
    modules = nested(Fixture)
    %{found: found(modules, :blocking), rows: rows(modules, __MODULE__.Rules)}
  end

  test "the nodes form waits for ever", %{found: found} do
    assert_reports(found, Fixture.AcrossNodes, {:flush, 2}, "unbounded_wait/rpc")
  end

  test "the timeout form is bounded", %{found: found} do
    refute_reports(found, Fixture.WithTimeout)
  end

  test "either form names the function the other nodes run", %{rows: rows} do
    target = inspect(Fixture.Remote) <> ".flush"

    assert rows_of(rows, "names", Fixture.AcrossNodes) ==
             [[func(Fixture.AcrossNodes, :flush, 2), target]]

    assert rows_of(rows, "names", Fixture.WithTimeout) ==
             [[func(Fixture.WithTimeout, :flush, 1), target]]
  end
end
