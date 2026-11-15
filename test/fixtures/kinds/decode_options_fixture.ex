defmodule Argus.Test.Fixtures.Kinds.DecodeOptions do
  @moduledoc """
  `binary_to_term/2` whose options the call does not spell. Distilled
  from Ash's `non_executable_binary_to_term/2`, which hands its caller's
  options on: whether the decode refuses new atoms and funs is the
  caller's to say, and nothing at the call says it.
  """

  defmodule OptionsHandedIn do
    @moduledoc "Reported as a decode whose options are not known."
    def decode(binary, opts), do: :erlang.binary_to_term(binary, opts)
  end

  defmodule OptionsSpelledSafe do
    @moduledoc "Reported as a decode with `:safe`, which the list spells."
    def decode(binary), do: :erlang.binary_to_term(binary, [:safe])
  end

  defmodule OptionsSpelledWithout do
    @moduledoc "Reported as a decode without `:safe`: the list is spelled, and holds none."
    def decode(binary), do: :erlang.binary_to_term(binary, [:used])
  end
end
