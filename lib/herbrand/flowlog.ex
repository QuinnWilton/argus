defmodule Herbrand.FlowLog.Prepared do
  @moduledoc """
  A program made ready for FlowLog (`Herbrand.FlowLog.prepare/2`).

    * `text` — the FlowLog program an engine is given;
    * `manifest` — what a solve of that text reads and writes: each input
      and output with its file and its columns' types, and the limits
      (`Herbrand.Program.Manifest`);
    * `program` — the program as written;
    * `lowered` — the program the text spells (`Herbrand.Pass.lower/3`);
    * `inputs`, `outputs` — every input and every output the written
      program declares, by the name its relation is declared with (an
      instance's as `instance.relation`);
    * `boundary` — how the written program's values cross to the lowered
      program's ids and back (`Herbrand.Values.Boundary`), or `nil` for a
      program with no union or list type;
    * `values` — the options the program was lowered with.

  The first two are what a host reads. The others are what
  `Herbrand.FlowLog.inputs/2` and `Herbrand.FlowLog.answer/2` read.
  """

  alias Herbrand.IR
  alias Herbrand.Program.Manifest
  alias Herbrand.Values
  alias Herbrand.Values.Boundary

  @enforce_keys [:text, :manifest, :program, :lowered, :inputs, :outputs, :boundary, :values]
  defstruct [:text, :manifest, :program, :lowered, :inputs, :outputs, :boundary, :values]

  @type t :: %__MODULE__{
          text: String.t(),
          manifest: Manifest.t(),
          program: IR.Program.t(),
          lowered: IR.Program.t(),
          inputs: [String.t()],
          outputs: [String.t()],
          boundary: Boundary.t() | nil,
          values: [Values.id_option() | Values.given_option()]
        }
end

