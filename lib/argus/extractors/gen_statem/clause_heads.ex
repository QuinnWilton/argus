defmodule Argus.Extractors.GenStatem.ClauseHeads do
  @moduledoc false

  # The head of a clause the bytecode cannot place.
  #
  # A clause that tests nothing of a call and calls nothing
  # (`handle_event(_type, _event, _state, _data)`, a state's last
  # `state(_type, _event, _data)`) compiles to a move and a return: no
  # pattern test names it and no line marker is its own. Its function's
  # line is the first clause's, and in `handle_event_function` mode the
  # first clause of the one callback is whichever the author wrote first,
  # often a clause that answers its call (issue 18).
  #
  # The module's debug information still holds the clauses as written.
  # The clause that takes any call is the first whose patterns refuse
  # nothing: every argument a variable (or one bound to another), the
  # event type a variable or `{:call, variable}`, and no guard. Its head,
  # spelled as the formatter and `erl_pp` spell one, is a fragment of the
  # source for `Argus.Locate.Source` to find, as a tested clause's
  # literal is. A module without debug information, a head spelled over
  # several lines, and a clause whose patterns the compiler knew could
  # not fail have none: the caller keeps the function's place and says so.

  alias Argus.Extractor.Helpers

  @doc """
  The head of the first clause of `name/arity` that takes any call and
  tests nothing, as the source spells it, or nil.
  """
  @spec untested(map(), atom(), arity()) :: String.t() | nil
  def untested(module_data, name, arity) do
    case Helpers.debug_info(module_data) do
      {:ok, {:debug_info_v1, :erl_abstract_code, {forms, _opts}}} when is_list(forms) ->
        erlang(forms, name, arity)

      {:ok, {:debug_info_v1, backend, data}} ->
        elixir(backend, data, module_data.module, name, arity)

      _ ->
        nil
    end
  rescue
    # A debug-info backend that cannot answer may raise; such a module's
    # clauses are not read.
    _ -> nil
  end

  # ── Elixir ──────────────────────────────────────────────────────────

  defp elixir(backend, data, module, name, arity) do
    with {:ok, %{definitions: definitions}} <- backend.debug_info(:elixir_v1, module, data, []),
         {_, _kind, _meta, clauses} <- List.keyfind(definitions, {name, arity}, 0),
         {_meta, args, [], _body} <- Enum.find(clauses, &untested_elixir?/1) do
      Macro.to_string({name, [], Enum.map(args, &plain/1)})
    else
      _ -> nil
    end
  end

  defp untested_elixir?({_meta, [type | rest], [], _body}),
    do: (variable?(type) or call_of_variable?(type)) and Enum.all?(rest, &variable?/1)

  defp untested_elixir?(_clause), do: false

  # `{:call, from}`: a two-element tuple is its own quoted form.
  defp call_of_variable?({:call, from}), do: variable?(from)
  defp call_of_variable?(_pattern), do: false

  defp variable?({name, _meta, context}) when is_atom(name) and is_atom(context), do: true
  defp variable?({:=, _meta, [left, right]}), do: variable?(left) and variable?(right)
  defp variable?(_pattern), do: false

  # A variable as written: the expansion's bookkeeping (a version, a
  # counter) is not source.
  defp plain(pattern) do
    Macro.prewalk(pattern, fn
      {name, _meta, context} when is_atom(name) and is_atom(context) -> {name, [], nil}
      other -> other
    end)
  end

  # ── Erlang ──────────────────────────────────────────────────────────

  defp erlang(forms, name, arity) do
    with {:function, _anno, ^name, ^arity, clauses} <-
           Enum.find(forms, &match?({:function, _anno, ^name, ^arity, _clauses}, &1)),
         {:clause, _anno, args, [], _body} <- Enum.find(clauses, &untested_erlang?/1) do
      "#{name}(" <> Enum.map_join(args, ", ", &printed/1) <> ")"
    else
      _ -> nil
    end
  end

  defp untested_erlang?({:clause, _anno, [type | rest], [], _body}),
    do: (erl_variable?(type) or erl_call_of_variable?(type)) and Enum.all?(rest, &erl_variable?/1)

  defp untested_erlang?(_clause), do: false

  defp erl_variable?({:var, _anno, _name}), do: true

  defp erl_variable?({:match, _anno, left, right}),
    do: erl_variable?(left) and erl_variable?(right)

  defp erl_variable?(_pattern), do: false

  defp erl_call_of_variable?({:tuple, _anno, [{:atom, _, :call}, from]}), do: erl_variable?(from)
  defp erl_call_of_variable?(_pattern), do: false

  defp printed(pattern), do: pattern |> :erl_pp.expr() |> IO.chardata_to_string()
end
