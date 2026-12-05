defmodule Argus.Starts do
  @moduledoc false

  # What host code asks of the tables of calls that start a process
  # (`Argus.Rules.Clientlib.StartTables`, and `start_api` of
  # `Argus.Rules.Clientlib.ApiTables`): each function answers the view of
  # the facts one walk reads.
  #
  # The views are computed from the tables' facts when argus is compiled,
  # so a walk that follows a start and a rule that joins one read one
  # list of calls.

  alias Argus.Tables

  tables = Tables.rows(Argus.Rules.Clientlib.StartTables)

  callbacks =
    Map.new(
      Tables.rows(Argus.Rules.Clientlib.ApiTables)["start_api"],
      &{Tables.call(&1), Enum.at(&1, 4)}
    )

  names =
    Map.new(tables["start_name_api"], fn [_m, _n, _a, form, arg] = row ->
      {Tables.call(row), {String.to_atom(form), arg}}
    end)

  @typedoc "Where a start's name sits: a `name:` option of a list, or a name tuple."
  @type name_position :: {:opts | :tuple, non_neg_integer()} | nil

  @typedoc "What a spawn runs: a closure, or a module, function and arguments from a position on."
  @type runs :: {:fun | :mfa, non_neg_integer()}

  @doc """
  The starts of a behaviour that answer `result` (`start_result_api`):
  the argument holding the callback module (`start_api`) and where the
  name is (`start_name_api`).
  """
  @spec server_starts(:ok | :monitor_ok) :: %{mfa() => {non_neg_integer(), name_position()}}
  for result <- ["ok", "monitor_ok"] do
    def server_starts(unquote(String.to_atom(result))) do
      unquote(
        Macro.escape(
          for [_m, _n, _a, ^result] = row <- tables["start_result_api"], into: %{} do
            call = Tables.call(row)
            {call, {Map.fetch!(callbacks, call), names[call]}}
          end
        )
      )
    end
  end

  @doc "The starts through a supervisor that answer the child's pid (`child_start_api`)."
  @spec child_starts() :: [mfa()]
  def child_starts, do: unquote(Macro.escape(Enum.map(tables["child_start_api"], &Tables.call/1)))

  @doc """
  The calls that start a process to run a function (`spawn_api`'s rows
  of kind `spawn`): what the call answers around the pid, and what
  runs.
  """
  @spec spawns() :: %{mfa() => {:pid | :ok | :task | :none, runs()}}
  def spawns do
    unquote(
      Macro.escape(
        for [_m, _n, _a, "spawn", result, runs, arg] = row <- tables["spawn_api"], into: %{} do
          {Tables.call(row), {String.to_atom(result), {String.to_atom(runs), arg}}}
        end
      )
    )
  end

  @doc """
  The starts of an Agent (`spawn_api`'s rows of kind `agent`): what
  runs, and where the name is (`start_name_api`).
  """
  @spec agent_starts() :: %{mfa() => {runs(), name_position()}}
  def agent_starts do
    unquote(
      Macro.escape(
        for [_m, _n, _a, "agent", _result, runs, arg] = row <- tables["spawn_api"], into: %{} do
          call = Tables.call(row)
          {call, {{String.to_atom(runs), arg}, names[call]}}
        end
      )
    )
  end

  @doc """
  The calls whose `{:ok, _} | {:error, _}` answer is to be checked
  (`checked_result_api`), of one `fate`: `:ignored` for the calls
  reported where the result is dropped in place, `:lost` for the calls
  reported only where it is lost every way it goes on.
  """
  @spec checked_results(:ignored | :lost) :: [mfa()]
  for fate <- ["ignored", "lost"] do
    def checked_results(unquote(String.to_atom(fate))) do
      unquote(
        Macro.escape(
          for [_m, _n, _a, ^fate] = row <- tables["checked_result_api"], do: Tables.call(row)
        )
      )
    end
  end

  @doc """
  The modules of process and OTP APIs (`process_api_module`) every function
  of which counts.
  """
  @spec process_modules() :: [module()]
  def process_modules do
    unquote(for [mod, "all", _raises] <- tables["process_api_module"], do: Tables.module(mod))
  end

  @doc """
  The modules of `process_api_module` a failing call into which raises
  `class`.
  """
  @spec raising_modules(:exit | :error) :: [module()]
  for class <- ["exit", "error"] do
    def raising_modules(unquote(String.to_atom(class))) do
      unquote(for [mod, _scope, ^class] <- tables["process_api_module"], do: Tables.module(mod))
    end
  end

  @doc "The BIFs of `:erlang` that are process APIs (`process_bif`)."
  @spec process_bifs() :: [atom()]
  def process_bifs, do: unquote(for [name] <- tables["process_bif"], do: String.to_atom(name))

  @doc "The function names that start a process in any module (`start_function_name`)."
  @spec start_function_names() :: [atom()]
  def start_function_names,
    do: unquote(for [name] <- tables["start_function_name"], do: String.to_atom(name))

  @doc """
  The behaviour modules whose start names the child's own module among
  its arguments, as a child spec of `form` is read
  (`starting_behaviour`).
  """
  @spec starting_behaviours(:tuple | :map) :: [module()]
  for form <- ["tuple", "map"] do
    def starting_behaviours(unquote(String.to_atom(form))) do
      unquote(for [mod, ^form] <- tables["starting_behaviour"], do: Tables.module(mod))
    end
  end

  @doc """
  The functions of `Task.Supervisor` that start a task under it
  (`task_supervisor_operation` of
  `Argus.Rules.Clientlib.RunsElsewhere`).
  """
  @spec task_supervisor_starts() :: [atom()]
  def task_supervisor_starts do
    unquote(
      for [operation, _how] <-
            Tables.rows(Argus.Rules.Clientlib.RunsElsewhere)["task_supervisor_operation"],
          do: String.to_atom(operation)
    )
  end
end
