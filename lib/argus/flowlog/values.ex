defmodule Argus.FlowLog.Values do
  @moduledoc false

  # A program's union values at an engine's files: what stands between a
  # solve that holds each value as an id and the rows argus reads.
  #
  # A Herbrand program with a union or list type is lowered to FlowLog
  # text in which a value is a 128-bit id and each constructor a relation
  # of the values built with it (`Herbrand.Pass.Constructors`). Two values
  # are taken never to share an id.
  # What reads such a solve back is written beside the program's text as
  # its *sidecar*: the file of the program's name with the extension
  # `.values` (`sidecar/1`), by whoever lowers the program
  # (`Argus.Rules.tree/0` for the shipped ones, `Argus.FlowLog.write/3`
  # for a caller's). A program with no sidecar holds no value, and nothing
  # here touches its rows.
  #
  # The sidecar holds a *plan* (`t:plan/0`): plain data, made from the
  # program's boundary where the program is lowered
  # (`Argus.FlowLog.Hosted.plan/1`). So this module, which every solve's
  # code reaches, reads a solve back with no code of Herbrand's: a query
  # of the graph is versioned by the code it reaches, and Herbrand's is
  # not to be in it (`Herbrand.BoundaryTest`).
  #
  # For a program that has a plan:
  #
  #   * `handed/2` says which outputs of one program's solve are the rows
  #     another program is given for the ids it reads from it, so that the
  #     query graph can route them (`Argus.Graph.Solve`);
  #   * `stopped/2` reads an engine's stop at a relation the lowering
  #     holds to a type's `bound:` as the type's;
  #   * `refused/2` reads the bound output of a solve: a solve that
  #     answers a row of it has no other answer, and the query graph
  #     fails it (`Argus.Graph.Solve`) before any row of it is
  #     read or handed on;
  #   * `decode/2` reads a solve's outputs back as the program's as
  #     written: each id as the value it stands for (a tuple of the
  #     constructor's name, as an atom, and its fields; a list for a list;
  #     a tuple of its fields for a record; a function's ID for a
  #     function), a number as an integer, a float as a float, and text
  #     as the text the engine wrote.
  #
  # ## How a column is spelled
  #
  # A row argus hands out holds, for each column, what `decode/2` reads
  # there, and nothing else in argus says so: text for text, an integer
  # for a number and a float for a float (`scalar/1`; what a rule
  # computed that is no number is `:nan`, `:infinity` or `:neg_infinity`,
  # as Herbrand's own rows spell them), a value for a union or a list, and for the
  # types host code holds as text (a function, a module, a `runs`, an
  # object) that text (`Argus.Values.spelling/2`). A column at the top of
  # a row is read as one inside a value is. A program with no sidecar
  # holds no value, and its rows are read by the types its text declares
  # (`plain/1`), by the same reader.

  @typedoc "A solve's rows of text by relation name."
  @type rows :: %{String.t() => [[String.t()]]}

  @typedoc "A value read back (see the moduledoc)."
  @type value :: Argus.FlowLog.value()

  @typedoc """
  What a column of a relation holds, and so what a row holds for it:
  text as it is, a number as an integer, a float, a boolean, or a value
  of a type by its id.
  """
  @type column :: :text | :number | :float | :bool | {:value, String.t()}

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

    * `format` — the format of the plan (`format/0`): a sidecar written
      as another is not read;
    * `bound` — the output that says a solve has no answer, or `nil`;
    * `limited` — each relation the lowering holds to a type's `bound:`
      (it counts the type's values), by name, with the type;
    * `uncounted` — each type with a `bound:` whose values the program
      holds and builds none of, by name, with the limit: its solve
      counts nothing, so whoever gives it its inputs holds the given
      values of the type to the limit (`check_dir/2`,
      `Argus.Graph.Solve`);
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
    * `reads` — the types a value in an input the program reads may be
      of, at any depth, by name: a program that reads a value holds
      one, whether or not it reads a constructor's rows (`holds?/1`);
    * `held` — each type of `uncounted`, by name, with
      the given relation of each of its constructors: where a facts
      directory holds the type's given values (`check_dir/2`), those of
      a constructor the program reads none of among them.
  """
  @type plan :: %{
          format: pos_integer(),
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
          reads: [String.t()],
          held: %{String.t() => [String.t()]}
        }

  # 2: ids are 128 bits, and a plan holds no salt, width, collision
  # output or checked types. A sidecar written before holds ids computed
  # another way, and is not one.
  # 3: a column of an output says whether it holds a number, as a column
  # inside a value does. A sidecar written before calls every such column
  # text, and its rows would be read as text.
  # 4: a column of a float type holds a float. A sidecar written before
  # calls it text.
  @format 4

  # The engine's integer types, by the names its manifest gives them,
  # which are Herbrand's too.
  @integers ~w(int8 int16 int32 int64 uint8 uint16 uint32 uint64)
  @floats ~w(f32 f64 float)

  @doc "The format of a plan this code writes and reads."
  @spec format() :: pos_integer()
  def format, do: @format

  @doc """
  What a column that holds no value is read as, by its type's name: a
  primitive type of Herbrand's (`:int32`) or the name an engine's
  manifest gives a column's type (`"int32"`). An integer type is a
  number, a float type a float, `bool` a boolean, and everything else
  the text the engine wrote: text itself, and an id that nothing here
  reads back.

  This is the one place that says how a scalar column is spelled. A
  plan's columns are made by it (`Argus.FlowLog.Hosted.plan/1`,
  `plain/1`), at the top of a row and inside a value alike.

      iex> Argus.FlowLog.Values.scalar(:int32)
      :number

      iex> Argus.FlowLog.Values.scalar("string")
      :text

      iex> Argus.FlowLog.Values.scalar(:f64)
      :float
  """
  @spec scalar(atom() | String.t()) :: :text | :number | :float | :bool
  def scalar(type) when is_atom(type), do: scalar(Atom.to_string(type))
  def scalar(type) when type in @integers, do: :number
  def scalar(type) when type in @floats, do: :float
  def scalar("bool"), do: :bool
  def scalar(type) when is_binary(type), do: :text

  @doc """
  The plan of a program that has no sidecar, from its manifest
  (`Argus.FlowLog.manifest/2`): it holds no value, and each column of
  each of its outputs is read by the type the program's text declares
  it with (`scalar/1`). So a number is an integer in the rows of a rule
  module that declares no union and of text written by hand, as it is
  in every other program's (`decode/2`).

  Raises `ArgumentError` for a manifest that does not say an output's
  columns: one that was not asked of the toolchain's tool.
  """
  @spec plain(Argus.FlowLog.Program.manifest()) :: plan()
  def plain(%{outputs: outputs} = manifest) do
    types =
      for %{name: name, columns: columns} <- Map.get(manifest, :relations, []),
          into: %{},
          do: {name, Enum.map(columns, &scalar(Map.fetch!(&1, "type")))}

    %{
      format: @format,
      bound: nil,
      limited: %{},
      uncounted: %{},
      # A solve's rows are read by the name of each output's file
      # (`Argus.FlowLog.run/3`, `Argus.Graph.Solve.read_outputs/3`).
      outputs:
        Map.new(outputs, fn %{name: name, file: file} ->
          case types do
            %{^name => columns} ->
              {Path.rootname(file), {Path.rootname(file), columns}}

            _unsaid ->
              raise ArgumentError,
                    "the manifest does not say the columns of the output #{name}: its " <>
                      "rows cannot be read by their types"
          end
        end),
      types: %{},
      given: %{},
      reads: [],
      held: %{}
    }
  end

  @doc """
  The sidecar of the program at `rules_path`.

      iex> Argus.FlowLog.Values.sidecar("rules/analyses/races.dl")
      "rules/analyses/races.values"
  """
  @spec sidecar(Path.t()) :: Path.t()
  def sidecar(rules_path), do: Path.rootname(rules_path) <> ".values"

  @doc "A plan as a sidecar's content."
  @spec pack(plan()) :: String.t()
  def pack(%{format: @format, outputs: _, types: _} = plan) do
    plan |> :erlang.term_to_binary([:deterministic]) |> Base.encode64()
  end

  @doc """
  The plan of the program at `rules_path`, read from its sidecar:
  `:none` for a program without one, `{:error, {:unreadable_values,
  path, reason}}` for a sidecar that is not one: `{:format, found}` for
  a plan written by another version (its format, or `:none` for one
  from before a plan said its format), which reads a solve back
  another way.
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
            format: @format,
            bound: _,
            limited: %{},
            uncounted: %{},
            outputs: %{},
            types: %{},
            given: %{},
            reads: reads,
            held: %{}
          } = plan}
         when is_list(reads) <- term(bytes) do
      {:ok, plan}
    else
      # A plan of another version: one that says another format, or one
      # written before a plan said any.
      {:ok, %{format: other}} when other != @format ->
        {:error, {:unreadable_values, path, {:format, other}}}

      {:ok, %{outputs: _, types: _} = plan} when not is_map_key(plan, :format) ->
        {:error, {:unreadable_values, path, {:format, :none}}}

      _ ->
        {:error, {:unreadable_values, path, :malformed}}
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
      [:uint8, :uint16, :uint32, :uint64, :id128]
  end

  @doc """
  Whether a plan's program holds a value at all: an output or an input
  of it has a column of a union or list type. A program that only
  declares such a type (it includes the types' module and reads no
  relation with a column of one) holds none, and has no sidecar
  (`Argus.Rules.tree/0`).
  """
  @spec holds?(plan()) :: boolean()
  def holds?(%{types: types, given: given, reads: reads, bound: bound}),
    do: types != %{} or given != %{} or reads != [] or bound != nil

  @doc """
  Whether a plan's program reads a value from its inputs: an input of
  it has a column of a union or list type, or is a constructor's given
  rows. Such a program reads ids it did not compute, and they are its
  own only in facts written as it computes them
  (`Argus.Facts.Format`).
  """
  @spec reads?(plan()) :: boolean()
  def reads?(%{given: given, reads: reads}), do: given != %{} or reads != []

  @doc """
  The types whose given values the plan's program leaves to whoever
  gives them to count, each with its limit (`t:plan/0`'s `uncounted`).
  """
  @spec uncounted(plan()) :: %{String.t() => non_neg_integer()}
  def uncounted(%{uncounted: uncounted}), do: uncounted

  @doc """
  What a solve of `from`'s program hands a solve of `to`'s that reads
  its outputs as inputs: for each input of `to` that is given a
  constructor's rows, the output of `from` that holds that
  constructor's rows (`Herbrand.Values.handed/2`, over plans).

      {:ok, %{"where__at__given" => "where__at"}}

  A constructor `from` writes no rows of (nothing in it builds one, or
  no output of it holds the type) is left out. The two must declare the
  constructor alike: `{:error, {:declared, type}}` where its columns
  differ between the two.
  """
  @spec handed(plan(), plan()) ::
          {:ok, %{String.t() => String.t()}} | {:error, {:declared, String.t()}}
  def handed(%{types: types}, %{given: given}) do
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
  Holds a facts directory to what a program that holds values asks of
  it, before a solve over it.

  The directory says this version's format (`Argus.Facts.Format`),
  where the program reads a value from it (`reads?/1`): one that says
  another, or none, holds ids computed another way than the program
  computes them, and is `{:error, {:facts_format, dir, found}}`. A
  program that builds values and is given none reads no id, and any
  directory of its inputs' text will do.

  Its given values are within their types' limits, for a program that
  leaves them to be counted (`t:plan/0`'s `uncounted`): each given
  relation of each such type (`type__constructor__given.facts`, as the
  plan names them) is read, and the different rows of them, each a
  value, are `{:refused, {:value_limit, type, rows, limit}}` where they
  number more than the type's limit, the answer a solve that counted
  would give (`stopped/2`).

  `Argus.FlowLog.run/3` asks before every solve of such a program, so a
  directory made by hand is held as one argus wrote is, and one that
  a stage's values were handed on into (`hand_on/3`) is counted with
  them. Nothing is kept of the answer: the directory is its files, and
  the count is a sort of the given rows.
  """
  @spec check_dir(plan(), Path.t()) ::
          :ok
          | {:error, {:facts_format, Path.t(), Argus.Facts.Format.found()}}
          | {:refused, {:value_limit, String.t(), non_neg_integer(), non_neg_integer()}}
          | {:error, {:unreadable_given, Path.t(), File.posix()}}
  def check_dir(%{uncounted: uncounted} = plan, facts_dir) do
    with :ok <- format(plan, facts_dir),
         {:ok, given} <- given_contents(plan, Map.keys(uncounted), facts_dir) do
      uncounted
      |> Enum.sort()
      |> Enum.find_value(:ok, fn {type, limit} ->
        rows = given |> Map.fetch!(type) |> Enum.map(&Argus.Values.held([&1])) |> Enum.sum()
        if rows > limit, do: {:refused, {:value_limit, type, rows, limit}}
      end)
    end
  end

  defp format(plan, facts_dir),
    do: if(reads?(plan), do: Argus.Facts.Format.check(facts_dir), else: :ok)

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
  the bound output, when the program has one.
  """
  @spec refusal_outputs(plan()) :: [String.t()]
  def refusal_outputs(%{bound: nil}), do: []
  def refusal_outputs(%{bound: bound}), do: [bound]

  @doc """
  An engine's refusal as the written program's. A stop at a relation
  the lowering holds to a type's `bound:` (`{:limitsize, relation, rows,
  limit}`, where `relation` counts the type's values) is the type's:
  `{:value_limit, type, rows, limit}`, the program holding more values of
  `type` than its `bound:`. A relation's own `.limitsize` is as it was.
  """
  @spec stopped(plan(), Argus.FlowLog.Refusal.t()) :: Argus.FlowLog.Refusal.t()
  def stopped(%{limited: limited}, {:limitsize, relation, rows, limit} = refusal) do
    case limited do
      %{^relation => type} -> {:value_limit, type, rows, limit}
      _own -> refusal
    end
  end

  @doc """
  Whether a solve has an answer: `:ok`, or the reason it has none, from
  the rows of its `refusal_outputs/1`: `{:refused, {:value_bound, type}}`
  where the solve would have built a list of `type` past its `max:`.
  """
  @spec refused(plan(), rows()) :: :ok | {:refused, {:value_bound, String.t()}}
  def refused(%{bound: bound}, rows) when is_map(rows) do
    case bound && Map.get(rows, bound, []) do
      [[type | _] | _] -> {:refused, {:value_bound, type}}
      _none -> :ok
    end
  end

  @doc """
  A solve's outputs as the written program's: each output the program
  declares, by its name, with every id read back as its value, every
  number as an integer and every column of text left the text it is
  (the moduledoc, "How a column is spelled"). The relations that hold
  the constructors' rows and the refusals are the lowering's, and are
  not in the answer.

  `rows` holds the outputs read, by relation name, the constructors'
  among them; an output of the program that is not among them is not
  answered. Raises `ArgumentError` for an id no constructor's row
  holds (the solve's outputs do not hold the value it stands for), and
  for a row whose width is not its output's.
  """
  @spec decode(plan(), rows()) ::
          {:ok, %{String.t() => [[value()]]}} | {:refused, {:value_bound, String.t()}}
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
  defp column(text, :number, _plan, _tables), do: number!(text)
  defp column(text, :float, _plan, _tables), do: float!(text)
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

  # A number the engine wrote: its digits, and nothing else.
  defp number!(text) do
    case Integer.parse(text) do
      {integer, ""} -> integer
      _other -> raise ArgumentError, "expected a number in a column of one, got #{inspect(text)}"
    end
  end

  # A float the engine wrote: a decimal with no exponent, or one of the
  # three that are no number, which a rule can compute (a division by
  # zero) and no given row holds. An engine writes its zero unsigned.
  defp float!("NaN"), do: :nan
  defp float!("inf"), do: :infinity
  defp float!("-inf"), do: :neg_infinity

  defp float!(text) do
    case Float.parse(text) do
      {float, ""} -> float
      _other -> raise ArgumentError, "expected a float in a column of one, got #{inspect(text)}"
    end
  end

  defp field({:leaf, index, kind}, columns, plan, tables),
    do: column(Enum.at(columns, index), kind, plan, tables)

  defp field({:record, shapes}, columns, plan, tables),
    do: shapes |> Enum.map(&field(&1, columns, plan, tables)) |> List.to_tuple()
end
