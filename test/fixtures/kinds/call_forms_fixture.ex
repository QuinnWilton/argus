defmodule Argus.Test.Fixtures.Kinds.CallForms do
  @moduledoc """
  Calls the arguments stage reads by a form no other fixture writes: a
  function of the API tables handed by name to a call that runs it on
  each element, a `gen_statem` timeout tagged `:dirty_timeout`, an event
  manager and a monitor's kind that are handed in, a global name that is
  spelled, a multicall whose timeout is the caller's parameter, a
  `:gen.start/5`, and a fun applied to a list of arguments.
  """

  defmodule OnEach do
    @moduledoc "A table's function of one argument, handed by name to `Enum`."
    @compile {:no_warn_undefined, Plug.Crypto}

    def decode_all(binaries), do: Enum.map(binaries, &Plug.Crypto.non_executable_binary_to_term/1)
    def inflate_all(archives), do: Enum.map(archives, &:zlib.gunzip/1)
    def run_all(sources), do: Enum.map(sources, &Code.eval_string/1)
    def find_all(names), do: Enum.map(names, &:global.whereis_name/1)
    def join_all(nodes), do: Enum.each(nodes, &:net_kernel.connect_node/1)
    def read_all(keys), do: Enum.map(keys, &:mnesia.dirty_read/1)
    def collect(keys), do: Enum.map(keys, &:rpc.yield/1)
  end

  defmodule OnEachNeighbour do
    @moduledoc "Quiet: the same calls with a function no table names."
    def decode_all(binaries), do: Enum.map(binaries, &byte_size/1)
    def find_all(names), do: Enum.map(names, &Process.whereis/1)
    def collect(keys), do: Enum.map(keys, &List.wrap/1)
  end

  defmodule TaggedTimeout do
    @moduledoc "A `gen_statem` call's timeout as `{:dirty_timeout, t}` and `{:clean_timeout, t}`."
    def bounded(machine), do: :gen_statem.call(machine, :status, {:dirty_timeout, 5_000})
    def unbounded(machine), do: :gen_statem.call(machine, :status, {:clean_timeout, :infinity})
    def other_tag(machine, tag), do: :gen_statem.call(machine, :status, {tag, 5_000})
  end

  defmodule HandedIn do
    @moduledoc "An event manager and a monitor's kind the caller is handed."
    def notify(manager, event), do: :gen_event.notify(manager, event)
    def notify_named(event), do: :gen_event.notify(__MODULE__, event)
    def watch(kind, item), do: :erlang.monitor(kind, item)
    def watch_port(port), do: :erlang.monitor(:port, port)
  end

  defmodule GlobalName do
    @moduledoc "A global name spelled at the call, beside one handed in."
    def claim(pid), do: :global.register_name(:call_forms_leader, pid)
    def claim(name, pid), do: :global.register_name(name, pid)
  end

  defmodule TimeoutHandedIn do
    @moduledoc "The timeout form of `:rpc.multicall/4`, its timeout the caller's parameter."
    def flush(table, timeout), do: :rpc.multicall(__MODULE__, :local_flush, [table], timeout)
    def local_flush(table), do: {:flushed, table}
  end

  defmodule StartedByGen do
    @moduledoc "A server started through `:gen.start/5`, which names the behaviour first."
    def start(arg), do: :gen.start(:gen_server, :nolink, __MODULE__, arg, [])
    def init(arg), do: {:ok, arg}
    def handle_call(:ping, _from, state), do: {:reply, :pong, state}
  end

  defmodule StartedByOther do
    @moduledoc "Quiet: `:gen.start/5` for a behaviour that is neither a server nor a state machine."
    def start(arg), do: :gen.start(:gen_event, :nolink, __MODULE__, arg, [])
    def init(arg), do: {:ok, arg}
  end

  defmodule AppliedFun do
    @moduledoc "A fun applied to a list of arguments the caller is handed."
    alias Argus.Test.Fixtures.Kinds.CallForms.AppliedFun.Store

    def by_name(arguments), do: apply(&Store.put/1, arguments)
    def by_closure(arguments), do: apply(&local_put/1, arguments)
    def handed(fun, arguments), do: apply(fun, arguments)

    defp local_put(row), do: :ets.insert(:call_forms_rows, row)

    defmodule Store do
      @moduledoc "The function `by_name/1` applies."
      def put(row), do: :ets.insert(:call_forms_rows, row)
    end
  end
end
