defmodule Argus.Run.Core do
  @moduledoc false

  # A session's analyses run, built and placed: the one path from a
  # program and the analyses a run names to what they found.
  #
  # `Argus.Run` (`Argus.run_analyses/2`) and `Argus.Driver` (the `:argus`
  # compiler, `mix argus`, the escript) each open a session their own way
  # and show the answer their own way. What happens between is the same
  # for both, and is here so that it cannot differ: a builder that raised
  # on a row, an analysis whose program could not be written and a stage
  # that ran short are each said by both or by neither.
  #
  # `run/4` takes the analyses as a run names them (`t:entry/0`) and
  #
  #   1. makes each analysis module of a package's own ready
  #      (`Argus.Analysis.Packaged.load_each/2`: its program written under
  #      the session's store) and sets the session's extension to the
  #      extractors and the modules they bring
  #      (`Argus.Graph.run_extension/3`), so that what a kept session runs
  #      is what this run names;
  #   2. demands each analysis's placed findings side by side
  #      (`Argus.Graph.Locate`'s `located`), and the rows its builder
  #      raised on;
  #   3. answers, by name, what each found or why it reported nothing,
  #      what each cost, and what the stages they read ran as.
  #
  # An analysis that raises (rules and code out of step, a bug) reports
  # nothing, with `{:crashed, banner}` for its reason, and the others
  # still report. So does one whose program cannot be written, with the
  # reason.
  #
  # ## A module that reports under several names
  #
  # A module of a package's own is one program: one solve, one build and
  # one placing, whatever the number of names it reports under
  # (`c:Argus.Analysis.analyses/1`). The answer is split by name
  # afterwards. Each name the run wants has its own findings, and its own
  # entry in `timings` with what the program cost (the names of one
  # program share one run, so their durations are the same span and not
  # parts of it). A finding under a name the run did not ask for is left
  # out here, after the build. A program that reported nothing says so
  # under each name the run wanted of it.
  #
  # A row the builder raised on, or gave a name the module does not
  # declare, belongs to none of those names. It is reported under the
  # module's own name (`c:Argus.Analysis.name/0`), which then has an
  # entry of its own beside the names asked for, and `failures` holds the
  # rows under that name.

  alias Argus.Analysis.Packaged
  alias Argus.Findings
  alias Argus.Findings.Build
  alias Argus.Graph

  @enforce_keys [:names, :located, :failures, :timings, :notices, :extraction_errors]
  defstruct @enforce_keys

  @typedoc """
  An analysis as a run names it: a built-in's name, or an analysis
  module of a package's own (`t:Argus.Analysis.packaged/0`) with
  the names of its own the run wants
  (`Argus.Analysis.Selection.entries/2`).
  """
  @type entry :: atom() | {Argus.Analysis.packaged(), [atom()]}

  @typedoc """
  What a run answers.

    * `names` — every name the run answers for, in its order: the ones
      it was asked for, and after a module's the module's own where a
      row could be given none.
    * `located` — by name, the analysis's findings placed
      (`Argus.Located`), or why it reported nothing.
    * `failures` — by the name of the module that built them, the rows
      its builder raised on (`t:Argus.Findings.Build.failure/0`): each
      is among that name's findings with its raw columns. Only the
      analyses that have any.
    * `timings` — what each analysis that reported cost the run, in the
      run's order: writing its program (a package's) and then solving,
      building and placing. The analyses run side by side, so one may
      wait on a solve another started, and the durations overlap.
    * `notices` — what the stages the reporting analyses read ran as,
      where one did not run in full.
    * `extraction_errors` — what extraction could not do
      (`Argus.Graph.Findings`' `extraction_errors`).
  """
  @type t :: %__MODULE__{
          names: [atom()],
          located: %{optional(atom()) => {:ok, [Argus.Located.t()]} | {:error, term()}},
          failures: %{optional(atom()) => [Build.failure()]},
          timings: [Findings.ran_entry()],
          notices: [Findings.notice()],
          extraction_errors: [Findings.extraction_error()]
        }

  @doc """
  Runs `entries` over `program` in the session of `db`.

  `:concurrency` bounds how many analyses solve at once (default: the
  schedulers). Each solve is bounded by the solver's own timeout.

  Raises `ArgumentError` for an analysis of a package's own that cannot
  stand in a run (`Argus.Analysis.Packaged.load_each/2`).
  """
  @spec run(Roux.Database.t(), term(), [entry()], concurrency: pos_integer()) :: t()
  def run(db, program, entries, opts \\ []) when is_list(entries) and is_list(opts) do
    opts = Keyword.validate!(opts, concurrency: System.schedulers_online())
    units = units(db, entries)

    outcomes =
      units
      |> Task.async_stream(&run_one(db, program, &1),
        max_concurrency: opts[:concurrency],
        ordered: true,
        timeout: :infinity
      )
      |> Enum.map(fn {:ok, outcome} -> outcome end)

    reported = for {unit, {:ok, _located, _failures}, _elapsed_us} <- outcomes, do: unit
    answers = Enum.flat_map(outcomes, &by_name/1)

    %__MODULE__{
      names: Enum.map(answers, & &1.name),
      located: Map.new(answers, &{&1.name, &1.located}),
      failures:
        for(%{name: name, failures: [_ | _] = rows} <- answers, into: %{}, do: {name, rows}),
      timings:
        for %{name: name, located: {:ok, located}, unit: unit, elapsed_us: elapsed_us} <- answers do
          %{
            analysis: name,
            duration_ms: div(unit.load_us + elapsed_us, 1000),
            load_ms: div(unit.load_us, 1000),
            finding_count: length(located)
          }
        end,
      notices:
        Graph.Solve.stage_notices(db, program, reported |> Enum.map(&solved/1) |> Enum.uniq()),
      extraction_errors: Graph.Findings.extraction_errors(db, program)
    }
  end

  # A unit's answer, split by name: each name the run wants of it, and
  # the module's own where the build could give a row no name.
  defp by_name({unit, {:error, _reason} = error, elapsed_us}) do
    for name <- unit.names,
        do: %{name: name, located: error, failures: [], unit: unit, elapsed_us: elapsed_us}
  end

  defp by_name({unit, {:ok, located, failures}, elapsed_us}) do
    found = Enum.group_by(located, & &1.finding.analysis)

    names =
      if failures == [] or unit.own in unit.names, do: unit.names, else: unit.names ++ [unit.own]

    for name <- names do
      %{
        name: name,
        located: {:ok, Map.get(found, name, [])},
        failures: if(name == unit.own, do: failures, else: []),
        unit: unit,
        elapsed_us: elapsed_us
      }
    end
  end

  # Each entry as the graph is asked for it: a built-in by its name, and
  # a module of a package's own by its key, its program written and the
  # session extended with what the packages bring. One whose program
  # cannot be written is a unit with no key, and the reason.
  #
  # A kept session may hold the extension of a run before, which a run
  # that names no package's analysis clears.
  defp units(db, entries) do
    specs = for {spec, _names} <- entries, do: spec
    loaded = Packaged.load_each(specs, store: db.blob, project: project(db))
    packages = for {:ok, package} <- loaded, do: package

    {producers, analyses} = Packaged.extension(packages)
    _moved = Graph.run_extension(db, producers, analyses)

    {units, []} =
      Enum.map_reduce(entries, loaded, fn
        {_spec, names}, [{:ok, package} | loaded] ->
          {%{
             names: names,
             own: package.name,
             key: {:ok, Packaged.key(package)},
             load_us: package.load_us
           }, loaded}

        {spec, names}, [{:error, _reason} = error | loaded] ->
          {%{names: names, own: Packaged.name!(Packaged.module(spec)), key: error, load_us: 0},
           loaded}

        name, loaded when is_atom(name) ->
          {%{names: [name], own: name, key: {:ok, name}, load_us: 0}, loaded}
      end)

    units
  end

  # The project the run analyzes, as an analysis that reads more than
  # its beams is handed it (`c:Argus.Analysis.project_inputs/1`): the root the
  # frontend set (`Argus.Graph.set_environment/2`).
  defp project(db) do
    case Roux.Input.fetch(db, :project_root, :all) do
      {:ok, root} when is_binary(root) -> %{root: root}
      _unset -> %{root: File.cwd!()}
    end
  end

  defp run_one(_db, _program, %{key: {:error, _reason} = error} = unit), do: {unit, error, 0}

  defp run_one(db, program, %{key: {:ok, key}} = unit) do
    {elapsed_us, answer} = :timer.tc(fn -> located(db, program, key) end)
    {unit, answer, elapsed_us}
  end

  # The findings `located` placed are read again for the rows a builder
  # raised on: a hit, the query having just run.
  defp located(db, program, key) do
    with {:ok, located} <- Graph.Locate.located(db, {program, key}),
         {:ok, _findings, failures} <- Graph.Findings.findings(db, {program, key}) do
      {:ok, located, failures}
    end
  rescue
    exception -> {:error, {:crashed, Exception.format_banner(:error, exception, __STACKTRACE__)}}
  catch
    # An exit or a throw of the analysis's own code (a call to a process
    # that is gone) costs it its report as a raise does, and not the
    # run: uncaught, it would take down the caller every other analysis
    # answers to.
    kind, reason -> {:error, {:crashed, Exception.format_banner(kind, reason, __STACKTRACE__)}}
  end

  # The program a unit's solve is of.
  defp solved(%{key: {:ok, {_module, program, _names}}}), do: program
  defp solved(%{key: {:ok, name}}), do: name
end
