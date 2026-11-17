defmodule Argus.FlowLog.Values do
  @moduledoc """
  A program's union values at an engine's files: what stands between a
  solve that holds each value as an id and the rows argus reads.

  A Herbrand program with a union or list type is lowered to FlowLog
  text in which a value is a 64-bit id, each constructor a relation of
  the values built with it, and one output, `herbrand__collision`, says
  that two values were given one id (`Herbrand.Pass.Constructors`).
  What reads such a solve back is written beside the program's text as
  its *sidecar*: the file of the program's name with the extension
  `.values` (`sidecar/1`), by whoever lowers the program
  (`Argus.Rules.tree/1` for the shipped ones, `Argus.FlowLog.write/3`
  for a caller's). A program with no sidecar holds no value, and nothing
  here touches its rows.

  The sidecar holds a *plan* (`t:plan/0`): plain data, made from the
  program's boundary where the program is lowered
  (`Argus.FlowLog.Hosted.plan/1`). So this module, which every solve's
  code reaches, reads a solve back with no code of Herbrand's: a query
  of the graph is versioned by the code it reaches, and Herbrand's is
  not to be in it (`Herbrand.BoundaryTest`).

  For a program that has a plan:

    * `handed/2` says which outputs of one program's solve are the rows
      another program is given for the ids it reads from it, so that the
      query graph can route them (`Argus.Graph.Solve`);
    * `stopped/2` reads an engine's stop at a relation the lowering
      holds to a type's `limit:` as the type's;
    * `refused/2` reads the collision and bound outputs of a solve: a
      solve that answers a row of either has no other answer, and the
      query graph fails it (`Argus.Graph.Solve`) before any row of it is
      read or handed on;
    * `decode/2` reads a solve's outputs back as the program's as
      written: each id as the value it stands for (a tuple of the
      constructor's name, as an atom, and its fields; a list for a list;
      a tuple of its fields for a record; an integer for a number inside
      a value; a function's ID for a function), every other column the
      text the engine wrote.
  """

  @typedoc "A solve's rows of text by relation name."
  @type rows :: %{String.t() => [[String.t()]]}

  @typedoc "A value read back (see the moduledoc)."
  @type value :: String.t() | integer() | boolean() | tuple() | [value()]

  @typedoc "What a column of a relation holds: text as it is, or a value of a type by its id."
  @type column :: :text | :number | :bool | {:value, String.t()}

  @typedoc """
  How a constructor's field is made of its relation's columns after the
  id: one column, or a record of fields.
  """
  @type shape :: {:leaf, non_neg_integer(), column()} | {:record, [shape()]}

  @typedoc """
  What a column of a constructor's relation is declared as: the name of
  the union or list type whose ids it holds, or a primitive type's name.
  Ahead of the columns of a constructor of a type with several stands
  what its ids say of it: its place among the type's constructors and
  the bits that hold it (`Herbrand.Values`, "Ids"). Two programs hand a
  constructor's rows on only where these agree (`handed/2`).
  """
  @type declared ::
          {:value, String.t()} | {non_neg_integer(), pos_integer()} | atom() | term()

  @typedoc """
  What reads a solve of a program back:

    * `salt`, `bits` — how the program's ids were computed;
    * `collision`, `bound` — the outputs that say a solve has no answer,
      or `nil`;
    * `limited` — each relation the lowering holds to a type's `limit:`
      (it counts the type's values), by name, with the type;
    * `uncounted` — each type with a `limit:` whose values the program
      holds and builds none of, by name, with the limit: its solve
      counts nothing, so whoever gives it its inputs holds the given
      values of the type to the limit (`check_dir/2`,
      `Argus.Graph.Solve`), as `checked` has them held apart;
    * `outputs` — each output of the program as written, by name: the
      relation that holds its rows, and what each column holds;
    * `types` — each union or list type an output holds, by name:
      whether it is a list, and its constructors, each with the relation
      that holds its rows (`nil` for one nothing builds), its fields'
      shapes and what its relation's columns after the id are declared
      as (`t:declared/0`);
    * `given` — each input that is given a constructor's rows, by name,
      with the type, the constructor and what its columns after the id
      are declared as;
    * `checked` — the types whose given values the program takes as
      checked, by name: every type a value in an input it reads may be
      of, for a program lowered with `given: :checked`
      (`t:Herbrand.Values.given_option/0`), and none for any other. A
      solve of such a program does not look for two given values under
      one id, so whoever gives it its inputs has (`checked/1`);
    * `held` — each type of `checked` and of `uncounted`, by name, with
      the given relation of each of its constructors: where a facts
      directory holds the type's given values (`check_dir/2`), those of
      a constructor the program reads none of among them.
  """
  @type plan :: %{
          salt: non_neg_integer(),
          bits: 1..64,
          collision: String.t() | nil,
          bound: String.t() | nil,
          limited: %{String.t() => String.t()},
          uncounted: %{String.t() => non_neg_integer()},
          outputs: %{String.t() => {String.t(), [column()]}},
          types: %{
            String.t() => %{
              list: boolean(),
              constructors: [
                %{
                  name: String.t(),
                  relation: String.t() | nil,
                  fields: [shape()],
                  columns: [declared()]
                }
              ]
            }
          },
          given: %{String.t() => {String.t(), String.t(), [declared()]}},
          checked: [String.t()],
          held: %{String.t() => [String.t()]}
        }

  @doc """
  The sidecar of the program at `rules_path`.

      iex> Argus.FlowLog.Values.sidecar("rules/analyses/races.dl")
      "rules/analyses/races.values"
  """
  @spec sidecar(Path.t()) :: Path.t()
  def sidecar(rules_path), do: Path.rootname(rules_path) <> ".values"

  @doc "A plan as a sidecar's content."
  @spec pack(plan()) :: String.t()
  def pack(%{outputs: _, types: _} = plan) do
    plan |> :erlang.term_to_binary([:deterministic]) |> Base.encode64()
  end

  @doc """
  The plan of the program at `rules_path`, read from its sidecar:
  `:none` for a program without one, `{:error, {:unreadable_values,
  path, reason}}` for a sidecar that is not one.
  """
  @spec read(Path.t()) :: {:ok, plan()} | :none | {:error, term()}
  def read(rules_path) do
    path = sidecar(rules_path)

    case File.read(path) do
      {:ok, content} -> unpack(path, content)
      {:error, :enoent} -> :none
      {:error, reason} -> {:error, {:unreadable_values, path, reason}}
    end
  end

  defp unpack(path, content) do
    with {:ok, bytes} <- Base.decode64(String.trim(content)),
         {:ok,
          %{
            salt: _,
            bits: _,
            collision: _,
            bound: _,
            limited: %{},
            uncounted: %{},
            outputs: %{},
            types: %{},
            given: %{},
            checked: _,
            held: %{}
          } = plan} <- term(bytes) do
      {:ok, plan}
    else
      _ -> {:error, {:unreadable_values, path, :malformed}}
    end
  end

  # A plan's atoms are this module's own (`t:column/0`, `t:shape/0`, the
  # keys above), so a term that names any other is no plan.
  defp term(bytes) do
    # A column of a constructor's relation is declared by its primitive
    # type's name (`t:declared/0`): atoms of Herbrand's, which a VM that
    # has loaded none of its code may not hold yet.
    _known = primitives()
    {:ok, :erlang.binary_to_term(bytes, [:safe])}
  rescue
    ArgumentError -> :error
  end

  defp primitives do
    [:symbol, :bool, :f32, :f64, :int8, :int16, :int32, :int64] ++
      [:uint8, :uint16, :uint32, :uint64]
  end

  @doc """
  Whether a plan's program holds a value at all: an output or an input
  of it has a column of a union or list type. A program that only
  declares such a type (it includes the types' module and reads no
  relation with a column of one) holds none, and has no sidecar
  (`Argus.Rules.tree/1`).
  """
  @spec holds?(plan()) :: boolean()
  def holds?(%{types: types, given: given, checked: checked, collision: collision, bound: bound}),
    do: types != %{} or given != %{} or checked != [] or collision != nil or bound != nil

  @doc """
  The types whose given values the plan's program takes as checked
  (`t:plan/0`'s `checked`).
  """
  @spec checked(plan()) :: [String.t()]
  def checked(%{checked: checked}), do: checked

  @doc """
  The types whose given values the plan's program leaves to whoever
  gives them to count, each with its limit (`t:plan/0`'s `uncounted`).
  """
  @spec uncounted(plan()) :: %{String.t() => non_neg_integer()}
  def uncounted(%{uncounted: uncounted}), do: uncounted

  @doc """
  How the plan's program computes ids: the salt and the width it was
  lowered with (`t:Argus.Values.ids/0`).
  """
  @spec ids(plan()) :: Argus.Values.ids()
  def ids(%{salt: salt, bits: bits}), do: {salt, bits}

  @doc """
  What a solve of `from`'s program hands a solve of `to`'s that reads
  its outputs as inputs: for each input of `to` that is given a
  constructor's rows, the output of `from` that holds that
  constructor's rows (`Herbrand.Values.handed/2`, over plans).

      {:ok, %{"where__at__given" => "where__at"}}

  A constructor `from` writes no rows of (nothing in it builds one, or
  no output of it holds the type) is left out. The two must compute ids
  alike and declare the constructor alike:

    * `{:error, {:ids, from, to}}` — they were lowered with another salt
      or width, each given as `{salt, bits}`;
    * `{:error, {:declared, type}}` — the constructor's columns differ
      between the two.
  """
  @spec handed(plan(), plan()) ::
          {:ok, %{String.t() => String.t()}}
          | {:error, {:ids, Argus.Values.ids(), Argus.Values.ids()} | {:declared, String.t()}}
  def handed(%{types: types} = from, %{given: given} = to) do
    if ids(from) == ids(to) do
      written =
        for {type, %{constructors: constructors}} <- types,
            constructor <- constructors,
            into: %{},
            do: {{type, constructor.name}, constructor}

      Enum.reduce_while(given, {:ok, %{}}, fn {input, {type, name, columns}}, {:ok, handed} ->
        case Map.get(written, {type, name}) do
          nil -> {:cont, {:ok, handed}}
          %{columns: theirs} when theirs != columns -> {:halt, {:error, {:declared, type}}}
          %{relation: nil} -> {:cont, {:ok, handed}}
          %{relation: relation} -> {:cont, {:ok, Map.put(handed, input, relation)}}
        end
      end)
    else
      {:error, {:ids, ids(from), ids(to)}}
    end
  end

  @doc """
  Hands a solve's values on in a facts directory: for each constructor
  the program's outputs hold, the rows the solve wrote of it (the
  output `relation.csv` in `out_dir`, where `Argus.FlowLog.run/3`'s
  `:output_dir` puts it) are put with the rows `facts_dir` already holds
  of it, in the file a later program is given them from
  (`relation__given.facts`). Each different row is there once, in
  order.

  What a chain of programs over one directory does after each solve
  whose outputs the next programs read, beside moving the published
  relations in: the query graph routes the same rows by digest
  (`handed/2`, `Argus.Graph.Solve`). The solve is one that had an
  answer (`refused/2`); `Argus.FlowLog.run/3` writes nothing for one
  that had none.
  """
  @spec hand_on(plan(), Path.t() | (String.t() -> {:ok, String.t()} | {:error, term()}), Path.t()) ::
          :ok | {:error, term()}
  def hand_on(plan, out_dir, facts_dir) when is_binary(out_dir) do
    hand_on(plan, &read_file(Path.join(out_dir, &1 <> ".csv")), facts_dir)
  end

  # `written` answers the rows the solve wrote of a constructor's
  # relation, as text, for a solve whose outputs are not files of one
  # directory (the query graph's, kept by digest).
  def hand_on(%{types: types}, written, facts_dir) when is_function(written, 1) do
    relations =
      for {_type, %{constructors: constructors}} <- types,
          %{relation: relation} when relation != nil <- constructors,
          do: relation

    Enum.reduce_while(relations, :ok, fn relation, :ok ->
      to = Path.join(facts_dir, relation <> "__given.facts")

      with {:ok, written} <- written.(relation),
           {:ok, held} <- read_file(to),
           :ok <- replace(to, :lists.usort(rows(written) ++ rows(held))) do
        {:cont, :ok}
      else
        {:error, reason} -> {:halt, {:error, {:hand_on_failed, relation, reason}}}
      end
    end)
  end

  defp rows(content), do: String.split(content, "\n", trim: true)

  # A file's text, none for a file that is not there: an output nothing
  # derived, a given relation nothing gave yet.
  defp read_file(path) do
    case File.read(path) do
      {:ok, content} -> {:ok, content}
      {:error, :enoent} -> {:ok, ""}
      {:error, _} = error -> error
    end
  end

  @doc """
  Holds a facts directory's given values to one row for each id, for a
  program that takes them as checked (`t:plan/0`'s `checked`): each
  given relation of each such type (`type__constructor__given.facts`,
  as the plan names them) is read, and two different rows of one under
  one id are `{:error,
  {:value_collision, type, {salt, bits}}}`, the answer a solve that
  looked would give.

  A type whose values the program leaves to be counted (`t:plan/0`'s
  `uncounted`) is held to its limit the same way: the different rows of
  its given relations, each a value, are `{:error, {:value_limit, type, rows,
  limit}}` where they number more, the answer a solve that counted
  would give (`stopped/2`). A collision is answered first.

  `Argus.FlowLog.run/3` asks before every solve of such a program, so a
  directory made by hand is checked as one argus wrote is, and one that
  a stage's values were handed on into (`hand_on/3`) is checked with
  them. Nothing is kept of the answer: the directory is its files, and
  the check is a sort of the given rows.
  """
  @spec check_dir(plan(), Path.t()) ::
          :ok
          | {:error, {:value_collision, String.t(), {non_neg_integer(), 1..64}}}
          | {:error, {:value_limit, String.t(), non_neg_integer(), non_neg_integer()}}
          | {:error, {:unreadable_given, Path.t(), File.posix()}}
  def check_dir(%{checked: types, uncounted: uncounted} = plan, facts_dir) do
    wanted = Enum.uniq(types ++ Map.keys(uncounted))

    with {:ok, given} <- given_contents(plan, wanted, facts_dir) do
      collided =
        Enum.find(types, fn type ->
          Enum.any?(Map.fetch!(given, type), &(Argus.Values.collided([&1]) != nil))
        end)

      past = fn ->
        uncounted
        |> Enum.sort()
        |> Enum.find_value(:ok, fn {type, limit} ->
          rows = given |> Map.fetch!(type) |> Enum.map(&Argus.Values.held([&1])) |> Enum.sum()
          if rows > limit, do: {:error, {:value_limit, type, rows, limit}}
        end)
      end

      case collided do
        nil -> past.()
        type -> {:error, {:value_collision, type, {plan.salt, plan.bits}}}
      end
    end
  end

  # The text of each given relation of each type, by type: the files the
  # plan names (`t:plan/0`'s `held`), so a type whose name another's
  # begins with holds none of that one's. A file that is not there is a
  # constructor nothing gave a value of.
  defp given_contents(%{held: held}, types, facts_dir) do
    Enum.reduce_while(types, {:ok, %{}}, fn type, {:ok, given} ->
      held
      |> Map.fetch!(type)
      |> Enum.reduce_while({:ok, []}, fn relation, {:ok, contents} ->
        path = Path.join(facts_dir, relation <> ".facts")

        case File.read(path) do
          {:ok, content} -> {:cont, {:ok, [content | contents]}}
          {:error, :enoent} -> {:cont, {:ok, contents}}
          {:error, reason} -> {:halt, {:error, {:unreadable_given, path, reason}}}
        end
      end)
      |> case do
        {:ok, contents} -> {:cont, {:ok, Map.put(given, type, contents)}}
        {:error, _} = error -> {:halt, error}
      end
    end)
  end

  # Written aside and renamed, so a reader sees the file whole.
  defp replace(path, lines) do
    aside = path <> ".#{:os.getpid()}-#{System.unique_integer([:positive])}"

    with :ok <- File.write(aside, Enum.map(lines, &[&1, "\n"])) do
      File.rename(aside, path)
    end
  end

  @doc """
  The outputs of a solve that say it has no answer, by relation name:
  the collision output, and the bound output when the program has one.
  """
  @spec refusal_outputs(plan()) :: [String.t()]
  def refusal_outputs(%{collision: collision, bound: bound}),
    do: Enum.reject([collision, bound], &is_nil/1)

  @doc """
  An engine's error as the written program's. A stop at a relation the
  lowering holds to a type's `limit:` (`{:limitsize, relation, rows,
  limit}`, where `relation` counts the type's values) is the type's:
  `{:value_limit, type, rows, limit}`, the program holding more values of
  `type` than its `limit:`. Any other reason is as it was, a relation's
  own `.limitsize` among them.
  """
  @spec stopped(plan(), term()) :: term()
  def stopped(%{limited: limited}, {:limitsize, relation, rows, limit} = reason) do
    case limited do
      %{^relation => type} -> {:value_limit, type, rows, limit}
      _own -> reason
    end
  end

  def stopped(_plan, reason), do: reason

  @doc """
  The error of a solve a limit stopped (`t:Argus.FlowLog.Engine.stop/0`),
  as the written program's: the collision two values under one id made,
  where the engine wrote one as it stopped, or else the limit
  (`stopped/2`).

  Two values under one id make a solve derive rows the definition does
  not, and those rows count toward a limit as any others do. An engine
  that stops at a limit writes what it holds, and the collisions among
  it: a row of them is a row of the whole solve, so the answer is
  `{:value_collision, type, {salt, bits}}`, and where there is none the
  rows that passed the limit were the definition's
  (`docs/herbrand/semantics.md`, "Bounds"). Nothing else of a stop is
  read.

  The collisions are read only where they stand `:whole` or as a
  `:prefix`. The engine withholds them where a rule that builds a value
  negates or counts a relation the stop cut short, and such a stop is
  answered as the limit it names, as every stop was before an engine
  wrote any: wrong only where two values shared an id and the rows they
  made passed the limit ("Identity" gives the chances).

  `files` names each output's file by its relation, and `read` answers
  the rows of one the stop wrote. `plan` is `nil` for a program that
  holds no value.
  """
  @spec halted(
          plan() | nil,
          Argus.FlowLog.Engine.stop(),
          %{String.t() => String.t()},
          (String.t() -> {:ok, [[String.t()]]} | {:error, term()})
        ) :: term()
  def halted(nil, stop, _files, _read), do: Argus.FlowLog.Engine.limit(stop)

  def halted(%{collision: collision} = plan, %{standing: standing} = stop, files, read) do
    limit = stopped(plan, Argus.FlowLog.Engine.limit(stop))
    file = collision && Map.get(files, collision)

    if file != nil and Map.get(standing, file) in [:whole, :prefix] do
      case read.(file) do
        {:ok, []} ->
          limit

        {:ok, rows} ->
          {:value_collision, rows |> Enum.map(&hd/1) |> Enum.min(), ids(plan)}

        {:error, reason} ->
          reason
      end
    else
      limit
    end
  end

  @doc """
  Whether a solve has an answer: `:ok`, or the reason it has none, from
  the rows of its `refusal_outputs/1`.

    * `{:error, {:value_collision, type, {salt, bits}}}` — two values of
      `type` were given one id under the salt and width the program was
      lowered with. No row of the solve means anything. A program and
      facts of a caller's own are written again with another salt; a
      run of argus's shipped programs, which are compiled with theirs,
      has no such setting (`Argus.FlowLog.describe_error/1` says so).
    * `{:error, {:value_bound, type}}` — the solve would have built a
      list of `type` past its `max:`.
  """
  @spec refused(plan(), rows()) ::
          :ok
          | {:error, {:value_collision, String.t(), {non_neg_integer(), 1..64}}}
          | {:error, {:value_bound, String.t()}}
  def refused(%{collision: collision, bound: bound} = plan, rows) when is_map(rows) do
    case {collision && Map.get(rows, collision, []), bound && Map.get(rows, bound, [])} do
      {[[type | _] | _], _reached} -> {:error, {:value_collision, type, {plan.salt, plan.bits}}}
      {_none, [[type | _] | _]} -> {:error, {:value_bound, type}}
      _neither -> :ok
    end
  end

  @doc """
  A solve's outputs as the written program's: each output the program
  declares, by its name, with every id read back as its value and every
  other column left the text it is. The relations that hold the
  constructors' rows and the refusals are the lowering's, and are not
  in the answer.

  `rows` holds the outputs read, by relation name, the constructors'
  among them; an output of the program that is not among them is not
  answered. Raises `ArgumentError` for an id no constructor's row
  holds (the solve's outputs do not hold the value it stands for), and
  for a row whose width is not its output's.
  """
  @spec decode(plan(), rows()) :: {:ok, %{String.t() => [[value()]]}} | {:error, term()}
  def decode(%{outputs: outputs} = plan, rows) when is_map(rows) do
    with :ok <- refused(plan, rows) do
      plan = Map.put(plan, :spelled, spelled(plan))
      tables = tables(plan, rows)

      {:ok,
       for {name, {relation, columns}} <- outputs, is_map_key(rows, relation), into: %{} do
         {name,
          for row <- Map.fetch!(rows, relation) do
            read_row(name, row, columns, plan, tables)
          end}
       end}
    end
  end

  # A row of another width is no row of the program the plan was made
  # for: read column by column it would lose a column, or read one as
  # another type's id.
  defp read_row(_name, row, columns, plan, tables) when length(row) == length(columns),
    do: Enum.zip_with(row, columns, &column(&1, &2, plan, tables))

  defp read_row(name, row, columns, _plan, _tables) do
    raise ArgumentError,
          "relation #{name} expects #{length(columns)} fields, got row #{inspect(row)}"
  end

  # The types of the plan that host code holds as text, by name: the
  # schema's own (`Argus.Values.spelled_type/2`), and none that only
  # has one's name.
  defp spelled(%{types: types}) do
    for {name, %{list: false, constructors: constructors}} <- types,
        outline = for(%{name: name, fields: fields} <- constructors, do: {name, kinds(fields)}),
        type = Argus.Values.spelled_type(name, outline),
        into: %{},
        do: {name, type}
  end

  defp kinds(fields) do
    Enum.map(fields, fn
      {:leaf, _index, kind} -> kind
      {:record, _shapes} -> :record
    end)
  end

  # Each type's rows by id (as the text the engine wrote): the
  # constructor and the row's columns after the id.
  defp tables(plan, rows) do
    Map.new(plan.types, fn {type, %{constructors: constructors}} ->
      {type,
       for %{relation: relation} = constructor <- constructors,
           relation != nil,
           [id | columns] <- Map.get(rows, relation, []),
           into: %{} do
         {id, {constructor, columns}}
       end}
    end)
  end

  defp column(text, :text, _plan, _tables), do: text
  defp column(text, :number, _plan, _tables), do: String.to_integer(text)
  defp column("true", :bool, _plan, _tables), do: true
  defp column("false", :bool, _plan, _tables), do: false

  defp column(id, {:value, type}, plan, tables) do
    %{list: list?} = Map.fetch!(plan.types, type)

    case {list?, id, tables[type]} do
      # The empty list of every list type is the id 0.
      {true, "0", _rows} ->
        []

      {_list?, _id, %{^id => {constructor, columns}}} ->
        fields = Enum.map(constructor.fields, &field(&1, columns, plan, tables))

        cond do
          list? ->
            [head, tail] = fields
            [head | tail]

          # A function is its ID to whoever reads rows, and a module
          # and an object its text (`Argus.Values`, "A function", "A
          # module", "An object"): the schema's own types, and not a
          # program's own under one of their names.
          is_map_key(plan.spelled, type) ->
            Argus.Values.spelling(
              Map.fetch!(plan.spelled, type),
              List.to_tuple([String.to_atom(constructor.name) | fields])
            )

          true ->
            List.to_tuple([String.to_atom(constructor.name) | fields])
        end

      _missing ->
        raise ArgumentError,
              "the id #{id} of type `#{type}` has no constructor row: the solve's outputs " <>
                "do not hold the value it stands for"
    end
  end

  defp field({:leaf, index, kind}, columns, plan, tables),
    do: column(Enum.at(columns, index), kind, plan, tables)

  defp field({:record, shapes}, columns, plan, tables),
    do: shapes |> Enum.map(&field(&1, columns, plan, tables)) |> List.to_tuple()
end
