defmodule Argus.KeyedReads do
  @moduledoc false

  # What host code asks of the table of calls that read a container by a
  # key (`Argus.Rules.Clientlib.KeyedReads`): the reads one walk follows,
  # each with where its container and its key sit and how it answers.
  #
  # The views are computed from the table's facts when argus is compiled,
  # so every walk reads one list, and what a walk reads differently from
  # the list is a fact beside it.

  alias Argus.Tables

  tables = Tables.rows(Argus.Rules.Clientlib.KeyedReads)
  classes = Enum.group_by(tables["keyed_read_reader"], &hd/1, fn [_reader, s, a] -> {s, a} end)
  readers = Map.keys(classes)

  @typedoc "A walk that reads, as `keyed_read_reader` names it."
  @type reader :: unquote(Enum.reduce(Enum.map(readers, &String.to_atom/1), &{:|, [], [&1, &2]}))

  @typedoc """
  A keyed read: the arguments holding the container and the key, how
  the call answers, and the argument holding the default it answers
  without the key (`nil` where it takes none).
  """
  @type read :: %{
          store: atom(),
          container: non_neg_integer(),
          key: non_neg_integer(),
          answer: atom(),
          default: non_neg_integer() | nil
        }

  @doc """
  The reads `reader` follows: every call of `keyed_read_api` of a class
  `keyed_read_reader` gives the reader. A row of `:erlang` naming a
  guard BIF is a `bif` instruction's and no call's (`bif/2`).
  """
  @spec reads(reader()) :: %{mfa() => read()}
  for reader <- readers do
    def reads(unquote(String.to_atom(reader))) do
      unquote(
        Macro.escape(
          for [_mod, _name, _arity, store, container, key, answer, default] = row <-
                tables["keyed_read_api"],
              {store, answer} in Map.fetch!(classes, reader),
              into: %{} do
            {Tables.call(row),
             %{
               store: String.to_atom(store),
               container: container,
               key: key,
               answer: String.to_atom(answer),
               default:
                 case default do
                   {:absent} -> nil
                   {:arg, default} -> default
                 end
             }}
          end
        )
      )
    end
  end

  @doc """
  The keyed read a `bif` or `gc_bif` instruction is to `reader`, with
  the operands holding the container and the key and the register
  answered in: `:none` for any other instruction, and for a BIF the
  reader's classes do not hold.

  `Map.fetch!/2` is the `map_get` BIF and `Map.has_key?/2` the
  `is_map_key` BIF once compiled, so the table's rows for them are
  rows of `:erlang`, and a walk reads them here.
  """
  @spec bif(reader(), term()) :: {:ok, read(), term(), term(), term()} | :none
  def bif(reader, {:bif, name, _fail, args, dst}), do: bif(reader, name, args, dst)
  def bif(reader, {:gc_bif, name, _fail, _live, args, dst}), do: bif(reader, name, args, dst)
  def bif(_reader, _instr), do: :none

  defp bif(reader, name, args, dst) do
    case Map.fetch(reads(reader), {:erlang, name, length(args)}) do
      {:ok, read} -> {:ok, read, Enum.at(args, read.container), Enum.at(args, read.key), dst}
      :error -> :none
    end
  end

  @doc """
  The calls that set a field of a map (`keyed_write_api`): the
  arguments holding the map, the key and the value.
  """
  @spec writes() :: %{mfa() => {non_neg_integer(), non_neg_integer(), non_neg_integer()}}
  def writes do
    unquote(
      Macro.escape(
        for [_m, _n, _a, container, key, value] = row <- tables["keyed_write_api"], into: %{} do
          {Tables.call(row), {container, key, value}}
        end
      )
    )
  end
end
