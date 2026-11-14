defmodule Argus.Raises do
  @moduledoc """
  What host code asks of the table of calls that raise instead of
  returning (`Argus.Rules.Clientlib.RaiseTables`): whether a call is one
  a named walk counts.

  The clauses are generated from the table's facts when argus is
  compiled, so every walk that asks reads one list, and what a walk
  counts differently from the list is a fact beside it.
  """

  tables = Argus.Tables.rows(Argus.Rules.Clientlib.RaiseTables)
  calls = tables["raising_call"]
  classes = Enum.group_by(tables["raising_call_reader"], &hd/1, fn [_reader, class] -> class end)
  uncounted = Enum.group_by(tables["raising_call_uncounted"], &hd/1, &tl/1)
  assumed = Enum.group_by(tables["raising_call_assumed"], &hd/1, &tl/1)
  readers = Enum.uniq(Map.keys(classes) ++ Map.keys(assumed))

  @typedoc "A walk that asks, as `raising_call_reader` and `raising_call_assumed` name it."
  @type reader :: unquote(Enum.reduce(Enum.map(readers, &String.to_atom/1), &{:|, [], [&1, &2]}))

  @doc """
  Whether `reader` counts a concrete `{mod, fun, arity}` as a call that
  raises instead of returning.
  """
  @spec counted?(reader(), {module(), atom(), arity()}) :: boolean()
  for reader <- readers do
    for [mod, name] <- Map.get(assumed, reader, []) do
      def counted?(
            unquote(String.to_atom(reader)),
            {unquote(Argus.Tables.module(mod)), unquote(String.to_atom(name)), _arity}
          ),
          do: true
    end

    for [mod, name, arity, class] <- calls,
        class in Map.get(classes, reader, []),
        [mod, name, arity] not in Map.get(uncounted, reader, []) do
      def counted?(
            unquote(String.to_atom(reader)),
            unquote(Macro.escape(Argus.Tables.call([mod, name, arity])))
          ),
          do: true
    end
  end

  def counted?(reader, {_mod, _fun, _arity})
      when reader in unquote(Enum.map(readers, &String.to_atom/1)),
      do: false

  @doc """
  The calls `reader` counts as raising, where the reader takes no name
  at every arity: `raising_call`'s rows of the reader's classes, but
  for the ones `raising_call_uncounted` takes out.
  """
  @spec calls(reader()) :: [mfa()]
  for reader <- readers, not Map.has_key?(assumed, reader) do
    def calls(unquote(String.to_atom(reader))) do
      unquote(
        Macro.escape(
          for [mod, name, arity, class] <- calls,
              class in Map.get(classes, reader, []),
              [mod, name, arity] not in Map.get(uncounted, reader, []),
              do: Argus.Tables.call([mod, name, arity])
        )
      )
    end
  end

  @doc """
  `counted?/2` of a call as a fact row spells it: its module as
  `inspect/1` does, its function's name, and its arity as a number or
  its digits.
  """
  @spec spelled?(reader(), String.t(), String.t(), non_neg_integer() | String.t()) :: boolean()
  def spelled?(reader, mod, name, arity) when is_binary(arity),
    do: spelled?(reader, mod, name, String.to_integer(arity))

  for reader <- readers do
    for [mod, name] <- Map.get(assumed, reader, []) do
      def spelled?(unquote(String.to_atom(reader)), unquote(mod), unquote(name), _arity), do: true
    end

    for [mod, name, arity, class] <- calls,
        class in Map.get(classes, reader, []),
        [mod, name, arity] not in Map.get(uncounted, reader, []) do
      def spelled?(unquote(String.to_atom(reader)), unquote(mod), unquote(name), unquote(arity)),
        do: true
    end
  end

  def spelled?(reader, mod, name, arity)
      when reader in unquote(Enum.map(readers, &String.to_atom/1)) and is_binary(mod) and
             is_binary(name) and is_integer(arity),
      do: false
end
