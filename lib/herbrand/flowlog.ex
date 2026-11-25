defmodule Herbrand.FlowLog.Prepared do
  @moduledoc """
  A program made ready for FlowLog (`Herbrand.FlowLog.prepare/2`).

    * `text` — the FlowLog program an engine is given;
    * `manifest` — what a solve of that text reads and writes: each input
      and output with its file and its columns' types, and the limits
      (`Herbrand.Program.Manifest`);
    * `program` — the program as written and elaborated
      (`Herbrand.Elaborated`);
    * `lowered` — the program the text spells, with what reads a solve
      of it back (`Herbrand.Lowered`, from `Herbrand.Pass.lower/3`);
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
  alias Herbrand.Values.Closed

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
          closed: Closed.t()
        }
end

defmodule Herbrand.FlowLog do
  @moduledoc """
  A program run on FlowLog, less the engine: everything a host needs
  before it starts one and after it stops.

  Herbrand is pure: it builds no engine and writes no file. A host that
  owns a FlowLog engine runs a program in four steps, three of them
  here:

      {:ok, checked} = Herbrand.Check.check(program)
      {:ok, prepared} = Herbrand.FlowLog.prepare(checked)

      # The host writes prepared.text where its engine reads a program,
      # and each of these files, a row to a line, where it reads facts.
      {:ok, files} = Herbrand.FlowLog.inputs(prepared, %{"edge" => [["a", "b"]]})

      # The host solves, and reads back each file of
      # prepared.manifest.outputs as rows of text.
      Herbrand.FlowLog.answer(prepared, {:ok, written})

  An engine that stops at a limit ends every recursion where it is and
  writes what it holds, each output with a standing (`t:standing/0`).
  In a program that holds values as ids the stop may be the work of two
  values under one id, and what the engine wrote says whether it was:
  `answer/2` reads the output of collisions from the stop, and nothing
  else of it. The host reads the files `stop_files/1` names and hands
  them over with the standings. Where the engine withheld that output
  (a value of the program is built under a negation or a count of a
  relation the stop cut short), the stop is answered as
  `{:provisional, stop}`: nothing says whose it is.

  The answer is the written program's, in the shape the reference engine
  answers in (`Herbrand.Reference.solve/3`), so the two engines can be
  held to each other with `==` on everything but a limit's row count:
  rows are typed by their columns and sorted, ids are read back as the
  values they stand for, every output the program declares is there, and
  a limit or a bound reached is named as the program names it.

  How rows of text are escaped in a file is the host's business, since
  it is the engine's.
  """

  alias Herbrand.Elaborated
  alias Herbrand.FlowLog.Emit
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.IR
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
    * `{:stopped, exceeded, published}` — a relation of the program it
      was given (the lowered one) outgrew its `.limitsize`, and the
      engine ended the solve there and wrote what it held
      (`t:published/0`);
    * `{:error, reason}` — anything else, in the host's words.
  """
  @type solved ::
          {:ok, files()}
          | {:stopped, Reference.exceeded(), published()}
          | {:error, term()}

  @typedoc """
  What an output's file is worth after a stop, as FlowLog says it
  (`docs/design/limitsize.md` in the engine's sources):

    * `:whole` — the output's rows, all of them;
    * `:prefix` — rows of the output and no others, some perhaps missing;
    * `:bound` — a lattice output: each row's value is one the rules
      derived for its key, where the whole output holds that key with
      that value or a better one;
    * `:withheld` — nothing: its rules negate or count a relation cut
      short, and the engine wrote no row of it.

  Nothing follows from a row that is missing in an output that is not
  `:whole`.
  """
  @type standing :: :whole | :prefix | :bound | :withheld

  @typedoc """
  What an engine wrote when a limit stopped it: every output's standing
  by its file, and the rows of the files the host read, which need be no
  more than `stop_files/1` names.
  """
  @type published :: %{standing: %{String.t() => standing()}, files: files()}

  @typedoc """
  The answer of a program run on FlowLog:

    * `{:ok, rows}` — every output's rows, typed and sorted, by the name
      the output's relation is declared with;
    * `{:limit, exceeded}` — a relation outgrew the limit the program
      gives it, and there are no rows;
    * `{:bound, type}` — a list of the type would have been longer than
      its `max:`, or the solve built more values of the type than its
      `bound:`, and there are no rows;
    * `{:collision, type}` — two values of the type were given one id, so
      no row of the solve means anything, and neither does a limit it
      stopped at: lower the program again with another salt or more
      bits (`values:`);
    * `{:provisional, stop}` — an engine stopped at a limit or a bound
      (`stop` is `{:limit, exceeded}` or `{:bound, type}`) and withheld
      its output of collisions, so nothing says whether two values
      under one id made the stop or the definition passes it. Wrong
      only where two values shared an id and the rows they made passed
      the limit ("Identity" gives the chances);
    * `{:error, reason}` — the program could not be lowered for FlowLog
      (`{:unlowered, message}`), or the host's own error.

  It is `Herbrand.Reference.solve/3`'s answer but for the collision and
  the provisional stop, which only an engine that holds values as ids
  can have, and for `reason`, which is not a `Herbrand.Reference.Error`.
  """
  @type answer ::
          {:ok, Reference.rows()}
          | {:limit, Reference.exceeded()}
          | {:bound, String.t()}
          | {:collision, String.t()}
          | {:provisional, {:limit, Reference.exceeded()} | {:bound, String.t()}}
          | {:error, term()}

  @typedoc """
  Options of `prepare/2`:

    * `:values` — how union values and lists are lowered to ids
      (`t:Herbrand.Values.id_option/0`), and whether the values the
      inputs give are checked ahead of the solve
      (`t:Herbrand.Values.given_option/0`).
  """
  @type option :: {:values, [Values.id_option() | Values.given_option()]}

  @doc """
  Lowers a whole program for FlowLog and writes its text and manifest.

  The program is one the checker accepted (`Herbrand.Check.check/2`).
  Any other raises `ArgumentError`. One a pass refuses all the same
  (`Herbrand.Pass.Error`) is `{:error, {:unlowered, message}}`,
  whichever step meets it.
  """
  @spec prepare(Elaborated.t(), [option()]) ::
          {:ok, Prepared.t()} | {:error, {:unlowered, String.t()}}
  def prepare(program, opts \\ [])

  def prepare(%Elaborated{program: program} = elaborated, opts) when is_list(opts) do
    lowered = Pass.lower(elaborated, :flowlog, Keyword.get(opts, :values, []))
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

  def prepare(other, opts) when is_list(opts),
    do: Elaborated.required!(other, "Herbrand.FlowLog.prepare/2")

  # An input or an output is named as its relation is declared, however
  # the directive spells it, in a component's instance or out of one.
  defp declared(elaborated) do
    %{relations: relations, types: types, inputs: inputs, outputs: outputs} =
      Elaborated.declared(elaborated)

    names = Map.new(relations, &{&1.key, &1.name})
    named = &Map.get(names, Herbrand.Name.key(&1), &1)

    given =
      Map.new(inputs, fn {%IR.Input{relation: name}, _origin} ->
        {Herbrand.Name.key(name), true}
      end)

    %{
      # The lowered program holds a closed type as the subtype it is,
      # its members left out: they are read here, of the program as
      # written.
      closed:
        Values.Closed.new(
          Values.Schema.new(for({decl, _origin} <- types, do: decl)),
          for(
            %{key: key, name: name, fields: fields} <- relations,
            is_map_key(given, key),
            do: {name, fields}
          )
        ),
      inputs:
        for({%IR.Input{relation: relation}, _origin} <- inputs, uniq: true, do: named.(relation)),
      outputs:
        for(
          {%IR.Output{relation: relation}, _origin} <- outputs,
          uniq: true,
          do: named.(relation)
        )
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
  `max:`, which is the solve's answer for such inputs, and, for a
  program prepared with `given: :checked`, `{:collision, type}` for two
  given values under one id, which is the solve's answer too
  (`Herbrand.Values.encode/2`). Answers `{:error, {:bad_input,
  message}}` for a string that is no member of the closed type its
  column holds, in a column or at any depth of a value, where an
  output depends on the input: a closed type's values are its members,
  and the rows an input is given are the one way another could come
  in. The message names the input, the column and the string, as the
  reference engine's does (`:bad_input`). Raises `ArgumentError` for a term that
  is no value of its column's type, and for rows given under a name
  that is no input of the program, which would otherwise be read by
  nothing.
  """
  @spec inputs(Prepared.t(), Reference.rows()) ::
          {:ok, files()}
          | {:bound, String.t()}
          | {:collision, String.t()}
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

    with :ok <- members(prepared, rows),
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

  defp given(rows, nil), do: {:ok, rows}
  defp given(rows, %Values.Boundary{} = boundary), do: Values.encode(rows, boundary)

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
  (`Herbrand.Lowered.stop/2`), unless two values under one id made it:
  a program that holds values as ids has an output of collisions, and a
  row the engine wrote there at the stop is the answer, `{:collision,
  type}`. That output is all that is read of a stop, and only where it
  stands `:whole` or as a `:prefix`: its rows are then rows of the whole
  solve whichever recursion was cut, so one found is a collision of the
  solve; and where none is found, the rows that passed the limit are the
  definition's, so the limit is too (`docs/herbrand/semantics.md`,
  "Bounds", has the argument). An engine withholds the output where a
  rule that builds a value negates or counts a relation the stop cut
  short, since it then vouches for no row of that value's constructor.
  Such a stop is answered `{:provisional, stop}`, and never as the
  definition's.

  Raises `ArgumentError` for a stop whose output of collisions stands
  whole or as a prefix and whose rows the host did not hand over
  (`stop_files/1`), or whose standing the host did not say.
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

  def answer(
        %Prepared{lowered: lowered} = prepared,
        {:stopped, %{relation: relation} = exceeded, %{standing: standing, files: files}}
      )
      when is_map(standing) and is_map(files) do
    stop =
      case Lowered.stop(lowered, relation) do
        {:limit, name} -> {:limit, %{exceeded | relation: name}}
        {:bound, type} -> {:bound, type}
      end

    case collided(prepared, standing, files) do
      nil -> stop
      :withheld -> {:provisional, stop}
      type -> {:collision, type}
    end
  end

  def answer(%Prepared{}, {:error, reason}), do: {:error, reason}

  @doc """
  The files of a stopped solve that `answer/2` reads
  (`t:published/0`): the output of collisions, for a program whose solve
  looks for them, and none for any other. A host need read no other
  file of a stop, and must not take one for the output's rows.
  """
  @spec stop_files(Prepared.t()) :: [String.t()]
  def stop_files(%Prepared{} = prepared) do
    case collisions(prepared) do
      nil -> []
      file -> [file]
    end
  end

  # The file of the output of collisions, or `nil` for a program whose
  # solve looks for none or can derive none (FlowLog writes no file for
  # an output nothing derives, and the manifest does not name it).
  defp collisions(%Prepared{boundary: %Values.Boundary{collision: collision}} = prepared)
       when collision != nil do
    Enum.find_value(prepared.manifest.outputs, fn %{name: name, file: file} ->
      if Herbrand.Name.key(name) == Herbrand.Name.key(collision), do: file
    end)
  end

  defp collisions(%Prepared{}), do: nil

  # The type two of whose values the stopped solve found under one id,
  # the first by name; `nil` where it found none; or `:withheld` where
  # the engine vouches for no row of the output that would say.
  defp collided(prepared, standing, files) do
    with file when file != nil <- collisions(prepared) do
      case {Map.get(standing, file), files} do
        # The collisions are derived outside any recursion
        # (`Herbrand.Pass.Constructors`), so a prefix of them is every
        # collision among the rows the stop holds.
        {held, %{^file => []}} when held in [:whole, :prefix] ->
          nil

        {held, %{^file => rows}} when held in [:whole, :prefix] ->
          rows |> Enum.map(&hd/1) |> Enum.min()

        {held, _unread} when held in [:whole, :prefix] ->
          raise ArgumentError,
                "the engine stopped at a limit and the rows of its output of collisions " <>
                  "`#{file}` were not handed over (`Herbrand.FlowLog.stop_files/1` names it)"

        # A relation is no lattice's, so `:bound` is none of its
        # standings; read as withheld, it claims nothing.
        {held, _files} when held in [:withheld, :bound] ->
          :withheld

        {nil, _files} ->
          raise ArgumentError,
                "the engine stopped at a limit and the standing of its output of collisions " <>
                  "`#{file}` was not handed over"
      end
    end
  end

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
