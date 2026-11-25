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
  program is solved once in an engine of its own. A solve a limit stops
  is read where the engine left it (`Argus.FlowLog.Engine`, "A commit a
  limit stops"): no second solve settles it.
  """

  alias Argus.FlowLog
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.Values.Schema

  @doc "See `Argus.FlowLog.solve/3`."
  @spec solve(
          module()
          | Herbrand.IR.Program.t()
          | Herbrand.Link.Linked.t()
          | Herbrand.Elaborated.t()
          | Prepared.t(),
          Herbrand.Reference.rows() | {:facts, Path.t()},
          keyword()
        ) :: Herbrand.FlowLog.answer()
  def solve(program, inputs, opts \\ []) do
    {prepare, opts} = Keyword.split(opts, [:values])
    deadline = deadline(Keyword.get(opts, :timeout, FlowLog.default_timeout()))

    with {:ok, prepared} <- prepared(program, prepare) do
      dir = scratch_dir()

      try do
        with {:ok, facts} <- solve_facts(prepared, inputs, dir) do
          Herbrand.FlowLog.answer(prepared, run(prepared, facts, dir, opts, deadline))
        end
      after
        File.rm_rf(dir)
      end
    end
  end

  # Every input the program reads, from the directory of facts.
  defp facts_inputs(facts, manifest) do
    Enum.reduce_while(manifest.inputs, {:ok, %{}}, fn %{name: name, file: file}, {:ok, acc} ->
      path = Path.expand(Path.join(facts, file))

      if File.regular?(path, [:raw]) do
        {:cont, {:ok, Map.put(acc, name, path)}}
      else
        {:halt,
         {:error, %Argus.MissingRelationError{relation: name, path: path, reason: :enoent}}}
      end
    end)
  end

  defp bytes(inputs) do
    inputs
    |> Map.values()
    |> Enum.map(fn path ->
      case Argus.RawFile.stat(path) do
        {:ok, %File.Stat{size: size}} -> size
        {:error, _reason} -> 0
      end
    end)
    |> Enum.sum()
  end

  # When a call that may run for `timeout` milliseconds must have
  # answered, on the VM's monotonic clock.
  defp deadline(:infinity), do: :infinity
  defp deadline(timeout), do: System.monotonic_time(:millisecond) + timeout

  # What is left of the call's time for one more solve.
  defp remaining(:infinity), do: {:ok, :infinity}

  defp remaining(deadline) do
    case deadline - System.monotonic_time(:millisecond) do
      left when left > 0 -> {:ok, left}
      _spent -> {:error, :flowlog_timeout}
    end
  end

  @doc "See `Argus.FlowLog.write/3`."
  @spec write(
          module()
          | Herbrand.IR.Program.t()
          | Herbrand.Link.Linked.t()
          | Herbrand.Elaborated.t()
          | Prepared.t(),
          Path.t(),
          keyword()
        ) :: {:ok, Path.t()} | {:error, term()}
  def write(program, path, opts \\ []) do
    with {:ok, prepared} <-
           prepared(with_given(program, opts[:given]), Keyword.take(opts, [:values])) do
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

  @doc "See `Argus.FlowLog.identity/2`."
  @spec identity(module(), keyword()) :: {:ok, term()} | :error
  def identity(entry, opts \\ []) when is_atom(entry) do
    with {:ok, modules} <- Herbrand.Link.digests(entry),
         {:ok, code} <- Roux.Code.digest(lowering(), Keyword.take(opts, [:store])) do
      {:ok, {Enum.sort(modules), code}}
    else
      _unlinked_or_unversioned -> :error
    end
  end

  # The code a written program is made by: this module, and every
  # module of Herbrand's, which names its passes by more than its
  # import tables show. Found among the modules of the applications
  # that hold them, and read each time: a VM that compiles again
  # (`recompile` in a shell, a language server) may hold a pass it did
  # not hold before.
  defp lowering do
    herbrand =
      for app <- [:argus_beam, :herbrand],
          module <- application_modules(app),
          match?("Elixir.Herbrand." <> _, Atom.to_string(module)),
          do: module

    # An identity over this module alone would not move with a pass, and
    # a program lowered by the pass before would be found again.
    if herbrand == [] do
      raise "no application lists a module of Herbrand's (looked in :argus_beam and " <>
              ":herbrand): the code that lowers a rule module cannot be versioned"
    end

    Enum.sort(Enum.uniq([__MODULE__, Herbrand | herbrand]))
  end

  # An application's modules are known once it is loaded, which a VM
  # that only has the code on its path (an escript, a VM given
  # `:code.add_paths/1`) has not done. Loading starts nothing. One the
  # path does not hold (Herbrand's own, while it ships inside argus)
  # lists none.
  defp application_modules(app) do
    _ = Application.load(app)
    Application.spec(app, :modules) || []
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
  The checker's diagnostics of a program it refused
  (`{:unchecked, diagnostics}`), a line each: what
  `Argus.FlowLog.describe_error/1` says of them.
  """
  @spec unchecked([Herbrand.Diagnostic.t()]) :: String.t()
  def unchecked(diagnostics),
    do: Enum.map_join(diagnostics, "\n", &Herbrand.Diagnostic.format/1)

  @doc """
  What reads a solve of a lowered program back, as plain data
  (`t:Argus.FlowLog.Values.plan/0`), from the program's boundary. Made
  here, where a program is lowered, so that the code that reads a solve
  back reaches none of Herbrand's.
  """
  @spec plan(Herbrand.Values.Boundary.t()) :: FlowLog.Values.plan()
  def plan(%Herbrand.Values.Boundary{schema: schema} = boundary) do
    checked = checked(boundary)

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
      checked: checked,
      held: given_relations(boundary, Enum.uniq(checked ++ Map.keys(boundary.uncounted)))
    }
  end

  # The given relation of each constructor of each type whose given
  # values are checked or counted for the program: the one it reads, or
  # the one the lowering would have it read (`type__constructor__given`,
  # `Herbrand.Pass.Constructors`), since a value of a constructor the
  # program reads none of is still a value of the type.
  defp given_relations(%Herbrand.Values.Boundary{schema: schema, given: given}, types) do
    Map.new(types, fn type ->
      {type,
       for constructor <- Schema.constructors(schema, type) do
         Map.get_lazy(given, constructor, fn -> "#{type}__#{constructor.name}__given" end)
       end}
    end)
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

  # The program with the rows given to its inputs written into it
  # (`Herbrand.Program.given/2`).
  defp with_given(program, nil), do: program

  defp with_given(%Prepared{}, _rows) do
    raise ArgumentError,
          "`given:` writes rows into a program before it is lowered: name the rule module " <>
            "or the linked program, not a prepared one"
  end

  defp with_given(entry, rows) when is_atom(entry),
    do: with_given(Herbrand.Link.link!(entry), rows)

  defp with_given(%Herbrand.Link.Linked{program: program}, rows), do: with_given(program, rows)

  defp with_given(%Herbrand.IR.Program{} = program, rows),
    do: Herbrand.Program.given(program, rows)

  defp prepared(%Prepared{} = prepared, _opts), do: {:ok, prepared}

  # A rule module is the program linked from it. One that does not link
  # raises `Herbrand.Link.Error`, as it does where it is compiled.
  defp prepared(entry, opts) when is_atom(entry),
    do: prepared(Herbrand.Link.trace!(entry), opts)

  defp prepared(%Herbrand.Elaborated{} = elaborated, opts),
    do: Herbrand.FlowLog.prepare(elaborated, opts)

  # A program is checked once, here, for itself: what an engine needs of
  # its inputs and outputs is the engine's to say. A caller that has
  # checked it hands over what the checker answered, and it is not
  # checked again.
  defp prepared(program, opts) do
    case Herbrand.Check.check(program, interface: false) do
      {:ok, elaborated} ->
        Herbrand.FlowLog.prepare(elaborated, opts)

      {:error, diagnostics} ->
        {:error, {:unchecked, Enum.filter(diagnostics, &Herbrand.Diagnostic.error?/1)}}
    end
  end

  defp solve_facts(_prepared, {:facts, dir}, _scratch) when is_binary(dir), do: {:ok, dir}

  defp solve_facts(prepared, rows, scratch) when is_map(rows) do
    with {:ok, files} <- Herbrand.FlowLog.inputs(prepared, rows) do
      dir = Path.join(scratch, "facts")
      File.mkdir_p!(dir)
      for {file, rows} <- files, do: File.write!(Path.join(dir, file), Argus.Tsv.encode(rows))
      {:ok, dir}
    end
  end

  # One solve of a prepared program over a directory of facts, in an
  # engine of its own, as Herbrand reads what an engine did
  # (`t:Herbrand.FlowLog.solved/0`). A program whose profile is asked for
  # runs in the generic engine, the one that measures.
  defp run(prepared, facts, scratch, opts, deadline) do
    path = Path.join(scratch, "program.dl")
    out = Path.join(scratch, "out")
    File.mkdir_p!(out)
    File.write!(path, prepared.text)
    opts = if opts[:profile], do: Keyword.put(opts, :engine, :generic), else: opts

    # A call with no time left starts no engine. Starting one is not cut
    # short, and what it took is no longer the commit's.
    with {:ok, _left} <- remaining(deadline),
         {:ok, built} <- FlowLog.engine(path, opts),
         {:ok, given} <- facts_inputs(facts, built.manifest),
         workers = FlowLog.workers(Keyword.get(opts, :workers, :auto), bytes(given)),
         {:ok, engine} <- FlowLog.start_engine(built, Keyword.put(opts, :workers, workers)) do
      try do
        with {:ok, timeout} <- remaining(deadline) do
          committed(prepared, FlowLog.Engine.commit(engine, out, given, %{}, timeout), out)
        end
      after
        FlowLog.Engine.stop(engine)
      end
    end
  end

  # What a commit answered, in Herbrand's words.
  defp committed(prepared, {:ok, %{written: written}}, out),
    do: read_outputs(prepared.manifest, out, written)

  # A stop is read no further than Herbrand reads it: the files it
  # names, of those the engine still vouched for and wrote.
  defp committed(prepared, {:stopped, %{standing: standing, written: written} = stop}, out) do
    read = Enum.filter(Herbrand.FlowLog.stop_files(prepared), &(&1 in written))

    with {:ok, files} <- read_outputs(prepared.manifest, out, read) do
      exceeded = %{relation: stop.relation, limit: stop.limit, rows: stop.rows}
      {:stopped, exceeded, %{standing: standing, files: files}}
    end
  end

  defp committed(_prepared, {:error, _reason} = error, _out), do: error

  # What the engine wrote, as rows of text by file: each output the
  # manifest names among `written`, a `.facts` one included, in the
  # order the engine wrote them (typed rows are sorted by their reader).
  defp read_outputs(manifest, out, written) do
    written = MapSet.new(written)

    manifest.outputs
    |> Enum.filter(&MapSet.member?(written, &1.file))
    |> Enum.reduce_while({:ok, %{}}, fn %{name: name, file: file}, {:ok, files} ->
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
