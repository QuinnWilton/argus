defmodule Argus.FlowLog.Hosted do
  @moduledoc false

  # A Herbrand program solved once on argus's FlowLog: what
  # `Argus.FlowLog.solve/3` does, which is the function to call.
  #
  # It is apart from `Argus.FlowLog` so that no query of the graph has
  # Herbrand in the code it is versioned by. `Argus.FlowLog` is in every
  # solve's version, and names this module only at run time.
  #
  # The steps are Herbrand's (`Herbrand.FlowLog`): the program lowered and
  # written as text, its inputs as the files an engine reads, and the
  # engine's files read back as the program's answer. Between them the
  # text and the inputs are written to a scratch directory, and the
  # program is solved once in an engine of its own. A solve a limit stops
  # answers the limit, and nothing the engine wrote as it stopped is read
  # (`Argus.FlowLog.Engine`, "A commit a limit stops").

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
    deadline = deadline(Keyword.get(opts, :timeout, FlowLog.default_timeout()))

    with {:ok, prepared} <- prepared(program, Keyword.get(opts, :relations, :outputs)) do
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
    with {:ok, prepared} <- prepared(with_inputs(program, opts[:inputs]), :outputs) do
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
  The relations `entry`, or a module it includes, names in an `input`
  (`Herbrand.Rules.inputs/1`), or `:error` for a module that is no rule
  module: read from the modules as compiled, with nothing linked.
  """
  @spec declared_inputs(module()) :: {:ok, [atom()]} | :error
  def declared_inputs(entry) when is_atom(entry) do
    if Herbrand.Rules.rules?(entry), do: {:ok, Herbrand.Rules.inputs(entry)}, else: :error
  rescue
    # A module it includes that is no rule module: the link says so.
    ArgumentError -> :error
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
    %{
      format: FlowLog.Values.format(),
      bound: boundary.bound,
      limited: boundary.limited,
      uncounted: boundary.uncounted,
      outputs:
        Map.new(boundary.outputs, fn {name, {relation, types}} ->
          {name, {relation, Enum.map(types, &column(schema, &1))}}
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
      reads: reads(boundary),
      held: given_relations(boundary, Map.keys(boundary.uncounted))
    }
  end

  # The types a value in an input the program reads may be of, at any
  # depth: a program that only joins two relations on a value holds
  # values, and reads no constructor's rows.
  defp reads(%Herbrand.Values.Boundary{schema: schema, inputs: inputs}) do
    for {_name, {_relation, types, true}} <- inputs,
        type <- types,
        reached <- Schema.reached(schema, type),
        uniq: true do
      reached
    end
    |> Enum.sort()
  end

  # The given relation of each constructor of each type whose given
  # values are counted for the program: the one it reads, or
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
        {:leaf, index, column(schema, type)}
    end
  end

  # What a column holds, at the top of an output's row and inside a
  # value alike: a value by its id, or a scalar as
  # `Argus.FlowLog.Values.scalar/1` reads its type.
  defp column(schema, type) do
    case Schema.kind(schema, type) do
      {kind, name, _} when kind in [:union, :list] -> {:value, name}
      {:scalar, primitive} -> FlowLog.Values.scalar(primitive)
      _other -> :text
    end
  end

  # The program with the rows given to its inputs written into it
  # (`Herbrand.Program.given/2`), the rows read as the host spells them
  # (`given/2`).
  defp with_inputs(program, nil), do: program

  defp with_inputs(%Prepared{}, _rows) do
    raise ArgumentError,
          "`inputs:` writes rows into a program before it is lowered: name the rule module " <>
            "or the linked program, not a prepared one"
  end

  defp with_inputs(entry, rows) when is_atom(entry),
    do: with_inputs(Herbrand.Link.link!(entry), rows)

  defp with_inputs(%Herbrand.Link.Linked{program: program}, rows), do: with_inputs(program, rows)

  # Rows that are none of an input's are the caller's fault here, as
  # `Argus.FlowLog.write/3` says: Herbrand answers what is wrong with
  # them, and argus raises it.
  defp with_inputs(%Herbrand.IR.Program{} = program, rows) do
    case Herbrand.Program.given(program, given(program, rows)) do
      {:ok, given} -> given
      {:error, {:bad_input, message}} -> raise ArgumentError, message
    end
  end

  # Rows as the host spells them (`t:Argus.Analysis.inputs/0`: what a row
  # argus hands out holds for the column, `Argus.FlowLog.Values`, "How a
  # column is spelled") as the rows Herbrand takes
  # (`Herbrand.Program.given/2`), by the types of the program's
  # relations. Only the types host code holds as text differ: a function,
  # a module and a `runs` are read from their text
  # (`Argus.Values.spelled/2`), at the top of a row and inside a value,
  # and an object from the name an extractor gives one, or handed as its
  # value where a rule built it, whose name is not read back.
  #
  # Everything else is left for Herbrand to hold to its type, so a value
  # that is none of its column's is refused there, by the column's name.
  # A function, a module or a `runs` handed as a tuple raises
  # `ArgumentError`: each has one spelling, the text.
  defp given(%Herbrand.IR.Program{statements: statements} = program, rows) when is_map(rows) do
    schema = Schema.new(program)

    fields =
      for %Herbrand.IR.Relation{name: name, fields: fields} <- statements,
          into: %{},
          do: {Herbrand.Name.key(name), fields}

    Map.new(rows, fn {name, rows} ->
      with true <- is_list(rows) and not List.improper?(rows),
           {:ok, fields} <- Map.fetch(fields, Herbrand.Name.key(to_string(name))) do
        {name, Enum.map(rows, &given_row(&1, fields, schema, name))}
      else
        # Rows that are no list, and a relation the program does not
        # declare, are Herbrand's to refuse.
        _not_rows_of_a_relation -> {name, rows}
      end
    end)
  end

  # A row of another shape is Herbrand's to refuse.
  defp given_row(row, fields, schema, relation) do
    if is_list(row) and length(row) == length(fields) do
      Enum.zip_with(row, fields, fn value, %Herbrand.IR.Field{name: field, type: type} ->
        given_value(value, type, schema, "`#{relation}.#{field}`")
      end)
    else
      row
    end
  end

  defp given_value(value, type, schema, place) do
    case Schema.kind(schema, type) do
      {:union, name, constructors} ->
        union(value, spelled_type(schema, name, constructors), constructors, schema, place)

      {:list, _name, element} when is_list(value) ->
        if List.improper?(value),
          do: value,
          else: Enum.map(value, &given_value(&1, element, schema, place))

      {:tuple, fields} when is_tuple(value) and tuple_size(value) == length(fields) ->
        fields
        |> Enum.zip_with(Tuple.to_list(value), fn {_field, type}, value ->
          given_value(value, type, schema, place)
        end)
        |> List.to_tuple()

      _scalar_or_no_value_of_the_type ->
        value
    end
  end

  # A value of a type host code holds as text is read from the text. An
  # object a rule built is handed as its value, as an extractor hands
  # one (`Argus.Values`, "An object"); the other three have the text
  # alone.
  defp union(text, spelled, constructors, schema, place)
       when spelled != nil and is_binary(text) do
    fields(Argus.Values.spelled(spelled, text), constructors, schema, place)
  rescue
    error in ArgumentError ->
      reraise ArgumentError,
              [message: "#{place} holds a value of the type `#{spelled}`: " <> error.message],
              __STACKTRACE__
  end

  defp union(value, spelled, _constructors, _schema, place)
       when spelled in [:func_id, :module, :runs] and is_tuple(value) do
    raise ArgumentError,
          "#{inspect(value)} is given to #{place}, which holds a value of the type " <>
            "`#{spelled}`: one is given as the text a row holds for it (" <>
            spelled_as(spelled) <> "), as `Argus.Values.spelling/2` writes it"
  end

  defp union(value, _spelled, constructors, schema, place),
    do: fields(value, constructors, schema, place)

  defp spelled_as(:func_id), do: "a function's ID, `\"Mod:name/arity\"`"
  defp spelled_as(:module), do: "a module's name, `\"via:Registry\"` or `\"dynamic\"`"
  defp spelled_as(:runs), do: "a function's ID, a module's name or `\"dynamic\"`"

  # The fields of a value handed as a tuple, each read by its type. A
  # tuple that is no value of the type is Herbrand's to refuse.
  defp fields(value, constructors, schema, place)
       when is_tuple(value) and tuple_size(value) > 0 do
    [tag | values] = Tuple.to_list(value)

    case Enum.find(constructors, &(is_atom(tag) and &1.name == Atom.to_string(tag))) do
      %{fields: fields} when length(fields) == length(values) ->
        read =
          Enum.zip_with(fields, values, fn {field, type}, value ->
            given_value(value, type, schema, place <> "'s `#{field}`")
          end)

        List.to_tuple([tag | read])

      _no_constructor_of_the_type ->
        value
    end
  end

  defp fields(value, _constructors, _schema, _place), do: value

  # The type host code holds as text that a program's union is, or
  # `nil`: asked as a solve's reader asks it of a plan
  # (`Argus.FlowLog.Values.decode/2`), so that a row read out is a row
  # that can be given.
  defp spelled_type(schema, name, constructors) do
    outline =
      for %{name: constructor, fields: fields} <- constructors do
        {constructor,
         for {_field, type} <- fields do
           case Schema.kind(schema, type) do
             {:tuple, _fields} -> :record
             _leaf -> column(schema, type)
           end
         end}
      end

    Argus.Values.spelled_type(name, outline)
  end

  # The program prepared to answer `relations`
  # (`t:Herbrand.Elaborated.relations/0`): its outputs, or those and
  # the relations asked for beside them, which are outputs of the
  # program an engine is given.
  defp prepared(%Prepared{} = prepared, :outputs), do: {:ok, prepared}

  defp prepared(%Prepared{}, _relations) do
    raise ArgumentError,
          "`relations:` asks a program for more outputs before it is lowered: name the rule " <>
            "module or the linked program, or prepare it so " <>
            "(`Herbrand.FlowLog.prepare(program, relations: ...)`), not one prepared already"
  end

  # A rule module is the program linked from it. One that does not link
  # raises `Herbrand.Link.Error`, as it does where it is compiled.
  defp prepared(entry, relations) when is_atom(entry),
    do: prepared(Herbrand.Link.trace!(entry), relations)

  # An elaborated program is checked already, and is asked for more as
  # it stands (`Herbrand.Elaborated.answering/2`).
  defp prepared(%Herbrand.Elaborated{} = elaborated, relations) do
    elaborated |> Herbrand.Elaborated.answering(relations) |> Herbrand.FlowLog.prepare()
  end

  # A program is checked once, as it is prepared, and for itself
  # (`interface: false`, where the preparation's own check is of a
  # program an engine hosts): what an engine needs of its inputs and
  # outputs is the engine's to say. A caller that has checked it hands
  # over what the checker answered, and it is not checked again. Only
  # its errors are answered, so every module's are asked for: an error
  # of a library it includes is said as itself.
  defp prepared(program, relations) do
    case Herbrand.FlowLog.prepare(program, interface: false, of: :all, relations: relations) do
      {:error, [%Herbrand.Diagnostic{} | _] = diagnostics} ->
        {:error, {:unchecked, Enum.filter(diagnostics, &Herbrand.Diagnostic.error?/1)}}

      prepared_or_unlowered ->
        prepared_or_unlowered
    end
  end

  # A directory's ids are the program's only when it was written as
  # this version writes one (`Argus.Facts.Format`): asked of a program
  # that reads a value from its inputs.
  defp solve_facts(prepared, {:facts, dir}, _scratch) when is_binary(dir) do
    with %Herbrand.Values.Boundary{} = boundary <- prepared.boundary,
         true <- FlowLog.Values.reads?(plan(boundary)),
         {:error, _} = error <- Argus.Facts.Format.check(dir) do
      error
    else
      _read -> {:ok, dir}
    end
  end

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

  # Nothing a stopped commit wrote is read: the answer is the limit.
  defp committed(_prepared, {:refused, {:limitsize, relation, rows, limit}}, _out),
    do: {:stopped, %{relation: relation, limit: limit, rows: rows}}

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

  defp scratch_dir, do: Argus.Store.scratch!("flowlog_solve")
end
