defmodule Argus.Test.Fixtures.Kinds.ForwardsFirst do
  @moduledoc """
  A function that hands its first argument on to another, from a clause
  that takes a literal there. Where the literal is an atom, the callee
  is entered with that atom, and only its clause for it runs. Where it
  is a binary or `nil`, nothing is said of the clause. A state
  machine's event function hands on its event's type.
  """

  defmodule ByAtom do
    @moduledoc "The clause takes `:status`: `deliver/2` is entered with it."
    def route(:status = topic, payload), do: deliver(topic, payload)
    def route(_topic, _payload), do: :ignored

    def deliver(:status, payload), do: {:status, payload}
    def deliver(:reset, payload), do: {:reset, payload}
  end

  defmodule ByBinary do
    @moduledoc "The clause takes a binary: no atom says which clause of `deliver/2` runs."
    def route("status" = topic, payload), do: deliver(topic, payload)
    def route(_topic, _payload), do: :ignored

    def deliver("status", payload), do: {:status, payload}
    def deliver("reset", payload), do: {:reset, payload}
  end

  defmodule ByNil do
    @moduledoc "The clause takes `nil`, which names no clause either."
    def route(nil = topic, payload), do: deliver(topic, payload)
    def route(_topic, _payload), do: :ignored

    def deliver(nil, payload), do: {:none, payload}
    def deliver(:reset, payload), do: {:reset, payload}
  end

  defmodule ByEventType do
    @moduledoc """
    A state machine's event function: the clause for an `:info` of
    `:tick` hands the event's type on, and the callee is entered with
    the type, not with the clause's own tag.
    """
    @behaviour :gen_statem

    @impl true
    def callback_mode, do: :handle_event_function

    @impl true
    def init(arg), do: {:ok, :idle, arg}

    @impl true
    def handle_event(:info = type, :tick, state, data), do: on_event(type, :tick, state, data)
    def handle_event(_type, _content, _state, data), do: {:keep_state, data}

    def on_event(:info, :tick, _state, data), do: {:keep_state, data}
    def on_event(:cast, _content, _state, data), do: {:keep_state, data}
  end
end
