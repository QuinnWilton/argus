defmodule Argus.Kinds.NodeSpawnFormsTest.Rules do
  @moduledoc "The starts of a process the host reads, by the function making each."
  use Herbrand.Rules

  include Argus.Rules.Layer2

  relation starts(func: func_id, kind: symbol)
  output starts

  rule starts(f, k), do: process_start(func: f, kind: k)
end

defmodule Argus.Kinds.NodeSpawnFormsTest do
  @moduledoc """
  A spawn that takes a node first or options last starts a process
  where what it runs is not known: a fun handed in, an argument list
  of no known length. A monitor of what the spawn answers watches that
  process, and a spawn nothing watches is an orphan.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.NodeSpawnForms, as: Fixture

  @functions [
    opt_fun: 2,
    opt_mfa: 3,
    lib_fun: 2,
    lib_mfa: 3,
    lib_opt_fun: 1,
    lib_opt_fun_on: 2,
    lib_opt_mfa: 3
  ]

  setup_all do
    modules = nested(Fixture)
    %{found: found(modules, :failure), rows: rows(modules, __MODULE__.Rules)}
  end

  test "a monitored spawn of each form is watched", %{found: found} do
    refute_reports(found, Fixture.Monitored, "orphan_process")
  end

  for {name, arity} <- @functions do
    test "#{name}/#{arity} with nothing watching it is an orphan", %{found: found} do
      assert_reports(
        found,
        Fixture.Unwatched,
        {unquote(name), unquote(arity)},
        "orphan_process/spawn"
      )
    end
  end

  test ":proc_lib.spawn_link/2,4 start a process, and link it", %{found: found, rows: rows} do
    assert Enum.sort(rows_of(rows, "starts", Fixture.Linked)) == [
             [func(Fixture.Linked, :lib_fun, 2), "spawn"],
             [func(Fixture.Linked, :lib_mfa, 3), "spawn"]
           ]

    refute_reports(found, Fixture.Linked)
  end
end
