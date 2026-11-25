defmodule Herbrand.Conformance do
  @moduledoc """
  The conformance suite: what an engine must answer to be an engine of
  Herbrand programs.

  A case (`Herbrand.Conformance.Case`) is a program, its inputs and the
  answer `docs/herbrand/semantics.md` gives them, with the sentences of
  that document it tests and the features an engine needs to run it.
  The reference engine (`Herbrand.Reference`) runs every case. Another
  engine runs the cases whose features it holds.

  ## Holding an engine to the suite

  An engine's test file runs every case its features cover with one
  line:

      defmodule MyEngine.ConformanceTest do
        use ExUnit.Case, async: true
        use Herbrand.Conformance, engine: :my_engine, solve: &MyEngine.Test.solve/3
      end

  `solve` is given the program (`Herbrand.IR.Program`), the inputs' rows
  by relation, and the test's context with the case under `:case`, and
  answers a `t:Herbrand.Conformance.Case.answer/0`. `features:` names
  what the engine holds (default `:all`); a case that needs anything
  else is not run. Each case is a test of its own, tagged
  `conformance: name`.

  ## A known defect is data

  An engine that is known to answer a case wrongly is not excused from
  it. Its test file says so, with a pin
  (`t:Herbrand.Conformance.Case.pin/0`) for the case by its name: the
  answer the engine gives today, and why.

      use Herbrand.Conformance,
        engine: :my_engine,
        solve: &MyEngine.Test.solve/3,
        pins: %{"numbers order by value" => %{answer: :refuses, why: "..."}}

  `judge/3` holds the engine to the pin, and fails when the engine
  answers anything else, the right answer included: fixing the engine
  forces the pin's removal. A pin that names no case the engine runs
  fails a test of its own. The cases here carry no engine's pin: a
  defect is the engine's to record.

  ## A program with no meaning

  A case whose program the checker refuses (`{:rejected, code}`) is
  judged by the checker alone, whatever the engine: no engine is asked
  for the answer to a program that has none. Where such a case pins an
  engine, the engine is run to hold the pin (FlowLog does not terminate
  on a recursion the checker refuses, and the pin keeps that known).

  ## Stability

  Documented, not promised: the cases grow with the language, and a
  case's fields with what a case needs to say. While Herbrand is 0.x a
  minor release may change it; a caller pins `~> 0.1.0` (see `Herbrand`,
  "What is promised").
  """

  alias Herbrand.Check
  alias Herbrand.Conformance.Case
  alias Herbrand.Conformance.Cases
  alias Herbrand.Diagnostic
  alias Herbrand.Dl.Parser
  alias Herbrand.IR
  alias Herbrand.Reference

  @typedoc "An engine's features: every one, or those it names."
  @type features :: :all | [atom()]

  @typedoc "How a case is solved: the program, its inputs, and the case."
  @type solve :: (IR.Program.t(), Reference.rows(), Case.t() -> Case.answer())

  @doc "Every case."
  @spec cases() :: [Case.t()]
  def cases, do: Cases.all()

  @doc "The cases an engine of these features runs: those that need nothing else."
  @spec cases(features()) :: [Case.t()]
  def cases(:all), do: cases()

  def cases(features) when is_list(features),
    do: Enum.filter(cases(), fn kase -> kase.features -- features == [] end)

  @doc "The case of this name."
  @spec fetch!(String.t()) :: Case.t()
  def fetch!(name) when is_binary(name) do
    Enum.find(cases(), &(&1.name == name)) ||
      raise ArgumentError, "no conformance case is named #{inspect(name)}"
  end

  @doc "Every feature some case needs, sorted."
  @spec features() :: [atom()]
  def features, do: cases() |> Enum.flat_map(& &1.features) |> Enum.uniq() |> Enum.sort()

  @doc "Every sentence of the semantics some case tests, by its id, sorted."
  @spec rules() :: [String.t()]
  def rules, do: cases() |> Enum.flat_map(& &1.rules) |> Enum.uniq() |> Enum.sort()

  @doc """
  The program a case spells: its text, parsed, with its marks
  (`mark/2`), or its rule module, linked.
  """
  @spec program(Case.t()) :: IR.Program.t()
  def program(%Case{program: text, marks: marks}) when is_binary(text),
    do: mark(Parser.parse_string!(text).program, marks)

  def program(%Case{program: module}) when is_atom(module), do: Herbrand.Link.link!(module)

  @doc """
  A program with the features put on it that FlowLog's text does not
  spell (`t:Herbrand.Conformance.Case.marks/0`): a relation's preference,
  its rules' tiers, which of its columns are witnesses, which
  relations are inline, which are demanded, which of a component's
  types are parameters, and what an instance gives its members and
  those parameters. A relation is
  named as its declaration names it, in a component or out of one, and a
  rule is a relation's when its first head, as spelled, is that name.
  """
  @spec mark(IR.Program.t(), Case.marks()) :: IR.Program.t()
  def mark(%IR.Program{} = program, []), do: program

  def mark(%IR.Program{statements: statements}, marks) do
    prefer = Keyword.get(marks, :prefer, %{})
    witness = Keyword.get(marks, :witness, %{})
    {statements, left} = mark(statements, prefer, witness, Keyword.get(marks, :tiers, %{}))
    statements = inline(statements, Keyword.get(marks, :inline, []))
    statements = binds(statements, Keyword.get(marks, :binds, %{}))

    statements =
      params(statements, Keyword.get(marks, :params, %{}), Keyword.get(marks, :types, %{}))

    statements = demand(statements, Keyword.get(marks, :demand, %{}))

    case for({name, [_ | _]} <- left, do: name) do
      [] -> %IR.Program{statements: statements}
      names -> raise ArgumentError, "more tiers than rules are given for #{inspect(names)}"
    end
  end

  defp binds(statements, binds) when binds == %{}, do: statements

  defp binds(statements, binds) do
    Enum.map(statements, fn
      %IR.Component{body: body} = component -> %{component | body: binds(body, binds)}
      %IR.Init{name: name} = init -> %{init | bindings: Map.get(binds, name, [])}
      other -> other
    end)
  end

  defp params(statements, params, types) when params == %{} and types == %{}, do: statements

  defp params(statements, params, types) do
    Enum.map(statements, fn
      %IR.Component{name: name, body: body} = component ->
        open = Map.get(params, name, %{})

        body =
          Enum.map(body, fn
            %IR.TypeDecl{name: type} = decl when is_map_key(open, type) ->
              default = if open[type] == :default, do: decl.type
              %IR.TypeDecl{name: type, kind: :param, type: default}

            member ->
              member
          end)

        %{component | body: params(body, params, types)}

      %IR.Init{name: name} = init ->
        %{init | types: Map.get(types, name, [])}

      other ->
        other
    end)
  end

  defp demand(statements, demand) when demand == %{}, do: statements

  defp demand(statements, demand) do
    Enum.map(statements, fn
      %IR.Component{body: body} = component -> %{component | body: demand(body, demand)}
      %IR.Relation{name: name} = relation -> %{relation | demand: Map.get(demand, name)}
      other -> other
    end)
  end

  defp inline(statements, []), do: statements

  defp inline(statements, names) do
    Enum.map(statements, fn
      %IR.Component{body: body} = component -> %{component | body: inline(body, names)}
      %IR.Relation{name: name} = relation -> %{relation | inline: name in names}
      other -> other
    end)
  end

  defp mark(statements, prefer, witness, tiers) do
    Enum.map_reduce(statements, tiers, fn
      %IR.Component{body: body} = component, tiers ->
        {body, tiers} = mark(body, prefer, witness, tiers)
        {%{component | body: body}, tiers}

      %IR.Relation{name: name, fields: fields} = relation, tiers ->
        columns = Map.get(witness, name, [])

        fields =
          Enum.map(fields, fn field ->
            if field.name in columns, do: %{field | type: {:witness, field.type}}, else: field
          end)

        {%{relation | fields: fields, prefer: Map.get(prefer, name)}, tiers}

      %IR.Rule{heads: [%IR.Atom{relation: name} | _]} = rule, tiers ->
        case tiers do
          %{^name => [tier | rest]} -> {%{rule | tier: tier}, Map.put(tiers, name, rest)}
          _none -> {rule, tiers}
        end

      other, tiers ->
        {other, tiers}
    end)
  end

  @doc """
  The reference engine's answer (`Herbrand.Reference.solve/3`) as a
  case's answer: what an engine's `solve` returns.
  """
  @spec reference(IR.Program.t(), Reference.rows(), [Reference.option()]) :: Case.answer()
  def reference(%IR.Program{} = program, inputs, opts \\ []) do
    with {:ok, elaborated} <- Check.check(program, interface: false),
         {:ok, rows} <- Reference.solve(elaborated, inputs, opts) do
      {:ok, rows}
    else
      # A program the checker refuses is refused before any engine.
      {:error, diagnostics} when is_list(diagnostics) -> {:refused, :unchecked}
      {:limit, %{relation: relation, limit: limit}} -> {:limit, relation, limit}
      {:bound, type} -> {:bound, type}
      {:error, error} -> {:refused, error.kind}
    end
  end

  @doc """
  An engine's answer (`t:Herbrand.FlowLog.answer/0`, which is
  `Herbrand.Reference.solve/3`'s shape) as a case's answer: what an
  engine's `solve` returns. How many rows a relation held when the solve
  stopped at its limit is the engine's own and no part of what the
  semantics say, and a collision of ids is a refusal of the inputs, as
  any error is. A stop whose collisions the engine withheld
  (`{:provisional, stop}`) is no answer of the semantics either, and is
  a refusal that says so.
  """
  @spec answer(Herbrand.FlowLog.answer()) :: Case.answer()
  def answer({:ok, rows}), do: {:ok, rows}
  def answer({:limit, %{relation: relation, limit: limit}}), do: {:limit, relation, limit}
  def answer({:bound, type}), do: {:bound, type}
  def answer({:collision, type}), do: {:refused, {:collision, type}}
  def answer({:provisional, stop}), do: {:refused, {:provisional, answer(stop)}}
  def answer({:error, reason}), do: {:refused, reason}

  @doc """
  Whether the engine named `engine` conforms on a case: `:ok`, or why
  not.

  The checker is held first: it refuses a `{:rejected, code}` case with
  that code and accepts every other. Then `solve` is asked, and its
  answer is the case's expectation, or, where the case pins the engine,
  exactly the pinned answer.
  """
  @spec judge(Case.t(), atom(), solve()) :: :ok | {:error, String.t()}
  def judge(%Case{} = kase, engine, solve) when is_atom(engine) and is_function(solve, 3) do
    program = program(kase)
    pin = Map.get(kase.pins, engine)

    codes =
      for %Diagnostic{severity: :error, code: code} <-
            Check.diagnostics(program, interface: false),
          uniq: true,
          do: code

    case {kase.expect, codes} do
      {{:rejected, code}, codes} ->
        cond do
          code not in codes ->
            {:error, "the checker does not refuse the program with #{code}: #{inspect(codes)}"}

          pin == nil ->
            :ok

          true ->
            pinned(kase, engine, pin, solve.(program, kase.inputs, kase))
        end

      {_expect, [_ | _]} ->
        {:error, "the checker refuses the program: #{inspect(codes)}"}

      {expect, []} ->
        answer = solve.(program, kase.inputs, kase)

        cond do
          pin != nil -> pinned(kase, engine, pin, answer)
          conforms?(expect, answer) -> :ok
          true -> {:error, "expected #{show(expect)}\nthe engine answers #{show(answer)}"}
        end
    end
  end

  defp pinned(kase, engine, pin, answer) do
    cond do
      conforms?(kase.expect, answer) ->
        {:error,
         "#{engine} now answers as the semantics say, #{show(answer)}: remove its pin from " <>
           "the case (it was pinned to #{show(pin.answer)}: #{pin.why})"}

      not same?(pin.answer, answer) ->
        {:error,
         "#{engine} is pinned to #{show(pin.answer)} (#{pin.why})\n" <>
           "and answers #{show(answer)}, which is not the semantics' " <>
           "#{show(kase.expect)} either"}

      true ->
        :ok
    end
  end

  defp conforms?({:refused, _kind}, {:refused, _reason}), do: true
  defp conforms?({:rejected, _code}, _answer), do: false
  defp conforms?(expect, answer), do: expect == answer

  defp same?(:refuses, {:refused, _reason}), do: true
  defp same?(pinned, answer), do: pinned == answer

  defp show(answer), do: inspect(answer, limit: :infinity, printable_limit: :infinity)

  @doc """
  A case with the pin an engine's test gives it (`use
  Herbrand.Conformance, pins:`), under the engine's name, or the case
  as it is where the test pins none of its name.
  """
  @spec pinned(Case.t(), atom(), %{String.t() => Case.pin()}) :: Case.t()
  def pinned(%Case{name: name} = kase, engine, pins) when is_atom(engine) and is_map(pins) do
    case pins do
      %{^name => pin} -> %{kase | pins: %{engine => pin}}
      _unpinned -> kase
    end
  end

  @doc """
  Defines one test for each case the engine's features cover
  (see the module's documentation). Options:

    * `:engine` — the engine's name, an atom, which a case's pins are
      looked up by;
    * `:solve` — a function of the program, its inputs and the test's
      context (with the case under `:case`) to the engine's answer;
    * `:features` — the features the engine holds (default `:all`);
    * `:pins` — the answers the engine is known to give today that are
      not the semantics', by the case's name (default none). `solve` is
      given the case with its pin on it (`pins`, under the engine's
      name).
  """
  defmacro __using__(opts) do
    engine = Keyword.fetch!(opts, :engine)
    solve = Keyword.fetch!(opts, :solve)
    features = Keyword.get(opts, :features, :all)
    pins = Keyword.get(opts, :pins, quote(do: %{}))

    quote bind_quoted: [engine: engine, features: features, pins: pins], unquote: true do
      @herbrand_conformance_pins pins

      test "conformance: every pin is of a case the engine runs" do
        run = for %{name: name} <- Herbrand.Conformance.cases(unquote(features)), do: name
        assert Map.keys(@herbrand_conformance_pins) -- run == []
      end

      for %{name: name} <- Herbrand.Conformance.cases(features) do
        @tag conformance: name
        test "conformance: " <> name, context do
          kase =
            context.conformance
            |> Herbrand.Conformance.fetch!()
            |> Herbrand.Conformance.pinned(unquote(engine), @herbrand_conformance_pins)

          solve = fn program, inputs, kase ->
            unquote(solve).(program, inputs, Map.put(context, :case, kase))
          end

          case Herbrand.Conformance.judge(kase, unquote(engine), solve) do
            :ok -> :ok
            {:error, why} -> flunk(why)
          end
        end
      end
    end
  end
end
