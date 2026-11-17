defmodule Argus.Test.Fixtures.Kinds.MapKeyParts do
  @moduledoc """
  A put into a map handed in, under a key that is a tuple: every part
  spelled, or one part a value nobody knows.

  A put under a spelled key writes over what the map held under it. A
  key with an unknown part is no one field: `{:worker, a}` and
  `{:worker, b}` spell alike and are two entries, so a put under one
  keeps what was put under the other.
  """

  defmodule SpelledKey do
    @moduledoc "The put overwrites the entry: every part of its key is spelled."

    def put(workers, pid), do: Map.put(workers, {:worker, :first}, pid)
  end

  defmodule PartlyKnownKey do
    @moduledoc "The put overwrites nothing known: its key holds a part nobody knows."

    def put(workers, id, pid), do: Map.put(workers, {:worker, id}, pid)
  end
end
