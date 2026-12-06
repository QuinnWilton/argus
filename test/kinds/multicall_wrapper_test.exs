defmodule Argus.Kinds.MulticallWrapperTest.Rules do
  @moduledoc "The node operations the arguments stage names, by the function making each."
  use Herbrand.Rules

  include Argus.Rules.Clientlib.Imports
  include Argus.Rules.Staged.Arguments

  relation asks(func: func_id, operation: symbol)
  output asks

  rule asks(f, n), do: node_operation(_, f, n)
end

defmodule Argus.Kinds.MulticallWrapperTest do
  @moduledoc """
  A wrapper of `:rpc.multicall/3` hands its parameters to the rpc: a
  function asked for through it that the remote module does not define
  is reported at the caller. `Node.monitor/3` is a node operation.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.MulticallWrapper, as: Fixture

  setup_all do
    modules = nested(Fixture)
    %{found: found(modules, :failure), rows: rows(modules, __MODULE__.Rules)}
  end

  test "a function the remote module does not define, asked for through the wrapper",
       %{found: found} do
    assert_reports(found, Fixture.AsksForUndefined, {:purge, 1}, "rpc_undefined")
  end

  test "one it defines", %{found: found} do
    refute_reports(found, Fixture.AsksForDefined)
  end

  test "a node monitored with options is a node operation; a list of nodes is none",
       %{rows: rows} do
    assert rows_of(rows, "asks", Fixture.Watches) == [
             [func(Fixture.Watches, :watch, 1), "monitor"]
           ]
  end
end
