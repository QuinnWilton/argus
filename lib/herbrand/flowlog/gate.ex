defmodule Herbrand.FlowLog.Gate do
  @moduledoc """
  A lowered program with its limits taken out of the engine's hands, for
  a host that must know whether a limit a solve stopped at was the
  program's own or the work of two values under one id
  (`Herbrand.FlowLog.confirm/3`).

  An engine that stops at a limit answers no output, the output of
  collisions among them, so a stop cannot say whether the rows that
  passed the limit were rows of the definition
  (`docs/herbrand/semantics.md`, "Bounds"). The gated program never
  stops. Each relation the lowered program holds to a number of rows
  (`.limitsize`) is derived only for the rows an input allows, and the
  rows its rules would derive are written out:

      .limitsize reach(n=3)                 reach__wanted(x, y) :- reach(x, z), edge(z, y).
      reach(x, y) :- reach(x, z), edge(z, y).   reach(x, y) :- reach(x, z), edge(z, y), reach__allowed(x, y).

  A solve of it ends whatever the program builds, because a relation
  grows only as far as it is allowed, and its outputs are all there:
  the collisions, the rows each limited relation holds, and the rows
  each wants. `settle/2` solves it again and again, allowing each
  relation the rows it wanted until none wants more or one holds more
  than its limit.

  ## Why each solve can be believed

  Every row a gated solve derives is one the lowered program derives
  without its limits: a rule only loses bindings to its gate. What a
  gate must not do is let a rule read as complete a relation that is
  not, so a rule that negates or counts a relation, or reads a lattice
  relation's value from outside its recursion, is held back until
  every limited relation that one depends on wants nothing more
  (`herbrand__done`). So in a solve that finds no collision, every row
  is a row of the definition: a relation that holds more rows than its
  limit there has passed it by the definition, and a solve in which no
  relation wants more is the lowered program's whole answer.

  A solve that finds a collision answers the collision, whatever else
  it holds.

  Documented, not promised: the gated program's shape follows the
  lowering's, and a release that changes one may change the other.
  """

  alias Herbrand.FlowLog
  alias Herbrand.FlowLog.Emit
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.IR
  alias Herbrand.Program
  alias Herbrand.Values
  alias Herbrand.Values.Schema

  @done "herbrand__done"

  @enforce_keys [:prepared, :relations, :done]
  defstruct [:prepared, :relations, :done]

  @typedoc """
  A relation the lowered program holds to `limit` rows: the file its
  allowed rows are read from (`nil` for a relation with no column but
  lattice ones, which holds one row and needs no gate), the files its
  wanted rows and its own rows are written to, the limited relations
  it depends on (`needs`), and those of them that do not depend on it
  (`below`: the others are of its own recursion).
  """
  @type relation :: %{
          relation: String.t(),
          limit: non_neg_integer(),
          allowed: String.t() | nil,
          wanted: String.t() | nil,
          held: String.t(),
          needs: [String.t()],
          below: [String.t()]
        }

  @typedoc """
  A gated program: `prepared` is what an engine is given (its text, and
  a manifest that names the gates' files among the inputs and outputs),
  `relations` the gates, and `done` the file of the relations that want
  nothing more, or `nil` where no rule waits for one.
  """
  @type t :: %__MODULE__{
          prepared: Prepared.t(),
          relations: [relation()],
          done: String.t() | nil
        }

  @typedoc """
  Solves the gated program: `prepared` over the inputs the first solve
  was given and the rows of `files`, each a file the gated program's
  manifest names among its inputs.
  """
  @type solve :: (Prepared.t(), FlowLog.files() -> FlowLog.solved())

  @doc "The name of the input that holds the limited relations that want nothing more."
  @spec done() :: String.t()
  def done, do: @done

  @doc "The gated program of a prepared one."
  @spec gate(Prepared.t()) :: t()
  def gate(%Prepared{lowered: %IR.Program{statements: statements}} = prepared) do
    declared =
      for %IR.Relation{name: name} = relation <- statements,
          into: %{},
          do: {key(name), relation}

    schema = Schema.new(prepared.lowered)

    derived =
      for %IR.Rule{heads: heads} <- statements,
          %IR.Atom{relation: name} <- heads,
          into: %{},
          do: {key(name), true}

    limited =
      for %IR.Limit{relation: name, rows: rows} <- statements,
          is_map_key(derived, key(name)),
          %IR.Relation{} = relation <- [declared[key(name)]],
          into: %{} do
        {key(name), %{relation: relation, limit: rows, keys: keys(relation, schema)}}
      end

    gated = Enum.flat_map(statements, &gated(&1, limited))
    graph = graph(gated)
    reaching = Map.new(limited, fn {key, _limited} -> {key, reaching(graph, allowed(key))} end)
    taint = fn name -> for {key, from} <- reaching, is_map_key(from, key(name)), do: key end

    {guarded, waits?} =
      Enum.map_reduce(gated, false, fn statement, waits? ->
        {statement, waited?} = guarded(statement, declared, graph, taint, limited)
        {statement, waits? or waited?}
      end)

    gates = for({_key, limited} <- Enum.sort(limited), do: declarations(limited))
    program = %IR.Program{statements: waited(waits?) ++ Enum.concat(gates) ++ guarded}
    # A gate's relations are named for the relation they gate, and a
    # program may declare one under such a name.
    Herbrand.Pass.distinct!(program)
    manifest = Program.manifest!(program)

    %__MODULE__{
      prepared: %{prepared | text: Emit.emit(program), manifest: manifest, lowered: program},
      relations: relations(limited, taint, manifest),
      done: file(manifest.inputs, @done)
    }
  end

  # The input of the relations that want nothing more, where a rule
  # waits for one.
  defp waited(false), do: []

  defp waited(true) do
    [
      %IR.Relation{
        name: @done,
        fields: [%IR.Field{name: "relation", type: :symbol}],
        mode: :mutable
      },
      %IR.Input{relation: @done}
    ]
  end

  defp file(list, name) do
    Enum.find_value(list, fn %{name: found, file: file} ->
      if key(found) == key(name), do: file
    end)
  end

  defp relations(limited, taint, manifest) do
    for {key, %{relation: %IR.Relation{name: name}, limit: limit, keys: keys}} <-
          Enum.sort(limited) do
      needs = for other <- taint.(name), other != key, do: other

      %{
        relation: name,
        limit: limit,
        allowed: if(keys != [], do: file(manifest.inputs, allowed(name))),
        wanted: if(keys != [], do: file(manifest.outputs, wanted(name))),
        held: file(manifest.outputs, held(name)),
        needs: for(other <- needs, do: limited[other].relation.name),
        below:
          for(
            other <- needs,
            key not in taint.(limited[other].relation.name),
            do: limited[other].relation.name
          )
      }
    end
  end

  @doc """
  Solves a gated program to its answer, as an engine's
  (`t:Herbrand.FlowLog.solved/0`): the files of a solve in which no
  limited relation wants a row more, which is the lowered program's
  whole answer; `{:limit, exceeded}` for a relation that holds more
  rows than its limit in a solve that found no collision; or the files
  of the first solve that found a collision or a list past its bound,
  which `Herbrand.FlowLog.answer/2` reads as that.
  """
  @spec settle(t(), solve()) :: FlowLog.solved()
  def settle(%__MODULE__{} = gate, solve) when is_function(solve, 2),
    do: settle(gate, solve, Map.new(gate.relations, &{&1.relation, %{}}), %{})

  # `allowed` is each relation's allowed rows and `done` the relations
  # that want nothing more, plain maps as sets: dialyzer reads a
  # `MapSet` threaded through this recursion as a broken opaque term.
  defp settle(gate, solve, allowed, done) do
    with {:ok, files} <- solve.(gate.prepared, files(gate, allowed, done)),
         :ok <- refused(gate.prepared, files),
         :ok <- within(gate, files) do
      more = Map.new(gate.relations, &{&1.relation, more(&1, files, allowed)})

      # A relation wants nothing more only in a solve whose rules were
      # not waiting for a relation below it.
      complete =
        for %{relation: name, below: below} <- gate.relations,
            more[name] == [],
            Enum.all?(below, &is_map_key(done, &1)),
            into: done,
            do: {name, true}

      now_done = closed(gate.relations, complete)

      cond do
        map_size(now_done) == length(gate.relations) ->
          {:ok, files}

        Enum.all?(more, fn {_name, new} -> new == [] end) and now_done == done ->
          {:error, {:unsettled, Enum.map(gate.relations, & &1.relation)}}

        true ->
          allowed =
            Map.new(allowed, fn {name, rows} ->
              {name, Enum.reduce(more[name], rows, &Map.put(&2, &1, true))}
            end)

          settle(gate, solve, allowed, now_done)
      end
    else
      {:refused, files} -> {:ok, files}
      other -> other
    end
  end

  # The rows a relation wants and is not allowed, as many as bring it
  # one row past its limit.
  defp more(%{relation: name, limit: limit, held: held, wanted: wanted}, files, allowed) do
    room = limit + 1 - length(Map.get(files, held, []))
    wanted = if wanted, do: Map.get(files, wanted, []), else: []

    wanted
    |> Enum.reject(&is_map_key(allowed[name], &1))
    |> Enum.uniq()
    |> Enum.sort()
    |> Enum.take(max(room, 0))
  end

  # The gates' input files: each relation's allowed rows, and the
  # relations that want nothing more.
  defp files(gate, allowed, done) do
    rows =
      for %{relation: name, allowed: file} when file != nil <- gate.relations,
          into: %{},
          do: {file, allowed[name] |> Map.keys() |> Enum.sort()}

    if gate.done,
      do: Map.put(rows, gate.done, for(name <- done |> Map.keys() |> Enum.sort(), do: [name])),
      else: rows
  end

  # A solve that found a collision, or a list past its bound, has that
  # for its answer: its files are handed back to be read as such.
  defp refused(%Prepared{boundary: nil}, _files), do: :ok

  defp refused(%Prepared{boundary: boundary, manifest: manifest}, files) do
    rows =
      for name <- [boundary.collision, boundary.bound],
          name != nil,
          %{name: ^name, file: file} <- manifest.outputs,
          into: %{},
          do: {name, Map.get(files, file, [])}

    case Values.refused(rows, boundary) do
      :ok -> :ok
      _refused -> {:refused, files}
    end
  end

  defp within(gate, files) do
    Enum.find_value(gate.relations, :ok, fn %{relation: name, limit: limit, held: held} ->
      rows = length(Map.get(files, held, []))
      if rows > limit, do: {:limit, %{relation: name, limit: limit, rows: rows}}
    end)
  end

  # The relations that want nothing more and depend on none that does:
  # the largest such set, so that relations of one recursion are done
  # together.
  defp closed(relations, complete) do
    kept =
      for %{relation: name, needs: needs} <- relations,
          is_map_key(complete, name),
          Enum.all?(needs, &is_map_key(complete, &1)),
          into: %{},
          do: {name, true}

    if kept == complete, do: kept, else: closed(relations, kept)
  end

  # ---------------------------------------------------------------------------
  # The gated program
  # ---------------------------------------------------------------------------

  defp key(name), do: String.downcase(name)
  defp allowed(name), do: name <> "__allowed"
  defp wanted(name), do: name <> "__wanted"
  defp held(name), do: name <> "__held"

  # A limited relation's rows are counted by its columns that are no
  # lattice's ("Limits"), and those are what a gate allows. A gate's
  # files hold text and numbers, so a record's components are columns
  # of their own there: each key column is its leaves, by where each
  # stands in it.
  defp keys(%IR.Relation{name: name, fields: fields}, schema) do
    for {%IR.Field{name: field, type: type}, index} <- Enum.with_index(fields),
        not match?({kind, _of} when kind in [:min, :max], type) do
      {index, shape(type, field, schema, name)}
    end
  end

  # A column as a gate's files hold it: `{:leaf, field}` for one that
  # is text or a number, `{:record, shapes}` for a record's components.
  # What a type is, is the schema's to say, as it is for every other
  # reader: a name of a name of a record is a record, and a name of
  # `bool` is a boolean.
  defp shape(type, field, schema, relation) do
    case Schema.kind(schema, type) do
      {:tuple, components} ->
        {:record,
         for {component, type} <- components do
           shape(type, field <> "__" <> component, schema, relation)
         end}

      {:scalar, :bool} ->
        raise ArgumentError,
              "`#{relation}` is held to a limit and its column `#{field}` is a boolean, " <>
                "which no file of an engine holds: its limit cannot be gated"

      _text_or_number ->
        {:leaf, %IR.Field{name: field, type: type}}
    end
  end

  defp flat({:leaf, field}), do: [field]
  defp flat({:record, shapes}), do: Enum.flat_map(shapes, &flat/1)

  defp declarations(%{relation: %IR.Relation{name: name, fields: fields}, keys: keys}) do
    columns = Enum.flat_map(keys, fn {_index, shape} -> flat(shape) end)

    if columns == [] do
      # A relation of lattice columns alone holds one row, and is
      # written as it is.
      [
        %IR.Relation{name: held(name), fields: fields},
        %IR.Output{relation: held(name)},
        %IR.Rule{
          heads: [%IR.Atom{relation: held(name), args: variables(fields)}],
          body: [%IR.Atom{relation: name, args: variables(fields)}]
        }
      ]
    else
      at = Map.new(keys)

      {args, {equalities, _count}} =
        fields
        |> Enum.with_index()
        |> Enum.map_reduce({[], 0}, fn {_field, index}, acc ->
          case at do
            %{^index => shape} -> spread(%IR.Var{name: "herbrand__column#{index}"}, shape, acc)
            _lattice -> {{%IR.Wildcard{}, []}, acc}
          end
        end)

      [
        %IR.Relation{name: allowed(name), fields: columns, mode: :mutable},
        %IR.Input{relation: allowed(name)},
        %IR.Relation{name: wanted(name), fields: columns},
        %IR.Output{relation: wanted(name)},
        %IR.Relation{name: held(name), fields: columns},
        %IR.Output{relation: held(name)},
        %IR.Rule{
          heads: [%IR.Atom{relation: held(name), args: Enum.flat_map(args, &elem(&1, 1))}],
          body:
            [%IR.Atom{relation: name, args: Enum.map(args, &elem(&1, 0))}] ++
              Enum.reverse(equalities)
        }
      ]
    end
  end

  defp variables(fields),
    do:
      for(
        {_field, index} <- Enum.with_index(fields),
        do: %IR.Var{name: "herbrand__column#{index}"}
      )

  # A column's value with the values of its leaves: itself where it is
  # one, and for a record its components, taken out of it by an
  # equality with the record of them where the value does not spell
  # them. `acc` is the equalities so far and the variables made.
  defp spread(value, {:leaf, _field}, {equalities, count} = acc) do
    # A value a head computes is named, so that a gate's atom holds
    # variables and constants.
    if simple?(value) do
      {{value, [value]}, acc}
    else
      var = %IR.Var{name: "herbrand__part#{count}"}
      equal = %IR.Compare{op: :eq, left: var, right: value}
      {{value, [var]}, {[equal | equalities], count + 1}}
    end
  end

  defp spread(%IR.Tuple{elements: elements} = value, {:record, shapes}, acc) do
    {parts, acc} =
      elements
      |> Enum.zip(shapes)
      |> Enum.map_reduce(acc, fn {element, shape}, acc -> spread(element, shape, acc) end)

    {{value, Enum.flat_map(parts, &elem(&1, 1))}, acc}
  end

  defp spread(value, {:record, shapes}, {equalities, count}) do
    {parts, count} =
      Enum.map_reduce(shapes, count, fn _shape, count ->
        {%IR.Var{name: "herbrand__part#{count}"}, count + 1}
      end)

    equal = %IR.Compare{op: :eq, left: value, right: %IR.Tuple{elements: parts}}

    {spreads, acc} =
      parts
      |> Enum.zip(shapes)
      |> Enum.map_reduce({[equal | equalities], count}, fn {part, shape}, acc ->
        spread(part, shape, acc)
      end)

    {{value, Enum.flat_map(spreads, &elem(&1, 1))}, acc}
  end

  # A limit is the host's to count. A rule that derives a limited
  # relation derives all its heads where the relation's row is allowed:
  # a value built beside the row has its constructor's row with it or
  # not at all, so no row holds an id that no constructor's row spells.
  defp gated(%IR.Limit{relation: name} = limit, limited),
    do: if(is_map_key(limited, key(name)), do: [], else: [limit])

  defp gated(%IR.Rule{heads: heads, body: body} = rule, limited) do
    gates =
      for %IR.Atom{relation: name, args: args} <- heads,
          %{relation: relation, keys: [_ | _] = keys} <- [limited[key(name)]] do
        values = positional(args, relation)
        {name, for({index, shape} <- keys, do: {Enum.at(values, index), shape})}
      end

    if gates == [] do
      [rule]
    else
      {gates, {equalities, _count}} =
        Enum.map_reduce(gates, {[], 0}, fn {name, columns}, acc ->
          {args, acc} =
            Enum.map_reduce(columns, acc, fn {value, shape}, acc ->
              spread(value, shape, acc)
            end)

          {{name, Enum.flat_map(args, &elem(&1, 1))}, acc}
        end)

      body = body ++ Enum.reverse(equalities)

      wants =
        for {name, args} <- gates do
          %IR.Rule{heads: [%IR.Atom{relation: wanted(name), args: args}], body: body}
        end

      allows = for {name, args} <- gates, do: %IR.Atom{relation: allowed(name), args: args}
      wants ++ [%{rule | body: body ++ allows}]
    end
  end

  defp gated(statement, _limited), do: [statement]

  defp positional({:named, named}, %IR.Relation{fields: fields}) do
    for %IR.Field{name: field} <- fields do
      case List.keyfind(named, field, 0) do
        {^field, value} -> value
        nil -> %IR.Wildcard{}
      end
    end
  end

  defp positional(args, _relation) when is_list(args), do: args

  defp simple?(%struct{}), do: struct in [IR.Var, IR.Int, IR.Str, IR.Float, IR.Bool]

  # What each relation's rules read, of any literal.
  defp graph(statements) do
    for %IR.Rule{heads: heads, body: body} <- statements,
        %IR.Atom{relation: head} <- heads,
        {_how, read} <- IR.body_references(body) ++ IR.head_references(heads),
        reduce: %{} do
      graph -> Map.update(graph, key(head), [key(read)], &[key(read) | &1])
    end
  end

  # The relations that depend on `target`, itself among them.
  defp reaching(graph, target) do
    readers =
      for {head, reads} <- graph, read <- reads, reduce: %{} do
        readers -> Map.update(readers, read, [head], &[head | &1])
      end

    walk([key(target)], readers, %{})
  end

  defp walk([], _edges, seen), do: seen

  defp walk([node | rest], edges, seen) when is_map_key(seen, node), do: walk(rest, edges, seen)

  defp walk([node | rest], edges, seen),
    do: walk(Map.get(edges, node, []) ++ rest, edges, Map.put(seen, node, true))

  # A rule that reads a relation as complete (negated, counted, or a
  # lattice's value from outside its recursion) waits for every limited
  # relation that one depends on.
  defp guarded(%IR.Rule{heads: heads, body: body} = rule, declared, graph, taint, limited) do
    whole =
      for {how, read} <- IR.body_references(body) ++ IR.head_references(heads),
          how != :positive or final?(read, heads, declared, graph),
          uniq: true,
          do: read

    waits =
      for read <- whole,
          gate <- taint.(read),
          uniq: true,
          do: %IR.Atom{relation: @done, args: [%IR.Str{value: limited[gate].relation.name}]}

    {%{rule | body: body ++ waits}, waits != []}
  end

  defp guarded(statement, _declared, _graph, _taint, _limited), do: {statement, false}

  # A lattice relation read by a rule outside its recursion is read for
  # its final values.
  defp final?(read, heads, declared, graph) do
    lattice? =
      case declared[key(read)] do
        %IR.Relation{fields: fields} ->
          Enum.any?(fields, &match?({kind, _of} when kind in [:min, :max], &1.type))

        nil ->
          false
      end

    lattice? and
      not Enum.any?(heads, fn %IR.Atom{relation: head} ->
        is_map_key(walk([key(read)], graph, %{}), key(head))
      end)
  end
end
