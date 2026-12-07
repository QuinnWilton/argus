defmodule Argus.Extractors.Arguments do
  @moduledoc false

  # What each call is handed, as facts: the producer of the argument
  # relations (`Argus.Schema.Arguments`).
  #
  # The rows are the arguments kernel's (`Argus.Kernels.Arguments`), one
  # function at a time, and the captured parameters of the closures the
  # module builds (`Argus.Extractor.Captures`). They say what the code
  # does. No row means anything to one analysis alone: the rules of the
  # arguments stage join them with the tables of calls
  # (`Argus.Rules.Clientlib.ApiCalls`, `Argus.Rules.Clientlib.SocketCalls`).
  # One table is read on the way, the reads whose rows hold what they were
  # asked for (`row_read_api`), by the walk that names a value matched out
  # of such a row (`arg_row_key`, and the answers of `arg_field`,
  # `arg_element` and `arg_tuple` that pass through one).
  #
  # ## Emitted facts
  #
  # - `arg_term`, `arg_param`, `arg_result`, `arg_cells`: an argument
  #   that is one term, the caller's parameter, an earlier call's result,
  #   a list of known length. An argument that is a parameter every
  #   caller hands one term (`Argus.Extractor.Handed`) is both that term
  #   and the parameter
  # - `arg_field`, `arg_element`, `arg_row_key`, `arg_tuple`: an argument
  #   read from a map under a key, taken out of a parameter, matched out
  #   of a row a read found, and what a tuple argument's first elements
  #   are
  # - `arg_made`: an argument that is a value the function made (a tuple
  #   of named values, one instruction's result), at a call into the
  #   program, by the name a shared-state operation on the same value has
  #   in the function (`made/3`)
  # - `runtime_module`: a called module that belongs to the runtime
  # - `apply_site`: an `apply`, whose module and function are arguments
  # - `term_element`, `term_size`, `term_tail`, `term_fun`, `atom_name`,
  #   `integer_text`: the terms arguments hold, taken apart
  # - `closure_param`, `closure_param_origin`: which parameters of a
  #   closure are captured variables, and whose parameter each is

  @behaviour Argus.Extractor

  alias Argus.Extractor.Captures
  alias Argus.Extractor.Handed
  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Identity
  alias Argus.Extractor.Runtime
  alias Argus.InstrId
  alias Argus.Kernels

  @impl true
  def relations do
    [
      :apply_site,
      :arg_cells,
      :arg_element,
      :arg_field,
      :arg_made,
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
  @spec extract(Argus.Extractor.module_data()) :: Argus.Facts.raw()
  def extract(%{module: mod, functions: functions} = module_data) do
    # The graph hands a function its own closure's captures alone; a
    # whole module's are worked out here.
    origins = Map.get_lazy(module_data, :capture_origins, fn -> Captures.origins(module_data) end)
    made_by = Identity.origins_index(module_data)

    Enum.reduce(functions, %{}, fn {:function, name, arity, _entry, instrs} = function, facts ->
      if candidate_instructions?(instrs) do
        func = InstrId.func_id(mod, name, arity)
        # The kernel's rows are the function's own, whoever calls it.
        rows = Handed.outside(fn -> Kernels.Arguments.rows(mod, function) end)

        rows
        |> handed(instrs)
        |> Map.merge(captured(func, origins))
        |> Map.merge(made(instrs, func, made_by))
        |> Enum.reduce(facts, fn {relation, rows}, facts ->
          encoded = encode(rows)
          Map.update(facts, relation, encoded, &(encoded ++ &1))
        end)
      else
        facts
      end
    end)
  end

  # An argument that is the function's parameter is also the term every
  # caller hands that parameter, where they agree on one
  # (`Argus.Extractor.Handed`): `arg_term` beside `arg_param`, so a rule
  # that reads a call's options, name or module reads them in a helper
  # handed them, as it would were they written there. Beside it, and
  # not in its place: the parameter row is what says two arguments are
  # one value of the caller's (a record handed whole and by its
  # elements), which the term every caller hands does not. A rule that
  # reads a term at the call and also follows a forwarded argument to
  # the callers then says of a caller what it says of the helper.
  defp handed(rows, instrs) do
    rows
    |> Map.get(:arg_param, [])
    |> Enum.reduce(rows, fn {id, pos, param}, rows ->
      case Handed.param(instrs, param) do
        {:ok, value} ->
          Map.merge(rows, Kernels.Arguments.term_rows(id, pos, value), fn _relation, own, more ->
            Enum.uniq(own ++ more)
          end)

        :dynamic ->
          rows
      end
    end)
  end

  # The positions `call_arg` and its siblings answer for.
  @tracked 4

  # An argument that is a value the function made, by the name a
  # shared-state operation on that value has in the function
  # (`Identity.key_identity/4` with the function's origins): the tuple
  # `{key, window(scale)}` handed to a helper that looks it up is the
  # key the caller's own insert names, so a check in the helper and an
  # act in the caller are on one key (`CheckThenAct.lift`). Asked of
  # calls into the program alone: no rule translates an identity across
  # a call of the runtime's, whose operations are named where they
  # stand. The kernel's walks ask the same question without origins,
  # which names a parameter, a literal, a field or an element and
  # leaves a made value dynamic.
  defp made(instrs, func, made_by) do
    rows =
      for {instr, idx} <- Enum.with_index(instrs),
          {:ok, arity} <- [program_call(instr)],
          pos <- 0..(min(arity, @tracked) - 1)//1,
          value <- [made_value(instrs, idx, pos, {made_by, func})],
          value != nil,
          do: {InstrId.mint(func, idx), pos, value}

    if rows == [], do: %{}, else: %{arg_made: rows}
  end

  # The arity of a call of a function that is not the runtime's.
  defp program_call(instr) do
    with :none <- Helpers.match_remote_call(instr),
         :none <- Helpers.match_local_call(instr) do
      :none
    else
      {:ok, mod, _name, arity} -> if Runtime.module?(mod), do: :none, else: {:ok, arity}
    end
  end

  defp made_value(instrs, idx, pos, origins) do
    case Identity.key_identity(instrs, idx, {:x, pos}, origins) do
      {"local", _site} = identity -> Identity.value(identity)
      {"tuple", _spelled} = identity -> Identity.value(identity)
      _named_otherwise -> nil
    end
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
