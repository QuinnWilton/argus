defmodule Argus.Rules do
  @moduledoc """
  argus's Datalog rules: the rule modules under `Argus.Rules`
  (`Herbrand.Rules`), the programs they link into, and the tree of
  FlowLog files they are written as.

  A program is linked from an entry module (`entries/0`): one for each
  built-in analysis (`Argus.Rules.Analyses.Blocking`) and one for each
  stage (`Argus.Rules.Stage0`). Every other rule module is a library an
  entry includes, directly or through another (`Argus.Rules.Clientlib.*`,
  the fact declarations `Argus.Rules.Base` and its siblings that
  `mix argus.gen.rules` writes from `Argus.Schema`).

  FlowLog reads a program from a file, and everything downstream of the
  rules (digests, the manifest, the query graph, debug bundles) reads a
  tree of `.dl` files. `tree/0` writes that tree from the modules: one
  file for each module, at the path its name gives (`path/1`), each
  `include` an `.include` of the included module's file. `Argus.Dl`
  ships it.

  The relations a stage publishes are declared once, in the modules
  under `Argus.Rules.Staged`, for the stage that derives them and the
  programs that read them as facts. Those modules alone have more than
  one file in the tree (`module/1`): the stage's, which declares the
  relations plainly, and the readers', which declares them as inputs.
  """

  alias Argus.FlowLog.Values
  alias Herbrand.FlowLog.Emit
  alias Herbrand.Link
  alias Herbrand.Pass

  @analyses [
    Argus.Rules.Analyses.Blocking,
    Argus.Rules.Analyses.Coupling,
    Argus.Rules.Analyses.Coverage,
    Argus.Rules.Analyses.Effects,
    Argus.Rules.Analyses.Ets,
    Argus.Rules.Analyses.Exposure,
    Argus.Rules.Analyses.Failure,
    Argus.Rules.Analyses.Mailbox,
    Argus.Rules.Analyses.Races,
    Argus.Rules.Analyses.Shutdown,
    Argus.Rules.Analyses.Startup,
    Argus.Rules.Analyses.StateMachine,
    Argus.Rules.Analyses.Structure,
    Argus.Rules.Analyses.UnsafeInput
  ]

  # The stages in the order they run, each with its programs: the one
  # it runs by default, then the ones `Argus.Stages` runs in its place
  # when that outgrows its budget.
  @stages [
    stage0: [Argus.Rules.Stage0],
    arguments: [Argus.Rules.Arguments],
    points_to: [
      Argus.Rules.PointsTo,
      Argus.Rules.PointsToSelective,
      Argus.Rules.PointsToFieldInsensitive
    ],
    values: [Argus.Rules.Values, Argus.Rules.ValuesUnknown]
  ]

  @typedoc "A shared stage: a solve whose outputs later programs read as facts."
  @type stage :: :stage0 | :arguments | :points_to | :values

  @doc """
  The entry module of every program argus ships: the built-in analyses',
  then the stages'.
  """
  @spec entries() :: [module()]
  def entries, do: @analyses ++ Enum.flat_map(@stages, &elem(&1, 1))

  @doc "The entry module of every built-in analysis's program."
  @spec analyses() :: [module()]
  def analyses, do: @analyses

  @doc """
  The stages in the order they run, each with its programs' entry
  modules: the program the stage runs by default first, then the ones
  that run in its place past its budget (`Argus.Stages`). A stage reads
  what the stages before it publish, and the analyses read what any of
  them does; what each publishes is computed from these programs
  (`Argus.Staged`).
  """
  @spec stages() :: [{stage(), [module(), ...]}]
  def stages, do: @stages

  @stage_programs (for {_stage, entries} <- @stages, entry <- entries do
                     name = entry |> Module.split() |> List.last() |> Macro.underscore()
                     {String.to_atom(name), entry}
                   end)

  @doc """
  The stages' programs by the name each goes by where a program is
  named by an atom (`Argus.Graph.Programs`), with its entry module: the
  module's last part, in snake case (`:points_to_selective`), in
  `stages/0`'s order.
  """
  @spec stage_programs() :: [{atom(), module()}]
  def stage_programs, do: @stage_programs

  @doc """
  Every rule module: the entries and what they include, transitively,
  sorted. Computed from the modules' own includes, so a module is here
  exactly when some program is linked from it.
  """
  @spec modules() :: [module()]
  def modules, do: closure(entries(), &Code.ensure_loaded/1)

  @doc """
  `modules/0` for a module that reads the rules as it compiles: each
  rule module is waited for (`Code.ensure_compiled!/1`), so the caller
  sees the modules of this build and not of the last.
  """
  @spec compiled!() :: [module()]
  def compiled!, do: closure(entries(), &Code.ensure_compiled!/1)

  defp closure(modules, ensure), do: modules |> reach(%{}, ensure) |> Map.keys() |> Enum.sort()

  defp reach([], seen, _ensure), do: seen

  defp reach([module | rest], seen, ensure) when is_map_key(seen, module),
    do: reach(rest, seen, ensure)

  defp reach([module | rest], seen, ensure) do
    ensure.(module)
    reach(module.__herbrand__(:includes) ++ rest, Map.put(seen, module, true), ensure)
  end

  @doc """
  The file a rule module is written as, relative to the tree's root: the
  parts of its name under `Argus.Rules`, in snake case.

      iex> Argus.Rules.path(Argus.Rules.Clientlib.CallGraph)
      "clientlib/call_graph.dl"

      iex> Argus.Rules.path(Argus.Rules.PointsToFieldInsensitive)
      "points_to_field_insensitive.dl"
  """
  @spec path(module()) :: Path.t()
  def path(module) when is_atom(module) do
    ["Argus", "Rules" | parts] = Module.split(module)
    Path.join(Enum.map(parts, &Macro.underscore/1)) <> ".dl"
  end

  @doc """
  The rule module a file of the tree is written from: `path/1`'s
  inverse. A module that declares shared relations is written once for
  each way it links (`Herbrand.FlowLog.Emit.files/2`), the others beside
  its own file and named for a program that reads them; each is that
  module's.

      iex> Argus.Rules.module("analyses/state_machine.dl")
      Argus.Rules.Analyses.StateMachine

      iex> Argus.Rules.module("staged/stage0.for_stage0.dl")
      Argus.Rules.Staged.Stage0
  """
  @spec module(Path.t()) :: module()
  def module(relative) when is_binary(relative) do
    [name | dirs] = relative |> Path.rootname() |> Path.split() |> Enum.reverse()
    [name | _for_a_program] = String.split(name, ".for_", parts: 2)
    parts = Enum.map(Enum.reverse([name | dirs]), &Macro.camelize/1)
    Module.concat([__MODULE__ | parts])
  end

  @doc """
  The rules as the tree of FlowLog files argus ships: `{path, text}` for
  every rule module, and for each further way a module of shared
  relations links, sorted by path (`Herbrand.FlowLog.Emit.files/2`).
  Each file opens with a comment naming the module it was written from.
  A program is written as lowered for FlowLog (`Herbrand.Pass`): what a
  preference or a witness column becomes stands in the file of the
  module that wrote it.

  A program that holds union values or lists has a second file beside
  its entry's, its sidecar (`Argus.FlowLog.Values.sidecar/1`): what
  reads a solve of it back. A program that declares such a type and
  holds no value of it (it includes the types and reads no relation
  with a column of one) has none. `values` is how such programs' values
  are lowered to ids (`t:Herbrand.Values.id_option/0`): every program of
  one tree with the same salt, so that an id one writes is the id
  another reads.

  The shipped programs take the values they are given as checked
  (`t:Herbrand.Values.given_option/0`): the host answers for two given
  values under one id once for a run (`Argus.Graph.Solve`,
  `values_checked`), where each program that held a value read every
  constructor's rows to look. `values` may say `given: :unchecked`.

  Raises `Herbrand.Link.Error` when a program does not link; the
  `:herbrand` compiler reports the same fault at the rule's own line.
  """
  @spec tree([Herbrand.Values.id_option() | Herbrand.Values.given_option()]) ::
          [{Path.t(), String.t()}]
  def tree(values \\ []) do
    values = Keyword.put_new(values, :given, :checked)
    linked = Enum.map(entries(), &Link.trace!/1)

    files =
      linked
      |> Enum.map(&Pass.lower(&1, :flowlog, values))
      |> Emit.files(path: &path/1, header: &header/1)

    sidecars =
      for %Link.Linked{entry: entry, program: program} <- linked,
          boundary = Pass.boundary(program, :flowlog, values),
          boundary != nil,
          plan = Argus.FlowLog.Hosted.plan(boundary),
          Values.holds?(plan),
          do: {Values.sidecar(path(entry)), Values.pack(plan)}

    Enum.sort(files ++ sidecars)
  end

  defp header(module) do
    "Written from #{inspect(module)} (#{module.__herbrand__(:file)}). Do not edit:\n" <>
      "edit the module, and the next compile ships another tree."
  end
end
