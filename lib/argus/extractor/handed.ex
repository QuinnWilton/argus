defmodule Argus.Extractor.Handed do
  @moduledoc """
  What a parameter is handed by every caller of its function, where the
  callers are all in view: the one term each of them passes there.

  A function the module neither exports nor makes a fun of by name
  (`Argus.Extractor.Helpers.open_functions/2`) is called only by the
  module's own local calls. Where each of those calls hands the same
  term at a position, the parameter holds that term whenever the
  function runs, and `Argus.Extractor.Resolve` reads it as it reads a
  term written in the function itself:

      def start_link(arg), do: start(__MODULE__, arg)
      defp start(module, arg), do: GenServer.start_link(module, arg)

  The start is `__MODULE__`'s as surely as it would be written in
  `start_link/1`.

  The witness is the callers' agreement, not a guess at the common
  case. Two callers that hand different terms, a caller that hands a
  term nothing resolves, a function with no caller, and a function a
  caller out of view may reach all leave the parameter unknown. A call
  the function makes of itself that hands the parameter on unchanged
  says nothing of its value and is left out, so a loop's fixed argument
  is what the loop was entered with. Any other cycle of calls met while
  it is being answered is unknown.

  This is knowledge of a module, not of one function, and so it is
  only had inside `within/2`: by an extractor, which is handed a
  module, or one function with what its callers hand it
  (`module_data.handed`, which `Argus.Graph.Captures` computes over the
  module so that an edit to a caller extracts the function again only
  when what it is handed changed). A kernel's rows are a function's own
  and are computed with no module in scope, so a parameter is unknown
  to it, as it always was.
  """

  alias Argus.Extractor.CallSites
  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Resolve

  @scope :argus_handed_scope

  @typedoc "What each parameter of a function is handed, where its callers agree."
  @type params :: %{non_neg_integer() => term()}

  @typedoc "`t:params/0` for each function of a module that has any, by name and arity."
  @type handed :: %{{atom(), arity()} => params()}

  @doc """
  What every parameter of every function of `module_data` is handed,
  where its callers are all in view and agree. `module_data` holds the
  whole module.
  """
  @spec params(map()) :: handed()
  def params(module_data) do
    within(Map.delete(module_data, :handed), fn ->
      for {{name, arity}, sites} <- callers(module_data),
          params =
            for(
              k <- 0..(arity - 1)//1,
              {:ok, term} <- [answer({name, arity, k}, sites)],
              into: %{},
              do: {k, term}
            ),
          params != %{},
          into: %{},
          do: {{name, arity}, params}
    end)
  end

  @doc """
  Runs `fun` with `module_data`'s callers in scope: a parameter
  `Argus.Extractor.Resolve` meets while it runs is asked what its
  callers hand it. `module_data` is a whole module, or part of one with
  the answers for its functions as `handed` (`t:handed/0`). The scope
  a caller already had is put back after.
  """
  @spec within(map(), (-> result)) :: result when result: term()
  def within(module_data, fun) do
    scope =
      case module_data do
        %{handed: %{} = handed} -> {:handed, handed}
        %{module: _, functions: _} -> {:module, module_data, nil, %{}}
        _other -> nil
      end

    outer = Process.put(@scope, scope)

    try do
      fun.()
    after
      if outer, do: Process.put(@scope, outer), else: Process.delete(@scope)
    end
  end

  @doc """
  Runs `fun` with no callers in scope, as outside `within/2`: for what
  must be read of a function alone (a kernel's rows).
  """
  @spec outside((-> result)) :: result when result: term()
  def outside(fun) do
    scope = Process.delete(@scope)

    try do
      fun.()
    after
      if scope, do: Process.put(@scope, scope)
    end
  end

  @doc """
  The term every caller hands parameter `k` of the function `instrs`
  are, or `:dynamic`: outside `within/2`, for a function with a caller
  out of view, and where the callers do not agree on one resolved term.
  """
  @spec param([tuple()], non_neg_integer()) :: {:ok, term()} | :dynamic
  def param(instrs, k) do
    case Process.get(@scope) do
      nil ->
        :dynamic

      {:handed, handed} ->
        with {name, arity} <- function(instrs),
             %{^k => term} <- Map.get(handed, {name, arity}) do
          {:ok, term}
        else
          _ -> :dynamic
        end

      {:module, module_data, _callers, _memo} ->
        with {name, arity} <- function(instrs, module_data.module),
             {:ok, sites} <- Map.fetch(scope_callers(), {name, arity}) do
          answer({name, arity, k}, sites)
        else
          _ -> :dynamic
        end
    end
  end

  # The function a list of instructions is, by its `func_info`.
  defp function(instrs, module \\ nil) do
    case Enum.find(instrs, &match?({:func_info, _, _, _}, &1)) do
      {:func_info, {:atom, mod}, {:atom, name}, arity} when module == nil or mod == module ->
        {name, arity}

      _other ->
        nil
    end
  end

  # The scope's callers, indexed when a parameter first asks.
  defp scope_callers do
    case Process.get(@scope) do
      {:module, module_data, nil, memo} ->
        callers = callers(module_data)
        Process.put(@scope, {:module, module_data, callers, memo})
        callers

      {:module, _module_data, callers, _memo} ->
        callers
    end
  end

  # The local calls of each function whose callers are all in view, by
  # callee. A function that is open, or that nothing calls, has none.
  defp callers(%{module: module} = module_data) do
    open = Helpers.open_functions(module_data)

    module_data
    |> CallSites.for_module()
    |> Enum.filter(fn %{remote?: remote?, mfa: {m, f, a}} ->
      not remote? and m == module and not MapSet.member?(open, {f, a})
    end)
    |> Enum.group_by(fn %{mfa: {_m, f, a}} -> {f, a} end)
  end

  # One answer a parameter for the scope's life; a parameter met again
  # while it is being answered (a cycle of calls) is unknown.
  defp answer(key, sites) do
    {:module, _data, _callers, memo} = Process.get(@scope)

    case Map.fetch(memo, key) do
      {:ok, :answering} ->
        :dynamic

      {:ok, answer} ->
        answer

      :error ->
        remember(key, :answering)
        answer = agreed(key, sites)
        remember(key, answer)
        answer
    end
  end

  defp remember(key, answer) do
    {:module, data, callers, memo} = Process.get(@scope)
    Process.put(@scope, {:module, data, callers, Map.put(memo, key, answer)})
  end

  defp agreed({name, arity, k}, sites) do
    sites
    |> Enum.reject(&hands_on?(&1, name, arity, k))
    |> Enum.reduce_while(:none, fn site, seen ->
      case {Resolve.resolve_register(site.instrs, site.idx, {:x, k}), seen} do
        {{:ok, term}, :none} -> {:cont, {:ok, term}}
        {{:ok, term}, {:ok, term}} -> {:cont, seen}
        _differs_or_unknown -> {:halt, :dynamic}
      end
    end)
    |> case do
      {:ok, term} -> {:ok, term}
      _none_or_dynamic -> :dynamic
    end
  end

  # The function's call of itself that passes its own parameter on.
  defp hands_on?(%{instrs: instrs, idx: idx}, name, arity, k) do
    function(instrs) == {name, arity} and Resolve.arg_position(instrs, idx, {:x, k}) == {:ok, k}
  end
end
