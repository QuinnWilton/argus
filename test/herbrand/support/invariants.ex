defmodule Herbrand.Test.Invariants do
  @moduledoc """
  What the properties of whole programs share
  (`Herbrand.InvariantsPropertyTest`): one generator over every family
  of generated program, and the judgements a property makes of a program
  and of its answer, none of which names a row or a text.

    * `programs/1` — a program of any family, with its inputs and the
      family it is of;
    * `refusal/1` — what the checker says of a program: accepted, or the
      codes it is refused with, each held to the library's own table
      (`codes/0`). A checker that raises is a failure of whoever asked;
    * `untyped/2` — the values of an answer that are no value of the
      column they stand in, by the program's declarations;
    * `runs!/2` — an accepted program solved, lowered and solved again:
      nothing raises, no answer is an error, and no row is outside its
      relation's types.
  """

  import ExUnit.Assertions

  alias Herbrand.Check
  alias Herbrand.Diagnostic
  alias Herbrand.IR
  alias Herbrand.Lowered
  alias Herbrand.Pass
  alias Herbrand.Reference
  alias Herbrand.Reference.Plan
  alias Herbrand.Reference.Value
  alias Herbrand.Test.Answers
  alias Herbrand.Test.Generate
  alias Herbrand.Test.GenerateDialect
  alias Herbrand.Test.GenerateFloats
  alias Herbrand.Test.GenerateValues
  alias Herbrand.Test.GenerateWidths
  alias Herbrand.Test.Property
  alias Herbrand.Values.Schema

  @typedoc "The family a generated program is of: which generator made it."
  @type family ::
          :plain | :featured | :dialect | :values | :floats | :widths | :sealed | :demand

  @type generated :: %{
          required(:program) => IR.Program.t(),
          required(:inputs) => Reference.rows(),
          required(:family) => family(),
          optional(atom()) => term()
        }

  @families [:plain, :featured, :dialect, :values, :floats, :widths]

  @doc "Every family of generated program."
  @spec families() :: [family(), ...]
  def families, do: @families

  @doc "A generator of programs of the families named, each with its inputs and its family."
  @spec programs([family()]) :: StreamData.t(generated())
  def programs(families \\ @families) do
    families
    |> Enum.map(fn family ->
      StreamData.map(family(family), &Map.put(&1, :family, family))
    end)
    |> StreamData.one_of()
  end

  defp family(:plain), do: Generate.program()
  defp family(:featured), do: Generate.featured()
  defp family(:dialect), do: GenerateDialect.program()
  defp family(:values), do: GenerateValues.program()
  defp family(:floats), do: GenerateFloats.program()
  defp family(:widths), do: GenerateWidths.program()

  @typedoc "A failing program's text, made only when a property fails."
  @type shown :: (-> String.t())

  @doc """
  A generated program as a reader can run it
  (`Herbrand.Test.Property.show/2`), made when asked for: a property
  shows only the program that fails it. A mutant may be one no lowering
  takes, and is then shown as its statements.
  """
  @spec show(generated(), String.t()) :: shown()
  def show(%{program: program, family: family, inputs: inputs}, what \\ "") do
    fn ->
      kind =
        case family do
          family when family in [:floats, :sealed, :demand] -> :values
          :widths -> :dialect
          family -> family
        end

      written = inspect(program.statements, limit: :infinity, printable_limit: :infinity)

      # Showing a program lowers it, and a program that fails a
      # property may be one a lowering does not come back from.
      task =
        Task.async(fn ->
          try do
            Property.show(program, kind)
          rescue
            _unlowered -> "(not shown"
          end
        end)

      text =
        case Task.yield(task, 2000) || Task.shutdown(task, :brutal_kill) do
          {:ok, "(not shown" <> _ = unlowered} -> unlowered <> "\n" <> written
          {:ok, shown} -> shown
          _not_done -> written
        end

      "#{what}\n#{family}:\n#{text}\ninputs: #{inspect(inputs, limit: :infinity)}"
    end
  end

  @doc """
  What `run` answers, held to answer within `seconds`: a program of a
  few rules over a few rows that is not checked, solved and lowered by
  then is one something loops on, which a property reports as it
  reports a crash.
  """
  @spec within(pos_integer(), shown(), (-> result)) :: result when result: term()
  def within(seconds, shown, run) do
    task =
      Task.async(fn ->
        try do
          {:done, run.()}
        rescue
          error -> {:raised, error, __STACKTRACE__}
        end
      end)

    case Task.yield(task, seconds * 1000) do
      {:ok, {:done, result}} ->
        result

      {:ok, {:raised, %ExUnit.AssertionError{} = error, stacktrace}} ->
        reraise error, stacktrace

      {:ok, {:raised, error, stacktrace}} ->
        flunk("it raised\n" <> Exception.format(:error, error, stacktrace) <> "\n" <> shown.())

      {:exit, reason} ->
        exit(reason)

      nil ->
        at = Process.info(task.pid, :current_stacktrace)
        Task.shutdown(task, :brutal_kill)
        flunk("not done in #{seconds} s, at #{inspect(at, limit: 12)}\n" <> shown.())
    end
  end

  # An assertion whose message is made only where it fails.
  defp hold!(true, _shown, _what), do: :ok
  defp hold!(false, shown, what), do: flunk(what <> "\n" <> shown.())

  @doc "The diagnostic codes the library gives: those of its table (`Herbrand.Diagnostic.Codes`)."
  @spec codes() :: MapSet.t(String.t())
  def codes, do: MapSet.new(Herbrand.Diagnostic.Codes.all(), & &1.code)

  # The warning of a recursion that builds values with no bound: a
  # solve of the program may never be done, the checker says.
  @unbounded Herbrand.Diagnostic.Codes.code(:unbounded_growth)

  @doc """
  What the checker says of a program: `:accepted`, or `{:refused,
  codes}` with every error a diagnostic of a code of `table`, a message
  and a place to say it. The checker raising is the caller's failure.

  `:unbounded` is a program accepted with the warning that a solve of
  it may never be done (`H1116`): no property solves one. The reference
  engine counts a recursion's rounds and not the size of the values it
  builds, and a value that doubles each round is past any memory, or
  any time to hash it, long before the rounds run out.
  """
  @spec refusal(IR.Program.t(), MapSet.t(String.t())) ::
          :accepted | :unbounded | {:refused, [String.t()]}
  def refusal(%IR.Program{} = program, table) do
    diagnostics = Check.diagnostics(program)

    for %Diagnostic{} = diagnostic <- diagnostics do
      assert diagnostic.code in table, "a code of no table: #{inspect(diagnostic)}"
      assert is_binary(diagnostic.message) and diagnostic.message != ""
    end

    case Enum.filter(diagnostics, &Diagnostic.error?/1) do
      [] ->
        if Enum.any?(diagnostics, &(&1.code == @unbounded)), do: :unbounded, else: :accepted

      errors ->
        {:refused, errors |> Enum.map(& &1.code) |> Enum.uniq()}
    end
  end

  @doc """
  The values of `rows` that are no value of their column's declared
  type, each with its relation and its row. A relation of the answer
  that the program does not hold is one too.
  """
  @spec untyped(IR.Program.t(), Reference.rows()) :: [{String.t(), term()}]
  def untyped(%IR.Program{} = program, rows) do
    plan = Plan.build(Herbrand.Elaborated.unchecked(program).program)
    by_name = Map.new(plan.relations, fn {_key, relation} -> {relation.name, relation} end)

    for {name, rows} <- rows, row <- rows, fault <- row_faults(by_name[name], row, plan) do
      {name, fault}
    end
  end

  defp row_faults(nil, row, _plan), do: [{:no_relation, row}]

  defp row_faults(%{types: types}, row, plan) do
    if is_list(row) and length(row) == length(types) do
      for {value, type} <- Enum.zip(row, types),
          not of?(value, type, plan),
          do: {value, type, row}
    else
      [{:width, row}]
    end
  end

  # Whether a value is one of a type, as the semantics hold it: an
  # integer in its width, a float as its type holds it, text that is
  # UTF-8, a term of a constructor its union declares.
  defp of?(value, :symbol, _plan), do: is_binary(value) and String.valid?(value)
  defp of?(value, :bool, _plan), do: is_boolean(value)

  defp of?(value, type, _plan) when type in [:f32, :f64],
    do: Value.float?(value) and Value.float(value, type) === value

  defp of?(value, {:tuple, types}, plan) do
    is_tuple(value) and tuple_size(value) == length(types) and
      value |> Tuple.to_list() |> Enum.zip(types) |> Enum.all?(fn {v, t} -> of?(v, t, plan) end)
  end

  defp of?(value, {:union, name}, plan) when is_tuple(value) and tuple_size(value) > 0 do
    [tag | given] = Tuple.to_list(value)

    case Enum.find(Schema.constructors(plan.schema, name), &(Atom.to_string(tag) == &1.name)) do
      %{fields: fields} when length(fields) == length(given) ->
        given
        |> Enum.zip(fields)
        |> Enum.all?(fn {v, {_field, type}} -> of?(v, Plan.type(plan, type), plan) end)

      _none ->
        false
    end
  end

  defp of?(_value, {:union, _name}, _plan), do: false

  defp of?(value, {:list, name}, plan) when is_list(value) do
    [%{fields: [{_head, element}, _tail]}] = Schema.constructors(plan.schema, name)
    element = Plan.type(plan, element)
    Enum.all?(value, &of?(&1, element, plan))
  end

  defp of?(_value, {:list, _name}, _plan), do: false

  defp of?(value, type, _plan) when is_atom(type),
    do: is_integer(value) and Value.fits?(value, type)

  @doc """
  The reference engine's answer for a checked program, every relation's
  rows and not the outputs' alone, held to be no error.
  """
  @spec solved!(IR.Program.t() | Herbrand.Elaborated.t(), Reference.rows(), shown()) ::
          {:ok, Reference.rows()} | {:limit, map()} | {:bound, String.t()}
  def solved!(%IR.Program{} = program, inputs, shown),
    do: solved!(Herbrand.Elaborated.unchecked(program), inputs, shown)

  def solved!(%Herbrand.Elaborated{program: program} = elaborated, inputs, shown) do
    answer = Reference.solve(elaborated, inputs, relations: :all)

    hold!(
      match?({:ok, _}, answer) or match?({:limit, _}, answer) or match?({:bound, _}, answer),
      shown,
      "a checked program answers #{inspect(answer)}"
    )

    with {:ok, rows} <- answer do
      faults = untyped(program, rows)
      hold!(faults == [], shown, "values of no type of their columns: #{inspect(faults)}")
      answer
    end
  end

  # An answer over every relation as the answer over the outputs.
  defp outputs({:ok, rows}, program) do
    names = for %IR.Output{relation: name} <- program.statements, do: name
    {:ok, Map.take(rows, names)}
  end

  defp outputs(stop, _program), do: Answers.comparable(stop)

  # A limit the lowered program reached, as the written program's: the
  # relation a pass counts the rows in is one it made.
  defp written({:limit, %{relation: relation} = exceeded}, %Lowered{} = lowered) do
    case Lowered.stop(lowered, relation) do
      {:limit, name} -> {:limit, %{exceeded | relation: name}}
      {:bound, type} -> {:bound, type}
    end
  end

  defp written(answer, _lowered), do: answer

  @doc """
  An accepted program run every way a host runs one: solved as written,
  lowered for an engine that holds nothing and for FlowLog, prepared
  with its values as ids, and each lowered program checked and solved.
  Nothing raises, nothing answers an error, every row is of its
  relation's types, and the lowered programs answer as the written one.
  """
  @spec runs!(IR.Program.t(), Reference.rows(), shown()) :: :ok
  def runs!(%IR.Program{} = program, inputs, shown) do
    # Checked once: every reader below is given the elaborated program.
    elaborated =
      case Check.elaborate(program, interface: false) do
        {:ok, elaborated} -> elaborated
        {:error, found} -> flunk("not accepted: #{inspect(found)}\n#{shown.()}")
      end

    typed!(elaborated, shown)
    written = solved!(elaborated, inputs, shown)
    outputs = Answers.reference(elaborated, inputs)

    # For an engine that holds nothing but values, which are given as
    # ids only where a host prepares them (below), and an instance's
    # name as it is declared.
    bare = Pass.lower(elaborated, [:constructors, :instance_names])

    lowered =
      bare.program |> solved!(inputs, shown) |> outputs(elaborated.program) |> written(bare)

    hold!(
      lowered == outputs,
      shown,
      "lowered for an engine that holds nothing it answers #{inspect(lowered)}, " <>
        "and as written #{inspect(outputs)}"
    )

    prepared =
      case Herbrand.FlowLog.prepare(elaborated) do
        {:ok, prepared} -> prepared
        refused -> flunk("not prepared for FlowLog: #{inspect(refused)}\n#{shown.()}")
      end

    errors = prepared.lowered.program |> Check.diagnostics() |> Enum.filter(&Diagnostic.error?/1)
    hold!(errors == [], shown, "lowered for FlowLog it is refused: #{inspect(errors)}")

    spelled!(prepared, shown)

    # A program that holds values is solved as ids and read back; one
    # that holds none is its lowered program over the same rows. Where
    # the written program stops at a limit, which stop the lowered one
    # reaches first is `Herbrand.ValuesLimitsTest`'s to say.
    if match?({:ok, _rows}, written) do
      hosted = Answers.hosted(program, inputs)

      hold!(
        hosted == outputs,
        shown,
        "prepared for FlowLog it answers #{inspect(hosted)}, and as written #{inspect(outputs)}"
      )
    end

    :ok
  end

  @doc """
  The text an engine is given spells the lowered program and nothing
  else: parsed, it is that program, statement for statement. An emitter
  that drops a negation, a limit or a column's type writes text that
  parses to another program, whatever an engine would answer over the
  rows a case happens to give it.
  """
  @spec spelled!(Herbrand.FlowLog.Prepared.t(), shown()) :: :ok
  def spelled!(%Herbrand.FlowLog.Prepared{text: text, lowered: lowered}, shown) do
    parsed =
      case Herbrand.Dl.Parser.parse_string(IO.iodata_to_binary(text)) do
        {:ok, parsed} ->
          parsed.program

        {:error, error} ->
          flunk("the emitted text does not parse: #{Exception.message(error)}\n#{shown.()}")
      end

    written = %{lowered.program | statements: Enum.map(lowered.program.statements, &unmarked/1)}

    apart =
      Enum.reject(Enum.zip(parsed.statements, written.statements), fn {a, b} -> a == b end)

    hold!(
      parsed == written,
      shown,
      "the emitted text parses to another program than the one it was emitted from; " <>
        "the statements that differ (parsed, then lowered): " <>
        inspect(Enum.take(apart, 3), limit: :infinity)
    )
  end

  # What a lowered program says of a relation that its text has no word
  # for: that nothing outside a library reads it, which the checker held
  # of the written program and an engine is told nothing of.
  defp unmarked(%IR.Relation{} = relation), do: %{relation | library: false}
  defp unmarked(statement), do: statement

  @doc """
  An elaborated program holds no component and no instance, names
  every relation its rules, facts and directives name, and types every
  variable an atom holds: what a pass or an engine declares a relation
  for, or computes at a width, it reads off `Herbrand.Typing` and has
  no second way to find, and none of them resolves a name.
  """
  @spec typed!(Herbrand.Elaborated.t(), shown()) :: :ok
  def typed!(%Herbrand.Elaborated{program: %IR.Program{statements: statements} = program}, shown) do
    scoped = for %struct{} <- statements, struct in [IR.Component, IR.Init], do: struct
    hold!(scoped == [], shown, "an elaborated program holds #{inspect(scoped)}")

    declared =
      for %IR.Relation{name: name} <- statements, into: %{}, do: {Herbrand.Name.key(name), true}

    named =
      Enum.flat_map(statements, fn
        %IR.Rule{heads: heads, body: body} ->
          Enum.map(heads, & &1.relation) ++
            for({_how, name} <- IR.body_references(body) ++ IR.head_references(heads), do: name)

        %struct{relation: name} when struct in [IR.Fact, IR.Input, IR.Output, IR.Limit] ->
          [name]

        %IR.Relation{demand: {name, _columns}} ->
          [name]

        _other ->
          []
      end)

    undeclared = for name <- named, not is_map_key(declared, Herbrand.Name.key(name)), do: name

    hold!(
      undeclared == [],
      shown,
      "an elaborated program names #{inspect(Enum.uniq(undeclared))}, which it does not declare"
    )

    ctx = Herbrand.Typing.context(program)

    for %IR.Rule{heads: heads, body: body} <- statements do
      env = Herbrand.Typing.variables(heads ++ body, ctx)

      untyped =
        for %IR.Atom{args: args} <- heads ++ atoms(body),
            %IR.Var{name: name} <- args,
            not is_map_key(env, name),
            uniq: true,
            do: name

      hold!(untyped == [], shown, "nothing types #{inspect(untyped)} in an elaborated rule")
    end

    :ok
  end

  defp atoms(body) do
    Enum.flat_map(body, fn
      %IR.Atom{} = atom -> [atom]
      %IR.Not{literal: %IR.Atom{} = atom} -> [atom]
      %IR.Or{alternatives: alternatives} -> Enum.flat_map(alternatives, &atoms/1)
      _other -> []
    end)
  end

  @doc """
  A program the checker accepted that no generator vouches for (a
  mutant), run as `runs!/3` runs one. What the checker does not
  promise of it is left out: that its inputs' rows are still rows of
  its inputs (a column retyped), and that its recursions end within the
  rounds given, which the checker holds only for the growth it knows.
  `:no_fixpoint` is the reference engine's answer to such a recursion,
  not a crash, and so is `:value_size`, where each round holds the
  last one's value twice and the value outgrows its allowance before
  the rounds run out.
  """
  @spec mutant_runs!(IR.Program.t(), Reference.rows(), shown()) :: :ok | :not_run
  def mutant_runs!(%IR.Program{} = program, inputs, shown) do
    case Reference.solve(Herbrand.Elaborated.unchecked(program), inputs, max_rounds: 60) do
      {:error, %Reference.Error{kind: kind}}
      when kind in [:bad_input, :no_fixpoint, :value_size] ->
        :not_run

      {:error, error} ->
        flunk("an accepted program answers #{inspect(error)}\n#{shown.()}")

      _answer ->
        runs!(program, inputs, shown)
    end
  end

  @doc """
  Every way a program's passes are run, each held to the written
  program's answer on the reference engine: each feature the program
  uses lowered alone (an engine that holds every other), all of them
  lowered together, and FlowLog's choice. Lowering a lowered program
  again changes nothing.

  Values are left as they are: a program lowered to ids is given ids,
  which `runs!/3` holds through a host's preparation.
  """
  # A pass that reads what another leaves: a range is lowered in a
  # program whose inline relations are written in (`Herbrand.Pass`), so
  # the one is run alone with the other. So is a widening: the
  # conversion it writes is one an inline test's negation cannot be
  # written through (`Herbrand.Pass.Widen`).
  @needs %{range: [:inline], widening: [:inline]}

  @spec passes_agree!(IR.Program.t(), Reference.rows(), shown()) :: :ok
  def passes_agree!(%IR.Program{} = program, inputs, shown) do
    written = flat_names(Answers.reference(program, inputs, check: false))
    elaborated = Herbrand.TestCheck.check!(program)
    used = Pass.used(elaborated)

    held =
      [[:constructors], Enum.uniq([:constructors | Pass.features(:flowlog)])] ++
        for feature <- used, feature != :constructors do
          Enum.uniq([:constructors | used]) -- [feature | Map.get(@needs, feature, [])]
        end

    for held <- Enum.uniq(held) do
      whole = Pass.lower(elaborated, held)
      lowered = whole.program

      hold!(
        Pass.used(lowered) -- held == [],
        shown,
        "lowered for an engine that holds #{inspect(held)} it still uses " <>
          inspect(Pass.used(lowered) -- held)
      )

      hold!(
        Pass.lower(Herbrand.TestCheck.check!(lowered), held).program == lowered,
        shown,
        "lowered twice for an engine that holds #{inspect(held)} is not lowered once"
      )

      answer =
        case Answers.reference(lowered, inputs, check: false) do
          {:limit, %{relation: relation} = exceeded} ->
            case Lowered.stop(whole, relation) do
              {:limit, name} -> {:limit, %{exceeded | relation: name}}
              {:bound, type} -> {:bound, type}
            end

          answer ->
            answer
        end

      hold!(
        flat_names(answer) == written,
        shown,
        "lowered for an engine that holds #{inspect(held)} it answers #{inspect(answer)}, " <>
          "and as written #{inspect(written)}"
      )
    end

    :ok
  end

  # An answer with each relation under the name it has for an engine of
  # text: an instance's relation answers under `walk.reaches` to an
  # engine that takes the name, and under `walk__reaches` to any other.
  defp flat_names({:ok, rows}),
    do: {:ok, Map.new(rows, fn {name, rows} -> {Pass.flat_name(name), rows} end)}

  defp flat_names({:limit, %{relation: relation} = stop}),
    do: {:limit, %{stop | relation: Pass.flat_name(relation)}}

  defp flat_names(other), do: other

  @doc """
  The program with a type of each component's columns left to its
  instances: the `pick`th type the component's relations declare
  becomes a type parameter of the component, wherever a column of its
  relations holds it, and every instance of the component gives the
  parameter that type. `:none` where the program has no component whose
  relations declare a column.

  A parameter given a type is that type, so the program means what it
  meant: it is accepted where it was, and answers the same.
  """
  @spec parameterized(IR.Program.t(), non_neg_integer()) :: IR.Program.t() | :none
  def parameterized(%IR.Program{statements: statements} = program, pick) do
    opened =
      for %IR.Component{name: name, body: body} <- statements,
          types = column_types(body),
          types != [],
          into: %{},
          do: {name, Enum.at(types, rem(pick, length(types)))}

    if opened == %{} do
      :none
    else
      parents =
        for %IR.Component{name: name, parent: parent} <- statements, into: %{}, do: {name, parent}

      # What each component's instance gives: its own parameter, and
      # those of the components it inherits.
      given =
        Map.new(parents, fn {name, _parent} ->
          {name,
           for(
             ancestor <- lineage(name, parents, []),
             type = opened[ancestor],
             do: {parameter(ancestor), type}
           )}
        end)

      %{program | statements: Enum.map(statements, &parameterize(&1, opened, given))}
    end
  end

  defp lineage(nil, _parents, seen), do: seen

  defp lineage(name, parents, seen) do
    if name in seen, do: seen, else: lineage(parents[name], parents, [name | seen])
  end

  defp parameter(component), do: "left_open_" <> component

  defp column_types(body) do
    Enum.uniq(
      for %IR.Relation{fields: fields} <- body, %IR.Field{type: type} <- fields, plain?(type) do
        type
      end
    )
  end

  # A column a parameter can stand for whole: no lattice's and no
  # witness, which say how a column is merged beside what it holds.
  defp plain?({kind, _type}) when kind in [:min, :max, :witness], do: false
  defp plain?(_type), do: true

  defp parameterize(%IR.Component{name: name, body: body} = component, opened, given) do
    body = Enum.map(body, &parameterize(&1, opened, given))

    case opened do
      %{^name => type} ->
        body =
          Enum.map(body, fn
            %IR.Relation{fields: fields} = relation ->
              fields =
                Enum.map(fields, fn
                  %IR.Field{type: ^type} = field -> %{field | type: {:named, parameter(name)}}
                  field -> field
                end)

              %{relation | fields: fields}

            member ->
              member
          end)

        %{component | body: [%IR.TypeDecl{name: parameter(name), kind: :param, type: nil} | body]}

      _closed ->
        %{component | body: body}
    end
  end

  defp parameterize(%IR.Init{component: component} = init, _opened, given),
    do: %{init | types: Map.get(given, component, [])}

  defp parameterize(statement, _opened, _given), do: statement

  @symbols ~w[a b c k]
  @numbers [0, 1, 2, 3, -1]

  @doc """
  Holds a lowered program to the written one on the reference engine,
  over rows made for the written program's inputs from fixed choices:
  what a test of a pass says of a program it writes out, in place of
  the text the pass happens to spell. `:no_inputs` where an input holds
  a type no row is made for here (a value, a float, a record).

  The rows are few and of few values, so that joins meet.
  `:nothing_derived` where no solve derived a row all the same: the
  lowering was held to nothing, which the caller is to know.
  """
  @spec rows_agree!(IR.Program.t(), IR.Program.t()) :: :ok | :no_inputs | :nothing_derived
  def rows_agree!(%IR.Program{} = program, %IR.Program{} = lowered) do
    plan = Plan.build(Herbrand.Elaborated.unchecked(program).program)
    # An input no output depends on is not in the plan, and is given no rows.
    inputs = for key <- plan.inputs, relation = plan.relations[key], do: relation

    if Enum.all?(inputs, fn %{types: types} -> Enum.all?(types, &is_map_key(domains(), &1)) end) do
      :rand.seed(:exsss, {11, 12, 13})

      derived =
        for _run <- 1..30 do
          rows = Map.new(inputs, fn %{name: name, types: types} -> {name, rows(types)} end)
          written = Answers.reference(program, rows, check: false)

          answer =
            lowered |> Answers.reference(rows, check: false) |> Answers.written(program)

          assert not match?({:error, _}, written), "#{inspect(written)} over #{inspect(rows)}"

          assert answer == written,
                 "over #{inspect(rows)} the lowered program answers #{inspect(answer)}, " <>
                   "and the written one #{inspect(written)}"

          match?({:ok, _}, written) and
            Enum.any?(elem(written, 1), fn {_name, rows} -> rows != [] end)
        end

      if Enum.any?(derived), do: :ok, else: :nothing_derived
    else
      :no_inputs
    end
  end

  defp domains, do: %{symbol: @symbols, int32: @numbers, int64: @numbers}

  defp rows(types) do
    count = :rand.uniform(7) - 1

    Enum.uniq(
      for _row <- 1..count//1 do
        for type <- types, do: Enum.random(Map.fetch!(domains(), type))
      end
    )
  end
end
