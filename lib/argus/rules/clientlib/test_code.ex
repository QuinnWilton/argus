defmodule Argus.Rules.Clientlib.TestCode do
  @moduledoc """
  Test-only reachability for choosing finding anchors. Start from tooling's structural
  test-support modules and include functions reached only from them. Calling ExUnit
  alone does not make code test-only.
  Prefer production sites when alternatives exist; never suppress findings with this
  relation because public library APIs may be called only by visible test helpers.
  Requires `Argus.Rules.Clientlib.Imports` and `Argus.Rules.Clientlib.Tooling`.
  """

  use Herbrand.Rules

  relation test_module(mod: module_name), private: true, inline: true

  rule test_module(m), do: tooling(mod: m, basis: "test_support")

  relation test_code(func: func_id), private: true

  rule test_code(f) do
    function_def(func: f, mod: m)
    test_module(m)
  end

  @doc """
  Non-test reachability from functions with no visible caller, including callbacks and
  public entry points. Never traverse test code.
  """
  relation runs_outside_tests(func: func_id), private: true

  rule runs_outside_tests(f) do
    function_def(func: f)
    not test_code(f)
    not call_edge(callee: f)
  end

  rule runs_outside_tests(g) do
    runs_outside_tests(f)
    call_edge(f, g)
    not test_code(g)
  end

  @doc "What test code calls, and what that calls."
  relation reached_from_tests(func: func_id), private: true

  rule reached_from_tests(g) do
    test_code(f)
    call_edge(f, g)
  end

  rule reached_from_tests(g) do
    reached_from_tests(f)
    call_edge(f, g)
  end

  @doc "Test code, and what only test code reaches."
  relation runs_under_test(func: func_id)

  rule runs_under_test(f), do: test_code(f)

  rule runs_under_test(f) do
    reached_from_tests(f)
    not runs_outside_tests(f)
  end
end
