defmodule Argus.Staged do
  @moduledoc false

  # What each stage publishes, computed from the stage's programs.
  #
  # A stage (`Argus.Rules.stages/0`) hands relations to the programs that
  # run after it by writing them to `.facts` files, which those programs
  # read as inputs. Which relations those are is a fact about the stage's
  # program: its outputs written to a `.facts` file
  # (`Herbrand.Program.Manifest.published/1`). So nothing here is a list
  # kept by hand. The stage programs are linked when this module compiles,
  # and every caller that asks which stage a relation comes from, which
  # files a stage writes or whether an analysis reads a stage asks this
  # module: a facts directory's derivation (`Argus.Analysis.Extraction`),
  # the query graph's routing of a solve's inputs (`Argus.Graph.Solve`),
  # the debug tooling, the tests.
  #
  # A stage's relations are those its first program publishes. Its other
  # programs run in the first one's place and must publish the same; the
  # build holds them to it, and holds every program's inputs to the
  # schema's fact relations and what an earlier stage publishes
  # (`Argus.Lints.Closure`).
  #
  # Like `Argus.RuleTree.Embedded`, this module reads the rules as it compiles:
  # it waits for every rule module of the build and names each one's
  # source an external resource, so an edit to a rule compiles it again.
  #
  # Everything it answers is a constant of the compiled module. No
  # function here calls into the rules or the linker, and that is on
  # purpose: the query graph versions a query by the code it can reach
  # (`Roux.Code`), and its solves ask this module. Code that reached the
  # linker from here would put the whole of it, and what it renders
  # diagnostics with, into every solve's version.

  alias Herbrand.Program.Manifest

  @typedoc "A stage, as `Argus.Rules.stages/0` names it."
  @type stage :: Argus.Rules.stage()

  for module <- Argus.Rules.compiled!() do
    @external_resource List.to_string(module.module_info(:compile)[:source])
  end

  # Each stage's published relations, in the order its program declares
  # them. Rules that do not link have no manifest: the fault is the
  # rule's, and is reported at its line.
  @published (try do
                for {stage, [entry | _fallbacks]} <- Argus.Rules.stages() do
                  linked = Herbrand.Link.trace!(entry)
                  manifest = Herbrand.Program.manifest!(linked.program)
                  {stage, Enum.map(Manifest.published(manifest), & &1.name)}
                end
              rescue
                error in Herbrand.Link.Error ->
                  reraise CompileError,
                          [
                            file: error.file || __ENV__.file,
                            line: error.line || __ENV__.line,
                            description: error.detail || error.message
                          ],
                          __STACKTRACE__
              end)

  # The union and list types the rule modules declare, by name: a column
  # of one holds a value (`Argus.Values`).
  @value_types for module <- Argus.Rules.compiled!(),
                   %Herbrand.IR.TypeDecl{name: name, kind: :alias, type: {kind, _}} <-
                     module.__herbrand__(:ir).statements,
                   kind in [:union, :list],
                   into: MapSet.new(),
                   do: name

  # The closed types the rule modules declare, by name: a column of one
  # holds one of the type's words, as text.
  @closed_types for module <- Argus.Rules.compiled!(),
                    %Herbrand.IR.TypeDecl{name: name, members: members} <-
                      module.__herbrand__(:ir).statements,
                    is_list(members),
                    into: MapSet.new(),
                    do: name

  # Each published relation's columns as the staged modules declare
  # them: a field's name, and its type as `Argus.Schema` names one. A
  # relation is declared once among the modules under
  # `Argus.Rules.Staged`.
  @columns (for module <- Argus.Rules.compiled!(),
                match?(["Argus", "Rules", "Staged" | _], Module.split(module)),
                %Herbrand.IR.Relation{name: name, fields: fields} <-
                  module.__herbrand__(:ir).statements,
                into: %{} do
              {name,
               for %Herbrand.IR.Field{name: field, type: type} <- fields do
                 kind =
                   case type do
                     # A function's column, as the schema names it.
                     {:named, "func_id"} ->
                       :func_id

                     {:named, named} ->
                       cond do
                         MapSet.member?(@value_types, named) -> {:value, String.to_atom(named)}
                         MapSet.member?(@closed_types, named) -> {:one_of, String.to_atom(named)}
                         true -> String.to_atom(named)
                       end

                     # The rules' `number`, as the schema names it.
                     :int32 ->
                       :number

                     plain when is_atom(plain) ->
                       plain
                   end

                 {String.to_atom(field), kind}
               end}
            end)

  @stage_of (for {stage, relations} <- @published, relation <- relations, into: %{} do
               {relation, stage}
             end)

  # Each stage's programs by name, with the file each is written as.
  @programs (for {stage, _entries} <- Argus.Rules.stages() do
               {stage,
                for {name, entry} <- Argus.Rules.stage_programs(),
                    entry in Keyword.fetch!(Argus.Rules.stages(), stage) do
                  {name, Argus.Rules.path(entry)}
                end}
             end)

  @doc "The stages, in the order they run."
  @spec stages() :: [stage()]
  def stages, do: Keyword.keys(@published)

  @doc """
  The relations a stage publishes, by the names its readers declare
  them under, in the order the stage's program declares them.
  """
  @spec relations(stage()) :: [String.t()]
  def relations(stage), do: Keyword.fetch!(@published, stage)

  @doc "The files a stage writes for its readers: each published relation's `.facts`."
  @spec files(stage()) :: [String.t()]
  def files(stage), do: Enum.map(relations(stage), &(&1 <> ".facts"))

  @doc "The stage that publishes a relation, or `:error` when none does."
  @spec stage_of(String.t()) :: {:ok, stage()} | :error
  def stage_of(relation) when is_binary(relation), do: Map.fetch(@stage_of, relation)

  @doc """
  A published relation's columns, as `Argus.Schema.columns/1` answers
  for a fact relation: each field's name and type, in order, a column
  of a union type as `{:value, type}` (the points-to stage's
  `var_process` and `var_table` hold a `source`). What a reader outside
  the rules decodes a stage's rows with (`Argus.Facts.decode/1`): a
  value from its constructor's given rows, which a facts directory
  holds with the stage's own handed on (`Argus.FlowLog.Values.hand_on/3`).
  """
  @spec columns(String.t() | atom()) :: {:ok, [{atom(), Argus.Schema.field_type()}]} | :error
  def columns(relation) when is_atom(relation), do: columns(Atom.to_string(relation))

  def columns(relation) when is_binary(relation) do
    case stage_of(relation) do
      {:ok, _stage} -> Map.fetch(@columns, relation)
      :error -> :error
    end
  end

  @doc "The stage that writes a file (`stage_of/1` of the relation it holds), or `:error`."
  @spec stage_of_file(String.t()) :: {:ok, stage()} | :error
  def stage_of_file(file) when is_binary(file) do
    case Path.extname(file) do
      ".facts" -> stage_of(Path.rootname(file))
      _other -> :error
    end
  end

  @doc "Whether any of `relations` is one `stage` publishes."
  @spec reads?(stage(), [String.t()]) :: boolean()
  def reads?(stage, relations), do: Enum.any?(relations, &(stage_of(&1) == {:ok, stage}))

  @doc """
  A stage's programs, the one it runs by default first: each by the name
  it goes by where a program is named by an atom (`:points_to_selective`),
  with its file under the rules' root (`Argus.Rules.path/1`).
  """
  @spec programs(stage()) :: [{atom(), Path.t()}]
  def programs(stage), do: Keyword.fetch!(@programs, stage)

  @doc "Every stage's programs (`programs/1`), in the order the stages run."
  @spec programs() :: [{atom(), Path.t()}]
  def programs, do: Enum.flat_map(@programs, &elem(&1, 1))

  @doc "The files of a stage's programs under the rules' root, the one it runs by default first."
  @spec program_files(stage()) :: [Path.t()]
  def program_files(stage), do: for({_name, file} <- programs(stage), do: file)
end
