defmodule Argus.Test.Scenarios.Structure do
  @moduledoc """
  Scenario classes of the structure analysis: a supervisor listed as a
  worker by its parent's child spec, or by its own, a consumer
  supervisor whose template is restarted when it finishes, one name
  two modules register, and a name registered with `:global` and no
  way to settle a conflict.
  """

  @behaviour Argus.Test.Scenarios.Class

  alias Argus.Test.Scenarios

  @classes [
    :supervisor_as_worker,
    :own_spec_typeless,
    :consumer_permanent,
    :name_twice,
    :global_unresolved
  ]

  @doc "The classes this module holds."
  @spec classes() :: [atom()]
  def classes, do: @classes

  @registrations [:genserver_name, :process_register, :gen_server_local, :agent_name]

  @doc "The shape knobs of `class` and the values each takes, plainest first."
  @spec shapes(atom()) :: keyword([term()])
  def shapes(:supervisor_as_worker) do
    [
      # The spec: a map that says `type: :worker`, or one that says no
      # type, which is a worker's.
      spec: [:worker, :typeless],
      child: [:supervisor, :dynamic_supervisor],
      # The children listed by the parent's `init/1`, or handed to
      # `Supervisor.start_link/2` by a plain function.
      parent: [:init, :start_link],
      # The repair: the type said, the shorthand, which lets the
      # child's own spec say it, or a child that is a worker.
      repair: [:typed, :shorthand, :is_worker]
    ]
  end

  def shapes(:own_spec_typeless) do
    [
      # Who takes the child's own spec: a shorthand in a supervisor's
      # list, the bare module there, or a `start_child` of one.
      started: [:tuple, :module, :dynamic],
      child: [:supervisor, :dynamic_supervisor],
      # The repair: the type said, the spec `use` generates, or a spec
      # that is typeless only where it starts nothing.
      repair: [:typed, :generated, :switchable]
    ]
  end

  def shapes(:consumer_permanent) do
    [
      # The template: a map that says `:permanent`, a map that says no
      # restart, or the shorthand of a module that says none.
      template: [:permanent, :unsaid, :shorthand],
      repair: [:temporary, :transient]
    ]
  end

  def shapes(:name_twice) do
    [first: @registrations, second: @registrations, repair: [:other_name]]
  end

  def shapes(:global_unresolved) do
    [
      # The registration: `:global.register_name/2`, or a start under
      # a `{:global, name}`, which registers the same way.
      form: [:register_name, :start_name],
      # Spelled in place, or in a helper: one whose body is the options
      # alone, or one that does work of its own (the registration's
      # helper answers `:ok` after it, so it is that under either).
      where: [:inline, :helper, :helper_works],
      # The repair: a resolver named, or a local name.
      repair: [:resolver, :local]
    ]
  end

  @doc "What the planted module of a scenario must be reported as."
  @spec expectation(Scenarios.knobs()) :: Scenarios.expectation()
  def expectation(%{class: :supervisor_as_worker}) do
    %{
      analysis: :structure,
      kind: "supervisor_registered_as_worker",
      family: "supervisor_registered_as_worker",
      # Reported of the child's module, at no function.
      function: :any
    }
  end

  def expectation(%{class: :own_spec_typeless}) do
    %{
      analysis: :structure,
      kind: "own_spec_registered_as_worker",
      family: "own_spec_registered_as_worker",
      function: :any
    }
  end

  def expectation(%{class: :consumer_permanent}) do
    %{
      analysis: :structure,
      kind: "consumer_supervisor_permanent_child",
      family: "consumer_supervisor_permanent_child",
      function: :any
    }
  end

  def expectation(%{class: :name_twice}) do
    %{
      analysis: :structure,
      kind: "duplicate_process_name",
      family: "duplicate_process_name",
      function: :any
    }
  end

  def expectation(%{class: :global_unresolved}) do
    %{
      analysis: :structure,
      kind: "global_register_risk",
      family: "global_register_risk",
      function: :any
    }
  end

  @doc "The body of a scenario's module, planted or repaired."
  @spec body(Scenarios.knobs(), boolean(), String.t()) :: String.t()
  def body(%{class: :supervisor_as_worker} = k, planted?, _tag) do
    worker? = not planted? and k.repair == :is_worker

    inner =
      cond do
        worker? ->
          """
            defmodule Inner do
              @moduledoc false
              use GenServer
              def start_link(arg), do: GenServer.start_link(__MODULE__, arg)
              def init(arg), do: {:ok, arg}
            end
          """

        k.child == :supervisor ->
          """
            defmodule Inner do
              @moduledoc false
              use Supervisor
              def start_link(arg), do: Supervisor.start_link(__MODULE__, arg)
              def init(_arg), do: Supervisor.init([], strategy: :one_for_one)
            end
          """

        k.child == :dynamic_supervisor ->
          """
            defmodule Inner do
              @moduledoc false
              use DynamicSupervisor
              def start_link(arg), do: DynamicSupervisor.start_link(__MODULE__, arg)
              def init(_arg), do: DynamicSupervisor.init(strategy: :one_for_one)
            end
          """
      end

    spec =
      cond do
        not planted? and k.repair == :typed ->
          "%{id: :inner, start: {Inner, :start_link, [[]]}, type: :supervisor}"

        not planted? and k.repair == :shorthand ->
          "{Inner, []}"

        k.spec == :worker ->
          "%{id: :inner, start: {Inner, :start_link, [[]]}, type: :worker}"

        k.spec == :typeless ->
          "%{id: :inner, start: {Inner, :start_link, [[]]}}"
      end

    parent =
      case k.parent do
        :init ->
          """
            use Supervisor
            def start_link(arg), do: Supervisor.start_link(__MODULE__, arg)

            def init(_arg) do
          #{Scenarios.pre(k)}    Supervisor.init([#{spec}], strategy: :one_for_one)
            end
          """

        :start_link ->
          """
            def start_link(_arg) do
          #{Scenarios.pre(k)}    Supervisor.start_link([#{spec}], strategy: :one_for_one)
            end
          """
      end

    inner <> parent
  end

  def body(%{class: :own_spec_typeless} = k, planted?, tag) do
    {behaviour, start, init} =
      case k.child do
        :supervisor ->
          {"Supervisor", "Supervisor.start_link(__MODULE__, arg)",
           "Supervisor.init([], strategy: :one_for_one)"}

        :dynamic_supervisor ->
          {"DynamicSupervisor", "DynamicSupervisor.start_link(__MODULE__, arg)",
           "DynamicSupervisor.init(strategy: :one_for_one)"}
      end

    typeless = "%{id: __MODULE__, start: {__MODULE__, :start_link, [arg]}}"
    typed = "%{id: __MODULE__, start: {__MODULE__, :start_link, [arg]}, type: :supervisor}"

    spec =
      cond do
        planted? ->
          "      def child_spec(arg), do: #{typeless}\n"

        k.repair == :typed ->
          "      def child_spec(arg), do: #{typed}\n"

        k.repair == :generated ->
          ""

        k.repair == :switchable ->
          """
                def child_spec(arg) do
                  if Keyword.get(arg, :enabled, true) do
                    #{typed}
                  else
                    %{id: __MODULE__, start: {Function, :identity, [:ignore]}}
                  end
                end
          """
      end

    inner = """
      defmodule Inner do
        @moduledoc false
        use #{behaviour}
    #{spec}    def start_link(arg), do: #{start}
        def init(_arg), do: #{init}
      end
    """

    parent =
      case k.started do
        :dynamic ->
          """
            def add(arg) do
          #{Scenarios.pre(k)}    DynamicSupervisor.start_child(:pool_#{String.downcase(tag)}, {Inner, arg})
            end
          """

        listed ->
          child = if listed == :tuple, do: "{Inner, arg}", else: "Inner"

          """
            use Supervisor
            def start_link(arg), do: Supervisor.start_link(__MODULE__, arg)

            def init(arg) do
          #{Scenarios.pre(k)}    Supervisor.init([#{child}, {Task, fn -> arg end}], strategy: :one_for_one)
            end
          """
      end

    inner <> parent
  end

  def body(%{class: :consumer_permanent} = k, planted?, _tag) do
    restart = if planted?, do: nil, else: k.repair

    said =
      case {k.template, restart} do
        {:shorthand, nil} -> ""
        {:shorthand, restart} -> ", restart: :#{restart}"
        _map -> ""
      end

    template =
      case {k.template, restart} do
        {:shorthand, _} ->
          "{Worker, []}"

        {:permanent, nil} ->
          "%{id: Worker, start: {Worker, :start_link, []}, restart: :permanent}"

        {:unsaid, nil} ->
          "%{id: Worker, start: {Worker, :start_link, []}}"

        {_map, restart} ->
          "%{id: Worker, start: {Worker, :start_link, []}, restart: :#{restart}}"
      end

    """
      defmodule Worker do
        @moduledoc false
        use GenServer#{said}
        def start_link(event), do: GenServer.start_link(__MODULE__, event)
        def init(event), do: {:ok, event}
      end

      @compile {:no_warn_undefined, ConsumerSupervisor}
      @behaviour ConsumerSupervisor
      def start_link(arg), do: ConsumerSupervisor.start_link(__MODULE__, arg)

      def init(_arg) do
    #{Scenarios.pre(k)}    ConsumerSupervisor.init([#{template}], strategy: :one_for_one)
      end
    """
  end

  def body(%{class: :name_twice} = k, planted?, tag) do
    name = ":shared_#{String.downcase(tag)}"
    other = if planted?, do: name, else: ":other_#{String.downcase(tag)}"

    server("First", k.first, name, Scenarios.pre(k)) <> server("Second", k.second, other, "")
  end

  def body(%{class: :global_unresolved} = k, planted?, tag) do
    name = ":leader_#{String.downcase(tag)}"
    local? = not planted? and k.repair == :local
    resolved? = not planted? and k.repair == :resolver

    case k.form do
      :register_name ->
        register =
          cond do
            local? ->
              "true = Process.register(self(), #{name})"

            resolved? ->
              ":yes = :global.register_name(#{name}, self(), &:global.notify_all_name/3)"

            true ->
              ":yes = :global.register_name(#{name}, self())"
          end

        {init, helper} =
          case k.where do
            :inline ->
              {"  def init(arg) do\n#{Scenarios.pre(k)}    #{register}\n    {:ok, arg}\n  end\n",
               ""}

            _helper ->
              {"  def init(arg) do\n#{Scenarios.pre(k)}    claim()\n    {:ok, arg}\n  end\n",
               "  defp claim do\n    #{register}\n    :ok\n  end\n"}
          end

        "  use GenServer\n  def start_link(arg), do: GenServer.start_link(__MODULE__, arg)\n" <>
          init <> helper

      :start_name ->
        # A start has no resolver to name: its repair is a local name.
        registered = if planted?, do: "{:global, #{name}}", else: name

        {start, helper} =
          case k.where do
            :inline ->
              {"GenServer.start_link(__MODULE__, arg, name: #{registered})", ""}

            shape ->
              {"GenServer.start_link(__MODULE__, arg, options())",
               Scenarios.helper(shape, "options", "[name: #{registered}]")}
          end

        "  use GenServer\n  def start_link(arg) do\n#{Scenarios.pre(k)}    #{start}\n  end\n" <>
          "  def init(arg), do: {:ok, arg}\n" <> helper
    end
  end

  # A server of its own module that registers `name` as `form` says.
  defp server(module, form, name, pre) do
    {start, init} =
      case form do
        :genserver_name ->
          {"GenServer.start_link(__MODULE__, arg, name: #{name})", "{:ok, arg}"}

        :gen_server_local ->
          {":gen_server.start_link({:local, #{name}}, __MODULE__, arg, [])", "{:ok, arg}"}

        :process_register ->
          {"GenServer.start_link(__MODULE__, arg)",
           "true = Process.register(self(), #{name})\n      {:ok, arg}"}

        :agent_name ->
          {"Agent.start_link(fn -> arg end, name: #{name})", "{:ok, arg}"}
      end

    """
      defmodule #{module} do
        @moduledoc false
        use GenServer

        def start_link(arg) do
    #{pre}      #{start}
        end

        def init(arg) do
          #{init}
        end
      end
    """
  end
end
