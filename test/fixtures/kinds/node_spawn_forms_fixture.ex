defmodule Argus.Test.Fixtures.Kinds.NodeSpawnForms do
  @moduledoc """
  Spawns that take a node first or options last (`:erlang.spawn_opt/3,5`,
  `:proc_lib.spawn/2,4`, `:proc_lib.spawn_link/2,4`,
  `:proc_lib.spawn_opt/2,3,5`), of a fun the caller is handed or of an
  argument list whose length the code does not show: what runs is not
  known, and the call still starts a process, which a monitor of what
  it answers watches.
  """

  defmodule Monitored do
    @moduledoc "Quiet: each spawn's answer is monitored, so the process's end is seen."

    def opt_fun(node, fun) do
      pid = :erlang.spawn_opt(node, fun, [])
      {pid, Process.monitor(pid)}
    end

    def opt_mfa(node, job, rest) do
      pid = :erlang.spawn_opt(node, __MODULE__, :run, [job | rest], [])
      {pid, Process.monitor(pid)}
    end

    def lib_fun(node, fun) do
      pid = :proc_lib.spawn(node, fun)
      {pid, Process.monitor(pid)}
    end

    def lib_mfa(node, job, rest) do
      pid = :proc_lib.spawn(node, __MODULE__, :run, [job | rest])
      {pid, Process.monitor(pid)}
    end

    def lib_opt_fun(fun) do
      pid = :proc_lib.spawn_opt(fun, [])
      {pid, Process.monitor(pid)}
    end

    def lib_opt_fun_on(node, fun) do
      pid = :proc_lib.spawn_opt(node, fun, [])
      {pid, Process.monitor(pid)}
    end

    def lib_opt_mfa(node, job, rest) do
      pid = :proc_lib.spawn_opt(node, __MODULE__, :run, [job | rest], [])
      {pid, Process.monitor(pid)}
    end

    def run(_job), do: :ok
  end

  defmodule Linked do
    @moduledoc "Quiet: `:proc_lib.spawn_link/2,4` link the caller to what they start."

    def lib_fun(node, fun), do: :proc_lib.spawn_link(node, fun)
    def lib_mfa(node, job, rest), do: :proc_lib.spawn_link(node, __MODULE__, :run, [job | rest])

    def run(_job), do: :ok
  end

  defmodule Unwatched do
    @moduledoc "Reported: the same spawns, with nothing watching what they start."

    def opt_fun(node, fun), do: :erlang.spawn_opt(node, fun, [])
    def opt_mfa(node, job, rest), do: :erlang.spawn_opt(node, __MODULE__, :run, [job | rest], [])
    def lib_fun(node, fun), do: :proc_lib.spawn(node, fun)
    def lib_mfa(node, job, rest), do: :proc_lib.spawn(node, __MODULE__, :run, [job | rest])
    def lib_opt_fun(fun), do: :proc_lib.spawn_opt(fun, [])
    def lib_opt_fun_on(node, fun), do: :proc_lib.spawn_opt(node, fun, [])

    def lib_opt_mfa(node, job, rest),
      do: :proc_lib.spawn_opt(node, __MODULE__, :run, [job | rest], [])

    def run(_job), do: :ok
  end
end
