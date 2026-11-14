defmodule Argus.KeyedReads do
  @moduledoc """
  What host code asks of the table of calls that read a container by a
  key (`Argus.Rules.Clientlib.KeyedReads`): the reads one walk follows,
  each with where its container and its key sit and how it answers.

  The views are computed from the table's facts when argus is compiled,
  so every walk reads one list, and what a walk reads differently from
  the list is a fact beside it.
  """

  alias Argus.Tables

  tables = Tables.rows(Argus.Rules.Clientlib.KeyedReads)
  classes = Enum.group_by(tables["keyed_read_reader"], &hd/1, fn [_reader, s, a] -> {s, a} end)
  uncounted = Enum.group_by(tables["keyed_read_uncounted"], &hd/1, &tl/1)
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
  `keyed_read_reader` gives the reader, but for the calls
  `keyed_read_uncounted` takes out.
  """
  @spec reads(reader()) :: %{mfa() => read()}
  for reader <- readers do
    def reads(unquote(String.to_atom(reader))) do
      unquote(
        Macro.escape(
          for [mod, name, arity, store, container, key, answer, default] = row <-
                tables["keyed_read_api"],
              {store, answer} in Map.fetch!(classes, reader),
              [mod, name, arity] not in Map.get(uncounted, reader, []),
              into: %{} do
            {Tables.call(row),
             %{
               store: String.to_atom(store),
               container: container,
               key: key,
               answer: String.to_atom(answer),
               default: if(default < 0, do: nil, else: default)
             }}
          end
        )
      )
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
