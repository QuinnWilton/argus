defmodule Argus.ProcessTable do
  @moduledoc """
  What host code asks of the tables of calls that act on a process or
  a registered name (`Argus.Rules.Clientlib.ProcessTables`, and the
  signal tables of `Argus.Rules.Clientlib.ApiTables`): each function
  answers the view of the facts one walk reads.

  The views are computed from the tables' facts when argus is
  compiled.
  """

  alias Argus.Tables

  tables = Tables.rows(Argus.Rules.Clientlib.ProcessTables)
  apis = Tables.rows(Argus.Rules.Clientlib.ApiTables)
  calls = fn relation -> Enum.map(tables[relation], &Tables.call/1) end

  # A relation's calls, each with its fourth column as an atom.
  tagged = fn relation ->
    Map.new(tables[relation], fn [_m, _n, _a, tag] = row ->
      {Tables.call(row), String.to_atom(tag)}
    end)
  end

  # A call into a process by its module and function, at every arity.
  named = fn rows ->
    Enum.uniq(for [mod, name | _] <- rows, do: {Tables.module(mod), String.to_atom(name)})
  end

  # What the tables the rules join already say of a call on a process
  # that is not there: a synchronous call exits (a `multi_call` names
  # nodes first, and is none), a cast and a monitor do not fail.
  known = %{
    "error" => [],
    "exit" =>
      named.(for [_m, name | _] = row <- apis["sync_call_api"], name != "multi_call", do: row),
    "none" => named.(apis["async_cast_api"]) ++ named.(apis["monitor_api"])
  }

  @doc """
  The calls that fail in the way `fails` when the process they are
  handed is `nil`, each a module and a function at every arity: for
  `:exit` the synchronous calls (`sync_call_api`), for `:none` the
  casts and the calls that take a monitor (`async_cast_api`,
  `monitor_api`), and with each the calls `nil_target_api` adds.
  """
  @spec nil_targets(:error | :exit | :none) :: [{module(), atom()}]
  for fails <- ["error", "exit", "none"] do
    def nil_targets(unquote(String.to_atom(fails))) do
      unquote(
        Map.fetch!(known, fails) ++
          for(
            [mod, name, ^fails] <- tables["nil_target_api"],
            do: {Tables.module(mod), String.to_atom(name)}
          )
      )
    end
  end

  @doc "The calls a lookup, a claim or a release of a name is read from (`name_site_api`)."
  @spec name_sites() :: [mfa()]
  def name_sites, do: unquote(Macro.escape(calls.("name_site_api")))

  @doc "The lookups of a name whose answer is followed, by registry (`name_lookup_api`)."
  @spec name_lookups() :: %{mfa() => :local | :global | :registry | :any}
  def name_lookups, do: unquote(Macro.escape(tagged.("name_lookup_api")))

  @doc """
  The calls whose answer may be a pid of another node, by how the
  answer holds it (`remote_answer_api`).
  """
  @spec remote_answers() :: %{mfa() => :pid | :pair | :pairs | :list}
  def remote_answers, do: unquote(Macro.escape(tagged.("remote_answer_api")))

  @doc "The `:via` registries that span nodes (`remote_registry`)."
  @spec remote_registries() :: [module()]
  def remote_registries,
    do: unquote(for [mod] <- tables["remote_registry"], do: Tables.module(mod))

  @doc "The registrations that take a conflict resolver (`resolver_registration_api`)."
  @spec resolver_registrations() :: [mfa()]
  def resolver_registrations, do: unquote(Macro.escape(calls.("resolver_registration_api")))

  @doc """
  The calls that send a process a signal, each with the signal's name
  and the argument naming the process: an `"exit"` (`exit_api`'s calls
  that name one), a `"monitor"` (`monitor_api`),
  a `"link"` (`link_api`), an `"unlink"` (`unlink_api`) or a `"stop"`
  (`process_stop_api`).
  """
  @spec signals() :: %{mfa() => {String.t(), non_neg_integer()}}
  def signals do
    unquote(
      Macro.escape(
        Map.new(
          for(
            [_m, _n, _a, target, _reason] = row <- apis["exit_api"],
            target >= 0,
            do: {Tables.call(row), {"exit", target}}
          ) ++
            for(
              [_m, _n, _a, target, _type, _options] = row <-
                apis["monitor_api"],
              do: {Tables.call(row), {"monitor", target}}
            ) ++
            for(row <- apis["link_api"], do: {Tables.call(row), {"link", 0}}) ++
            for(row <- tables["unlink_api"], do: {Tables.call(row), {"unlink", 0}}) ++
            for(
              [_m, _n, _a, target] = row <- tables["process_stop_api"],
              do: {Tables.call(row), {"stop", target}}
            )
        )
      )
    )
  end

  @doc "The BIFs that act on a process of this node only (`process_probe_api`)."
  @spec probes() :: [mfa()]
  def probes, do: unquote(Macro.escape(calls.("process_probe_api")))

  @doc "The operations on a task, by what each does with it (`task_operation_api`)."
  @spec task_operations() :: %{mfa() => String.t()}
  def task_operations do
    unquote(
      Macro.escape(Map.new(tables["task_operation_api"], &{Tables.call(&1), List.last(&1)}))
    )
  end

  @doc "The calls whose answer is never `nil` (`never_nil_call_api`)."
  @spec never_nil_calls() :: [mfa()]
  def never_nil_calls, do: unquote(Macro.escape(calls.("never_nil_call_api")))

  @doc "The calls whose failure is the state of something else (`boundary_call_api`)."
  @spec boundary_calls() :: [mfa()]
  def boundary_calls, do: unquote(Macro.escape(calls.("boundary_call_api")))
end
