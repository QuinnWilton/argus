defmodule Herbrand.FlowLog.Prepared do
  @moduledoc """
  A program made ready for FlowLog (`Herbrand.FlowLog.prepare/1`).

    * `text` — the FlowLog program an engine is given;
    * `manifest` — what a solve of that text reads and writes: each input
      and output with its file and its columns' types, and the limits
      (`Herbrand.Program.Manifest`);
    * `program` — the program as written, as the checker elaborated it
      (`Herbrand.Elaborated`'s `program`);
    * `lowered` — the program the text spells, with what reads a solve
      of it back (`Herbrand.Lowered`, from `Herbrand.Pass.lower/2`);
    * `inputs`, `outputs` — every input and every output the written
      program declares, by the name its relation is declared with (an
      instance's as `instance.relation`);
    * `boundary` — how the written program's values cross to the lowered
      program's ids and back (`Herbrand.Values.Boundary`), or `nil` for a
      program with no union or list type;
    * `closed` — the columns of the written program's inputs that hold
      a closed type, whose given rows are held to its members
      (`Herbrand.Values.Closed`).

  The first two are what a host reads. The others are what
  `Herbrand.FlowLog.inputs/2` and `Herbrand.FlowLog.answer/2` read.
  """

  alias Herbrand.IR
  alias Herbrand.Lowered
  alias Herbrand.Program.Manifest
  alias Herbrand.Values.Boundary

  @enforce_keys [:text, :manifest, :program, :lowered, :inputs, :outputs, :boundary, :closed]
  defstruct [:text, :manifest, :program, :lowered, :inputs, :outputs, :boundary, :closed]

  @type t :: %__MODULE__{
          text: String.t(),
          manifest: Manifest.t(),
          program: IR.Program.t(),
          lowered: Lowered.t(),
          inputs: [String.t()],
          outputs: [String.t()],
          boundary: Boundary.t() | nil,
          closed: Herbrand.Values.closed()
        }
end

