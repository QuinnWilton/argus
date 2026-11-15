defmodule Argus.Extractors.Arguments do
  @moduledoc """
  What each call is handed, as facts: the producer of the argument
  relations (`Argus.Schema.Arguments`).

  The rows are the arguments kernel's (`Argus.Kernels.Arguments`), one
  function at a time, and the captured parameters of the closures the
  module builds (`Argus.Extractor.Captures`). They say what the code
  does. No row means anything to one analysis alone: the rules of the
  arguments stage join them with the tables of calls
  (`Argus.Rules.Clientlib.ApiCalls`, `Argus.Rules.Clientlib.SocketCalls`).
  One table is read on the way, the reads whose rows hold what they were
  asked for (`row_read_api`), by the walk that names a value matched out
  of such a row (`arg_row_key`, and the answers of `arg_field`,
  `arg_element` and `arg_tuple` that pass through one).

  ## Emitted facts

  - `arg_term`, `arg_param`, `arg_result`, `arg_cells`: an argument
    that is one term, the caller's parameter, an earlier call's result,
    a list of known length
  - `arg_field`, `arg_element`, `arg_row_key`, `arg_tuple`: an argument
    read from a map under a key, taken out of a parameter, matched out
    of a row a read found, and what a tuple argument's first elements
    are
  - `runtime_module`: a called module that belongs to the runtime
  - `apply_site`: an `apply`, whose module and function are arguments
  - `term_element`, `term_size`, `term_tail`, `term_fun`, `atom_name`,
    `integer_text`: the terms arguments hold, taken apart
  - `closure_param`, `closure_param_origin`: which parameters of a
    closure are captured variables, and whose parameter each is
  """

  @behaviour Argus.Extractor

  alias Argus.Extractor.Captures
  alias Argus.InstrId
  alias Argus.Kernels

  @impl true
  def relations do
    [
      :apply_site,
      :arg_cells,
      :arg_element,
      :arg_field,
      :arg_param,
      :arg_result,
      :arg_row_key,
      :arg_term,
      :arg_tuple,
      :atom_name,
      :closure_param,
      :closure_param_origin,
      :integer_text,
      :runtime_module,
      :term_element,
      :term_fun,
      :term_size,
      :term_tail
    ]
  end

  @impl true
  @doc false
  def candidate_instructions?(instructions),
    do: Kernels.Arguments.candidate_instructions?(instructions)

  @impl true
  @spec extract(Argus.Extractor.module_data()) :: Argus.Pipeline.Emit.facts()
  def extract(%{module: mod, functions: functions} = module_data) do
    # The graph hands a function its own closure's captures alone; a
    # whole module's are worked out here.
    origins = Map.get_lazy(module_data, :capture_origins, fn -> Captures.origins(module_data) end)

    Enum.reduce(functions, %{}, fn {:function, name, arity, _entry, instrs} = function, facts ->
      if candidate_instructions?(instrs) do
        mod
        |> Kernels.Arguments.rows(function)
        |> Map.merge(captured(InstrId.func_id(mod, name, arity), origins))
        |> Enum.reduce(facts, fn {relation, rows}, facts ->
          encoded = encode(rows)
          Map.update(facts, relation, encoded, &(encoded ++ &1))
        end)
      else
        facts
      end
    end)
  end

  # A closure's captured parameters, and the ones that are a parameter
  # of the function that built it.
  defp captured(func, origins) do
    case Map.fetch(origins, func) do
      {:ok, {_first, captures}} ->
        %{
          closure_param: for({param, _origin} <- captures, do: {func, param}),
          closure_param_origin:
            for {param, {:ok, {holder, holder_param}}} <- captures do
              {func, param, holder, holder_param}
            end
        }

      :error ->
        %{}
    end
  end

  # A kernel's typed rows as the text every fact is written as. A value
  # of a union type (`arg_tuple`'s identity) is handed on as it is.
  defp encode(rows) do
    Enum.map(rows, fn row ->
      row
      |> Tuple.to_list()
      |> Enum.map(fn
        value when is_binary(value) -> value
        value when is_integer(value) -> Integer.to_string(value)
        value when is_tuple(value) -> value
      end)
    end)
  end
end