defmodule Herbrand.FlowLog do
  @moduledoc """
  A program run on FlowLog, less the engine: everything a host needs
  before it starts one and after it stops.

  Herbrand is pure: it builds no engine and writes no file. A host that
  owns a FlowLog engine runs a program in four steps, three of them
  here:

      {:ok, prepared} = Herbrand.FlowLog.prepare(program)

      # The host writes prepared.text where its engine reads a program,
      # and each of these files, a row to a line, where it reads facts.
      {:ok, files} = Herbrand.FlowLog.inputs(prepared, %{"edge" => [["a", "b"]]})

      # The host solves, and reads back each file of
      # prepared.manifest.outputs as rows of text.
      Herbrand.FlowLog.answer(prepared, {:ok, written})

  An engine that stops at a limit has written nothing, and in a program
  that holds values as ids the stop may be the work of two values under
  one id. `confirm/3` reads what the engine did as `answer/2` does and
  settles such a stop, by solving the program again with its limits
  gated (`Herbrand.FlowLog.Gate`); the host hands it the function that
  solves.

  The answer is the written program's, in the shape the reference engine
  answers in (`Herbrand.Reference.solve/3`), so the two engines can be
  held to each other with `==` on everything but a limit's row count:
  rows are typed by their columns and sorted, ids are read back as the
  values they stand for, every output the program declares is there, and
  a limit or a bound reached is named as the program names it.

  How rows of text are escaped in a file is the host's business, since
  it is the engine's.
  """

  alias Herbrand.FlowLog.Emit
  alias Herbrand.FlowLog.Gate
  alias Herbrand.FlowLog.Prepared
  alias Herbrand.IR
  alias Herbrand.Link.Linked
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
    * `{:limit, exceeded}` — a relation of the program it was given (the
      lowered one) outgrew its `.limitsize`;
    * `{:error, reason}` — anything else, in the host's words.
  """
  @type solved :: {:ok, files()} | {:limit, Reference.exceeded()} | {:error, term()}

  @typedoc """
  The answer of a program run on FlowLog:

    * `{:ok, rows}` — every output's rows, typed and sorted, by the name
      the output's relation is declared with;
    * `{:limit, exceeded}` — a relation outgrew the limit the program
      gives it, and there are no rows;
    * `{:bound, type}` — a list of the type would have been longer than
      its `max:`, or the solve built more values of the type than its
      `limit:`, and there are no rows;
    * `{:collision, type}` — two values of the type were given one id, so
      no row of the solve means anything: lower the program again with
      another salt or more bits (`values:`);
    * `{:provisional, stop}` — an engine stopped at a limit or a bound
      (`stop` is `{:limit, exceeded}` or `{:bound, type}`) in a program
      whose stop two values under one id may have made, and nothing
      has found out whether they did (`provisional?/2`): `answer/2`
      alone answers it, and `confirm/3` never does;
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

  The program is a whole one: what `Herbrand.Link.link!/1` gives, or
  `Herbrand.Link.trace!/1`, which keeps where each statement was
  written. It is expected to be checked (`Herbrand.Check.check/2`). One
  a pass refuses (`Herbrand.Pass.Error`) is
  `{:error, {:unlowered, message}}`, whichever step meets it.
  """
  @spec prepare(IR.Program.t() | Linked.t(), [option()]) ::
          {:ok, Prepared.t()} | {:error, {:unlowered, String.t()}}
  def prepare(program, opts \\ [])
  def prepare(%Linked{program: program}, opts), do: prepare(program, opts)

  def prepare(%IR.Program{} = program, opts) when is_list(opts) do
    values = Keyword.get(opts, :values, [])
    lowered = Pass.lower(program, :flowlog, values)
    %{inputs: inputs, outputs: outputs} = declared(program)

    {:ok,
     %Prepared{
       text: Emit.emit(lowered),
       manifest: Program.manifest!(lowered),
       program: program,
       lowered: lowered,
       inputs: inputs,
       outputs: outputs,
       boundary: Pass.boundary(program, :flowlog, values),
       values: values
     }}
  rescue
    # A pass says so by name when it is the program it cannot lower. Any
    # other exception is a fault here or in a pass, and is not reported
    # as the caller's program.
    error in Pass.Error -> {:error, {:unlowered, Exception.message(error)}}
  end

  # An input or an output is named as its relation is declared, however
  # the directive spells it, in a component's instance or out of one.
  defp declared(program) do
    %{relations: relations, inputs: inputs, outputs: outputs} = Program.instantiate(program)
    names = Map.new(relations, &{&1.key, &1.name})
    named = &Map.get(names, String.downcase(&1), &1)

    %{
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
  (`Herbrand.Values.encode/2`). Raises `ArgumentError` for a term that
  is no value of its column's type, and for rows given under a name
  that is no input of the program, which would otherwise be read by
  nothing.
  """
  @spec inputs(Prepared.t(), Reference.rows()) ::
          {:ok, files()} | {:bound, String.t()} | {:collision, String.t()}
  def inputs(%Prepared{manifest: manifest, boundary: boundary} = prepared, rows)
      when is_map(rows) do
    declared = Map.new(prepared.inputs, &{String.downcase(&1), true})

    for {name, _rows} <- rows, not is_map_key(declared, String.downcase(name)) do
      inputs =
        case prepared.inputs do
          [] -> "it has none"
          inputs -> "its inputs are " <> Enum.map_join(inputs, ", ", &"`#{&1}`")
        end

      raise ArgumentError,
            "rows are given for `#{name}`, which is no input of the program (#{inputs})"
    end

    with {:ok, rows} <- given(rows, boundary) do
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
  defp lowered_key(name), do: name |> Pass.flat_name() |> String.downcase()

  defp given(rows, nil), do: {:ok, rows}
  defp given(rows, %Values.Boundary{} = boundary), do: Values.encode(rows, boundary)

  @doc """
  What an engine did (`t:solved/0`) as the written program's answer
  (`t:answer/0`).

  FlowLog writes no file for an output nothing can derive, and the
  manifest does not name it: it is answered with no rows, as the
  reference engine answers it. An output of a component's instance is
  answered as `instance.relation`, whatever name the lowering gave it.
  A limit the engine reports is of a
  relation of the lowered program, and is answered as the limit of the
  relation the written program limits, or as the bound of a type whose
  values that relation holds (`Herbrand.Pass.refusal/4`). Where
  `provisional?/2` holds it is answered as `{:provisional, stop}`, so
  that no caller takes it for the definition's: `confirm/3` is what
  tells a limit the definition passes from one that two values under
  one id made.
  """
  @spec answer(Prepared.t(), solved()) :: answer()
  def answer(%Prepared{} = prepared, solved) do
    if provisional?(prepared, solved),
      do: {:provisional, read(prepared, solved)},
      else: read(prepared, solved)
  end

  # What an engine did as the written program's answer, a stop read as
  # the limit or the bound it names: final where the stop is confirmed
  # or no collision can have made it.
  defp read(%Prepared{manifest: manifest} = prepared, {:ok, files}) when is_map(files) do
    rows =
      Map.new(manifest.outputs, fn %{name: name, file: file, columns: columns} ->
        {name, files |> Map.get(file, []) |> Enum.map(&typed(&1, columns)) |> Enum.sort()}
      end)

    with {:ok, rows} <- decoded(rows, prepared.boundary) do
      {:ok, Map.merge(Map.from_keys(prepared.outputs, []), written(rows, prepared.outputs))}
    end
  end

  defp read(
         %Prepared{program: program, values: values},
         {:limit, %{relation: relation} = exceeded}
       ) do
    case Pass.refusal(program, relation, :flowlog, values) do
      {:limit, name} -> {:limit, %{exceeded | relation: name}}
      {:bound, type} -> {:bound, type}
    end
  end

  defp read(%Prepared{}, {:error, reason}), do: {:error, reason}

  @doc """
  Whether a limit an engine stopped at may be the work of two values
  under one id, and not the program's own: the program holds values as
  ids, and its solve looks for two under one.

  An engine that stops at a limit writes no output, so it cannot say
  whether the rows that passed the limit were rows of the definition
  (`docs/herbrand/semantics.md`, "Bounds"). `answer/2` answers such a
  stop as `{:provisional, stop}`; `confirm/3` finds out.
  """
  @spec provisional?(Prepared.t(), solved()) :: boolean()
  def provisional?(%Prepared{boundary: %Values.Boundary{collision: collision}}, {:limit, _}),
    do: collision != nil

  def provisional?(%Prepared{}, _solved), do: false

  @doc """
  What an engine did (`t:solved/0`) as the written program's answer, as
  `answer/2` gives it, with a limit the engine stopped at confirmed.

  Where the stop is one two values under one id may have made
  (`provisional?/2`), the program is solved again with its limits
  gated (`Herbrand.FlowLog.Gate`), as many times as it takes: `solve`
  is given the gated program and the rows of the gates' input files,
  and solves it over those and the inputs the first solve read. The
  answer is then `{:collision, type}` where a solve finds two values
  under one id, the limit or the bound where a relation holds more
  rows than its limit and none do, and the rows where the program ends
  within its limits after all. Any other answer is `answer/2`'s, and
  `solve` is not called. It never answers `{:provisional, stop}`.

  A stop costs as many solves as the limited relations have layers of
  rows below their limits, and each is the last one's with the rows a
  gate newly allows: a host whose engine keeps a program's rows between
  solves gives it those rows alone (`solve` is called with the same
  gated program every time), and one that starts an engine for each
  pays a start a layer. A host that can live with the chances
  "Identity" gives reads a stop with `answer/2` alone, and takes the
  stop out of `{:provisional, stop}` itself.
  """
  @spec confirm(Prepared.t(), solved(), Gate.solve()) :: answer()
  def confirm(%Prepared{} = prepared, solved, solve) when is_function(solve, 2) do
    if provisional?(prepared, solved) do
      gate = Gate.gate(prepared)

      # A stop the gated solves settled on is the definition's.
      case Gate.settle(gate, solve) do
        {:ok, files} -> read(gate.prepared, {:ok, files})
        other -> read(prepared, other)
      end
    else
      read(prepared, solved)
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
