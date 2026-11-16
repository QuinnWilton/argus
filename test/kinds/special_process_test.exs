defmodule Argus.Kinds.SpecialProcessTest.Rules do
  @moduledoc "The functions a process runs, as the ETS analysis roots ownership."
  use Herbrand.Rules

  include Argus.Rules.Analyses.Ets

  output process_root
end

defmodule Argus.Kinds.SpecialProcessTest do
  @moduledoc """
  A special process's `system_*` callbacks run in the process its
  module starts: they are roots of that process, beside its entry.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.SpecialProcess, as: Fixture

  setup_all do
    %{rows: rows(nested(Fixture), __MODULE__.Rules)}
  end

  test "the callbacks of a module that starts its own process are that process's roots",
       %{rows: rows} do
    module = Fixture.Looping
    process = {:server, inspect(module)}

    roots =
      for [root, ^process, _module, "server"] <- rows_of(rows, "process_root", module), do: root

    assert Enum.sort(roots) == [
             func(module, :init, 2),
             func(module, :system_continue, 3),
             func(module, :system_get_state, 1),
             func(module, :system_terminate, 4)
           ]
  end

  test "functions of those names in a module that starts nothing are no process's",
       %{rows: rows} do
    assert rows_of(rows, "process_root", Fixture.NamedAlike) == []
  end
end
