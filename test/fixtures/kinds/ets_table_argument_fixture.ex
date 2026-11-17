defmodule Argus.Test.Fixtures.Kinds.EtsTableArgument do
  @moduledoc """
  Calls of `:ets` by where they name their table: first, as most do;
  third, as a fold does (`foldl(Fun, Acc, Table)`); and nowhere, as a
  call that runs a match specification over a list does.
  """

  defmodule LooksUp do
    @moduledoc "An operation on `:folded`: a lookup names its table first."

    def read(key), do: :ets.lookup(:folded, key)
  end

  defmodule Folds do
    @moduledoc "An operation on `:folded`: a fold names its table third."

    def sum, do: :ets.foldl(fn {_key, value}, acc -> acc + value end, 0, :folded)
  end

  defmodule RunsMatchSpec do
    @moduledoc "No operation on a table: the call takes a list and a compiled specification."

    def run(rows, spec), do: :ets.match_spec_run(rows, spec)
  end
end
