defmodule Argus.Test.Fixtures.Kinds.RoutedSink do
  @moduledoc """
  Controller actions that hold a sink themselves, behind a route and
  behind none: an atom made of a parameter, and a parameter evaluated
  as code.

  A finding at a sink names the route it sits behind. The action that
  holds the sink is the route's endpoint, as much as one that calls a
  helper holding it, and a code sink has a route as any other has.
  """

  defmodule Router do
    @moduledoc "What `Phoenix.Router` compiles `__routes__/0` to, for the two routed controllers."

    def __routes__ do
      [
        %{
          path: "/atoms",
          verb: :post,
          plug: Argus.Test.Fixtures.Kinds.RoutedSink.AtomInAction,
          plug_opts: :create
        },
        %{
          path: "/things",
          verb: :get,
          plug: Argus.Test.Fixtures.Kinds.RoutedSink.AtomInOneAction,
          plug_opts: :index
        },
        %{
          path: "/things/:id",
          verb: :get,
          plug: Argus.Test.Fixtures.Kinds.RoutedSink.AtomInOneAction,
          plug_opts: :show
        },
        %{
          path: "/run",
          verb: :post,
          plug: Argus.Test.Fixtures.Kinds.RoutedSink.CodeInAction,
          plug_opts: :create
        },
        %{
          path: "/reports",
          verb: :get,
          plug: Argus.Test.Fixtures.Kinds.RoutedSink.AtomInControllerPlug,
          plug_opts: :index
        },
        %{
          path: "/reports/:id",
          verb: :get,
          plug: Argus.Test.Fixtures.Kinds.RoutedSink.AtomInControllerPlug,
          plug_opts: :show
        }
      ]
    end
  end

  defmodule AtomInAction do
    @moduledoc "Reported with its route: the action makes an atom of a parameter."

    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def create(conn, %{"kind" => kind}), do: {conn, String.to_atom(kind)}
  end

  defmodule AtomInOneAction do
    @moduledoc """
    Reported with the route of the action that makes the atom, and not
    with the route to the controller's other action.
    """

    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def index(conn, %{"sort" => sort}), do: {conn, String.to_atom(sort)}
    def show(conn, %{"id" => id}), do: {conn, id}
  end

  defmodule CodeInAction do
    @moduledoc "Reported with its route: the action evaluates a parameter."

    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def create(conn, %{"expr" => expr}), do: {conn, Code.eval_string(expr)}
  end

  defmodule AtomBehindNoRoute do
    @moduledoc "Reported with no route: the router names no path to this controller."

    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)
    def phoenix_controller_pipeline(conn, opts), do: action(conn, opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def create(conn, %{"kind" => kind}), do: {conn, String.to_atom(kind)}
  end

  defmodule AtomInControllerPlug do
    @moduledoc """
    Reported with both routes to the controller: the atom is made by a
    plug of the controller's own, which its pipeline runs before every
    action, so each route reaches it whichever action it names.
    """

    @behaviour Plug

    def init(opts), do: opts
    def call(conn, opts), do: phoenix_controller_pipeline(conn, opts)

    def phoenix_controller_pipeline(conn, opts),
      do: conn |> put_format(conn.params) |> action(opts)

    def action(%{private: %{phoenix_action: name}} = conn, _opts),
      do: apply(__MODULE__, name, [conn, conn.params])

    def index(conn, _params), do: conn
    def show(conn, %{"id" => id}), do: {conn, id}

    defp put_format(conn, %{"format" => format}),
      do: Map.put(conn, :format, String.to_atom(format))
  end
end
