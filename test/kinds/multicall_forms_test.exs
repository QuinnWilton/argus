defmodule Argus.Kinds.MulticallFormsTest.Rules do
  @moduledoc "The remote function each rpc names, as the arguments stage reads it."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.Arguments

  relation names(func: func_id, target: remote_target)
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
  last it names its module first, and is not. In either form a function
  the named module does not define is reported.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MulticallForms, as: Fixture

  setup_all do
    modules = nested(Fixture)

    %{
      found: found(modules, :blocking),
      failure: found(modules, :failure),
      rows: rows(modules, __MODULE__.Rules)
    }
  end

  test "a function the remote module does not define is reported in either form",
       %{failure: found} do
    assert_reports(found, Fixture.AcrossNodes, {:purge, 2}, "rpc_undefined")
    assert_reports(found, Fixture.WithTimeout, {:purge, 1}, "rpc_undefined")
    assert kinds(found, Fixture.AcrossNodes, {:flush, 2}) == []
    assert kinds(found, Fixture.WithTimeout, {:flush, 1}) == []
  end

  test "the nodes form waits for ever", %{found: found} do
    assert_reports(found, Fixture.AcrossNodes, {:flush, 2}, "unbounded_wait/rpc")
  end

  test "the timeout form is bounded", %{found: found} do
    refute_reports(found, Fixture.WithTimeout)
  end

  test "either form names the function the other nodes run", %{rows: rows} do
    target = {:named, inspect(Fixture.Remote), "flush"}

    assert [func(Fixture.AcrossNodes, :flush, 2), target] in rows["names"]
    assert [func(Fixture.WithTimeout, :flush, 1), target] in rows["names"]
  end
end
