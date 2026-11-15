defmodule Argus.Test.Fixtures.Kinds.StaticRenderHooks do
  @moduledoc """
  Callbacks that run on the static render as well as the connected one,
  other than a LiveView's own `mount/3`: an `on_mount/4` hook and a
  LiveComponent's `mount/1`. Distilled from aprs.me's locale and
  authentication hooks and from Ash Admin's components.

  Each subscribes the process that runs it, which on the static render
  is the HTTP connection's.
  """

  defmodule Hook do
    @moduledoc "Reported: an on_mount/4 hook subscribes with no connected?/1 test."
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def on_mount(:default, _params, _session, socket) do
      Phoenix.PubSub.subscribe(:fixture_pubsub, "locale")
      {:cont, socket}
    end
  end

  defmodule ConnectedHook do
    @moduledoc "Quiet: the same hook subscribes once connected."
    @compile {:no_warn_undefined, [Phoenix.PubSub, {Phoenix.LiveView, :connected?, 1}]}

    def on_mount(:default, _params, _session, socket) do
      if Phoenix.LiveView.connected?(socket) do
        Phoenix.PubSub.subscribe(:fixture_pubsub, "locale")
      end

      {:cont, socket}
    end
  end

  defmodule NotAHook do
    @moduledoc "Quiet: the same function under a name no LiveView runs."
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def on_event(:default, _params, _session, socket) do
      Phoenix.PubSub.subscribe(:fixture_pubsub, "locale")
      {:cont, socket}
    end
  end

  defmodule Component do
    @moduledoc "Reported: a LiveComponent's mount/1 subscribes."
    @behaviour Phoenix.LiveComponent
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def mount(socket) do
      Phoenix.PubSub.subscribe(:fixture_pubsub, "rows")
      {:ok, socket}
    end
  end

  defmodule NotAComponent do
    @moduledoc "Quiet: the same mount/1 in a module that is no component."
    @compile {:no_warn_undefined, [Phoenix.PubSub]}

    def mount(socket) do
      Phoenix.PubSub.subscribe(:fixture_pubsub, "rows")
      {:ok, socket}
    end
  end
end
