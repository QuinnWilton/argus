defmodule Argus.Rules.Clientlib.CommandTables do
  @moduledoc """
  The programs that run what their arguments say and the calls that
  find or build a command, as facts: what the host's check that a
  command is fixed reads (`Argus.Extractor.Commands`,
  `Argus.Extractor.Argv`, `Argus.Extractor.ShellScript`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.
  """

  use Herbrand.Rules, library: true

  @doc """
  A program that runs what its arguments say: a shell or an
  interpreter, a wrapper that runs another program named in its
  arguments (`env cmd`, `sudo cmd`, `xargs cmd`), one that hands a
  command to a remote shell or runs it in a container. A literal
  program not listed runs only itself.
  """
  relation interpreter(program: symbol)

  facts interpreter: [
          {"sh"},
          {"bash"},
          {"zsh"},
          {"dash"},
          {"ksh"},
          {"csh"},
          {"tcsh"},
          {"fish"},
          {"ash"},
          {"mksh"},
          {"yash"},
          {"busybox"},
          {"cmd"},
          {"cmd.exe"},
          {"powershell"},
          {"pwsh"},
          {"python"},
          {"python2"},
          {"python3"},
          {"perl"},
          {"ruby"},
          {"node"},
          {"deno"},
          {"bun"},
          {"erl"},
          {"elixir"},
          {"iex"},
          {"escript"},
          {"mix"},
          {"php"},
          {"lua"},
          {"luajit"},
          {"tclsh"},
          {"wish"},
          {"Rscript"},
          {"julia"},
          {"awk"},
          {"gawk"},
          {"mawk"},
          {"nawk"},
          {"osascript"},
          {"env"},
          {"sudo"},
          {"doas"},
          {"su"},
          {"runuser"},
          {"xargs"},
          {"nohup"},
          {"nice"},
          {"ionice"},
          {"timeout"},
          {"stdbuf"},
          {"time"},
          {"watch"},
          {"flock"},
          {"setsid"},
          {"chroot"},
          {"nsenter"},
          {"unshare"},
          {"strace"},
          {"ltrace"},
          {"ssh"},
          {"docker"},
          {"podman"},
          {"kubectl"},
          {"nerdctl"},
          {"lxc-attach"}
        ]

  @doc """
  A Mix task that runs code its arguments are or name, and so is an
  interpreter as `mix` is: a script or `-e` code, the tasks named, a
  shell command, the test files named, an installer of code that runs
  later. Any other task runs itself, whatever its options say.
  """
  relation mix_code_task(task: symbol)

  facts mix_code_task: [
          {"run"},
          {"do"},
          {"cmd"},
          {"test"},
          {"coveralls"},
          {"archive.install"},
          {"escript.install"},
          {"local.rebar"},
          {"profile.cprof"},
          {"profile.eprof"},
          {"profile.fprof"},
          {"profile.tprof"}
        ]

  @doc """
  A POSIX shell, whose `-c` takes a script and hands the arguments
  after it to the script as its positional parameters.
  """
  relation posix_shell(program: symbol)

  facts posix_shell: [{"sh"}, {"bash"}, {"dash"}, {"zsh"}, {"ksh"}, {"mksh"}, {"ash"}, {"yash"}]

  @doc """
  A shell builtin that runs a string or a command its arguments name,
  defines names later commands resolve through, or changes the
  directory a relative command word resolves in.
  """
  relation shell_builtin(word: symbol)

  facts shell_builtin: [
          {"eval"},
          {"exec"},
          {"."},
          {"source"},
          {"command"},
          {"builtin"},
          {"trap"},
          {"alias"},
          {"unalias"},
          {"export"},
          {"declare"},
          {"typeset"},
          {"local"},
          {"readonly"},
          {"set"},
          {"unset"},
          {"hash"},
          {"enable"},
          {"cd"},
          {"pushd"},
          {"popd"},
          {"shopt"},
          {"mapfile"},
          {"readarray"},
          {"coproc"},
          {"fc"},
          {"getopts"},
          {"let"},
          {"[["}
        ]

  @doc "A call that answers the path of the executable its first argument names."
  relation executable_finder_api(mod: symbol, name: symbol, arity: number)

  facts executable_finder_api: [
          {"System", "find_executable", 1},
          {":os", "find_executable", 1},
          {":os", "find_executable", 2}
        ]

  @doc "A call that appends two lists, which an argument list is built with."
  relation list_append_api(mod: symbol, name: symbol, arity: number)

  facts list_append_api: [{":erlang", "++", 2}, {":lists", "append", 2}]
end