defmodule Herbrand.FlowLog do
  @moduledoc """
  A program run on FlowLog, less the engine: everything a host needs
  before it starts one and after it stops.

  Herbrand is pure: it builds no engine and writes no file. A host that
  owns a FlowLog engine runs a program in four steps, three of them
  here:

      # The program checked as one an engine hosts, and lowered.
      {:ok, prepared} = Herbrand.FlowLog.prepare(MyApp.Rules.Reach)

      # The host writes prepared.text where its engine reads a program,
      # and each of these files, a row to a line, where it reads facts.
      {:ok, files} = Herbrand.FlowLog.inputs(prepared, %{"edge" => [["a", "b"]]})

      # The host solves, and reads back each file of
      # prepared.manifest.outputs as rows of text.
      Herbrand.FlowLog.answer(prepared, {:ok, written})

  An engine that stops at a limit says which relation of the program it
  was given outgrew it, and nothing it wrote then is read: the answer is
  the limit, as the written program names it.

  The answer is the written program's, in the shape the reference engine
  answers in (`Herbrand.Reference.solve/3`), so the two engines can be
  held to each other with `==` on everything but a limit's row count:
  rows are typed by their columns and sorted, ids are read back as the
  values they stand for, every output the program declares is there, and
  a limit or a bound reached is named as the program names it.

  How rows of text are escaped in a file is the host's business, since
  it is the engine's.
  """

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.Elaborated
  alias Herbrand.FlowLog.Emit
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.IR
  alias Herbrand.Link.Linked
  alias Herbrand.Lowered
  alias Herbrand.Pass
  alias Herbrand.Program
  alias Herbrand.Reference
  alias Herbrand.Reference.Value
  alias Herbrand.Values

  @typedoc "Rows of text by file, as an engine reads and writes them."
  @type files :: %{String.t() => [[String.t()]]}

  @typedoc """
  What an engine did with a prepared program:

    * `{:ok, files}` — it solved, and wrote these rows to each output's
      file (`prepared.manifest.outputs`). A file left out has no rows;
    * `{:stopped, exceeded}` — a relation of the program it was given
      (the lowered one) outgrew its `.limitsize`, and the engine ended
      the solve there;
    * `{:error, reason}` — anything else, in the host's words.
  """
  @type solved :: {:ok, files()} | {:stopped, Reference.exceeded()} | {:error, term()}

  @typedoc """
  The answer of a program run on FlowLog:

    * `{:ok, rows}` — every output's rows, typed and sorted, by the name
      the output's relation is declared with;
    * `{:limit, exceeded}` — a relation outgrew the limit the program
      gives it, and there are no rows;
    * `{:bound, type}` — a list of the type would have been longer than
      its `max:`, or the solve built more values of the type than its
      `bound:`, and there are no rows;
    * `{:error, reason}` — the program could not be lowered for FlowLog
      (`{:unlowered, message}`), or the host's own error.

  It is `Herbrand.Reference.solve/3`'s answer but for `reason`, which
  is not a `Herbrand.Reference.Error`.
  """
  @type answer ::
          {:ok, Reference.rows()}
          | {:limit, Reference.exceeded()}
          | {:bound, String.t()}
          | {:error, term()}

  @doc """
  Checks a program, lowers it for FlowLog and writes its text and
  manifest.

      Herbrand.FlowLog.prepare(MyApp.Rules.Reach)
      #=> {:ok, %Herbrand.FlowLog.Prepared{}} or {:error, diagnostics}

  `program` is what `Herbrand.solve/3` takes (`t:Herbrand.program/0`):
  a rule module, a program module, rule modules linked already or a
  whole program built as data, each checked here as `Herbrand.check/2`
  checks it, and a program the checker refuses is `{:error,
  diagnostics}`, every diagnostic of the check. An elaborated program
  (`Herbrand.check/2`'s) is prepared as it is, and is not checked
  again.

  The two differ in what they ask of the program. `Herbrand.solve/3`
  checks with `interface: false`, since the reference engine solves any
  program that checks. The text written here is for an engine to host,
  so the check here is the checker's own: with `interface: true`, which
  holds the program to an input and an output, rows of strings and
  numbers at its edge and names FlowLog can take (`Herbrand.Check`,
  "What is asked for"), and for a program module with what the module
  declares. `opts` are the check's (`t:Herbrand.Check.option/0`) and
  say otherwise: a host that gives a program its rows as facts and
  solves it once, where no input is left to read, asks for `interface:
  false`. They are given with a program to check, and raise
  `ArgumentError` beside an elaborated one, whose check is done.

  A program that checks and that a pass refuses all the same
  (`Herbrand.Pass.Error`: one taken as elaborated without a check,
  `Herbrand.Elaborated.unchecked/1`) is `{:error, {:unlowered,
  message}}`, whichever step meets it.

  Raises `ArgumentError` for anything that is no program, as
  `Herbrand.check/2` does for a module that is neither a rule module
  nor a program module.
  """
  @spec prepare(Herbrand.program() | Elaborated.t(), [Check.option()]) ::
          {:ok, Prepared.t()} | {:error, [Diagnostic.t()] | {:unlowered, String.t()}}
  def prepare(program, opts \\ [])

  def prepare(%Elaborated{} = elaborated, []), do: lower(elaborated)

  def prepare(%Elaborated{}, opts) when is_list(opts) do
    raise ArgumentError,
          "`Herbrand.FlowLog.prepare/2` is given an elaborated program and the options " <>
            "`#{inspect(opts)}`: the options are the check's, and an elaborated program is " <>
            "checked already. Give them with the program to check, or to `Herbrand.check/2`"
  end

  def prepare(program, opts)
      when (is_atom(program) or is_struct(program, Linked) or is_struct(program, IR.Program)) and
             is_list(opts) do
    with {:ok, elaborated} <- Herbrand.check(program, opts), do: lower(elaborated)
  end

  def prepare(other, opts) when is_list(opts) do
    raise ArgumentError,
          "`Herbrand.FlowLog.prepare/2` takes a program: a rule module, a program module, " <>
            "a linked program (`Herbrand.Link.Linked`), a program built as data " <>
            "(`Herbrand.IR.Program`) or an elaborated one (`Herbrand.Elaborated`), not " <>
            inspect(other, limit: 3)
  end

  defp lower(%Elaborated{program: program} = elaborated) do
    lowered = Pass.lower(elaborated, :flowlog)
    %{inputs: inputs, outputs: outputs, closed: closed} = declared(elaborated)

    {:ok,
     %Prepared{
       text: Emit.emit(lowered.program),
       manifest: Program.manifest!(lowered.program),
       program: program,
       lowered: lowered,
       inputs: inputs,
       outputs: outputs,
       boundary: lowered.boundary,
       closed: closed
     }}
  rescue
    # A pass says so by name when it is the program it cannot lower. Any
    # other exception is a fault here or in a pass, and is not reported
    # as the caller's program.
    error in Pass.Error -> {:error, {:unlowered, Exception.message(error)}}
  end

  # An input or an output is named as its relation is declared, however
  # the directive spells it.
  defp declared(%Elaborated{program: %IR.Program{statements: statements}}) do
    relations = for %IR.Relation{} = relation <- statements, do: relation
    names = Map.new(relations, &{Herbrand.Name.key(&1.name), &1.name})
    named = &Map.get(names, Herbrand.Name.key(&1), &1)
    inputs = for %IR.Input{relation: relation} <- statements, do: relation
    given = Map.new(inputs, &{Herbrand.Name.key(&1), true})

    %{
      # The lowered program holds a closed type as the subtype it is,
      # its members left out: they are read here, of the program as
      # written.
      closed:
        Values.Closed.new(
          Values.Schema.new(for(%IR.TypeDecl{} = decl <- statements, do: decl)),
          for(
            %IR.Relation{name: name, fields: fields} <- relations,
            is_map_key(given, Herbrand.Name.key(name)),
            do: {name, fields}
          )
        ),
      inputs: inputs |> Enum.map(named) |> Enum.uniq(),
      outputs: for(%IR.Output{relation: relation} <- statements, uniq: true, do: named.(relation))
    }
  end

  @doc """
  The written program's input rows as the rows of text of each file the
  engine reads.

  `rows` holds inputs by relation name, each row typed as
  `Herbrand.Reference.solve/3` takes it, and an instance's input by the
  name the program gives it (`instance.relation`), whatever name the
  lowering gave it. A value of a union or list type
  is given as the value (`Herbrand.Values`), and becomes its id with the
  rows of its constructors beside it. Every file the engine reads is
  answered, with no rows where none are given; rows of a relation no
  output depends on are left out, since no engine reads them.

  Answers `{:bound, type}` for a given list longer than its type's
  `max:`, which is the solve's answer for such inputs, and for more
  given values of a type than its `bound:` where the solve counts none
  (`Herbrand.Values.encode/2`).

  Answers `{:error, {:bad_input, message}}` for rows the reference
  engine refuses as `:bad_input`, where an output depends on the input,
  so that the two are held to each other on what they are given as on
  what they answer:

    * rows that are no list, a row that is no list of a value for each
      column, and a term that is no value of its column's type: text
      that is not UTF-8, a number in a string's column, an integer
      outside its type's width (`300` in a `uint8`), in a column or at
      any depth of a union's value or a list;
    * a string that is no member of the closed type its column holds,
      in a column or at any depth of a value: a closed type's values
      are its members, and the rows an input is given are the one way
      another could come in. The message names the input, the column
      and the string.

  Raises `ArgumentError` for rows given under a name that is no input
  of the program, which would otherwise be read by nothing.
  """
  @spec inputs(Prepared.t(), Reference.rows()) ::
          {:ok, files()}
          | {:bound, String.t()}
          | {:error, {:bad_input, String.t()}}
  def inputs(%Prepared{manifest: manifest, boundary: boundary} = prepared, rows)
      when is_map(rows) do
    declared = Map.new(prepared.inputs, &{Herbrand.Name.key(&1), true})

    for {name, _rows} <- rows, not is_map_key(declared, Herbrand.Name.key(name)) do
      inputs =
        case prepared.inputs do
          [] -> "it has none"
          inputs -> "its inputs are " <> Enum.map_join(inputs, ", ", &"`#{&1}`")
        end

      raise ArgumentError,
            "rows are given for `#{name}`, which is no input of the program (#{inputs})"
    end

    with :ok <- rows_of(prepared, rows),
         :ok <- members(prepared, rows),
         {:ok, rows} <- given(rows, boundary) do
      by_key = Map.new(rows, fn {name, rows} -> {lowered_key(name), rows} end)

      {:ok,
       Map.new(manifest.inputs, fn %{name: name, file: file} ->
         {file, by_key |> Map.get(lowered_key(name), []) |> Enum.map(&text/1)}
       end)}
    end
  end

  # What a relation is found by on either side of the lowering: its name
  # as written (`walk.edge`) and the name with no dot that it has where
  # the components were instantiated for FlowLog (`walk__edge`,
  # `Herbrand.Pass.flat_name/1`) are one key.
  defp lowered_key(name), do: name |> Pass.flat_name() |> Herbrand.Name.key()

  # The rows of each input an engine reads, held to the members of the
  # closed types its columns hold. Rows of an input no output depends
  # on are read by nothing, here as in the reference engine.
  defp members(%Prepared{manifest: manifest, closed: closed}, rows) do
    read = Map.new(manifest.inputs, &{lowered_key(&1.name), true})

    Enum.find_value(Enum.sort(rows), :ok, fn {name, rows} ->
      with true <- is_map_key(read, lowered_key(name)),
           %{} = stray <- Values.Closed.stray(closed, Herbrand.Name.key(name), rows) do
        {:error, {:bad_input, Values.Closed.message(stray)}}
      else
        _members -> nil
      end
    end)
  end

  # The rows of each input an output depends on, held to its columns as
  # the reference engine holds them (`:bad_input`): a list for the rows,
  # a list of the columns' width for a row, and in each column that
  # holds no union's value or list a value of the column's type. A
  # column that holds one is held where its value is made an id
  # (`given/2`).
  defp rows_of(%Prepared{manifest: manifest, boundary: boundary}, rows) do
    read = Map.new(manifest.inputs, &{lowered_key(&1.name), &1.columns})

    Enum.find_value(Enum.sort(rows), :ok, fn {name, given} ->
      case Map.fetch(read, lowered_key(name)) do
        {:ok, _columns} when not is_list(given) ->
          {:error, {:bad_input, "the rows given for `#{name}` are no list: #{inspect(given)}"}}

        {:ok, columns} ->
          valued = valued(boundary, name, length(columns))

          Enum.find_value(given, fn row ->
            if not row_of?(row, columns, valued),
              do: {:error, {:bad_input, "#{inspect(row)} is not a row of `#{name}`"}}
          end)

        # An input no output depends on: its rows are read by nothing.
        :error ->
          nil
      end
    end)
  end

  # Whether each column of an input holds a union's value or a list.
  defp valued(nil, _name, width), do: List.duplicate(false, width)

  defp valued(%Values.Boundary{inputs: inputs, schema: schema}, name, width) do
    key = Herbrand.Name.key(name)

    case Enum.find(inputs, fn {given, _input} -> Herbrand.Name.key(given) == key end) do
      {_name, {_relation, types, _encoded?}} -> Enum.map(types, &Values.Schema.holds?(schema, &1))
      nil -> List.duplicate(false, width)
    end
  end

  defp row_of?(row, columns, valued) do
    is_list(row) and not List.improper?(row) and length(row) == length(columns) and
      [row, columns, valued]
      |> Enum.zip()
      |> Enum.all?(fn {value, column, valued?} -> valued? or of_column?(value, column) end)
  end

  defp of_column?(value, "symbol"), do: is_binary(value) and String.valid?(value)
  defp of_column?(value, float) when float in ["f32", "f64"], do: Value.float?(value)
  defp of_column?(value, "id128"), do: Values.id?(value)

  defp of_column?(value, type) do
    type = String.to_existing_atom(type)
    not Value.integer_type?(type) or (is_integer(value) and Value.fits?(value, type))
  rescue
    ArgumentError -> true
  end

  defp given(rows, nil), do: {:ok, rows}

  # A term that is no value of its column's type is refused where its
  # id is made, and is the rows' fault as a plain column's is.
  defp given(rows, %Values.Boundary{} = boundary) do
    Values.encode(rows, boundary)
  rescue
    error in ArgumentError -> {:error, {:bad_input, Exception.message(error)}}
  end

  @doc """
  What an engine did (`t:solved/0`) as the written program's answer
  (`t:answer/0`).

  FlowLog writes no file for an output nothing can derive, and the
  manifest does not name it: it is answered with no rows, as the
  reference engine answers it. An output of a component's instance is
  answered as `instance.relation`, whatever name the lowering gave it.

  A limit the engine stopped at is of a relation of the lowered program,
  and is answered as the limit of the relation the written program
  limits, or as the bound of a type whose values that relation holds
  (`Herbrand.Lowered.stop/2`).
  """
  @spec answer(Prepared.t(), solved()) :: answer()
  def answer(%Prepared{manifest: manifest} = prepared, {:ok, files}) when is_map(files) do
    rows =
      Map.new(manifest.outputs, fn %{name: name, file: file, columns: columns} ->
        {name, files |> Map.get(file, []) |> Enum.map(&typed(&1, columns)) |> Enum.sort()}
      end)

    with {:ok, rows} <- decoded(rows, prepared.boundary) do
      {:ok, Map.merge(Map.from_keys(prepared.outputs, []), written(rows, prepared.outputs))}
    end
  end

  def answer(%Prepared{lowered: lowered}, {:stopped, %{relation: relation} = exceeded}) do
    case Lowered.stop(lowered, relation) do
      {:limit, name} -> {:limit, %{exceeded | relation: name}}
      {:bound, type} -> {:bound, type}
    end
  end

  def answer(%Prepared{}, {:error, reason}), do: {:error, reason}

  # Each output under the name the written program declares it with. An
  # instance's relation is `instance.relation` there, and is written out
  # for FlowLog under a name with no dot where the program's components
  # were instantiated for it (`Herbrand.Pass.flat_name/1`).
  defp written(rows, outputs) do
    names = Map.new(outputs, &{Pass.flat_name(&1), &1})
    Map.new(rows, fn {name, rows} -> {Map.get(names, name, name), rows} end)
  end

  defp decoded(rows, nil), do: {:ok, rows}
  defp decoded(rows, %Values.Boundary{} = boundary), do: Values.decode(rows, boundary)

  @doc """
  A typed row as the text FlowLog reads.

  A float is its shortest decimal, which reads back as the float it is
  at either width, and a zero keeps its sign. Raises `ArgumentError`
  for a term no file of an engine holds (a boolean, a value that was
  not made an id, a string that is not UTF-8).
  """
  @spec text(Reference.row()) :: [String.t()]
  def text(row) when is_list(row) do
    Enum.map(row, fn
      value when is_integer(value) ->
        Integer.to_string(value)

      # A string is text, and a file's is UTF-8: the reference engine
      # refuses the row too.
      value when is_binary(value) ->
        if not String.valid?(value) do
          raise ArgumentError,
                "#{inspect(value)} in the row #{inspect(row)} is not UTF-8 text, which is " <>
                  "what a string is"
        end

        value

      :nan ->
        "NaN"

      # The zero an engine is given with its sign, to hold as zero.
      value when is_float(value) and value == 0 ->
        if <<value::float>> == <<0.0::float>>, do: "0", else: "-0.0"

      value when is_float(value) or value in [:infinity, :neg_infinity] ->
        Value.float_to_text(value, :f64)

      other ->
        raise ArgumentError,
              "#{inspect(other)} in the row #{inspect(row)} is no number and no text, " <>
                "which are what a file of an engine holds"
    end)
  end

  @doc """
  A row of text FlowLog wrote, as its columns' types make it: a string
  for `"symbol"`, a float (or `:nan`, `:infinity`, `:neg_infinity`) for
  `"f32"` and `"f64"`, and an integer for any other type
  (`t:Herbrand.Program.Manifest.io/0`). Raises `ArgumentError` for a
  row that is not of the columns: one of another width, or text that
  is no number where a column holds one.
  """
  @spec typed([String.t()], [String.t()]) :: Reference.row()
  def typed(row, columns) when is_list(row) and is_list(columns) do
    if length(row) != length(columns) do
      raise ArgumentError,
            "the row #{inspect(row)} is not of the columns #{Enum.join(columns, ", ")}"
    end

    row
    |> Enum.zip(columns)
    |> Enum.map(fn
      {value, "symbol"} -> value
      {value, "f32"} -> float(value, :f32, row)
      {value, "f64"} -> float(value, :f64, row)
      {value, type} -> integer(value, type, row)
    end)
  end

  defp integer(text, type, row) do
    case Integer.parse(text) do
      {value, ""} -> value
      _not_a_number -> unread!(text, type, row)
    end
  end

  @spec unread!(String.t(), String.t() | atom(), [String.t()]) :: no_return()
  defp unread!(text, type, row) do
    raise ArgumentError,
          "#{inspect(text)} in the row #{inspect(row)} is not what an engine writes for " <>
            "a column of `#{type}`"
  end

  # A float as FlowLog writes it: a decimal with no exponent, `inf`,
  # `-inf` or `NaN`.
  defp float("NaN", _type, _row), do: :nan
  defp float("inf", _type, _row), do: :infinity
  defp float("-inf", _type, _row), do: :neg_infinity

  defp float(text, type, row) do
    case Value.float_of_decimal(text, type) do
      {:ok, value} -> value
      :error -> unread!(text, type, row)
    end
  end
end
