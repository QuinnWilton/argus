defmodule Herbrand.Test.Answers do
  @moduledoc """
  The reference engine's answers in the shape tests compare, and the
  steps between a program as written and the program an engine is given,
  one at a time, for tests that hold a step to the reference engine.

  An answer is `Herbrand.Reference.solve/3`'s and
  `Herbrand.FlowLog.answer/2`'s, made comparable across engines
  (`comparable/1`): `{:ok, rows}`, `{:limit, %{relation:, limit:}}`,
  `{:bound, type}`, `{:collision, type}`, `{:provisional, stop}` or
  `{:error, reason}`.

  Nothing here needs an engine but the reference.
  """

  alias Herbrand.Dl.Parser
  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Lowered
  alias Herbrand.Reference
  alias Herbrand.Values

  @type answer ::
          {:ok, Reference.rows()}
          | {:limit, %{relation: String.t(), limit: non_neg_integer()}}
          | {:bound, String.t()}
          | {:collision, String.t()}
          | {:provisional, {:limit, %{relation: String.t(), limit: non_neg_integer()}}}
          | {:provisional, {:bound, String.t()}}
          | {:error, term()}

  @doc "The program a text spells."
  @spec parse(String.t()) :: IR.Program.t()
  def parse(text), do: Parser.parse_string!(text).program

  @doc """
  A program checked for itself (`interface: false`), elaborated: what
  the readers after the checker take. One already elaborated is
  itself, and a lowered one is the elaborated program it is. Raises for
  a program the checker refuses, with what it found.
  """
  @spec check!(IR.Program.t() | Herbrand.Link.Linked.t() | Elaborated.t() | Lowered.t()) ::
          Elaborated.t()
  def check!(%Elaborated{} = elaborated), do: elaborated
  def check!(%Lowered{} = lowered), do: Lowered.elaborated(lowered)

  def check!(program) do
    case Herbrand.Check.check(program, interface: false) do
      {:ok, elaborated} ->
        elaborated

      {:error, diagnostics} ->
        errors =
          for %{severity: :error, code: code, message: message} <- diagnostics,
              do: "#{code} #{message}"

        raise ArgumentError, "the program does not check: " <> Enum.join(errors, "; ")
    end
  end

  @doc "The reference engine's answer (`Herbrand.Reference.solve/3`), comparable."
  @spec reference(
          IR.Program.t() | Herbrand.Elaborated.t() | Herbrand.Lowered.t(),
          Reference.rows(),
          [Reference.option() | {:check, boolean()}]
        ) :: answer()
  def reference(program, inputs, opts \\ []) do
    # `check: false` solves the program as it is written, unchecked: a
    # program a pass made, or one the checker refuses.
    {check?, opts} = Keyword.pop(opts, :check, true)

    program =
      if check? or not is_struct(program, IR.Program),
        do: check!(program),
        else: Elaborated.unchecked(program)

    program |> Herbrand.Test.Answers.check!() |> Reference.solve(inputs, opts) |> comparable()
  end

  @doc """
  An engine's answer as two engines can be held to each other on it. How
  many rows a relation held when a solve stopped at its limit is each
  engine's own, so it is left out, and the reference engine's error is
  its kind.
  """
  @spec comparable(Herbrand.FlowLog.answer() | {:error, Reference.Error.t()}) :: answer()
  def comparable({:limit, %{relation: relation, limit: limit}}),
    do: {:limit, %{relation: relation, limit: limit}}

  def comparable({:provisional, stop}), do: {:provisional, comparable(stop)}
  def comparable({:error, %Reference.Error{kind: kind}}), do: {:error, kind}
  def comparable(answer), do: answer

  @doc """
  The program lowered for FlowLog, with what reads its answer back
  (`Herbrand.FlowLog.prepare/2`; the boundary is `nil` for a program
  with no union or list type). `values` are the constructor pass's
  options.
  """
  @spec lowered(IR.Program.t(), keyword()) ::
          {:ok, IR.Program.t(), Values.Boundary.t() | nil} | {:error, term()}
  def lowered(%IR.Program{} = program, values \\ []) do
    with {:ok, prepared} <-
           Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(program), values: values),
         do: {:ok, prepared.lowered.program, prepared.boundary}
  end

  @doc """
  The written program's inputs as the lowered program's: each value an
  id, and the constructors' rows beside them
  (`Herbrand.Values.encode/2`). A given list past its type's bound is
  the answer `{:bound, type}`.
  """
  @spec given(Reference.rows(), Values.Boundary.t() | nil) ::
          {:ok, Reference.rows()} | {:bound, String.t()}
  def given(inputs, nil), do: {:ok, inputs}
  def given(inputs, %Values.Boundary{} = boundary), do: Values.encode(inputs, boundary)

  @doc """
  An answer of the lowered program as the written program's: ids read
  back as values (`Herbrand.Values.decode/2`).
  """
  @spec decoded(answer(), Values.Boundary.t() | nil) :: answer()
  def decoded({:ok, rows}, %Values.Boundary{} = boundary), do: Values.decode(rows, boundary)
  def decoded(answer, _boundary), do: answer

  @doc """
  An answer of the lowered program as the written program's, where it
  is a limit reached: the limit is of the relation the written program
  limits, or is the bound of a type (`Herbrand.Lowered.stop/2`).
  """
  @spec written(answer(), IR.Program.t(), keyword()) :: answer()
  def written({:limit, %{relation: relation} = exceeded}, %IR.Program{} = program, values) do
    case Herbrand.Lowered.stop(
           Herbrand.Pass.lower(Herbrand.Test.Answers.check!(program), :flowlog, values),
           relation
         ) do
      {:limit, name} -> {:limit, %{exceeded | relation: name}}
      {:bound, type} -> {:bound, type}
    end
  end

  def written(answer, _program, _values), do: answer

  @doc """
  The written program's answer from its lowered program, solved by the
  reference engine in an engine's place: lowered for FlowLog with
  `values`, given its inputs as ids, solved as an engine that publishes
  what it holds at a limit (`stopped: :published`), and read back by
  `Herbrand.FlowLog.answer/2`, so that a limit the solve stops at is
  read with the collisions it wrote. `edit` changes the lowered program
  before it is solved, for a test of what a rule of the lowering is
  worth.
  """
  @spec hosted(IR.Program.t(), Reference.rows(), keyword(), (IR.Program.t() -> IR.Program.t())) ::
          answer()
  def hosted(%IR.Program{} = program, inputs, values \\ [], edit \\ & &1) do
    {:ok, prepared} =
      Herbrand.FlowLog.prepare(Herbrand.Test.Answers.check!(program), values: values)

    with {:ok, given} <- given(inputs, prepared.boundary) do
      prepared
      |> Herbrand.FlowLog.answer(solved(prepared, given, edit))
      |> comparable()
    end
  end

  @doc """
  The reference engine's solve of a prepared program's lowered program
  over `given`, the inputs' rows typed, as an engine's
  (`t:Herbrand.FlowLog.solved/0`): every file it wrote, or at a limit
  each output's standing and the rows of every output it did not
  withhold.
  """
  @spec solved(Herbrand.FlowLog.Prepared.t(), Reference.rows(), (IR.Program.t() ->
                                                                   IR.Program.t())) ::
          Herbrand.FlowLog.solved()
  def solved(prepared, given, edit \\ & &1) do
    outputs = prepared.manifest.outputs

    files = fn rows ->
      for %{name: name, file: file} <- outputs, is_map_key(rows, name), into: %{} do
        {file, Enum.map(rows[name], &Herbrand.FlowLog.text/1)}
      end
    end

    lowered = edit.(prepared.lowered.program)

    case Reference.solve(Herbrand.Elaborated.unchecked(lowered), given, stopped: :published) do
      {:ok, rows} ->
        {:ok, files.(rows)}

      {:stopped, exceeded, %{standing: standing, rows: rows}} ->
        by_file = Map.new(outputs, fn %{name: name, file: file} -> {file, standing[name]} end)
        {:stopped, exceeded, %{standing: by_file, files: files.(rows)}}

      {:error, error} ->
        {:error, error}
    end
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
end
