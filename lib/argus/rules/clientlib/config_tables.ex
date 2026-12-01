defmodule Argus.Rules.Clientlib.ConfigTables do
  @moduledoc """
  The calls that read configuration or the node's own state by a key,
  as facts: what the host's walks of what a value depends on read
  (`Argus.Extractors.Dependence`, `Argus.Extractors.ParamFlow`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A lookup of a value kept outside the function's arguments, by the
  store it is kept in: the `application` environment, the operating
  system's (`system`), the `process_dictionary`, or a
  `persistent_term`. `default` is the argument holding what the call
  answers where the key is not set, absent where it takes none.
  """
  relation config_read_api(
             mod: symbol,
             name: symbol,
             arity: number,
             store: symbol,
             default: optional_arg
           )

  facts config_read_api: [
          {":application", "get_all_env", 0, "application", {:absent}},
          {":application", "get_all_env", 1, "application", {:absent}},
          {":application", "get_env", 1, "application", {:absent}},
          {":application", "get_env", 2, "application", {:absent}},
          {":application", "get_env", 3, "application", {:arg, 2}},
          {":erlang", "get", 1, "process_dictionary", {:absent}},
          {":os", "getenv", 1, "system", {:absent}},
          {":os", "getenv", 2, "system", {:arg, 1}},
          {":persistent_term", "get", 1, "persistent_term", {:absent}},
          {":persistent_term", "get", 2, "persistent_term", {:arg, 1}},
          {"Application", "fetch_env", 2, "application", {:absent}},
          {"Application", "fetch_env!", 2, "application", {:absent}},
          {"Application", "get_all_env", 1, "application", {:absent}},
          {"Application", "get_env", 2, "application", {:absent}},
          {"Application", "get_env", 3, "application", {:arg, 2}},
          {"Process", "get", 1, "process_dictionary", {:absent}},
          {"Process", "get", 2, "process_dictionary", {:arg, 1}},
          {"System", "fetch_env", 1, "system", {:absent}},
          {"System", "fetch_env!", 1, "system", {:absent}},
          {"System", "get_env", 1, "system", {:absent}},
          {"System", "get_env", 2, "system", {:arg, 1}}
        ]

  @doc """
  A walk of the host that follows such lookups, and a store it reads:
  `dependence` names what a value depends on
  (`Argus.Extractors.Dependence`), `param_flow` marks a value as the
  program's configuration (`Argus.Extractors.ParamFlow`).
  """
  relation config_read_reader(reader: symbol, store: symbol)

  facts config_read_reader: [
          {"dependence", "application"},
          {"dependence", "system"},
          {"dependence", "process_dictionary"},
          {"dependence", "persistent_term"},
          {"param_flow", "application"}
        ]

  @doc """
  A lookup of a store a reader reads that the reader does not read:
  its list did not hold `:application.get_all_env/0`, with nothing to
  say why.
  """
  relation config_read_uncounted(reader: symbol, mod: symbol, name: symbol, arity: number)

  facts config_read_uncounted: [{"dependence", ":application", "get_all_env", 0}]

  @doc """
  A category of effect (`Argus.EffectModel`) whose writes a dependence
  does not count: nothing a later read in the program's logic answers
  with.
  """
  relation quiet_effect(category: symbol)

  facts quiet_effect: [{"logging"}, {"time"}, {"random"}, {"process_dict"}, {"ets"}]

  @doc """
  A lookup of an existing atom by its name: what it answers is the
  caller's choice among the atoms that exist
  (`Argus.Extractors.ParamFlow`).
  """
  relation existing_atom_api(mod: symbol, name: symbol, arity: number)

  facts existing_atom_api: [
          {":erlang", "binary_to_existing_atom", 1},
          {":erlang", "binary_to_existing_atom", 2},
          {":erlang", "list_to_existing_atom", 1},
          {"List", "to_existing_atom", 1},
          {"String", "to_existing_atom", 1}
        ]
end
