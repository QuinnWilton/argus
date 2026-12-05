defmodule Argus.Sites do
  @moduledoc false

  # Where an instruction is, looked up and never read out of its ID.
  #
  # An instruction ID is an opaque value: `Argus.InstrId.mint/2` makes one
  # for a function and an index, and nothing past the extractors may
  # depend on how it is spelled. Whoever needs an instruction's module,
  # function or index asks a table of the rows the host wrote when it
  # minted the IDs:
  #
  #   * `table/2` is one module's table, made from its functions and how
  #     many instructions each holds (`Argus.Graph.Sites` keeps one per
  #     module, beside the facts). It holds no ID: an instruction's ID is
  #     what `mint/2` answers for its function and index, so the table
  #     finds an ID by minting the candidates and comparing, and a change
  #     to the spelling moves no code here.
  #   * `routed/2` is a program's: each module's `fence/1` (the least and
  #     the greatest of its IDs, as text) chooses the tables an ID can be
  #     in, and only those are loaded. With IDs spelled as they are today
  #     that is one table; with any other spelling it is still every table
  #     that could hold the ID.
  #   * `spelled/0` answers from the ID's own text (`Argus.InstrId.parse/1`).
  #     It is for rows that have no program behind them: an embedder that
  #     builds findings from rows it solved itself, a `.facts` directory
  #     read back, a test that writes a row by hand. The query graph never
  #     uses it.
  #
  # `fetch/2` gives the instruction as an `Argus.InstrId` (module and
  # function as the facts spell them, arity and index); `func_of/2` the ID
  # of its function.

  alias Argus.InstrId

  @enforce_keys [:fetch]
  defstruct [:fetch]

  @typedoc "A way to look instructions up: a module's table, a program's, or the spelling."
  @type t :: %__MODULE__{fetch: (String.t() -> {:ok, InstrId.t()} | :error)}

  @typedoc """
  One module's table: a row for each function (its ID, its module and
  name as the facts spell them, its arity, how many instructions it
  holds, and the least and greatest of their IDs), and the least and
  greatest ID of the module, `nil` for a module of no instruction.
  """
  @type table :: %{
          functions: [
            {func :: String.t(), module :: String.t(), name :: String.t(), arity :: arity(),
             count :: non_neg_integer(), least :: String.t(), greatest :: String.t()}
          ],
          fence: fence() | nil
        }

  @typedoc "The least and the greatest ID of a module, as text."
  @type fence :: {String.t(), String.t()}

  @doc """
  A module's table, from its functions as `{name, arity, count}`: `count`
  is how many instructions the function holds, and its instructions are
  those of index 0 to `count - 1` (`Argus.Pipeline.Normalize`).

      iex> table = Argus.Sites.table(Demo, [{:run, 1, 3}])
      iex> Argus.Sites.fence(table)
      {"Demo:run/1#0", "Demo:run/1#2"}
  """
  @spec table(module(), [{atom(), arity(), non_neg_integer()}]) :: table()
  def table(module, functions) when is_atom(module) and is_list(functions) do
    module_string = inspect(module)

    rows =
      for {name, arity, count} <- functions, count > 0 do
        func = InstrId.func_id(module, name, arity)
        {least, greatest} = bounds(func, count)
        {func, module_string, InstrId.name(name), arity, count, least, greatest}
      end

    fence =
      case rows do
        [] ->
          nil

        rows ->
          {rows |> Enum.map(&elem(&1, 5)) |> Enum.min(),
           rows |> Enum.map(&elem(&1, 6)) |> Enum.max()}
      end

    %{functions: rows, fence: fence}
  end

  # The least and greatest of a function's IDs. Every one is minted and
  # compared: which index spells the least is the spelling's business.
  defp bounds(func, count) do
    first = InstrId.mint(func, 0)

    Enum.reduce(1..(count - 1)//1, {first, first}, fn index, {least, greatest} ->
      id = InstrId.mint(func, index)
      {min(least, id), max(greatest, id)}
    end)
  end

  @doc "A module's fence: the least and greatest of its IDs, `nil` when it holds none."
  @spec fence(table()) :: fence() | nil
  def fence(%{fence: fence}), do: fence

  @doc """
  Lookup in one module's table.

      iex> sites = Argus.Sites.of_table(Argus.Sites.table(Demo, [{:run, 1, 3}]))
      iex> Argus.Sites.fetch(sites, "Demo:run/1#2")
      {:ok, %Argus.InstrId{module: "Demo", func: "run", arity: 1, idx: 2}}
      iex> Argus.Sites.fetch(sites, "Demo:run/1#3")
      :error
  """
  @spec of_table(table()) :: t()
  def of_table(%{functions: _} = table), do: %__MODULE__{fetch: &in_table(table, &1)}

  @doc """
  Lookup in a program's tables. `fences` is each module's fence beside
  whatever names the module to `load`, which answers its table (or
  `:error` for one that cannot be read, which then holds no ID).
  """
  @spec routed([{fence(), key}], (key -> {:ok, table()} | :error)) :: t() when key: term()
  def routed(fences, load) when is_list(fences) and is_function(load, 1) do
    %__MODULE__{
      fetch: fn id ->
        Enum.find_value(fences, :error, fn {{least, greatest}, key} ->
          with true <- least <= id and id <= greatest,
               {:ok, table} <- load.(key),
               {:ok, _instr} = found <- in_table(table, id) do
            found
          else
            _ -> nil
          end
        end)
      end
    }
  end

  @doc """
  Lookup by asking `fetch` for each ID: for a caller that keeps the
  answers itself (`Argus.Graph.Sites`, which asks the query graph for
  each instruction, so that what reads one depends on that one alone).
  """
  @spec asked((String.t() -> {:ok, InstrId.t()} | :error)) :: t()
  def asked(fetch) when is_function(fetch, 1), do: %__MODULE__{fetch: fetch}

  @doc """
  Lookup by the ID's own text, for rows with no program behind them
  (see the moduledoc).

      iex> Argus.Sites.fetch(Argus.Sites.spelled(), "Demo:run/1#2")
      {:ok, %Argus.InstrId{module: "Demo", func: "run", arity: 1, idx: 2}}
  """
  @spec spelled() :: t()
  def spelled, do: %__MODULE__{fetch: &InstrId.parse/1}

  @doc "The instruction `id` names, or `:error` when the table holds no such ID."
  @spec fetch(t(), String.t()) :: {:ok, InstrId.t()} | :error
  def fetch(%__MODULE__{fetch: fetch}, id) when is_binary(id), do: fetch.(id)

  @doc """
  The ID of the function `id` is an instruction of.

      iex> Argus.Sites.func_of(Argus.Sites.spelled(), "Demo:run/1#2")
      {:ok, "Demo:run/1"}
  """
  @spec func_of(t(), String.t()) :: {:ok, String.t()} | :error
  def func_of(%__MODULE__{} = sites, id) when is_binary(id) do
    with {:ok, %InstrId{module: module, func: func, arity: arity}} <- fetch(sites, id) do
      {:ok, InstrId.func_id(module, func, arity)}
    end
  end

  @doc """
  Every instruction of a table with its function's ID, in the order the
  functions were given and by index within each: what a reader that
  walks a module's rows (`line_info`, say) joins them with.
  """
  @spec instructions(table()) :: Enumerable.t({String.t(), String.t()})
  def instructions(%{functions: functions}) do
    Stream.flat_map(functions, fn {func, _module, _name, _arity, count, _least, _greatest} ->
      Stream.map(0..(count - 1)//1, &{InstrId.mint(func, &1), func})
    end)
  end

  defp in_table(%{fence: nil}, _id), do: :error

  defp in_table(%{functions: functions}, id) do
    Enum.find_value(functions, :error, fn
      {func, module, name, arity, count, least, greatest} when least <= id and id <= greatest ->
        case index_of(func, id, 0, count) do
          nil -> nil
          index -> {:ok, %InstrId{module: module, func: name, arity: arity, idx: index}}
        end

      _function ->
        nil
    end)
  end

  defp index_of(_func, _id, count, count), do: nil

  defp index_of(func, id, index, count) do
    if InstrId.mint(func, index) == id, do: index, else: index_of(func, id, index + 1, count)
  end
end
