defmodule Argus.Rules.Clientlib.KeyedReads do
  @moduledoc """
  The calls that read a map, a keyword list, a set or a table by a
  key, as facts: where the container and the key sit, and how the call
  answers.

  Many walks of the host ask this of a call, each for the reads it
  follows: the field a timer's ref was read from, the option a keyword
  list was asked for, the cookie a map was read under, the key a
  membership test bounds. Each held a list of its own, with the
  positions in an order of its own. `keyed_read_api` is the one list.
  A walk is a reader with a name, and reads the calls of the classes
  (the store a call reads and the way it answers) that
  `keyed_read_reader` gives it.

  The host's views are generated from the facts here when argus is
  compiled (`Argus.KeyedReads`), and a fact a package adds does not
  reach them.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call that reads `store` by a key: the argument holding the
  container, the argument holding the key, and how it answers.

  `store` is what the container is: a `map`; a `keyword` list; a
  `proplist`; a `set` of any of the set modules; a `list` asked for a
  member; a `keylist` of tuples asked by an element; an ETS `table`;
  anything `Access` reads (`access`); and for the compiler's slow path
  of `map.key`, which reads a map's field or calls a module's
  function, a `term`.

  `answer` is the call's answer by whether the key is there: `value`
  answers the value and `nil` without it; `undefined` the value and
  `:undefined`; `default` the value and the argument at `default`;
  `raises` the value, and raises without it; `ok_or_error` `{:ok,
  value}` and `:error`; `boolean` `true` and `false`; `tuple_or_false`
  the tuple found and `false`; `rows` the list of rows found, empty
  without it. `default` is absent for every other answer.

  A row names what the bytecode holds, not what the source spells.
  `Map.has_key?/2` and `:maps.is_key/2` are compiled to the
  `is_map_key` BIF and `Map.fetch!/2` and `:maps.get/2` to `map_get`,
  so those two rows are the BIFs': a `bif` instruction and no call,
  its operands in the argument order, which a walk reads in a clause
  of its own. `:maps.get/3` has no row: the compiler writes it out as
  a map match whose miss moves the default in, which the walks that
  read a map match read as that (the timer's field, a term's field, a
  cookie) and the walk of absent keys does not read as an ask.
  """
  relation keyed_read_api(
             mod: symbol,
             name: symbol,
             arity: number,
             store: symbol,
             container: number,
             key: number,
             answer: symbol,
             default: optional_arg
           )

  facts keyed_read_api: [
          {"Access", "get", 3, "access", 0, 1, "default", {:arg, 2}},
          {"Access", "get", 2, "access", 0, 1, "value", {:absent}},
          {":lists", "keymember", 3, "keylist", 2, 0, "boolean", {:absent}},
          {":lists", "keyfind", 3, "keylist", 2, 0, "tuple_or_false", {:absent}},
          {"Keyword", "has_key?", 2, "keyword", 0, 1, "boolean", {:absent}},
          {"Keyword", "get", 3, "keyword", 0, 1, "default", {:arg, 2}},
          {"Keyword", "fetch!", 2, "keyword", 0, 1, "raises", {:absent}},
          {"Keyword", "get", 2, "keyword", 0, 1, "value", {:absent}},
          {"Enum", "__in__", 2, "list", 1, 0, "boolean", {:absent}},
          {"Enum", "member?", 2, "list", 0, 1, "boolean", {:absent}},
          {":lists", "member", 2, "list", 1, 0, "boolean", {:absent}},
          {":erlang", "is_map_key", 2, "map", 1, 0, "boolean", {:absent}},
          {"Map", "get", 3, "map", 0, 1, "default", {:arg, 2}},
          {"Map", "fetch", 2, "map", 0, 1, "ok_or_error", {:absent}},
          {":maps", "find", 2, "map", 1, 0, "ok_or_error", {:absent}},
          {":erlang", "map_get", 2, "map", 1, 0, "raises", {:absent}},
          {"Map", "get", 2, "map", 0, 1, "value", {:absent}},
          {":proplists", "get_value", 3, "proplist", 1, 0, "default", {:arg, 2}},
          {":proplists", "get_value", 2, "proplist", 1, 0, "undefined", {:absent}},
          {"MapSet", "member?", 2, "set", 0, 1, "boolean", {:absent}},
          {":gb_sets", "is_element", 2, "set", 1, 0, "boolean", {:absent}},
          {":gb_sets", "is_member", 2, "set", 1, 0, "boolean", {:absent}},
          {":ordsets", "is_element", 2, "set", 1, 0, "boolean", {:absent}},
          {":sets", "is_element", 2, "set", 1, 0, "boolean", {:absent}},
          {":ets", "member", 2, "table", 0, 1, "boolean", {:absent}},
          {":ets", "lookup", 2, "table", 0, 1, "rows", {:absent}},
          {":elixir_erl_pass", "no_parens_remote", 2, "term", 0, 1, "ok_or_error", {:absent}}
        ]

  @doc """
  A walk of the host that follows keyed reads, and a class of them it
  reads: every call of `keyed_read_api` with that `store` and that
  `answer`.

  `timer_field` names the field a timer's ref was read from
  (`Argus.Extractors.ErrorHandling`); `option_values` the option a
  list was asked for (`Argus.Extractors.OptionValues`); `bounded_key`
  and `bounded_member` the lookups and membership tests that bound a
  value (`Argus.Extractors.ParamFlow.Bounded`); `cookies` the reads of
  a conn's cookies (`Argus.Extractors.ParamFlow.Cookies`);
  `field_read` the reads of a term's field
  (`Argus.Extractors.TermFlow`); `absent` the asks whose answer says a
  key is not there (`Argus.Extractors.StateGate.Absent`);
  `security_values` the read of a map an identity passes through
  (`Argus.Extractors.SecurityValues`).
  """
  relation keyed_read_reader(reader: symbol, store: symbol, answer: symbol)

  facts keyed_read_reader: [
          {"absent", "keylist", "boolean"},
          {"absent", "keylist", "tuple_or_false"},
          {"absent", "keyword", "boolean"},
          {"absent", "keyword", "value"},
          {"absent", "list", "boolean"},
          {"absent", "map", "boolean"},
          {"absent", "map", "default"},
          {"absent", "map", "ok_or_error"},
          {"absent", "map", "value"},
          {"absent", "proplist", "undefined"},
          {"absent", "set", "boolean"},
          {"absent", "table", "boolean"},
          {"absent", "table", "rows"},
          {"bounded_key", "map", "boolean"},
          {"bounded_key", "map", "ok_or_error"},
          {"bounded_key", "map", "raises"},
          {"bounded_member", "list", "boolean"},
          {"cookies", "access", "default"},
          {"cookies", "access", "value"},
          {"cookies", "map", "default"},
          {"cookies", "map", "ok_or_error"},
          {"cookies", "map", "raises"},
          {"cookies", "map", "value"},
          {"field_read", "access", "default"},
          {"field_read", "access", "value"},
          {"field_read", "map", "default"},
          {"field_read", "map", "ok_or_error"},
          {"field_read", "map", "raises"},
          {"field_read", "map", "value"},
          {"field_read", "term", "ok_or_error"},
          {"option_values", "keyword", "default"},
          {"option_values", "keyword", "raises"},
          {"option_values", "keyword", "value"},
          {"option_values", "proplist", "default"},
          {"option_values", "proplist", "undefined"},
          {"timer_field", "map", "default"},
          {"timer_field", "map", "raises"},
          {"timer_field", "map", "value"},
          {"security_values", "map", "raises"}
        ]

  @doc """
  A call that sets a field of a map: the arguments holding the map,
  the key and the value.
  """
  relation keyed_write_api(
             mod: symbol,
             name: symbol,
             arity: number,
             container: number,
             key: number,
             value: number
           )

  facts keyed_write_api: [{"Map", "put", 3, 0, 1, 2}, {":maps", "put", 3, 2, 0, 1}]

  @doc """
  A call that one compiler writes as a call and another as an
  instruction that calls nothing: the instruction's name, as
  `instruction` spells its `op`.

  `:maps.put/3` is a call under OTP 29 and, under OTP 28, the map
  update `put_map_assoc` behind an `is_map` test whose other side
  raises `{:badmap, _}`. `:maps.get/3` is a map match whose miss moves
  the default in. A walk that reads a table naming such a call reads
  the instruction as the same thing: the write of a field
  (`keyed_write_api`), a result made of its operands
  (`propagator_api`), an option put into a list (`option_merge_api`).
  The kinds fixtures that turn on a `Map.put/3` hold the walks to it
  on both toolchains, and the check of every form of a table's calls
  takes the instruction for the call where this names it.

  A table whose walk does not read the instruction as the call does
  not list the call: `keyed_read_api` has no `:maps.get/3`.
  """
  relation call_instruction(op: symbol, mod: symbol, name: symbol, arity: number)

  facts call_instruction: [
          {"put_map_assoc", "Map", "put", 3},
          {"put_map_assoc", ":maps", "put", 3},
          {"get_map_elements", ":maps", "get", 3}
        ]
end
