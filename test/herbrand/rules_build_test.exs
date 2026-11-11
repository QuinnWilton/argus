defmodule Herbrand.RulesBuildTest do
  @moduledoc """
  How a build orders `Herbrand.Rules` and the modules that use it.

  A rule module holds its statements as the IR's structs, built by the
  macros of `Herbrand.Rules` as the module compiled. So when a struct of
  the IR changes shape, `Herbrand.Rules` has to be built again before the
  rule modules are, or they are left holding statements of the old shape,
  and nothing builds them again until a forced build.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  # A struct a function names is followed only after the struct is seen
  # to change, a pass later than the rule modules, which follow the IR's
  # file through `Herbrand.Rules`. A compile-time dependency is followed
  # in the same pass, and the rule modules wait for the module they use.
  test "`Herbrand.Rules` depends on the IR as it compiles" do
    graph =
      capture_io(fn ->
        Mix.Task.rerun(
          "xref",
          ~w[graph --label compile --source lib/herbrand/rules.ex --format dot --output -]
        )
      end)

    edges =
      for [_, from, to] <- Regex.scan(~r/^\s*"([^"]+)" -> "([^"]+)"/m, graph), do: {from, to}

    assert {"lib/herbrand/rules.ex", "lib/herbrand/ir.ex"} in edges
  end
end
