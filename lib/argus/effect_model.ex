defmodule Argus.EffectModel do
  @moduledoc """
  The effect model: which calls are observable effects, and which are known
  to be free of them.

  Several analyses ask what a call does to the world outside the calling
  function: whether a transaction body does something a rollback cannot
  undo, whether cleanup that `terminate/2` may skip leaves anything behind,
  whether a value read from a shared table can change between two reads.
  The runtime offers no way to ask, so the answer is a table of the
  standard library and common dependencies.

  The table is data: the facts of `Argus.Rules.Clientlib.EffectTables`,
  where each entry is explained. The rules of stage 0 classify every
  remote call and effectful BIF with it
  (`Argus.Rules.Clientlib.EffectCalls`), as the `impure_call`,
  `unknown_call`, `protocol_dispatch` and `dispatch_call` relations. A
  few extractors ask about one call directly, and the functions here
  answer them from the same facts, read when argus is compiled.

  Calls land in one of four buckets:

  - **impure** — a known observable effect. Names the category, so a
    report can say *what* the effect is rather than just that there is one.
  - **pure** — known to compute a value and nothing else.
  - **opaque** — runs code the call site does not name: a protocol whose
    implementations are an open set, or a wrapper that runs the function
    it is handed.
  - **unknown** — neither. A rule decides what an unknown call means for
    its own question rather than the model guessing for it.

  That last bucket is deliberate. Assuming unknown calls are pure would
  hide effects behind every dependency the table has not met; assuming
  they are impure would flag every real program.

  ## Two dimensions, not one

  Every impure call also carries a **mode**: `:read` or `:write`.

  Inside a database transaction, `Application.get_env/2` is harmless and
  `HTTPoison.post/2` is an incident: one has nothing to undo, the other has
  already left the machine. A model with only "is this an effect" cannot
  tell them apart and would report every config read as a transaction
  hazard. Rules that care whether a value can change (a clock, the process
  dictionary, a table read) look at reads too.

  Mode defaults to `:write`, so a call nobody has classified is assumed to
  change something. That is the safe direction: a false "this is
  irreversible" costs a look, a false "this is harmless" costs the bug.

  ## Scope

  Effects here are *observable*: something outside the function can tell
  they happened. Allocation, arithmetic, matching and exceptions are not
  effects — a function that raises still computes a value or fails and
  leaves nothing behind.
  """
  # The tables, by relation: each fact's columns as a list.
  tables =
    Argus.Rules.Clientlib.EffectTables.__herbrand__(:ir).statements
    |> Enum.flat_map(fn
      %Herbrand.IR.Fact{relation: relation, args: args} ->
        [{relation, Enum.map(args, & &1.value)}]

      _other ->
        []
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

  @impure_modules Map.new(tables["impure_module"], fn [mod, category] ->
                    {mod, String.to_atom(category)}
                  end)
  @impure_functions Map.new(tables["impure_function"], fn [mod, name, category] ->
                      {{mod, name}, String.to_atom(category)}
                    end)
  @pure_functions MapSet.new(tables["pure_function"], &List.to_tuple/1)
  @dispatch_functions MapSet.new(tables["dispatch_function"], &List.to_tuple/1)
  @protocol_functions MapSet.new(tables["protocol_function"], &List.to_tuple/1)
  @protocol_modules MapSet.new(tables["protocol_module"], fn [mod] -> mod end)
  @read_functions MapSet.new(tables["read_function"], &List.to_tuple/1)
  @pure_modules MapSet.new(tables["pure_module"], fn [mod] -> mod end)
  @pure_arities MapSet.new(tables["pure_arity"], &List.to_tuple/1)

  @type category ::
          :io
          | :process
          | :process_dict
          | :ets
          | :port
          | :node
          | :time
          | :random
          | :network
          | :code_loading
          | :logging

  @typedoc """
  Whether an effect changes anything a rollback or a retry would care about.

  Defaults to `:write` for anything unlisted, because assuming an unknown
  effect is harmless is the expensive mistake.
  """
  @type mode :: :read | :write

  @type verdict ::
          {:impure, category(), mode()}
          | :pure
          | {:opaque, :protocol | :dot_dispatch}
          | :unknown

  @doc """
  Classify a remote call.

      iex> Argus.EffectModel.classify("IO", "puts")
      {:impure, :io, :write}

      iex> Argus.EffectModel.classify("Application", "get_env")
      {:impure, :process, :read}

      iex> Argus.EffectModel.classify(":erlang", "+")
      :pure

      iex> Argus.EffectModel.classify(":erlang", "put")
      {:impure, :process_dict, :write}

      iex> Argus.EffectModel.classify("String.Chars", "to_string")
      {:opaque, :protocol}

      iex> Argus.EffectModel.classify("MyApp.Repo", "all")
      :unknown
  """
  @spec classify(String.t(), String.t()) :: verdict()
  def classify(module, function) when is_binary(module) and is_binary(function) do
    # Order matters, and the most specific statement about a call wins.
    # "This runs whatever you hand it" dominates anything its module says:
    # `:timer` is a process module, but `:timer.tc/2` is a wrapper whose
    # effects are its argument's, and classifying it by its module
    # attributes a timing helper's clock read to code that is really making
    # a network call. The rules state the same order as the tiers of
    # `effect_verdict` (`Argus.Rules.Clientlib.EffectCalls`).
    cond do
      MapSet.member?(@dispatch_functions, {module, function}) ->
        {:opaque, :dot_dispatch}

      MapSet.member?(@protocol_functions, {module, function}) ->
        {:opaque, :protocol}

      MapSet.member?(@pure_functions, {module, function}) ->
        :pure

      category = Map.get(@impure_functions, {module, function}) ->
        {:impure, category, mode(module, function)}

      category = Map.get(@impure_modules, module) ->
        {:impure, category, mode(module, function)}

      MapSet.member?(@protocol_modules, module) ->
        {:opaque, :protocol}

      MapSet.member?(@pure_modules, module) ->
        :pure

      true ->
        :unknown
    end
  end

  @doc """
  Classify a call whose arity is known: a bif instruction, or a remote
  call. An arity the model names as pure (`node/1`, which computes from
  its argument, beside `node/0`, which reads the local node) is pure;
  every other call is classified by `classify/2`.

      iex> Argus.EffectModel.classify(":erlang", "node", 0)
      {:impure, :node, :read}

      iex> Argus.EffectModel.classify(":erlang", "node", 1)
      :pure

      iex> Argus.EffectModel.classify(":erlang", "self", 0)
      {:impure, :process, :read}
  """
  @spec classify(String.t(), String.t(), non_neg_integer()) :: verdict()
  def classify(module, function, arity)
      when is_binary(module) and is_binary(function) and is_integer(arity) do
    if MapSet.member?(@pure_arities, {module, function, arity}),
      do: :pure,
      else: classify(module, function)
  end

  @doc """
  Whether a call changes anything, or merely observes it.

      iex> Argus.EffectModel.mode("File", "read")
      :read

      iex> Argus.EffectModel.mode("File", "write")
      :write
  """
  @spec mode(String.t(), String.t()) :: mode()
  def mode(module, function) do
    if MapSet.member?(@read_functions, {module, function}), do: :read, else: :write
  end

  @doc "Every impure category, for exhaustiveness checks and reporting."
  @spec categories() :: [category()]
  def categories do
    (Map.values(@impure_modules) ++ Map.values(@impure_functions))
    |> Enum.uniq()
    |> Enum.sort()
  end
end
