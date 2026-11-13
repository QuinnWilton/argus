defmodule Argus.Extractor.Commands do
  @moduledoc """
  Whether a `System.cmd/2,3` call runs a program its arguments cannot
  turn into code: the one verdict of the code-execution table
  (`code_execution_api`, `static_command`) that host code decides.

  It stays host code because it asks what a list holds on every path a
  function shows (`Argus.Extractor.Argv`, an all-paths walk with a cap),
  reads a program's name off a path and a task's off a pattern, and
  reads a shell script (`Argus.Extractor.ShellScript`): none of them a
  join over what a call is handed. `Argus.Extractors.CallVerdicts`
  writes the verdict a function's own body gives as `command_static`;
  `Argus.Extractors.ParamFlow` asks again across the module's local
  helpers and callers.

  A literal command runs only itself: its arguments are argv, never
  parsed by a shell, so caller data in them is not code execution. The
  exception is a literal shell or interpreter, which executes whatever
  its arguments say: that stays a finding unless the arguments are
  literal too, on every path, or `mix` is handed a literal task that
  runs no code. A command `find_executable/1` found for a literal name
  is that program wherever PATH puts it, and is read as the name.
  """

  alias Argus.Extractor.Argv
  alias Argus.Extractor.ShellScript

  import Argus.Extractor.Resolve, only: [call_result_origin: 3, resolve_register: 3]

  # The programs that run what their arguments say: shells and
  # interpreters, and the wrappers that run another program named in
  # their arguments (`env cmd`, `sudo cmd`, `xargs cmd`, `timeout 5 cmd`),
  # hand a command to a remote shell (`ssh host cmd`), or run one in a
  # container (`docker exec c cmd`). A literal program not listed runs
  # only itself; one of these runs its caller's data.
  @interpreters ~w(sh bash zsh dash ksh csh tcsh fish ash busybox cmd cmd.exe powershell pwsh
                   python python2 python3 perl ruby node deno bun erl elixir iex escript mix
                   php lua luajit tclsh wish Rscript julia awk gawk mawk nawk osascript
                   env sudo doas su runuser xargs nohup nice ionice timeout stdbuf time watch
                   flock setsid chroot nsenter unshare strace ltrace
                   ssh docker podman kubectl nerdctl lxc-attach)

  # `mix` runs the task its first argument names, and the rest are that
  # task's argv: `mix credo --config-name name` and `mix hex.info pkg`
  # run credo and hex.info, whatever the options say. The tasks below
  # run code their arguments are or name, and are interpreters as `mix`
  # is: `run` (a script, or `-e` code) and the `profile.*` tasks that run
  # as it does, `do` (the tasks named), `cmd` (a shell command), `test`
  # and ExCoveralls's `coveralls` family (the test files named, loaded
  # and run), and the installers of code that runs later
  # (`archive.install`, `escript.install`, `local.rebar` from a path or
  # URL). An option that points a task at a file it evaluates as
  # configuration (`mix format --dot-formatter`) is left out, as an
  # option that runs a hook is for any other program: the program is
  # still the one the call names.
  @code_tasks ~w(run do cmd test coveralls archive.install escript.install local.rebar
                 profile.cprof profile.eprof profile.fprof profile.tprof)

  @doc """
  Whether the `System.cmd/2,3` call at `ctx` runs a program its
  arguments cannot turn into code: a literal program that is no shell or
  interpreter, one handed arguments that are literal on every path
  `scope` shows (`Argus.Extractor.Argv`), or `mix` handed a list that
  starts, on every path, with a literal task that runs no code its
  arguments name. `key` is the function in `scope` that holds the call.
  A program that is not literal is never fixed.
  """
  @spec fixed_command?(
          Argus.Extractor.Helpers.instr_ctx(),
          Argv.scope(),
          Argv.key()
        ) :: boolean()
  def fixed_command?(ctx, scope, key) do
    case static_command(ctx) do
      {:ok, command} ->
        program = Path.basename(command)

        program not in @interpreters or Argv.literal?(scope, key, ctx.idx, {:x, 1}) or
          (program == "mix" and fixed_tasks?(Argv.heads(scope, key, ctx.idx, {:x, 1})))

      :dynamic ->
        false
    end
  end

  @doc """
  Whether the program `program` (a basename) runs what its arguments
  say: a shell, an interpreter, or a wrapper that runs another program
  its arguments name.
  """
  @spec runs_arguments?(String.t()) :: boolean()
  def runs_arguments?(program), do: program in @interpreters

  # The POSIX shells, whose `-c` takes a script and hands the arguments
  # after it to the script as its positional parameters.
  @shells ~w(sh bash dash zsh ksh mksh ash yash)

  @doc """
  Whether the `System.cmd/2,3` call at `ctx` runs a literal shell with
  `-c` and a literal script, on every path `scope` shows, that hands the
  positional parameters after it to its commands as data
  (`Argus.Extractor.ShellScript`): the rest of the argument list is
  data, whatever it holds. `key` is the function in `scope` that holds
  the call.
  """
  @spec inert_script?(Argus.Extractor.Helpers.instr_ctx(), Argv.scope(), Argv.key()) ::
          boolean()
  def inert_script?(ctx, scope, key) do
    with {:ok, command} <- static_command(ctx),
         true <- Path.basename(command) in @shells,
         {:ok, [_ | _] = prefixes} <- Argv.prefixes(scope, key, ctx.idx, {:x, 1}, 2) do
      Enum.all?(prefixes, fn
        ["-c", script] when is_binary(script) -> ShellScript.inert_positionals?(script)
        _other -> false
      end)
    else
      _ -> false
    end
  end

  defp fixed_tasks?({:ok, [_ | _] = heads}), do: Enum.all?(heads, &fixed_task?/1)
  defp fixed_tasks?(_unknown), do: false

  # A task name as Mix spells one (`hex.info`, `phx.gen.auth`), not an
  # option to `mix` itself, and not a task that runs code.
  defp fixed_task?({:value, task}) when is_binary(task) do
    task =~ ~r/\A[a-z0-9_]+(\.[a-z0-9_]+)*\z/ and task not in @code_tasks and
      not String.starts_with?(task, "coveralls.")
  end

  defp fixed_task?(_head), do: false

  # The finders a program's literal name is read through. `:os.find_executable/2`
  # searches the path it is handed: whatever file of that name sits
  # there runs, so the name says what it is only when the path is a
  # literal too.
  @finders [{System, :find_executable, 1}, {:os, :find_executable, 1}, {:os, :find_executable, 2}]

  defp static_command(ctx) do
    case resolve_register(ctx.instrs, ctx.idx, {:x, 0}) do
      {:ok, c} when is_binary(c) ->
        {:ok, c}

      _ ->
        with {:ok, finder, at} when finder in @finders <-
               call_result_origin(ctx.instrs, ctx.idx, {:x, 0}),
             true <- literal_search_path?(finder, ctx.instrs, at),
             {:ok, name} <- resolve_register(ctx.instrs, at, {:x, 0}),
             name when is_binary(name) <- program_name(name) do
          {:ok, name}
        else
          _ -> :dynamic
        end
    end
  end

  defp literal_search_path?({:os, :find_executable, 2}, instrs, at),
    do:
      match?(
        {:ok, path} when is_list(path) or is_binary(path),
        resolve_register(instrs, at, {:x, 1})
      )

  defp literal_search_path?(_finder, _instrs, _at), do: true

  defp program_name(name) when is_binary(name), do: name

  defp program_name(name) when is_list(name),
    do: if(List.ascii_printable?(name), do: List.to_string(name))

  defp program_name(_name), do: nil
end
