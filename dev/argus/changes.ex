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
  #   statement moved, a module split into files), and it moves when a rule
  #   means something else or FlowLog plans differently.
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

  # The shape of a recorded state (`t:state/0`) and what a plan's digest
  # is of, counted from 1. A record of another format is no record: read
  # as this one, every program of it would seem to have moved. Format 2
  # digests a plan without the order its statements are declared in.
  @format 2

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
  again as JSON with every object's keys in order and no space, with
  nothing in it that depends on the order the program's statements are
  declared in (`ordered/1`). Two plans have one digest exactly when they
  are one dataflow over the same relations, whatever order the program
  states it in and whatever order the engine wrote their keys in.
  """
  @spec digest(term()) :: String.t()
  def digest(plan) do
    :sha256 |> :crypto.hash(canonical(ordered(plan))) |> Base.encode16(case: :lower)
  end

  # A plan with everything in an order of its own, not the one the program
  # declares its statements in.
  #
  # FlowLog lists a program's inputs and outputs in the order they are
  # declared, and the engine keeps them so, but no row depends on it.
  # What it keeps (`Prepared` in `native/flowlog/tool/src/generic.rs`) is
  # the host's inputs and outputs, the plan's, and `input_index` and
  # `output_order`, each host relation's position among the plan's. Those
  # two are the only positions into the lists: a step of the plan names a
  # collection by its fingerprint, and the host names an input by its
  # name. So the plan's are put by their relations' fingerprints, the
  # host's by name, and the two lists of positions rewritten to say the
  # same thing.
  #
  # Inside the plan the order of statements shows three ways, and each is
  # taken out (`dataflow/1`). A stratum lists its steps in the order the
  # rules that need them are written, a head its parts, a relation of
  # facts its rows, and the plan its strata among those that do not read
  # each other: each list is sorted, since a step names what it reads and
  # any order that puts a step after the steps it reads is one dataflow.
  # And a collection a step computes is named by a fingerprint that
  # differs with the rule FlowLog first planned it for: it is named here
  # by a digest of the step itself, with what it reads named the same
  # way, down to the relations it starts from, which FlowLog names by
  # their names. The labels, which only describe a collection for a
  # person, are kept for the relations alone.
  #
  # What is left is what is computed: every step with what it reads, how
  # it keys, maps and filters, the relations each stratum binds and of
  # which parts, the loops, the limits and the facts. A step written twice
  # stays two.
  #
  # Anything that is not such a plan is left as it is. One that is, and
  # whose positions do not fit its lists or whose strata are not the
  # engine's, raises: it is not a plan this knows how to read.
  @spec ordered(term()) :: term()
  defp ordered(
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
        "plan" => dataflow(%{plan | "inputs" => planned_inputs, "outputs" => planned_outputs})
    }
  end

  defp ordered(other), do: other

  # The fields of a step that name a collection it reads
  # (`Step` in `native/flowlog/tool/src/generic.rs`).
  @reads ~w(input left right matches)

  # A plan's strata, facts, limits and labels with nothing of the order
  # the program's statements are declared in (`ordered/1`).
  defp dataflow(%{"strata" => strata} = plan) when is_list(strata) do
    steps =
      for stratum <- strata, step <- steps(stratum), into: %{} do
        [{kind, %{"output" => output} = fields}] = Map.to_list(step)
        {output, {kind, fields}}
      end

    names = Enum.reduce(Map.keys(steps), %{}, &elem(name(&1, steps, &2), 1))
    named = &Map.get(names, &1, &1)

    plan
    |> Map.put("strata", strata |> Enum.map(&stratum(&1, named)) |> Enum.sort())
    |> Map.update("inputs", [], fn inputs -> Enum.map(inputs, &facts_in_order/1) end)
    |> Map.update("limits", [], &Enum.sort/1)
    |> Map.update("labels", %{}, fn labels ->
      Map.reject(labels, fn {fingerprint, _label} ->
        Map.has_key?(steps, String.to_integer(fingerprint))
      end)
    end)
  end

  defp dataflow(plan), do: plan

  defp steps(%{"prelude" => prelude, "recursion" => recursion}) when is_list(prelude) do
    case recursion do
      %{"body" => body} when is_list(body) -> prelude ++ body
      :null -> prelude
    end
  end

  # The name of the collection `fingerprint` is of: a computed one's is a
  # digest of its step, a relation's its fingerprint. The names found on
  # the way are kept, so each step is read once.
  defp name(fingerprint, steps, names) do
    case {names, steps} do
      {%{^fingerprint => name}, _steps} ->
        {name, names}

      {_names, %{^fingerprint => {kind, fields}}} ->
        {fields, names} = read_named(fields, steps, names)
        text = canonical(%{kind => Map.delete(fields, "output")})
        name = :sha256 |> :crypto.hash(text) |> Base.encode16(case: :lower)
        {name, Map.put(names, fingerprint, name)}

      {_names, _steps} ->
        {fingerprint, names}
    end
  end

  # A step's fields with each collection it reads under its name.
  defp read_named(fields, steps, names) do
    Enum.reduce(fields, {fields, names}, fn
      {key, fingerprint}, {fields, names} when key in @reads ->
        {name, names} = name(fingerprint, steps, names)
        {Map.put(fields, key, name), names}

      {"groups", %{"Of" => fingerprint}}, {fields, names} ->
        {name, names} = name(fingerprint, steps, names)
        {Map.put(fields, "groups", %{"Of" => name}), names}

      _other, acc ->
        acc
    end)
  end

  defp stratum(%{"prelude" => prelude, "recursion" => recursion, "heads" => heads}, named) do
    %{
      "prelude" => prelude |> Enum.map(&step(&1, named)) |> Enum.sort(),
      "heads" =>
        heads
        |> Enum.map(fn %{"parts" => parts} = head ->
          %{head | "parts" => parts |> Enum.map(named) |> Enum.sort()}
        end)
        |> Enum.sort(),
      "recursion" =>
        case recursion do
          :null ->
            :null

          %{"enter" => enter, "feedback" => feedback, "leave" => leave, "body" => body} ->
            %{
              "enter" => enter |> Enum.map(named) |> Enum.sort(),
              "feedback" => feedback |> Enum.map(named) |> Enum.sort(),
              "leave" => leave |> Enum.map(named) |> Enum.sort(),
              "body" => body |> Enum.map(&step(&1, named)) |> Enum.sort()
            }
        end
    }
  end

  defp step(step, named) do
    [{kind, fields}] = Map.to_list(step)

    fields =
      Map.new(fields, fn
        {key, fingerprint} when key in @reads or key == "output" -> {key, named.(fingerprint)}
        {"groups", %{"Of" => fingerprint}} -> {"groups", %{"Of" => named.(fingerprint)}}
        other -> other
      end)

    %{kind => fields}
  end

  defp facts_in_order(%{"facts" => facts} = input) when is_list(facts),
    do: %{input | "facts" => Enum.sort(facts)}

  defp facts_in_order(input), do: input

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
  The state recorded for the commit `sha`, if one was, in the format
  this version reads: a record another version wrote in another format
  is none, and so is one from before records said their format.
  """
  @spec recorded(String.t()) :: {:ok, state()} | :error
  def recorded(sha) do
    with {:ok, binary} <- File.read(Path.join(dir(), sha)) do
      case decode(binary) do
        {:argus_changes, @format, state} when is_map(state) -> {:ok, state}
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
