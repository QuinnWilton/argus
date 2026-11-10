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
  it. The case carries a pin for that engine
  (`t:Herbrand.Conformance.Case.pin/0`): the answer it gives today, and
  why. `judge/3` holds the engine to the pin, and fails when the engine
  answers anything else, the right answer included: fixing the engine
  forces the pin's removal.

  ## A program with no meaning

  A case whose program the checker refuses (`{:rejected, code}`) is
  judged by the checker alone, whatever the engine: no engine is asked
  for the answer to a program that has none. Where such a case pins an
  engine, the engine is run to hold the pin (FlowLog does not terminate
  on a recursion the checker refuses, and the pin keeps that known).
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

  @doc "The program a case spells."
  @spec program(Case.t()) :: IR.Program.t()
  def program(%Case{program: text}), do: Parser.parse_string!(text).program

  @doc """
  The reference engine's answer (`Herbrand.Reference.solve/3`) as a
  case's answer: what an engine's `solve` returns.
  """
  @spec reference(IR.Program.t(), Reference.rows(), [Reference.option()]) :: Case.answer()
  def reference(%IR.Program{} = program, inputs, opts \\ []) do
    case Reference.solve(program, inputs, opts) do
      {:ok, rows} -> {:ok, rows}
      {:limit, %{relation: relation, limit: limit}} -> {:limit, relation, limit}
      {:error, error} -> {:refused, error.kind}
    end
  end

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
      for %Diagnostic{severity: :error, code: code} <- Check.check(program, interface: false),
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
            pinned(kase, engine, pin, program, solve.(program, kase.inputs, kase))
        end

      {_expect, [_ | _]} ->
        {:error, "the checker refuses the program: #{inspect(codes)}"}

      {expect, []} ->
        answer = solve.(program, kase.inputs, kase)

        cond do
          pin != nil -> pinned(kase, engine, pin, program, answer)
          conforms?(expect, answer) -> :ok
          true -> {:error, "expected #{show(expect)}\nthe engine answers #{show(answer)}"}
        end
    end
  end

  defp pinned(kase, engine, pin, program, answer) do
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

      pin.reference != [] and reference(program, kase.inputs, pin.reference) != answer ->
        {:error,
         "the reference engine asked with #{inspect(pin.reference)} does not give " <>
           "#{engine}'s pinned answer, #{show(answer)}"}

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
  Defines one test for each case the engine's features cover
  (see the module's documentation). Options:

    * `:engine` — the engine's name, an atom, which a case's pins are
      looked up by;
    * `:solve` — a function of the program, its inputs and the test's
      context (with the case under `:case`) to the engine's answer;
    * `:features` — the features the engine holds (default `:all`).
  """
  defmacro __using__(opts) do
    engine = Keyword.fetch!(opts, :engine)
    solve = Keyword.fetch!(opts, :solve)
    features = Keyword.get(opts, :features, :all)

    quote bind_quoted: [engine: engine, features: features], unquote: true do
      for %{name: name} <- Herbrand.Conformance.cases(features) do
        @tag conformance: name
        test "conformance: " <> name, context do
          kase = Herbrand.Conformance.fetch!(context.conformance)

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
