defmodule Herbrand.Test.Engines do
  @moduledoc """
  One program solved by the reference engine and by FlowLog's generic
  engine, each answer in one shape, for tests that hold the two to each
  other.

  An answer is `{:ok, rows}` (every output's rows, typed and sorted, by
  the output relation's name), `{:limit, relation, limit}`,
  `{:bound, type}`, or `{:error, reason}`.
  """

  alias Herbrand.Dl.Parser
  alias Herbrand.FlowLog.Emit
  alias Herbrand.IR
  alias Herbrand.Program
  alias Herbrand.Reference
  alias Herbrand.Reference.Value

  @type answer ::
          {:ok, Reference.rows()}
          | {:limit, String.t(), non_neg_integer()}
          | {:bound, String.t()}
          | {:error, term()}

  @doc "The program a text spells."
  @spec parse(String.t()) :: IR.Program.t()
  def parse(text), do: Parser.parse_string!(text).program

  @doc "The reference engine's answer (`Herbrand.Reference.solve/3`)."
  @spec reference(IR.Program.t(), Reference.rows(), [Reference.option()]) :: answer()
  def reference(%IR.Program{} = program, inputs, opts \\ []) do
    case Reference.solve(program, inputs, opts) do
      {:ok, rows} -> {:ok, rows}
      {:limit, %{relation: relation, limit: limit}} -> {:limit, relation, limit}
      {:bound, type} -> {:bound, type}
      {:error, error} -> {:error, error.kind}
    end
  end

  @doc """
  FlowLog's answer: the program lowered for FlowLog (`Herbrand.Pass`)
  and written to `dir`, its inputs written as the files FlowLog reads,
  solved once by the generic engine, and every output file read back,
  `.facts` outputs included. A program with union values or lists
  is given the written program's inputs (`Herbrand.Values.encode/2`)
  and answers its rows: its ids are read back as values
  (`Herbrand.Values.decode/2`). `values:` are the constructor pass's
  options.
  """
  @spec flowlog(IR.Program.t(), Reference.rows(), Path.t(), keyword()) :: answer()
  def flowlog(%IR.Program{} = program, inputs, dir, opts \\ []) do
    {values, opts} = Keyword.pop(opts, :values, [])

    with {:ok, lowered, boundary} <- lowered(program, values),
         {:ok, inputs} <- given(inputs, boundary) do
      File.mkdir_p!(dir)
      path = Path.join(dir, "program.dl")
      File.write!(path, Emit.emit(lowered))

      path
      |> flowlog_file(lowered, inputs, dir, opts)
      |> decoded(boundary)
      |> written(program, values)
      |> every_output(program)
    end
  end

  @doc """
  The written program's inputs as the lowered program's: each value an
  id, and the constructors' rows beside them
  (`Herbrand.Values.encode/2`). A given list past its type's bound is
  the answer `{:bound, type}`.
  """
  @spec given(Reference.rows(), Herbrand.Values.Boundary.t() | nil) ::
          {:ok, Reference.rows()} | {:bound, String.t()}
  def given(inputs, nil), do: {:ok, inputs}

  def given(inputs, %Herbrand.Values.Boundary{} = boundary),
    do: Herbrand.Values.encode(inputs, boundary)

  @doc """
  An answer of rows with every output the written program declares.
  FlowLog drops an output that nothing can derive (no rule, or only
  rules that a comparison of constants makes impossible) and writes no
  file for it, and the lowered program's manifest does not name it
  (`Herbrand.Program.manifest/1`): it has no rows.
  """
  @spec every_output(answer(), IR.Program.t()) :: answer()
  def every_output({:ok, rows}, %IR.Program{} = program) do
    declared =
      for {name, _key} <- Reference.Plan.build(program).outputs, into: %{}, do: {name, []}

    {:ok, Map.merge(declared, rows)}
  end

  def every_output(answer, _program), do: answer

  @doc """
  The program lowered for FlowLog, with what reads its answer back
  (`Herbrand.Pass.boundary/3`; `nil` for a program with no union or
  list type). `values` are the constructor pass's options. A
  program the pass refuses (an input that holds a value) is
  `{:error, {:unlowered, message}}`.
  """
  @spec lowered(IR.Program.t(), keyword()) ::
          {:ok, IR.Program.t(), Herbrand.Values.Boundary.t() | nil} | {:error, term()}
  def lowered(%IR.Program{} = program, values \\ []) do
    {:ok, Herbrand.Pass.lower(program, :flowlog, values),
     Herbrand.Pass.boundary(program, :flowlog, values)}
  rescue
    error in ArgumentError -> {:error, {:unlowered, Exception.message(error)}}
  end

  @doc """
  An answer of the lowered program as the written program's: ids read
  back as values, and a collision as the refusal
  `{:error, {:collision, type}}`.
  """
  @spec decoded(answer(), Herbrand.Values.Boundary.t() | nil) :: answer()
  def decoded({:ok, rows}, %Herbrand.Values.Boundary{} = boundary) do
    case Herbrand.Values.decode(rows, boundary) do
      {:ok, rows} -> {:ok, rows}
      {:collision, type} -> {:error, {:collision, type}}
      {:bound, type} -> {:bound, type}
    end
  end

  def decoded(answer, _boundary), do: answer

  @doc """
  An answer of the lowered program as the written program's, where it
  is a limit reached: the limit is of the relation the written program
  limits, or is the bound of a type (`Herbrand.Pass.refusal/4`).
  """
  @spec written(answer(), IR.Program.t(), keyword()) :: answer()
  def written({:limit, relation, limit}, %IR.Program{} = program, values) do
    case Herbrand.Pass.refusal(program, relation, :flowlog, values) do
      {:limit, name} -> {:limit, name, limit}
      {:bound, type} -> {:bound, type}
    end
  end

  def written(answer, _program, _values), do: answer

  @doc "As `flowlog/4`, for a program already written at `path`."
  @spec flowlog_file(Path.t(), IR.Program.t(), Reference.rows(), Path.t(), keyword()) :: answer()
  def flowlog_file(path, %IR.Program{} = program, inputs, dir, opts \\ []) do
    facts = Path.join(dir, "facts")
    File.mkdir_p!(facts)

    manifest = Program.manifest!(program)
    by_key = Map.new(inputs, fn {name, rows} -> {String.downcase(name), rows} end)

    for %{name: name, file: file} <- manifest.inputs do
      rows = Map.get(by_key, String.downcase(name), [])
      File.write!(Path.join(facts, file), Argus.Tsv.encode(Enum.map(rows, &text/1)))
    end

    solve(path, manifest, facts, dir, opts)
  end

  @doc """
  FlowLog's answer over a directory of facts, as argus writes one
  (`mix argus.flowlog facts`): the program written to `dir` and solved
  over the directory's files.
  """
  @spec flowlog_facts(IR.Program.t(), Path.t(), Path.t(), keyword()) :: answer()
  def flowlog_facts(%IR.Program{} = program, facts, dir, opts \\ []) do
    {values, opts} = Keyword.pop(opts, :values, [])
    {:ok, lowered, boundary} = lowered(program, values)
    File.mkdir_p!(dir)
    path = Path.join(dir, "program.dl")
    File.write!(path, Emit.emit(lowered))
    path |> solve(Program.manifest!(lowered), facts, dir, opts) |> decoded(boundary)
  end

  defp solve(path, manifest, facts, dir, opts) do
    out = Path.join(dir, "out")
    File.mkdir_p!(out)
    opts = Keyword.merge([engine: :generic, progress: false, output_dir: out], opts)

    case Argus.FlowLog.run(facts, path, opts) do
      {:ok, _csv} ->
        {:ok,
         Map.new(manifest.outputs, fn %{name: name, file: file, columns: columns} ->
           {name, out |> Path.join(file) |> read(columns) |> Enum.sort()}
         end)}

      {:error, {:limitsize, relation, _rows, limit}} ->
        {:limit, relation, limit}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # The manifest names the outputs FlowLog keeps, and FlowLog writes a
  # file for each of them, rows or none.
  defp read(path, columns),
    do: path |> File.read!() |> Argus.Tsv.decode() |> Enum.map(&typed(&1, columns))

  @doc """
  The rows of every input the program reads, from a directory of facts
  (the files FlowLog would read), typed.
  """
  @spec inputs(IR.Program.t(), Path.t()) :: Reference.rows()
  def inputs(%IR.Program{} = program, facts) do
    Map.new(Program.manifest!(program).inputs, fn %{name: name, file: file, columns: columns} ->
      {name, read(Path.join(facts, file), columns)}
    end)
  end

  @doc """
  The program with every relation an output depends on made an output
  too, where its columns can be written (no tuple): what two engines
  agree on is then every relation they compute, not the program's
  outputs alone. A probe's file is named apart from the program's own.
  """
  @spec probed(IR.Program.t()) :: IR.Program.t()
  def probed(%IR.Program{statements: statements} = program) do
    plan = Reference.Plan.build(program)
    outputs = for %IR.Output{relation: name} <- statements, do: String.downcase(name)

    probes =
      for {key, relation} <- Enum.sort(plan.relations),
          key not in outputs,
          Enum.all?(relation.types, &is_atom/1) do
        file = "probe." <> relation.name <> ".csv"
        %IR.Output{relation: relation.name, params: [{"filename", file}]}
      end

    %{program | statements: statements ++ probes}
  end

  @doc "A typed row as the text FlowLog reads."
  @spec text(Reference.row()) :: [String.t()]
  def text(row) do
    Enum.map(row, fn
      value when is_integer(value) ->
        Integer.to_string(value)

      value when is_binary(value) ->
        value

      # The shortest decimal of the `f64` reads back as the float it is,
      # at either width.
      :nan ->
        "NaN"

      # The zero an engine is given with its sign, to hold as zero.
      value when is_float(value) and value == 0 ->
        if <<value::float>> == <<0.0::float>>, do: "0", else: "-0.0"

      value when is_float(value) or value in [:infinity, :neg_infinity] ->
        Value.float_to_text(value, :f64)
    end)
  end

  # A float as FlowLog writes it: a decimal with no exponent, `inf`,
  # `-inf` or `NaN`.
  defp float("NaN", _type), do: :nan
  defp float("inf", _type), do: :infinity
  defp float("-inf", _type), do: :neg_infinity

  defp float(text, type) do
    {:ok, value} = Value.float_of_decimal(text, type)
    value
  end

  @doc "A row of text as its columns' types make it (`\"symbol\"`, a float type, or an integer type)."
  @spec typed([String.t()], [String.t()]) :: Reference.row()
  def typed(row, columns) do
    row
    |> Enum.zip(columns)
    |> Enum.map(fn
      {value, "symbol"} -> value
      {value, float} when float in ["f32", "f64"] -> float(value, String.to_atom(float))
      {value, _integer} -> String.to_integer(value)
    end)
  end
end
