defmodule Argus.Test.Fixtures.Kinds.RequestReach do
  @moduledoc """
  A sink a request entry reaches through its calls, entry by entry, each
  beside the same entry with the safe call. Distilled from the corpus's
  findings of these kinds: Sequin's Broadway pipelines
  (`HttpPushSqsPipeline.handle_message/3`, `Sequin.JSON`), Phoenix
  LiveView's and Blockster's LiveViews, and controller actions and Oban
  workers whose helpers build atoms, decode terms and evaluate code.

  A module's sink is two calls from its entry and is handed nothing of
  the request, so the finding is that the entry reaches it, not that the
  request feeds it.
  """

  defmodule Settings do
    @moduledoc "What the sinks are handed: configuration, not the request."
    def name, do: Application.get_env(:argus_fixture, :name)
    def blob, do: Application.get_env(:argus_fixture, :blob)
    def source, do: Application.get_env(:argus_fixture, :source)
  end

  defmodule LiveAtoms do
    @moduledoc "Reported: a LiveView event reaches an atom's creation."
    @behaviour Phoenix.LiveView

    def handle_event(_event, _params, socket), do: {:noreply, refresh(socket)}
    def refresh(socket), do: {socket, intern()}
    def intern, do: String.to_atom(Settings.name())
  end

  defmodule LiveExistingAtoms do
    @moduledoc "Quiet: the same event reaches a conversion that creates no atom."
    @behaviour Phoenix.LiveView

    def handle_event(_event, _params, socket), do: {:noreply, refresh(socket)}
    def refresh(socket), do: {socket, intern()}
    def intern, do: String.to_existing_atom(Settings.name())
  end

  defmodule LiveCode do
    @moduledoc "Reported: a LiveView event reaches an evaluation."
    @behaviour Phoenix.LiveView

    def handle_event(_event, _params, socket), do: {:noreply, refresh(socket)}
    def refresh(socket), do: {socket, evaluate()}
    def evaluate, do: Code.eval_string(Settings.source())
  end

  defmodule LiveCodeUnreached do
    @moduledoc "The same evaluation, which the event does not call: no entry reaches it."
    @behaviour Phoenix.LiveView

    def handle_event(_event, _params, socket), do: {:noreply, socket}
    def refresh(socket), do: {socket, evaluate()}
    def evaluate, do: Code.eval_string(Settings.source())
  end

  defmodule PipelineAtoms do
    @moduledoc "Reported: a Broadway message reaches an atom's creation."
    @behaviour Broadway

    def handle_message(_processor, message, _context), do: record(message)
    def record(message), do: {message, intern()}
    def intern, do: String.to_atom(Settings.name())
  end

  defmodule PipelineExistingAtoms do
    @moduledoc "Quiet: the same pipeline, no new atom."
    @behaviour Broadway

    def handle_message(_processor, message, _context), do: record(message)
    def record(message), do: {message, intern()}
    def intern, do: String.to_existing_atom(Settings.name())
  end

  defmodule PipelineDecodes do
    @moduledoc "Reported: a Broadway message's bytes are decoded with `:safe` alone."
    @behaviour Broadway

    def handle_message(_processor, message, _context) do
      :erlang.binary_to_term(message.data, [:safe])
    end
  end

  defmodule NotAPipeline do
    @moduledoc "The same clause in a module that is no Broadway pipeline: no entry reaches it."
    def handle_message(_processor, message, _context) do
      :erlang.binary_to_term(message.data, [:safe])
    end
  end

  defmodule PlugAtoms do
    @moduledoc "Reported: a Plug's call reaches an atom's creation."
    @behaviour Plug

    def init(opts), do: opts
    def call(conn, _opts), do: tag(conn)
    def tag(conn), do: {conn, intern()}
    def intern, do: String.to_atom(Settings.name())
  end

  defmodule PlugExistingAtoms do
    @moduledoc "Quiet: the same Plug, no new atom."
    @behaviour Plug

    def init(opts), do: opts
    def call(conn, _opts), do: tag(conn)
    def tag(conn), do: {conn, intern()}
    def intern, do: String.to_existing_atom(Settings.name())
  end

  defmodule ControllerAtoms do
    @moduledoc "Reported: a controller action reaches an atom's creation."
    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, _action), do: conn
    def show(conn, _params), do: render(conn)
    def render(conn), do: {conn, intern()}
    def intern, do: String.to_atom(Settings.name())
  end

  defmodule ControllerDecodes do
    @moduledoc "Reported: a controller action reaches a decode without `:safe`."
    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, _action), do: conn
    def show(conn, _params), do: render(conn)
    def render(conn), do: {conn, decode()}
    def decode, do: :erlang.binary_to_term(Settings.blob())
  end

  defmodule ControllerQuiet do
    @moduledoc "Quiet: the same action reaches a conversion that creates no atom."
    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, _action), do: conn
    def show(conn, _params), do: render(conn)
    def render(conn), do: {conn, intern()}
    def intern, do: String.to_existing_atom(Settings.name())
  end

  defmodule WorkerCode do
    @moduledoc "Reported: an Oban job reaches an evaluation."
    @behaviour Oban.Worker

    def perform(job), do: run(job)
    def run(job), do: {job, evaluate()}
    def evaluate, do: Code.eval_string(Settings.source())
  end

  defmodule WorkerCodeUnreached do
    @moduledoc "The same evaluation, which the job does not call: no entry reaches it."
    @behaviour Oban.Worker

    def perform(job), do: {:ok, job}
    def run(job), do: {job, evaluate()}
    def evaluate, do: Code.eval_string(Settings.source())
  end

  defmodule ComponentAtoms do
    @moduledoc "Reported: a LiveComponent event's parameters name an atom."
    @behaviour Phoenix.LiveComponent

    def handle_event("select", params, socket) do
      {:noreply, {socket, String.to_atom(params["tab"])}}
    end
  end

  defmodule ComponentExistingAtoms do
    @moduledoc "Quiet: the same event, no new atom."
    @behaviour Phoenix.LiveComponent

    def handle_event("select", params, socket) do
      {:noreply, {socket, String.to_existing_atom(params["tab"])}}
    end
  end

  defmodule FrameAtoms do
    @moduledoc "Reported: a WebSocket frame's text names an atom."
    @behaviour WebSock

    def handle_in({text, _opts}, state), do: {:ok, {String.to_atom(text), state}}
  end

  defmodule FrameExistingAtoms do
    @moduledoc "Quiet: the same frame, no new atom."
    @behaviour WebSock

    def handle_in({text, _opts}, state), do: {:ok, {String.to_existing_atom(text), state}}
  end

  defmodule NotAWebSock do
    @moduledoc "The same clause in a module that is no WebSock handler: no entry reaches it."
    def handle_in({text, _opts}, state), do: {:ok, {String.to_atom(text), state}}
  end

  defmodule Evaluates do
    @moduledoc "Reported: an exported function evaluates source no request reaches."
    def run, do: Code.eval_string(Settings.source())
  end

  defmodule Parses do
    @moduledoc "Quiet: the same source is parsed and nothing is evaluated."
    def run, do: Code.string_to_quoted(Settings.source())
  end
end
