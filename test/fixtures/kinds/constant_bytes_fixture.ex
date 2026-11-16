defmodule Argus.Test.Fixtures.Kinds.ConstantBytes do
  @moduledoc """
  A decoder the program hands only its own literal: it decodes no
  input. Where the bytes it decodes are what a function it reads from
  the configuration made of that literal, they are whatever that
  function answers.
  """

  defmodule Literal do
    @moduledoc "Quiet: the literal itself is decoded."
    @default :erlang.term_to_binary(%{mode: :default})

    def default, do: decode(@default)

    defp decode(bytes), do: :erlang.binary_to_term(bytes)
  end

  defmodule ThroughConfiguredFun do
    @moduledoc "Reported: a configured function is called on the literal, and its answer decoded."
    @default :erlang.term_to_binary(%{mode: :default})

    def default, do: decode(@default)

    defp decode(bytes) do
      unwrap = Application.get_env(:argus_fixture, :unwrap)
      :erlang.binary_to_term(unwrap.(bytes))
    end
  end
end
