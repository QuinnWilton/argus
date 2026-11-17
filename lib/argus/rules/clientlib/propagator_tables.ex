defmodule Argus.Rules.Clientlib.PropagatorTables do
  @moduledoc """
  The calls whose result is made of their arguments, as facts: which
  arguments' data reaches the result, which calls are a function of
  their arguments alone, which only encode or select.

  Several walks of the host follow a value through a call, and each
  asks a question of its own: `ParamFlow` which arguments a result
  carries, its bounding walk which calls add nothing of their own,
  `SqlInjection` which conversions keep a statement's text,
  `VerificationGate` which encodings a digest goes through,
  `DecodedOrigin` which calls hand back bytes or elements they were
  given. The lists overlap without one holding another: each is a
  relation here, and the docs say how each stands to `propagator_api`,
  the widest. The host's views are generated from the facts here when
  argus is compiled (`Argus.PropagatorTable`), and a fact a package
  adds does not reach them.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both; callees are spelled as the
  bytecode spells them (`Kernel.to_string/1` is
  `String.Chars.to_string/1`). A position is 0-based; an arity of -1
  is every arity, and the name `*` every function of the module.
  """

  use Herbrand.Rules, library: true

  @doc """
  A call whose result carries the data of its argument `from`: a
  decoder, an accessor, a string or collection operation
  (`Argus.Extractors.ParamFlow.Propagators`). A call with several rows
  carries each. Every other call's result is taken for fresh, so a
  missing row costs a finding and not a false one. The positions are
  the OTP and Elixir signatures': `:maps.get(Key, Map)` carries its
  map, position 1.

  A row names the call the bytecode holds. `Tuple.insert_at/3` is
  `:erlang.insert_element/3` once compiled, the index first, and is
  listed as that. `:maps.get/3` is written out as a map match whose
  miss moves the default in (`call_instruction`), and the walk carries
  both as it carries any match and any move.
  """
  relation propagator_api(mod: symbol, name: symbol, arity: number, from: number)

  facts propagator_api: [
          {":erlang", "binary_to_list", -1, 0},
          {":erlang", "list_to_binary", -1, 0},
          {":erlang", "iolist_to_binary", -1, 0},
          {":erlang", "tuple_to_list", -1, 0},
          {":erlang", "list_to_tuple", -1, 0},
          {":erlang", "binary_part", -1, 0},
          {":erlang", "split_binary", -1, 0},
          {":erlang", "atom_to_binary", -1, 0},
          {":erlang", "atom_to_list", -1, 0},
          {":erlang", "term_to_binary", -1, 0},
          {":erlang", "hd", -1, 0},
          {":erlang", "tl", -1, 0},
          {":erlang", "binary_to_existing_atom", -1, 0},
          {":erlang", "list_to_existing_atom", -1, 0},
          {"Atom", "to_string", 1, 0},
          {"Atom", "to_charlist", 1, 0},
          {":erlang", "element", -1, 1},
          {":erlang", "map_get", -1, 1},
          {":erlang", "++", 2, 0},
          {":erlang", "++", 2, 1},
          {":maps", "get", 2, 1},
          {":maps", "get", 3, 1},
          {":maps", "get", 3, 2},
          {":maps", "keys", -1, 0},
          {":maps", "values", -1, 0},
          {":maps", "to_list", -1, 0},
          {":maps", "from_list", -1, 0},
          {":maps", "find", 2, 1},
          {":maps", "put", 3, 1},
          {":maps", "put", 3, 2},
          {":maps", "merge", 2, 0},
          {":maps", "merge", 2, 1},
          {":maps", "update", 3, 1},
          {":maps", "update", 3, 2},
          {":maps", "take", -1, 1},
          {":maps", "remove", -1, 1},
          {":maps", "with", -1, 1},
          {":maps", "without", -1, 1},
          {":maps", "filter", -1, 1},
          {":maps", "map", -1, 1},
          {":lists", "reverse", 1, 0},
          {":lists", "append", 1, 0},
          {":lists", "flatten", 1, 0},
          {":lists", "sort", 1, 0},
          {":lists", "usort", 1, 0},
          {":lists", "concat", 1, 0},
          {":lists", "last", 1, 0},
          {":lists", "droplast", 1, 0},
          {":lists", "sublist", 1, 0},
          {":lists", "sublist", -1, 0},
          {":lists", "reverse", 2, 0},
          {":lists", "reverse", 2, 1},
          {":lists", "append", 2, 0},
          {":lists", "append", 2, 1},
          {":lists", "flatten", 2, 0},
          {":lists", "flatten", 2, 1},
          {":lists", "sort", 2, 1},
          {":lists", "usort", 2, 1},
          {":lists", "nthtail", 2, 1},
          {":lists", "nth", 2, 1},
          {":lists", "keyfind", 3, 2},
          {":lists", "zip", 2, 0},
          {":lists", "zip", 2, 1},
          {":lists", "join", 2, 0},
          {":lists", "join", 2, 1},
          {":lists", "split", 2, 1},
          {":lists", "enumerate", 1, 0},
          {":lists", "enumerate", 2, 1},
          {":lists", "enumerate", 3, 2},
          {":binary", "*", -1, 0},
          {":binary", "replace", -1, 0},
          {":binary", "replace", -1, 2},
          {":string", "*", -1, 0},
          {":string", "replace", -1, 0},
          {":string", "replace", -1, 2},
          {":re", "run", -1, 0},
          {":re", "split", -1, 0},
          {":re", "replace", -1, 0},
          {":re", "replace", -1, 2},
          {"Regex", "run", -1, 1},
          {"Regex", "scan", -1, 1},
          {"Regex", "named_captures", -1, 1},
          {"Regex", "split", -1, 1},
          {"Regex", "replace", -1, 1},
          {"Regex", "replace", -1, 2},
          {":unicode", "*", -1, 0},
          {"Access", "get", -1, 0},
          {"Access", "fetch", -1, 0},
          {"Access", "fetch!", -1, 0},
          {":elixir_erl_pass", "no_parens_remote", 2, 0},
          {"String", "*", -1, 0},
          {"String", "replace", -1, 0},
          {"String", "replace", -1, 2},
          {"String", "pad_leading", -1, 0},
          {"String", "pad_leading", -1, 2},
          {"String", "pad_trailing", -1, 0},
          {"String", "pad_trailing", -1, 2},
          {"Enum", "at", -1, 0},
          {"Enum", "fetch", -1, 0},
          {"Enum", "fetch!", -1, 0},
          {"Enum", "filter", -1, 0},
          {"Enum", "reject", -1, 0},
          {"Enum", "take", -1, 0},
          {"Enum", "drop", -1, 0},
          {"Enum", "reverse", -1, 0},
          {"Enum", "sort", -1, 0},
          {"Enum", "sort_by", -1, 0},
          {"Enum", "uniq", -1, 0},
          {"Enum", "uniq_by", -1, 0},
          {"Enum", "concat", -1, 0},
          {"Enum", "to_list", -1, 0},
          {"Enum", "slice", -1, 0},
          {"Enum", "split", -1, 0},
          {"Enum", "chunk_every", -1, 0},
          {"Enum", "with_index", -1, 0},
          {"Enum", "group_by", -1, 0},
          {"Enum", "frequencies", -1, 0},
          {"Enum", "min", -1, 0},
          {"Enum", "max", -1, 0},
          {"Enum", "find", -1, 0},
          {"Enum", "zip", -1, 0},
          {"Enum", "zip", -1, 1},
          {"Enum", "join", -1, 0},
          {"Enum", "join", -1, 1},
          {"Stream", "with_index", -1, 0},
          {"Enum", "into", 2, 0},
          {"Enum", "into", 2, 1},
          {"Enum", "into", 3, 1},
          {"Enum", "map_join", 3, 1},
          {"Enum", "reduce", 2, 0},
          {"Enum", "reduce", 3, 1},
          {"List", "first", -1, 0},
          {"List", "last", -1, 0},
          {"List", "flatten", -1, 0},
          {"List", "to_string", -1, 0},
          {"List", "to_charlist", -1, 0},
          {"List", "wrap", -1, 0},
          {"List", "delete", -1, 0},
          {"List", "to_tuple", -1, 0},
          {"List", "zip", -1, 0},
          {"List", "keyfind", -1, 0},
          {"List", "to_existing_atom", -1, 0},
          {"List", "insert_at", 3, 0},
          {"List", "insert_at", 3, 2},
          {"List", "replace_at", 3, 0},
          {"List", "replace_at", 3, 2},
          {"List", "update_at", 3, 0},
          {"Map", "get", -1, 0},
          {"Map", "fetch", -1, 0},
          {"Map", "fetch!", -1, 0},
          {"Map", "keys", -1, 0},
          {"Map", "values", -1, 0},
          {"Map", "to_list", -1, 0},
          {"Map", "take", -1, 0},
          {"Map", "drop", -1, 0},
          {"Map", "split", -1, 0},
          {"Map", "pop", -1, 0},
          {"Map", "from_struct", -1, 0},
          {"Map", "filter", -1, 0},
          {"Map", "reject", -1, 0},
          {"Map", "update!", -1, 0},
          {"Map", "new", 1, 0},
          {"Map", "get", 3, 0},
          {"Map", "get", 3, 2},
          {"Map", "put", 3, 0},
          {"Map", "put", 3, 2},
          {"Map", "put_new", 3, 0},
          {"Map", "put_new", 3, 2},
          {"Map", "merge", -1, 0},
          {"Map", "merge", -1, 1},
          {"Map", "update", 4, 0},
          {"Map", "update", 4, 2},
          {"Keyword", "get", -1, 0},
          {"Keyword", "fetch", -1, 0},
          {"Keyword", "fetch!", -1, 0},
          {"Keyword", "keys", -1, 0},
          {"Keyword", "values", -1, 0},
          {"Keyword", "take", -1, 0},
          {"Keyword", "drop", -1, 0},
          {"Keyword", "delete", -1, 0},
          {"Keyword", "pop", -1, 0},
          {"Keyword", "get", 3, 0},
          {"Keyword", "get", 3, 2},
          {"Keyword", "put", 3, 0},
          {"Keyword", "put", 3, 2},
          {"Keyword", "merge", 2, 0},
          {"Keyword", "merge", 2, 1},
          {"Tuple", "to_list", -1, 0},
          {"Tuple", "delete_at", -1, 0},
          {":erlang", "insert_element", 3, 1},
          {":erlang", "insert_element", 3, 2},
          {"Tuple", "append", 2, 0},
          {"Tuple", "append", 2, 1},
          {"String.Chars", "to_string", 1, 0},
          {"List.Chars", "to_charlist", 1, 0},
          {"Kernel", "inspect", -1, 0},
          {"Kernel", "get_in", -1, 0},
          {"Kernel", "then", -1, 0},
          {"Kernel", "struct", 2, 0},
          {"Kernel", "struct", 2, 1},
          {"Kernel", "struct!", 2, 0},
          {"Kernel", "struct!", 2, 1},
          {"Kernel", "put_in", 3, 0},
          {"Kernel", "put_in", 3, 2},
          {"Jason", "decode", -1, 0},
          {"Jason", "decode!", -1, 0},
          {"Jason", "encode", -1, 0},
          {"Jason", "encode!", -1, 0},
          {"JSON", "decode", -1, 0},
          {"JSON", "decode!", -1, 0},
          {":json", "decode", -1, 0},
          {"Base", "decode64", -1, 0},
          {"Base", "decode64!", -1, 0},
          {"Base", "url_decode64", -1, 0},
          {"Base", "url_decode64!", -1, 0},
          {"Base", "encode64", -1, 0},
          {"Base", "decode16", -1, 0},
          {"Base", "decode16!", -1, 0},
          {"URI", "decode", -1, 0},
          {"URI", "decode_www_form", -1, 0},
          {"URI", "decode_query", -1, 0},
          {"URI", "parse", -1, 0},
          {"URI", "new", -1, 0},
          {"Plug.HTML", "html_escape", 1, 0},
          {"Phoenix.HTML", "html_escape", 1, 0},
          {"Phoenix.HTML", "safe_to_string", 1, 0},
          {"Phoenix.HTML", "raw", 1, 0},
          {"Plug.Conn.Query", "decode", -1, 0},
          {"Plug.Conn", "get_req_header", -1, 0},
          {"Plug.Conn", "fetch_query_params", -1, 0},
          {"Plug.Conn", "read_body", -1, 0},
          {"Plug.Conn", "fetch_cookies", -1, 0},
          {"Plug.Conn.Utils", "*", -1, 0},
          {"Phoenix.HTML.Engine", "fetch_assign!", 2, 0},
          {"Phoenix.Component", "assign", 2, 0},
          {"Phoenix.Component", "assign", 2, 1},
          {"Phoenix.Component", "assign", 3, 0},
          {"Phoenix.Component", "assign", 3, 2},
          {"Phoenix.LiveView", "assign", 2, 0},
          {"Phoenix.LiveView", "assign", 2, 1},
          {"Phoenix.LiveView", "assign", 3, 0},
          {"Phoenix.LiveView", "assign", 3, 2},
          {"Phoenix.LiveView.LiveStream", "mark_consumable", 1, 0}
        ]

  @doc """
  A BIF of `:erlang` that compiles to an instruction and not a call,
  whose result carries the data of its operand `from`, the operands in
  the signature's order.
  """
  relation propagator_bif(name: symbol, arity: number, from: number)

  facts propagator_bif: [
          {"++", 2, 0},
          {"++", 2, 1},
          {"binary_part", 2, 0},
          {"binary_part", 3, 0},
          {"element", 2, 1},
          {"hd", 1, 0},
          {"map_get", 2, 1},
          {"tl", 1, 0}
        ]

  @doc """
  An enumeration that pairs each element with a counter: the counter's
  field in each pair. The counter is made of no argument's data where
  the arguments `counted_call_literal` names are integer literals.
  """
  relation counted_call_api(mod: symbol, name: symbol, arity: number, counter: number)

  facts counted_call_api: [
          {"Enum", "with_index", 1, 1},
          {"Enum", "with_index", 2, 1},
          {"Stream", "with_index", 1, 1},
          {"Stream", "with_index", 2, 1},
          {":lists", "enumerate", 1, 0},
          {":lists", "enumerate", 2, 0},
          {":lists", "enumerate", 3, 0}
        ]

  @doc """
  An argument of a `counted_call_api` call that must be an integer
  literal for the counter to be one: the offset and the step. A fun
  in `Enum.with_index/2`'s offset position makes the elements its
  results instead.
  """
  relation counted_call_literal(mod: symbol, name: symbol, arity: number, arg: number)

  facts counted_call_literal: [
          {"Enum", "with_index", 2, 1},
          {"Stream", "with_index", 2, 1},
          {":lists", "enumerate", 2, 0},
          {":lists", "enumerate", 3, 0},
          {":lists", "enumerate", 3, 1}
        ]

  @doc """
  A higher-order call whose result is made of what its fun returns
  (`Argus.Extractors.ParamFlow.Returns`). Each is a row of
  `element_call_api`, which says where the collection and the fun sit:
  the fun's first parameter is an element of the collection. Its
  second parameter, where it takes an accumulator, is made of the
  argument `accumulator`; and the result is made of the argument
  `base` as well as of the fun's returns. Either is -1 where there is
  none. A call whose fun is a predicate is not here: what a predicate
  returns is not in the result.
  """
  relation fun_result_api(
             mod: symbol,
             name: symbol,
             arity: number,
             accumulator: number,
             base: number
           )

  facts fun_result_api: [
          {"Enum", "flat_map", 2, -1, -1},
          {"Enum", "group_by", 2, -1, 0},
          {"Enum", "into", 3, -1, 1},
          {"Enum", "map", 2, -1, -1},
          {"Enum", "map_join", 2, -1, -1},
          {"Enum", "map_join", 3, -1, 1},
          {"Enum", "reduce", 2, 0, 0},
          {"Enum", "reduce", 3, 1, 1},
          {"Map", "new", 2, -1, -1},
          {":lists", "flatmap", 2, -1, -1},
          {":lists", "foldl", 3, 1, 1},
          {":lists", "foldr", 3, 1, 1},
          {":lists", "map", 2, -1, -1}
        ]

  @doc """
  A higher-order call that runs its fun on each element of a
  collection for what the fun does, and answers nothing of it. Each is
  a row of `element_call_api`, which says where the collection and the
  fun sit. A validator run so bounds every element of the list
  (`Argus.Extractors.ParamFlow.Bounded`).
  """
  relation each_call_api(mod: symbol, name: symbol, arity: number)

  facts each_call_api: [{"Enum", "each", 2}, {":lists", "foreach", 2}]

  @doc """
  A module whose functions take no fun and read nothing but their
  arguments, so that a call into it is a function of its arguments
  alone (`Argus.Extractors.ParamFlow.Bounded`). Not `:erlang`, whose
  BIFs read the node's state or build funs of any code, nor `:binary`,
  which can answer how a binary is stored, nor `Enum`, `Map` or
  `Keyword`, which dispatch a protocol on a struct. Narrower than the
  effect model's `pure_module`, which asks only that a function do
  nothing but compute.
  """
  relation argument_only_module(mod: symbol)

  facts argument_only_module: [
          {":unicode"},
          {":lists"},
          {":string"},
          {":base64"},
          {"Atom"},
          {"Base"},
          {"Float"},
          {"Integer"},
          {"List"},
          {"String"},
          {"Tuple"}
        ]

  @doc """
  A call outside the pure modules whose result is bounded by its
  arguments: a `conversion`, a function of its arguments alone; or an
  `atom_name`, which reads an atom's name out, so that whatever the
  argument the result is an existing atom's name.

  Every `atom_name` is a row of `propagator_api`. A `conversion` need
  not be: the integer conversions and the `Macro` and `Module`
  functions here are no propagators.
  """
  relation bounded_call_api(mod: symbol, name: symbol, arity: number, kind: symbol)

  facts bounded_call_api: [
          {"Macro", "camelize", 1, "conversion"},
          {"Macro", "underscore", 1, "conversion"},
          {"Macro", "unescape_string", 1, "conversion"},
          {"Module", "split", 1, "conversion"},
          {":erlang", "++", 2, "conversion"},
          {":erlang", "binary_to_list", 1, "conversion"},
          {":erlang", "integer_to_binary", 1, "conversion"},
          {":erlang", "integer_to_binary", 2, "conversion"},
          {":erlang", "integer_to_list", 1, "conversion"},
          {":erlang", "integer_to_list", 2, "conversion"},
          {":erlang", "iolist_to_binary", 1, "conversion"},
          {":erlang", "list_to_binary", 1, "conversion"},
          {"Atom", "to_charlist", 1, "atom_name"},
          {"Atom", "to_string", 1, "atom_name"},
          {":erlang", "atom_to_binary", 1, "atom_name"},
          {":erlang", "atom_to_binary", 2, "atom_name"},
          {":erlang", "atom_to_list", 1, "atom_name"}
        ]

  @doc """
  A conversion that keeps the text of a SQL statement or the keys and
  values it is built from (`Argus.Extractors.SqlInjection`): the
  result is made of the first argument.

  Each is a row of `propagator_api` at position 0 but
  `IO.iodata_to_binary/1`, which is followed here alone.
  """
  relation text_conversion_api(mod: symbol, name: symbol, arity: number)

  facts text_conversion_api: [
          {"String.Chars", "to_string", 1},
          {"IO", "iodata_to_binary", 1},
          {":erlang", "iolist_to_binary", 1},
          {"List", "to_string", 1},
          {":maps", "keys", 1},
          {":maps", "values", 1},
          {"Map", "keys", 1},
          {"Map", "values", 1}
        ]

  @doc """
  An encoding a digest goes through before it is compared
  (`Argus.Extractors.VerificationGate`). Some are rows of
  `propagator_api` and some are not: `Base.encode16/1,2`,
  `Base.url_encode64/1,2`, `:base64.encode/1` and `:base64.decode/1`
  are followed here alone.
  """
  relation digest_encoding_api(mod: symbol, name: symbol, arity: number)

  facts digest_encoding_api: [
          {"Base", "encode16", 1},
          {"Base", "encode16", 2},
          {"Base", "encode64", 1},
          {"Base", "encode64", 2},
          {"Base", "url_encode64", 1},
          {"Base", "url_encode64", 2},
          {"Base", "decode16!", 1},
          {"Base", "decode16!", 2},
          {"Base", "decode64!", 1},
          {"Base", "decode64!", 2},
          {"Base", "url_decode64!", 1},
          {"Base", "url_decode64!", 2},
          {":binary", "encode_hex", 1},
          {":binary", "encode_hex", 2},
          {":base64", "encode", 1},
          {":base64", "decode", 1}
        ]

  @doc """
  A transformation of bytes whose output is made of its input alone,
  which the effect model leaves unclassified
  (`Argus.Extractors.DecodedOrigin`). None is a row of
  `propagator_api`.
  """
  relation byte_transform_api(mod: symbol, name: symbol, arity: number)

  facts byte_transform_api: [
          {":zlib", "uncompress", 1},
          {":zlib", "gunzip", 1},
          {":zlib", "unzip", 1}
        ]

  @doc """
  A call that hands back elements of a collection its fun only chooses
  or orders (`Argus.Extractors.DecodedOrigin`): the result is made of
  the argument `from` (the collection, and a default where the call
  takes one), not of what the fun captured.
  """
  relation selection_api(mod: symbol, name: symbol, arity: number, from: number)

  facts selection_api: [
          {"Enum", "dedup_by", 2, 0},
          {"Enum", "drop_while", 2, 0},
          {"Enum", "filter", 2, 0},
          {"Enum", "find", 2, 0},
          {"Enum", "find", 3, 0},
          {"Enum", "find", 3, 1},
          {"Enum", "reject", 2, 0},
          {"Enum", "sort", 2, 0},
          {"Enum", "sort_by", 2, 0},
          {"Enum", "sort_by", 3, 0},
          {"Enum", "split_with", 2, 0},
          {"Enum", "take_while", 2, 0},
          {"Enum", "uniq_by", 2, 0},
          {":lists", "filter", 2, 1},
          {":lists", "sort", 2, 1}
        ]

  @doc """
  A call that answers a value no atom is: a reference, a pid, a
  number, a port (`Argus.Extractors.StateGate`). What a gate's field
  is set to from one of these is outside any atom the gate admits.
  """
  relation nonatom_call_api(mod: symbol, name: symbol, arity: number)

  facts nonatom_call_api: [
          {"System", "monotonic_time", 0},
          {":erlang", "spawn_link", 5},
          {":os", "system_time", 1},
          {":erlang", "spawn_link", 1},
          {"Process", "send_after", 3},
          {":erlang", "spawn", 4},
          {":erlang", "monitor", 3},
          {":erlang", "spawn_monitor", 2},
          {":erlang", "self", 0},
          {":erlang", "system_time", 1},
          {":erlang", "spawn", 1},
          {":erlang", "spawn_link", 2},
          {"System", "system_time", 1},
          {"System", "unique_integer", 1},
          {"Process", "monitor", 2},
          {":erlang", "spawn", 5},
          {":erlang", "spawn", 3},
          {"Process", "monitor", 1},
          {":erlang", "spawn_monitor", 1},
          {":erlang", "start_timer", 3},
          {":erlang", "spawn_opt", 2},
          {"System", "unique_integer", 0},
          {":erlang", "spawn_monitor", 3},
          {":erlang", "start_timer", 4},
          {":erlang", "spawn_monitor", 4},
          {":os", "system_time", 0},
          {":erlang", "open_port", 2},
          {":erlang", "monitor", 2},
          {":erlang", "timestamp", 0},
          {":erlang", "spawn_monitor", 5},
          {":erlang", "send_after", 3},
          {":erlang", "spawn_opt", 5},
          {"Process", "send_after", 4},
          {":erlang", "spawn", 2},
          {":erlang", "spawn_opt", 4},
          {":erlang", "make_ref", 0},
          {":erlang", "unique_integer", 0},
          {":erlang", "monotonic_time", 0},
          {"System", "monotonic_time", 1},
          {":erlang", "unique_integer", 1},
          {"System", "os_time", 1},
          {":erlang", "spawn_link", 3},
          {":erlang", "monotonic_time", 1},
          {":erlang", "spawn_opt", 3},
          {":erlang", "spawn_link", 4},
          {"System", "os_time", 0},
          {":os", "timestamp", 0},
          {":erlang", "spawn_opt", 1},
          {":erlang", "system_time", 0},
          {":erlang", "send_after", 4},
          {"System", "system_time", 0}
        ]
end
