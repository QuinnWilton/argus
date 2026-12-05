defmodule Argus.CallbackTable do
  @moduledoc false

  # What host code asks of the table of a server behaviour's callbacks
  # (`Argus.Rules.Clientlib.CallbackTables`): the callbacks one walk
  # reads, each with the parameter holding the server's state.
  #
  # The views are computed from the table's facts when argus is
  # compiled, so every walk reads one list.

  tables = Argus.Tables.rows(Argus.Rules.Clientlib.CallbackTables)
  roles = Enum.group_by(tables["callback_reader"], &hd/1, fn [_reader, role] -> role end)

  @typedoc "A walk that reads callbacks, as `callback_reader` names it."
  @type reader ::
          unquote(Enum.reduce(Enum.map(Map.keys(roles), &String.to_atom/1), &{:|, [], [&1, &2]}))

  @doc """
  The callbacks `reader` reads (`callback_api`'s rows of the roles
  `callback_reader` gives it), by name and arity: the parameter
  holding the server's state, -1 where the callback is handed none.
  """
  @spec callbacks(reader()) :: %{{atom(), arity()} => integer()}
  for {reader, roles} <- roles do
    def callbacks(unquote(String.to_atom(reader))) do
      unquote(
        Macro.escape(
          for [name, arity, state, role] <- tables["callback_api"], role in roles, into: %{} do
            {{String.to_atom(name), arity}, state}
          end
        )
      )
    end
  end

  @doc """
  The function names of a `gen_statem` callback module that are no
  state function (`statem_callback_name`).
  """
  @spec statem_callback_names() :: [atom()]
  def statem_callback_names do
    unquote(for [name] <- tables["statem_callback_name"], do: String.to_atom(name))
  end
end
