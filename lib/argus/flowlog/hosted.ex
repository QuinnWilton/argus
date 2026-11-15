defmodule Argus.FlowLog.Hosted do
  @moduledoc """
  A Herbrand program solved once on argus's FlowLog: what
  `Argus.FlowLog.solve/3` does, which is the function to call.

  It is apart from `Argus.FlowLog` so that no query of the graph has
  Herbrand in the code it is versioned by. `Argus.FlowLog` is in every
  solve's version, and names this module only at run time.

  The steps are Herbrand's (`Herbrand.FlowLog`): the program lowered and
  written as text, its inputs as the files an engine reads, and the
  engine's files read back as the program's answer. Between them the
  text and the inputs are written to a scratch directory, and the
  program is run once (`Argus.FlowLog.run/3`).
  """

  alias Argus.FlowLog
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.Values.Schema

  @doc "See `Argus.FlowLog.solve/3`."
  @spec solve(
          module() | Herbrand.IR.Program.t() | Herbrand.Link.Linked.t() | Prepared.t(),
          Herbrand.Reference.rows() | {:facts, Path.t()},
          keyword()
        ) :: Herbrand.FlowLog.answer()
  def solve(program, inputs, opts \\ []) do
    {prepare, opts} = Keyword.split(opts, [:values])

    with {:ok, prepared} <- prepared(program, prepare) do
      dir = scratch_dir()

      try do
        with {:ok, facts} <- solve_facts(prepared, inputs, dir) do
          # A limit the engine stops at is confirmed by solves of the
          # program with its limits gated, over the same facts and the
          # gates' files (`Herbrand.FlowLog.confirm/3`).
          again = fn gated, files -> run(gated, gated_facts(facts, files, dir), dir, opts) end
          Herbrand.FlowLog.confirm(prepared, run(prepared, facts, dir, opts), again)
        end
      after
        File.rm_rf(dir)
      end
    end
  end

  @doc "See `Argus.FlowLog.write/3`."
  @spec write(
          module() | Herbrand.IR.Program.t() | Herbrand.Link.Linked.t() | Prepared.t(),
          Path.t(),
          keyword()
        ) :: {:ok, Path.t()} | {:error, term()}
  def write(program, path, opts \\ []) do
    with {:ok, prepared} <- prepared(program, Keyword.take(opts, [:values])) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, prepared.text)
      sidecar = FlowLog.Values.sidecar(path)

      # A program that declares a union type and holds no value of it
      # (it includes the types and reads no relation with a column of
      # one) has no sidecar, as one that declares none has none.
      with %Herbrand.Values.Boundary{} = boundary <- prepared.boundary,
           plan = plan(boundary),
           true <- FlowLog.Values.holds?(plan) do
        File.write!(sidecar, FlowLog.Values.pack(plan))
      else
        _holds_no_value -> File.rm(sidecar)
      end

      {:ok, path}
    end
  end

  @doc """
  The relations of the program linked from a rule module that hold a
  value, each with the type of each of its columns that holds one
  (`nil` for a column of text): what a tool that shows a program's
  rows, its intermediate relations among them, reads an id back by
  (`Argus.Debug`). A program's outputs alone are in its plan (`plan/1`).
  """
  @spec valued(module()) :: %{String.t() => [String.t() | nil]}
  def valued(entry) when is_atom(entry) do
    program = Herbrand.Link.link!(entry)
    schema = Schema.new(program)

    # An instance's relations are among them, under the names a lowered
    # program gives them, and a column of a type its component declares
    # (`walk.target`) is read as the type that stands for.
    %{relations: relations, types: declared} = Herbrand.Program.instantiate(program)
    types = for {%{name: name, type: type}, _origin} <- declared, into: %{}, do: {name, type}

    for %{name: name, fields: fields} <- relations,
        kinds = Enum.map(fields, &Schema.value(schema, aliased(plain(&1.type), types))),
        Enum.any?(kinds),
        into: %{},
        do: {Herbrand.Pass.flat_name(name), kinds}
  end

  defp plain({lattice, type}) when lattice in [:min, :max, :witness], do: type
  defp plain(type), do: type

  defp aliased({:named, name} = type, types) do
    case types do
      %{^name => {:named, _} = target} -> aliased(target, types)
      _other -> type
    end
  end

  defp aliased(type, _types), do: type

  @doc """
  What reads a solve of a lowered program back, as plain data
  (`t:Argus.FlowLog.Values.plan/0`), from the program's boundary. Made
  here, where a program is lowered, so that the code that reads a solve
  back reaches none of Herbrand's.
  """
  @spec plan(Herbrand.Values.Boundary.t()) :: FlowLog.Values.plan()
  def plan(%Herbrand.Values.Boundary{schema: schema} = boundary) do
    %{
      salt: boundary.salt,
      bits: boundary.bits,
      collision: boundary.collision,
      bound: boundary.bound,
      limited: boundary.limited,
      uncounted: boundary.uncounted,
      outputs:
        Map.new(boundary.outputs, fn {name, {relation, types}} ->
          {name, {relation, Enum.map(types, &top_column(schema, &1))}}
        end),
      types:
        Map.new(boundary.constructors, fn {type, constructors} ->
          {type,
           %{
             list: match?({:list, _, _}, Schema.kind(schema, {:named, type})),
             constructors:
               for %{constructor: constructor, relation: relation} <- constructors do
                 %{
                   name: constructor.name,
                   relation: relation,
                   fields: shapes(schema, constructor),
                   columns: declared(schema, constructor)
                 }
               end
           }}
        end),
      given:
        Map.new(boundary.given, fn {constructor, relation} ->
          {relation, {constructor.type, constructor.name, declared(schema, constructor)}}
        end),
      checked: checked(boundary)
    }
  end

  # The types whose given values the program takes as checked: every
  # union or list type a value in an input it reads may be of, at any
  # depth, for a program lowered so (`t:Herbrand.Values.given_option/0`).
  defp checked(%Herbrand.Values.Boundary{checked: false}), do: []

  defp checked(%Herbrand.Values.Boundary{schema: schema, inputs: inputs}) do
    for {_name, {_relation, types, true}} <- inputs,
        type <- types,
        reached <- Schema.reached(schema, type),
        uniq: true do
      reached
    end
    |> Enum.sort()
  end

  # What each column of a constructor's relation after the id is
  # declared as, after what the id says of the constructor
  # (`t:Argus.FlowLog.Values.declared/0`), as
  # `Herbrand.Values.handed/2` compares two programs' declarations.
  defp declared(schema, constructor) do
    columns =
      for %{type: type} <- Schema.columns(schema, constructor) do
        case Schema.kind(schema, type) do
          {kind, name, _} when kind in [:union, :list] -> {:value, name}
          {:scalar, primitive} -> primitive
          other -> other
        end
      end

    case Schema.tag(schema, constructor) do
      nil -> columns
      {place, width} -> [{place, width} | columns]
    end
  end

  # A column of an output: a value by its id, or the text the engine
  # wrote, which is what a reader of rows has always been given.
  defp top_column(schema, type) do
    case Schema.value(schema, type) do
      nil -> :text
      name -> {:value, name}
    end
  end

  # Each field of a constructor from the columns of its relation
  # (`Herbrand.Values.Schema.columns/2`, a record laid flat).
  defp shapes(schema, constructor) do
    columns = Schema.columns(schema, constructor)

    at =
      Map.new(Enum.with_index(columns), fn {%{path: path, type: type}, index} ->
        {path, {index, type}}
      end)

    for {{_field, type}, index} <- Enum.with_index(constructor.fields),
        do: shape(schema, type, [index], at)
  end

  defp shape(schema, type, path, at) do
    case Schema.kind(schema, type) do
      {:tuple, fields} ->
        {:record,
         for {{_name, type}, index} <- Enum.with_index(fields) do
           shape(schema, type, path ++ [index], at)
         end}

      _leaf ->
        {index, type} = Map.fetch!(at, path)
        {:leaf, index, inner_column(schema, type)}
    end
  end

  # A column inside a value: typed, as a value's field is.
  defp inner_column(schema, type) do
    case Schema.kind(schema, type) do
      {kind, name, _} when kind in [:union, :list] -> {:value, name}
      {:scalar, :symbol} -> :text
      {:scalar, :bool} -> :bool
      {:scalar, float} when float in [:f32, :f64] -> :text
      {:scalar, _integer} -> :number
      _other -> :text
    end
  end

  defp prepared(%Prepared{} = prepared, _opts), do: {:ok, prepared}

  # A rule module is the program linked from it. One that does not link
  # raises `Herbrand.Link.Error`, as it does where it is compiled.
  defp prepared(entry, opts) when is_atom(entry),
    do: prepared(Herbrand.Link.trace!(entry), opts)

  defp prepared(program, opts), do: Herbrand.FlowLog.prepare(program, opts)

  defp solve_facts(_prepared, {:facts, dir}, _scratch) when is_binary(dir), do: {:ok, dir}

  defp solve_facts(prepared, rows, scratch) when is_map(rows) do
    with {:ok, files} <- Herbrand.FlowLog.inputs(prepared, rows) do
      dir = Path.join(scratch, "facts")
      File.mkdir_p!(dir)
      for {file, rows} <- files, do: File.write!(Path.join(dir, file), Argus.Tsv.encode(rows))
      {:ok, dir}
    end
  end

  # One solve of a prepared program over a directory of facts, in a
  # directory of its own under the scratch one.
  defp run(prepared, facts, scratch, opts) do
    dir = Path.join(scratch, "solve_#{System.unique_integer([:positive])}")
    path = Path.join(dir, "program.dl")
    out = Path.join(dir, "out")
    File.mkdir_p!(out)
    File.write!(path, prepared.text)

    facts
    |> FlowLog.run(path, Keyword.put(opts, :output_dir, out))
    |> solved(prepared, out)
  end

  # The facts of the first solve with the gates' files beside them: the
  # first solve's files are linked, since the directory may be a
  # caller's.
  defp gated_facts(facts, files, scratch) do
    dir = Path.join(scratch, "gated_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    for file <- File.ls!(facts), not is_map_key(files, file) do
      File.ln_s!(Path.expand(Path.join(facts, file)), Path.join(dir, file))
    end

    for {file, rows} <- files, do: File.write!(Path.join(dir, file), Argus.Tsv.encode(rows))
    dir
  end

  # What the engine did, in Herbrand's words (`t:Herbrand.FlowLog.solved/0`).
  # Every output the manifest names is read, a `.facts` one included, from
  # the copies `run/3` leaves: it answers the `.csv` ones only, and sorted
  # as text, which is not the order of typed rows.
  defp solved({:ok, _csv}, prepared, out) do
    Enum.reduce_while(prepared.manifest.outputs, {:ok, %{}}, fn %{name: name, file: file},
                                                                {:ok, files} ->
      path = Path.join(out, file)

      case Argus.RawFile.read(path) do
        {:ok, content} ->
          {:cont, {:ok, Map.put(files, file, Argus.Tsv.decode(content))}}

        {:error, reason} ->
          {:halt,
           {:error, %Argus.MissingRelationError{relation: name, path: path, reason: reason}}}
      end
    end)
  end

  defp solved({:error, {:limitsize, relation, rows, limit}}, _prepared, _out),
    do: {:limit, %{relation: relation, limit: limit, rows: rows}}

  defp solved({:error, _reason} = error, _prepared, _out), do: error

  defp scratch_dir do
    dir =
      Path.join(
        System.tmp_dir!(),
        "argus_flowlog_solve_#{:os.getpid()}_#{System.unique_integer([:positive])}"
      )

    File.rm_rf(dir)
    File.mkdir_p!(dir)
    dir
  end
end
