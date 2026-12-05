defmodule Argus.Changes do
  @moduledoc false

  # What argus's programs are, as a value to compare between two commits:
  # for each program (`Argus.Rules.entries/0`), a digest of the dataflow
  # FlowLog plans it as, and the relations it reads and writes with their
  # columns' types (`Argus.FlowLog.manifest/2`, after FlowLog prunes what
  # no output reaches).
  #
  # `mix argus.changes` prints the difference between two such states for a
  # person to read. Nothing fails on a difference: a rule edited moves a
  # plan, a relation added widens an analysis's inputs, and both are what
  # the change meant. The report is for the other direction, a change that
  # means to move nothing, and for seeing how far one that means to move
  # something reached.
  #
  # ## What the parts say
  #
  # - A **plan** is the dataflow a program runs as. It does not move when a
  #   rule is spelled another way (a variable renamed, a comment added, a
  #   declaration moved), and it moves when a rule means something else or
  #   FlowLog plans differently.
  # - A program's **inputs** are the unit of incremental work: a consumer
  #   solves an analysis again when a relation it reads changes, so an
  #   input gained is latency and an input lost is often the point.
  # - A relation is **reshaped** when its columns' types differ.
  #
  # ## Where states are kept
  #
  # One file per argus commit under `<cache>/argus/changes/` (`dir/0`),
  # written when the task runs in a tree with nothing uncommitted, shared
  # by every worktree, and never read as anything but a report's base.

  alias Argus.FlowLog
  alias Argus.FlowLog.Toolchain

  # How long one program's manifest and plan may take together: past
  # the plan's own wait (`plan/3`), which answers first when the engine
  # is what hangs.
  @plan_timeout 180_000

  # The shape of a recorded state (`t:state/0`), counted from 1. A
  # record of another shape is no record: read as this one, every
  # program of it would seem to have moved.
  @format 1

  @typedoc "A relation's columns' types, in order."
  @type columns :: [String.t()]

  @typedoc "One program: its plan's digest, and what it reads and writes."
  @type program :: %{
          plan: String.t(),
          inputs: %{String.t() => columns()},
          outputs: %{String.t() => columns()}
        }

  @typedoc "Every program, by its path under the rules' root."
  @type state :: %{String.t() => program()}

  @typedoc "One relation that moved, with its columns before and after."
  @type moved_relation ::
          {:added, String.t(), columns()}
          | {:removed, String.t(), columns()}
          | {:reshaped, String.t(), columns(), columns()}

  @typedoc "What moved in one program."
  @type moved_program ::
          {:added, String.t()}
          | {:removed, String.t()}
          | {:moved, String.t(),
             %{plan: boolean(), inputs: [moved_relation()], outputs: [moved_relation()]}}

  @doc "The state of the programs argus ships now."
  @spec current() :: {:ok, state()} | {:error, term()}
  def current do
    with {:ok, toolchain} <- FlowLog.toolchain() do
      tool = Toolchain.tool(toolchain)
      root = Path.expand(Argus.RuleTree.root())

      scratch =
        Path.join(System.tmp_dir!(), "argus-changes-#{System.unique_integer([:positive])}")

      File.mkdir_p!(scratch)

      try do
        paths = Enum.map(Argus.Rules.entries(), &Argus.Rules.path/1)

        # A program whose plan does not come in time is an answer, as
        # every other failure here is: the default would exit the caller.
        paths
        |> Task.async_stream(&program(tool, root, &1, scratch),
          timeout: @plan_timeout,
          on_timeout: :kill_task
        )
        |> Enum.zip(paths)
        |> Enum.reduce_while({:ok, %{}}, fn
          {{:ok, {:ok, path, program}}, _path}, {:ok, state} ->
            {:cont, {:ok, Map.put(state, path, program)}}

          {{:ok, {:error, why}}, _path}, _state ->
            {:halt, {:error, why}}

          {{:exit, :timeout}, path}, _state ->
            {:halt, {:error, {:plan_timeout, path}}}
        end)
      after
        File.rm_rf!(scratch)
      end
    end
  end

  defp program(tool, root, relative, scratch) do
    path = Path.join(root, relative)
    cache = Path.join(scratch, String.replace(relative, "/", "-") <> ".plan")

    with {:ok, manifest} <- FlowLog.manifest(path),
         {:ok, plan} <- plan(tool, path, cache) do
      columns = fn relations -> Map.new(relations, &{&1.name, &1.columns}) end

      {:ok, relative,
       %{
         plan: digest(plan),
         inputs: columns.(manifest.inputs),
         outputs: columns.(manifest.outputs)
       }}
    end
  end

  @doc """
  The plan of the program at `path`, as the generic engine of the FlowLog
  tool at `tool` keeps it in `cache`: the engine plans as it starts and
  answers once the plan is written, so nothing is solved. The plan is
  decoded, to be compared as a value: the order of its keys differs
  between runs.
  """
  @spec plan(Path.t(), Path.t(), Path.t()) :: {:ok, term()} | {:error, term()}
  def plan(tool, path, cache) do
    # An engine that finds a plan at `cache` loads it and plans nothing.
    File.rm(cache)

    port =
      Port.open({:spawn_executable, tool}, [
        :binary,
        :nouse_stdio,
        :exit_status,
        {:packet, 4},
        args:
          ["serve", "--program", path, "--digest", "plan", "--plan-cache", cache] ++
            ["--workers", "1"]
      ])

    Port.command(port, :json.encode(%{op: "hello"}))

    receive do
      {^port, {:data, reply}} ->
        Port.close(port)

        case :json.decode(reply) do
          %{"ok" => true} -> {:ok, cache |> File.read!() |> :json.decode()}
          refused -> {:error, {:plan_refused, path, refused}}
        end

      {^port, {:exit_status, status}} ->
        {:error, {:plan_exit, path, status}}
    after
      120_000 ->
        Port.close(port)
        {:error, {:plan_timeout, path}}
    end
  end

  @doc """
  A plan as one digest: the SHA-256, in hex, of the decoded plan written
  again as JSON with every object's keys in order and no space, its
  inputs and outputs in a fixed order (`ordered/1`). Two plans have one
  digest exactly when they are equal as values up to the order the
  program declares its inputs and outputs in, whatever order the engine
  wrote their keys in.
  """
  @spec digest(term()) :: String.t()
  def digest(plan) do
    :sha256 |> :crypto.hash(canonical(ordered(plan))) |> Base.encode16(case: :lower)
  end

  @doc """
  A plan with its inputs and outputs in an order of their own, not the
  one the program declares them in: the plan's by their relations'
  fingerprints, the host's by name, and the two lists of positions that
  tie a host relation to the plan's rewritten to say the same thing.

  FlowLog lists a program's inputs and outputs in the order they are
  declared, and the engine keeps them so, but no row depends on it.
  What it keeps (`Prepared` in `native/flowlog/tool/src/generic.rs`) is
  the host's inputs and outputs, the plan's, and `input_index` and
  `output_order`, each host relation's position among the plan's. Those
  two are the only positions into the lists: a step of the plan names a
  collection by its fingerprint, and the host names an input by its
  name. So a program whose declarations were moved about has the plan
  it had, in another order, and this is the same value for both.

  Anything that is not such a plan is left as it is. One that is, and
  whose positions do not fit its lists, raises: it is not a plan this
  knows how to read.
  """
  @spec ordered(term()) :: term()
  def ordered(
        %{
          "inputs" => inputs,
          "outputs" => outputs,
          "input_index" => input_index,
          "output_order" => output_order,
          "plan" => %{"inputs" => planned_inputs, "outputs" => planned_outputs} = plan
        } = prepared
      ) do
    {planned_inputs, inputs, input_index} = reorder(planned_inputs, inputs, input_index)
    {planned_outputs, outputs, output_order} = reorder(planned_outputs, outputs, output_order)

    %{
      prepared
      | "inputs" => inputs,
        "outputs" => outputs,
        "input_index" => input_index,
        "output_order" => output_order,
        "plan" => %{plan | "inputs" => planned_inputs, "outputs" => planned_outputs}
    }
  end

  def ordered(other), do: other

  # The plan's relations by fingerprint and the host's by name, with
  # each host relation's position among the plan's as they now stand.
  defp reorder(planned, hosted, positions)
       when is_list(planned) and is_list(hosted) and length(hosted) == length(positions) do
    indexed = Enum.with_index(planned)
    sorted = Enum.sort_by(indexed, fn {%{"relation" => fingerprint}, _was} -> fingerprint end)
    now = for {{_relation, was}, at} <- Enum.with_index(sorted), into: %{}, do: {was, at}

    if length(Enum.uniq_by(planned, & &1["relation"])) != length(planned) do
      raise ArgumentError, "a plan lists one relation twice"
    end

    {hosted, positions} =
      hosted
      |> Enum.zip(Enum.map(positions, &Map.fetch!(now, &1)))
      |> Enum.sort_by(fn {%{"name" => name}, _at} -> name end)
      |> Enum.unzip()

    {Enum.map(sorted, &elem(&1, 0)), hosted, positions}
  end

  defp canonical(map) when is_map(map) do
    members =
      map
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_intersperse(",", fn {key, value} when is_binary(key) ->
        [:json.encode(key), ":", canonical(value)]
      end)

    ["{", members, "}"]
  end

  defp canonical(list) when is_list(list),
    do: ["[", Enum.map_intersperse(list, ",", &canonical/1), "]"]

  defp canonical(scalar), do: :json.encode(scalar)

  @doc """
  What moved between two states, program by program in the order of
  their paths: a program only one side holds, or one whose plan, inputs
  or outputs differ. Programs that are the same on both sides are left
  out.
  """
  @spec diff(state(), state()) :: [moved_program()]
  def diff(base, current) do
    for path <- Enum.sort(Enum.uniq(Map.keys(base) ++ Map.keys(current))),
        moved = moved(path, base[path], current[path]),
        do: moved
  end

  defp moved(path, nil, _program), do: {:added, path}
  defp moved(path, _program, nil), do: {:removed, path}
  defp moved(_path, same, same), do: nil

  defp moved(path, was, now) do
    {:moved, path,
     %{
       plan: was.plan != now.plan,
       inputs: relations(was.inputs, now.inputs),
       outputs: relations(was.outputs, now.outputs)
     }}
  end

  defp relations(was, now) do
    for name <- Enum.sort(Enum.uniq(Map.keys(was) ++ Map.keys(now))),
        was[name] != now[name] do
      case {was[name], now[name]} do
        {nil, columns} -> {:added, name, columns}
        {columns, nil} -> {:removed, name, columns}
        {before, columns} -> {:reshaped, name, before, columns}
      end
    end
  end

  @doc """
  A difference as the text the task prints: a line for each program that
  moved, the relations it gained (`+`), lost (`-`) or holds reshaped
  (`~`) under it, and then each relation reshaped anywhere, once.
  """
  @spec render([moved_program()]) :: String.t()
  def render([]), do: "no program moved\n"

  def render(moved) do
    programs = Enum.map(moved, &render_program/1)

    reshaped =
      for {:moved, _path, %{inputs: inputs, outputs: outputs}} <- moved,
          {:reshaped, name, was, now} <- inputs ++ outputs,
          uniq: true,
          do: "  #{name}: (#{Enum.join(was, ", ")}) -> (#{Enum.join(now, ", ")})\n"

    summary = "#{length(moved)} program(s) moved\n"
    shapes = if reshaped == [], do: [], else: ["\nrelations reshaped\n", Enum.sort(reshaped)]
    IO.iodata_to_binary([programs, shapes, "\n", summary])
  end

  defp render_program({:added, path}), do: "#{path}: new program\n"
  defp render_program({:removed, path}), do: "#{path}: program removed\n"

  defp render_program({:moved, path, %{plan: plan, inputs: inputs, outputs: outputs}}) do
    what =
      [plan && "plan", inputs != [] && "inputs", outputs != [] && "outputs"]
      |> Enum.filter(& &1)
      |> Enum.join(", ")

    [
      "#{path}: #{what} moved\n",
      Enum.map(inputs, &render_relation("reads", &1)),
      Enum.map(outputs, &render_relation("writes", &1))
    ]
  end

  defp render_relation(verb, {:added, name, _columns}), do: "  + #{verb} #{name}\n"
  defp render_relation(verb, {:removed, name, _columns}), do: "  - #{verb} #{name}\n"
  defp render_relation(verb, {:reshaped, name, _was, _now}), do: "  ~ #{verb} #{name}\n"

  @doc "The directory recorded states are kept in."
  @spec dir() :: Path.t()
  def dir, do: Argus.Store.dir(:changes)

  @doc "Records `state` as the commit `sha`'s."
  @spec record!(String.t(), state()) :: :ok
  def record!(sha, state) do
    File.mkdir_p!(dir())
    path = Path.join(dir(), sha)
    scratch = path <> ".#{System.unique_integer([:positive])}"
    File.write!(scratch, :erlang.term_to_binary({:argus_changes, @format, state}))
    File.rename!(scratch, path)
  end

  @doc """
  The state recorded for the commit `sha`, if one was, in the shape
  this version reads: a record a later version wrote in another shape
  is none.
  """
  @spec recorded(String.t()) :: {:ok, state()} | :error
  def recorded(sha) do
    with {:ok, binary} <- File.read(Path.join(dir(), sha)) do
      case decode(binary) do
        {:argus_changes, @format, state} when is_map(state) -> {:ok, state}
        # A record from before records said their shape, which was this one.
        state when is_map(state) -> {:ok, state}
        _other -> :error
      end
    else
      {:error, _reason} -> :error
    end
  end

  defp decode(binary) do
    :erlang.binary_to_term(binary, [:safe])
  rescue
    ArgumentError -> :error
  end
end
