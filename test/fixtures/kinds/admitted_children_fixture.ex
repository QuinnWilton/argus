defmodule Argus.Test.Fixtures.Kinds.AdmittedChildren do
  @moduledoc """
  A request that starts a task under a supervisor with no
  `max_children`, and what stands between the request and the start
  (issue 19): an admission function that compares a counter with its
  limit, on every path or on one; a count of the supervisor's own
  children; a check that counts nothing; a rate limit.
  """

  # A supervisor for each module below: a finding is one for a
  # supervisor and the child started under it.
  defmodule UpstreamTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule UnaskedTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule OneEventTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule CountedTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule SessionTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule RateTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule BatchTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule EachTasks do
    @moduledoc "A supervisor with no `max_children`, for one module below."
    use DynamicSupervisor
    def start_link(o), do: DynamicSupervisor.start_link(__MODULE__, o, name: __MODULE__)
    @impl DynamicSupervisor
    def init(_), do: DynamicSupervisor.init(strategy: :one_for_one)
  end

  defmodule Limiter do
    @moduledoc """
    The admission control: a counter of what runs, compared with a
    limit. `admit/0` answers `:ok` only below the limit.
    """
    @limit 50

    def admit do
      counter = :persistent_term.get(__MODULE__)
      :counters.add(counter, 1, 1)

      if :counters.get(counter, 1) > @limit do
        :counters.sub(counter, 1, 1)
        {:error, :overloaded}
      else
        :ok
      end
    end

    def release, do: :counters.sub(:persistent_term.get(__MODULE__), 1, 1)
  end

  defmodule AdmitsUpstream do
    @moduledoc """
    Quiet: every request asks the limiter first, and starts its child
    only when the limiter answers `:ok`.
    """
    @behaviour Plug

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.{Limiter, UpstreamTasks}

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      case Limiter.admit() do
        :ok ->
          launch(conn.params["job"])
          conn

        {:error, :overloaded} ->
          Map.put(conn, :status, 429)
      end
    end

    defp launch(job) do
      :erlang.yield()
      DynamicSupervisor.start_child(UpstreamTasks, {Task, fn -> run(job) end})
    end

    defp run(job) do
      send(:collector, job)
      Limiter.release()
    end
  end

  defmodule StartsUnasked do
    @moduledoc "Reported: the same request with no limiter asked."
    @behaviour Plug

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.UnaskedTasks

    @impl true
    def init(opts), do: opts

    @impl true
    def call(conn, _opts) do
      launch(conn.params["job"])
      conn
    end

    defp launch(job) do
      :erlang.yield()
      DynamicSupervisor.start_child(UnaskedTasks, {Task, fn -> send(:collector, job) end})
    end
  end

  defmodule AdmitsOneEvent do
    @moduledoc """
    Reported: one event asks the limiter, and another reaches the same
    start without asking.
    """
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.{Limiter, OneEventTasks}

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("run", %{"job" => job}, socket) do
      case Limiter.admit() do
        :ok -> launch(job)
        {:error, :overloaded} -> :busy
      end

      {:noreply, socket}
    end

    def handle_event("force", %{"job" => job}, socket) do
      launch(job)
      {:noreply, socket}
    end

    defp launch(job) do
      :erlang.yield()
      DynamicSupervisor.start_child(OneEventTasks, {Task, fn -> send(:collector, job) end})
    end

    def render(assigns), do: assigns
  end

  defmodule AdmitsOnceForMany do
    @moduledoc """
    Reported: the limiter is asked once, and a task is started for each
    of the jobs the request names. One admission bounds nothing of a
    list the request chooses the length of.
    """
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.{BatchTasks, Limiter}

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("run", %{"jobs" => jobs}, socket) do
      case Limiter.admit() do
        :ok -> Enum.each(jobs, &launch/1)
        {:error, :overloaded} -> :busy
      end

      {:noreply, socket}
    end

    defp launch(job) do
      :erlang.yield()
      DynamicSupervisor.start_child(BatchTasks, {Task, fn -> send(:collector, job) end})
    end

    def render(assigns), do: assigns
  end

  defmodule AdmitsEachOfMany do
    @moduledoc "Quiet: the limiter is asked for each job, under the loop."
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.{EachTasks, Limiter}

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("run", %{"jobs" => jobs}, socket) do
      Enum.each(jobs, &launch/1)
      {:noreply, socket}
    end

    defp launch(job) do
      case Limiter.admit() do
        :ok -> DynamicSupervisor.start_child(EachTasks, {Task, fn -> send(:collector, job) end})
        {:error, :overloaded} -> :busy
      end
    end

    def render(assigns), do: assigns
  end

  defmodule CountsItsChildren do
    @moduledoc "Quiet: the start is under a count of the supervisor's own children."
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.CountedTasks

    @limit 50

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("run", %{"job" => job}, socket) do
      if DynamicSupervisor.count_children(CountedTasks).active >= @limit do
        {:noreply, Map.put(socket, :busy, true)}
      else
        DynamicSupervisor.start_child(CountedTasks, {Task, fn -> send(:collector, job) end})
        {:noreply, socket}
      end
    end

    def render(assigns), do: assigns
  end

  defmodule Session do
    @moduledoc "A check that counts nothing: whether the request may run at all."
    def check(%{"token" => token}) when byte_size(token) == 32, do: :ok
    def check(_params), do: {:error, :unauthorized}
  end

  defmodule AsksWhoNotHowMany do
    @moduledoc """
    Reported: the start is under a check's `:ok`, and the check is of
    the request and of no count.
    """
    @behaviour Phoenix.LiveView

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.{Session, SessionTasks}

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("run", %{"job" => job} = params, socket) do
      case Session.check(params) do
        :ok ->
          DynamicSupervisor.start_child(SessionTasks, {Task, fn -> send(:collector, job) end})

        {:error, :unauthorized} ->
          :refused
      end

      {:noreply, socket}
    end

    def render(assigns), do: assigns
  end

  defmodule RateLimited do
    @moduledoc """
    Reported, and worded as not evaluated: a rate limit bounds how many
    requests arrive in a window, and argus does not read it as a bound
    on what runs at once.
    """
    @behaviour Phoenix.LiveView
    @compile {:no_warn_undefined, Hammer}

    alias Argus.Test.Fixtures.Kinds.AdmittedChildren.RateTasks

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("run", %{"job" => job}, socket) do
      case Hammer.check_rate("run", 60_000, 10) do
        {:allow, _count} ->
          DynamicSupervisor.start_child(RateTasks, {Task, fn -> send(:collector, job) end})

        {:deny, _limit} ->
          :limited
      end

      {:noreply, socket}
    end

    def render(assigns), do: assigns
  end
end
