defmodule Mix.Tasks.Argus.PriorsTaskTest do
  @moduledoc """
  `mix argus.priors`' options: one the command does not have, or an
  argument left over, is refused, since read with it dropped a `clear`
  meant for one generation clears them all.
  """
  use ExUnit.Case, async: true

  alias Mix.Tasks.Argus.Priors

  test "a command's own options are read" do
    assert Priors.options!(["--generation", "g1"], generation: :string) == [generation: "g1"]
    assert Priors.options!(["--key", "a", "--key", "b"], key: :keep) == [key: "a", key: "b"]
    assert Priors.options!([], generation: :string) == []
  end

  test "a mistyped option and a leftover argument are refused" do
    assert_raise Mix.Error, ~r/not understood: --generaton/, fn ->
      Priors.options!(["--generaton", "g1"], generation: :string)
    end

    assert_raise Mix.Error, ~r/not understood: g1/, fn ->
      Priors.options!(["g1"], generation: :string)
    end
  end
end
