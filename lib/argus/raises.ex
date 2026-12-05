defmodule Argus.Raises.Counted do
  @moduledoc false

  # The program `Argus.Raises` solves when it is compiled: the table of
  # calls that raise, with the rule that says which a reader counts as its
  # output. A program needs an output, and the table module declares none,
  # since every program that includes it would then answer it.

  use Herbrand.Rules

  include Argus.Rules.Clientlib.RaiseTables

  output raising_call_counted
end

defmodule Argus.Raises do
  @moduledoc false

  # What host code asks of the table of calls that raise instead of
  # returning (`Argus.Rules.Clientlib.RaiseTables`): whether a call is one
  # a named walk counts.
  #
  # The clauses are generated from the table's facts when argus is
  # compiled, so every walk that asks reads one list, and what a walk
  # counts differently from the list is a fact beside it.

  # Which calls a reader counts is a rule beside the tables
  # (`raising_call_counted`), solved here once: a reader with no row
  # there is still a reader, and counts nothing.
  tables = Argus.Tables.rows(Argus.Rules.Clientlib.RaiseTables)
  readers = tables["raising_call_reader"] |> Enum.map(&hd/1) |> Enum.uniq() |> Enum.sort()

  counted =
    Argus.Raises.Counted
    |> Argus.Tables.derived()
    |> Map.fetch!("raising_call_counted")
    |> Enum.group_by(&hd/1, &tl/1)

  @typedoc "A walk that asks, as `raising_call_reader` names it."
  @type reader :: unquote(Enum.reduce(Enum.map(readers, &String.to_atom/1), &{:|, [], [&1, &2]}))

  @doc """
  Whether `reader` counts a concrete `{mod, fun, arity}` as a call that
  raises instead of returning.
  """
  @spec counted?(reader(), {module(), atom(), arity()}) :: boolean()
  for reader <- readers do
    for [mod, name, arity] <- Map.get(counted, reader, []) do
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
  The calls `reader` counts as raising: `raising_call`'s rows of the
  reader's classes, but for the ones `raising_call_uncounted` takes
  out.
  """
  @spec calls(reader()) :: [mfa()]
  for reader <- readers do
    def calls(unquote(String.to_atom(reader))) do
      unquote(Macro.escape(for row <- Map.get(counted, reader, []), do: Argus.Tables.call(row)))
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
    for [mod, name, arity] <- Map.get(counted, reader, []) do
      def spelled?(unquote(String.to_atom(reader)), unquote(mod), unquote(name), unquote(arity)),
        do: true
    end
  end

  def spelled?(reader, mod, name, arity)
      when reader in unquote(Enum.map(readers, &String.to_atom/1)) and is_binary(mod) and
             is_binary(name) and is_integer(arity),
      do: false
end
