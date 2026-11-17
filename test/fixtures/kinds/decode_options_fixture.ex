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

  defmodule WithoutBehindADelegate do
    @moduledoc """
    Reported once, as a decode without `:safe`, at the delegate: the
    compressed form the same finding covers is not said again at the
    delegate's caller.
    """
    def decode(binary), do: delegate(binary)

    defp delegate(binary), do: :erlang.binary_to_term(binary, [:used])
  end

  defmodule SafeBehindADelegate do
    @moduledoc """
    Reported as a decode with `:safe` at the delegate, and as compressed
    input at its caller: `:safe` bounds no allocation.
    """
    def decode(binary), do: delegate(binary)

    defp delegate(binary), do: :erlang.binary_to_term(binary, [:safe])
  end

  defmodule SafeBehindALabelledDelegate do
    @moduledoc """
    The same behind a delegate that takes the bytes second: which of
    its parameters holds the bytes is the delegate's own business, and
    the compressed input is still its caller's.
    """
    def decode(binary), do: delegate(:cookie, binary)

    defp delegate(_label, binary), do: :erlang.binary_to_term(binary, [:safe])
  end

  defmodule NoDelegate do
    @moduledoc """
    The helper does more than hand its bytes on, so it is no delegate:
    the decode, and the compressed input, are its own.
    """
    def decode(binary), do: checked(binary)

    defp checked(binary) do
      term = :erlang.binary_to_term(binary, [:safe])
      if is_map(term), do: term, else: %{}
    end
  end
end
