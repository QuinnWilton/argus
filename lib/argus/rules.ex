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
  file for each program, the program whole, at the path its entry's
  name gives (`path/1`). `Argus.RuleTree` ships it. It is the engine's input:
  nothing in it is a library to include, and a program of a caller's
  own that uses argus's library is a rule module that includes the
  library's modules (`Argus.FlowLog.write/3`).

  The relations a stage publishes are declared once, in the modules
  under `Argus.Rules.Staged`, for the stage that derives them and the
  programs that read them as facts: derived relations in the stage's
  file, inputs in a reader's.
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
    Argus.Rules.Analyses.Options,
    Argus.Rules.Analyses.Performance,
    Argus.Rules.Analyses.Races,
    Argus.Rules.Analyses.Shutdown,
    Argus.Rules.Analyses.Startup,
    Argus.Rules.Analyses.StateMachine,
    Argus.Rules.Analyses.Structure,
    Argus.Rules.Analyses.UnsafeInput
  ]

  # The stages in the order they run, each with its programs: the one
  # it runs by default, then the ones `Argus.StageFallback` runs in its place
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

  # What each shipped program is held to, said once: the `:herbrand`
  # compiler checks the program modules with it (`Argus.Programs`), and
  # the tree is written from programs checked with it (`tree/0`).
  @check [interface: true, complete: true]

  @typedoc "A shared stage: a solve whose outputs later programs read as facts."
  @type stage :: :stage0 | :arguments | :points_to | :values

  @doc """
  The entry module of every program argus ships: the built-in analyses',
  then the stages'.
  """
  @spec entries() :: [module()]
  def entries, do: @analyses ++ Enum.flat_map(@stages, &elem(&1, 1))

  # The rule modules written from the schema, by the part of it each
  # declares: its types, and each layer of its relations.
  @generated [
    types: Argus.Rules.Types,
    layer_1: Argus.Rules.Base,
    layer_2: Argus.Rules.Layer2,
    layer_3: Argus.Rules.Priors,
    layer_4: Argus.Rules.Project
  ]

  @typedoc "A part of the schema that has a generated rule module: a layer, or the types."
  @type layer :: :types | :layer_1 | :layer_2 | :layer_3 | :layer_4

  @doc """
  The rule module generated from the schema's types and from each of its
  layers (`mix argus.gen.rules` writes them, and they are checked in).
  """
  @spec generated() :: [{layer(), module()}]
  def generated, do: @generated

  @doc "The entry module of every built-in analysis's program."
  @spec analyses() :: [module()]
  def analyses, do: @analyses

  @doc """
  The stages in the order they run, each with its programs' entry
  modules: the program the stage runs by default first, then the ones
  that run in its place past its budget (`Argus.StageFallback`). A stage reads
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
  The file a program is written as, relative to the tree's root, by its
  entry module: the parts of its name under `Argus.Rules`, in snake
  case. A library module has no file in the tree; its path is where its
  source is under `lib/argus/rules/` (`mix argus.gen.rules`).

      iex> Argus.Rules.path(Argus.Rules.Clientlib.Reach)
      "clientlib/reach.dl"

      iex> Argus.Rules.path(Argus.Rules.PointsToFieldInsensitive)
      "points_to_field_insensitive.dl"
  """
  @spec path(module()) :: Path.t()
  defdelegate path(module), to: Argus.RuleTree, as: :program

  @doc """
  The entry module a file of the tree is written from: `path/1`'s
  inverse.

      iex> Argus.Rules.module("analyses/state_machine.dl")
      Argus.Rules.Analyses.StateMachine

      iex> Argus.Rules.module("points_to_selective.dl")
      Argus.Rules.PointsToSelective
  """
  @spec module(Path.t()) :: module()
  def module(relative) when is_binary(relative) do
    parts = relative |> Path.rootname() |> Path.split() |> Enum.map(&Macro.camelize/1)
    Module.concat([__MODULE__ | parts])
  end

  @doc """
  What every shipped program is checked with (`t:Herbrand.Check.option/0`):
  each is one an engine hosts, and whole. The program modules declare
  it (`Argus.Programs`), so the build's check and the tree's are one.
  """
  @spec check_options() :: [interface: boolean(), complete: boolean()]
  def check_options, do: @check

  @doc """
  The rules as the tree of FlowLog files argus ships: `{path, text}`,
  sorted by path, one file for each program at its entry module's path
  (`path/1`). A file is its program whole, linked and lowered for
  FlowLog (`Herbrand.Pass`), each statement where its module wrote it,
  and written as one text that includes nothing
  (`Herbrand.FlowLog.Emit.emit/2`), as `Argus.FlowLog.write/3` writes a
  caller's program. It opens with a comment naming the module it was
  written from.

  The tree is the engine's input and nothing else. A library module
  (`Argus.Rules.Clientlib.*`, the fact declarations) has no file of its
  own in it: how a module is lowered depends on the program it is
  linked into (which of a union type's constructors the program reads,
  where it builds a value), so there is no one text of it for another
  program to include. A program that uses the library is a rule module
  that includes its modules, lowered whole in its turn
  (`Argus.FlowLog.write/3`, `{:rules, module}`).

  A program that holds union values or lists has a second file beside
  its own, its sidecar (`Argus.FlowLog.Values.sidecar/1`): what reads a
  solve of it back. A program that declares such a type and holds no
  value of it (it includes the types and reads no relation with a
  column of one) has none.

  Raises `Herbrand.Link.Error` when a program does not link, and
  `Herbrand.Check.Error`, which carries the diagnostics, when one links
  and does not check (`check_options/0`); the `:herbrand` compiler
  reports the same faults at the rules' own lines.
  """
  @spec tree() :: [{Path.t(), String.t()}]
  def tree do
    entries()
    |> Enum.flat_map(fn entry ->
      linked = Link.trace!(entry)
      # Checked as the build checks it, with every module's diagnostics:
      # a tree is never written from a program the checker refuses.
      # Lowered with each statement where its module wrote it (a traced
      # program keeps that order, `Herbrand.Pass`): FlowLog plans by it.
      lowered = linked |> Herbrand.check!([of: :all] ++ @check) |> Pass.lower(:flowlog)
      program = {path(entry), header(entry) <> Emit.emit(lowered.program)}

      with %Herbrand.Values.Boundary{} = boundary <- lowered.boundary,
           plan = Argus.FlowLog.Hosted.plan(boundary),
           true <- Values.holds?(plan) do
        [program, {Values.sidecar(path(entry)), Values.pack(plan)}]
      else
        _holds_no_value -> [program]
      end
    end)
    |> Enum.sort()
  end

  defp header(module) do
    "// Written from #{inspect(module)} (#{module.__herbrand__(:file)}) and the modules it\n" <>
      "// includes. Do not edit: edit the modules, and the next compile ships another tree.\n\n"
  end
end
