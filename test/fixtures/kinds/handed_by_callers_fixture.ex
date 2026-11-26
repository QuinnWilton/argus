defmodule Argus.Test.Fixtures.Kinds.HandedByCallers do
  @moduledoc """
  A private helper that makes a call with what it is handed: where
  every caller hands the same term, the call is read with that term,
  as it would be written in the caller. Where the callers differ, or
  one of them is out of view, the helper's parameter is not known.

  A decode's options are what is handed here, a TLS connect's, and
  once a server's callback module.

  The decoding and connecting helpers take only bytes, or only a host
  name in a list, which keeps each a function of its own with a parameter
  to read: one that only forwarded to the call would be read in each
  caller, with that caller's term.
  """

  defmodule OneCaller do
    @moduledoc "Reported as safe: the helper's one caller spells `:safe`."

    def decode(bytes), do: decode_with(bytes, [:safe])

    defp decode_with(bytes, options) when is_binary(bytes),
      do: :erlang.binary_to_term(bytes, options)
  end

  defmodule CallersAgree do
    @moduledoc "Reported as safe: both callers spell `:safe`."

    def decode(bytes), do: decode_with(bytes, [:safe])
    def decode_part(bytes, size), do: decode_with(binary_part(bytes, 0, size), [:safe])

    defp decode_with(bytes, options) when is_binary(bytes),
      do: :erlang.binary_to_term(bytes, options)
  end

  defmodule CallersDiffer do
    @moduledoc "Options not known: one caller spells `:safe` and the other does not."

    def decode(bytes), do: decode_with(bytes, [:safe])
    def decode_trusted(bytes), do: decode_with(bytes, [])

    defp decode_with(bytes, options) when is_binary(bytes),
      do: :erlang.binary_to_term(bytes, options)
  end

  defmodule CallerOutOfView do
    @moduledoc "Options not known: the helper is exported, and anyone may call it."

    def decode(bytes), do: decode_with(bytes, [:safe])

    def decode_with(bytes, options) when is_binary(bytes),
      do: :erlang.binary_to_term(bytes, options)
  end

  defmodule HandedAsAFun do
    @moduledoc "Options not known: the helper is also a fun, and whoever holds it calls it."

    def decode(bytes), do: decode_with(bytes, [:safe])
    def decoder, do: &decode_with/2

    defp decode_with(bytes, options) when is_binary(bytes),
      do: :erlang.binary_to_term(bytes, options)
  end

  defmodule ThroughTwoHelpers do
    @moduledoc "Reported as safe: the options are handed on by a helper between."

    def decode(bytes), do: checked(bytes, [:safe])

    defp checked(bytes, options) when is_binary(bytes), do: decode_with(bytes, options)

    defp decode_with(bytes, options) when is_binary(bytes),
      do: :erlang.binary_to_term(bytes, options)
  end

  defmodule LoopHandsOn do
    @moduledoc """
    Reported as safe: the helper calls itself with the options it was
    handed, which are the ones its one caller spells.
    """

    def decode_all(parts), do: decode_each(parts, [:safe], [])

    defp decode_each([], _options, done), do: Enum.reverse(done)

    defp decode_each([part | rest], options, done),
      do: decode_each(rest, options, [:erlang.binary_to_term(part, options) | done])
  end

  defmodule LoopChanges do
    @moduledoc "Options not known: the helper calls itself with other options."

    def decode_all(parts), do: decode_each(parts, [:safe], [])

    defp decode_each([], _options, done), do: Enum.reverse(done)

    defp decode_each([part | rest], options, done),
      do: decode_each(rest, [], [:erlang.binary_to_term(part, options) | done])
  end

  defmodule StartsThroughHelper do
    @moduledoc """
    Reported: the server is started by a helper handed its module, and
    sends itself a message it has no clause for.
    """

    use GenServer

    def start_link(conf), do: start(__MODULE__, conf)

    defp start(module, conf), do: GenServer.start_link(module, conf)

    @impl true
    def init(conf) do
      send(self(), {:loaded, :defaults})
      {:ok, conf}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule HelperStartsAny do
    @moduledoc """
    Quiet: the helper starts whichever module it is handed, and this
    server's start is not one that can be read.
    """

    use GenServer

    def start_link(conf), do: start(__MODULE__, conf)
    def start_other(module, conf), do: start(module, conf)

    defp start(module, conf), do: GenServer.start_link(module, conf)

    @impl true
    def init(conf) do
      send(self(), {:loaded, :defaults})
      {:ok, conf}
    end

    @impl true
    def handle_info(:tick, state), do: {:noreply, state}
  end

  defmodule ConnectsThroughHelper do
    @moduledoc """
    Reported: the helper's one caller spells TLS options that name no
    verification, and the helper connects with them.
    """

    def connect(host), do: dial(host, 443, active: false)

    defp dial(host, port, options) when is_list(host),
      do: :ssl.connect(host, port, options)
  end

  defmodule ConnectsWithEither do
    @moduledoc """
    Quiet: one caller spells options that verify and the other does
    not, so what the helper connects with is not one list to read.
    """

    def connect(host), do: dial(host, 443, active: false)
    def connect_verified(host), do: dial(host, 443, verify: :verify_peer)

    defp dial(host, port, options) when is_list(host),
      do: :ssl.connect(host, port, options)
  end
end
