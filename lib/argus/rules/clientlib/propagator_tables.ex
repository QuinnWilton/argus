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
  `String.Chars.to_string/1`). A position is 0-based.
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
  relation propagator_api(mod: symbol, name: symbol, arity: arities, from: number)

  facts propagator_api: [
          {":erlang", "binary_to_list", {:any_arity}, 0},
          {":erlang", "list_to_binary", {:any_arity}, 0},
          {":erlang", "iolist_to_binary", {:any_arity}, 0},
          {":erlang", "tuple_to_list", {:any_arity}, 0},
          {":erlang", "list_to_tuple", {:any_arity}, 0},
          {":erlang", "binary_part", {:any_arity}, 0},
          {":erlang", "split_binary", {:any_arity}, 0},
          {":erlang", "atom_to_binary", {:any_arity}, 0},
          {":erlang", "atom_to_list", {:any_arity}, 0},
          {":erlang", "term_to_binary", {:any_arity}, 0},
          {":erlang", "hd", {:any_arity}, 0},
          {":erlang", "tl", {:any_arity}, 0},
          {":erlang", "binary_to_existing_atom", {:any_arity}, 0},
          {":erlang", "list_to_existing_atom", {:any_arity}, 0},
          {"Atom", "to_string", {:arity, 1}, 0},
          {"Atom", "to_charlist", {:arity, 1}, 0},
          {":erlang", "element", {:any_arity}, 1},
          {":erlang", "map_get", {:any_arity}, 1},
          {":erlang", "++", {:arity, 2}, 0},
          {":erlang", "++", {:arity, 2}, 1},
          {":maps", "get", {:arity, 2}, 1},
          {":maps", "get", {:arity, 3}, 1},
          {":maps", "get", {:arity, 3}, 2},
          {":maps", "keys", {:any_arity}, 0},
          {":maps", "values", {:any_arity}, 0},
          {":maps", "to_list", {:any_arity}, 0},
          {":maps", "from_list", {:any_arity}, 0},
          {":maps", "find", {:arity, 2}, 1},
          {":maps", "put", {:arity, 3}, 1},
          {":maps", "put", {:arity, 3}, 2},
          {":maps", "merge", {:arity, 2}, 0},
          {":maps", "merge", {:arity, 2}, 1},
          {":maps", "update", {:arity, 3}, 1},
          {":maps", "update", {:arity, 3}, 2},
          {":maps", "take", {:any_arity}, 1},
          {":maps", "remove", {:any_arity}, 1},
          {":maps", "with", {:any_arity}, 1},
          {":maps", "without", {:any_arity}, 1},
          {":maps", "filter", {:any_arity}, 1},
          {":maps", "map", {:any_arity}, 1},
          {":lists", "reverse", {:arity, 1}, 0},
          {":lists", "append", {:arity, 1}, 0},
          {":lists", "flatten", {:arity, 1}, 0},
          {":lists", "sort", {:arity, 1}, 0},
          {":lists", "usort", {:arity, 1}, 0},
          {":lists", "concat", {:arity, 1}, 0},
          {":lists", "last", {:arity, 1}, 0},
          {":lists", "droplast", {:arity, 1}, 0},
          {":lists", "sublist", {:arity, 1}, 0},
          {":lists", "sublist", {:any_arity}, 0},
          {":lists", "reverse", {:arity, 2}, 0},
          {":lists", "reverse", {:arity, 2}, 1},
          {":lists", "append", {:arity, 2}, 0},
          {":lists", "append", {:arity, 2}, 1},
          {":lists", "flatten", {:arity, 2}, 0},
          {":lists", "flatten", {:arity, 2}, 1},
          {":lists", "sort", {:arity, 2}, 1},
          {":lists", "usort", {:arity, 2}, 1},
          {":lists", "nthtail", {:arity, 2}, 1},
          {":lists", "nth", {:arity, 2}, 1},
          {":lists", "keyfind", {:arity, 3}, 2},
          {":lists", "zip", {:arity, 2}, 0},
          {":lists", "zip", {:arity, 2}, 1},
          {":lists", "zip", {:arity, 3}, 0},
          {":lists", "zip", {:arity, 3}, 1},
          {":lists", "zip", {:arity, 3}, 2},
          {":lists", "join", {:arity, 2}, 0},
          {":lists", "join", {:arity, 2}, 1},
          {":lists", "split", {:arity, 2}, 1},
          {":lists", "enumerate", {:arity, 1}, 0},
          {":lists", "enumerate", {:arity, 2}, 1},
          {":lists", "enumerate", {:arity, 3}, 2},
          {":binary", "replace", {:any_arity}, 0},
          {":binary", "replace", {:any_arity}, 2},
          {":string", "replace", {:any_arity}, 0},
          {":string", "replace", {:any_arity}, 2},
          {":re", "run", {:any_arity}, 0},
          {":re", "split", {:any_arity}, 0},
          {":re", "replace", {:any_arity}, 0},
          {":re", "replace", {:any_arity}, 2},
          {"Regex", "run", {:any_arity}, 1},
          {"Regex", "scan", {:any_arity}, 1},
          {"Regex", "named_captures", {:any_arity}, 1},
          {"Regex", "split", {:any_arity}, 1},
          {"Regex", "replace", {:any_arity}, 1},
          {"Regex", "replace", {:any_arity}, 2},
          {"Access", "get", {:any_arity}, 0},
          {"Access", "fetch", {:any_arity}, 0},
          {"Access", "fetch!", {:any_arity}, 0},
          {":elixir_erl_pass", "no_parens_remote", {:arity, 2}, 0},
          {"String", "replace", {:any_arity}, 0},
          {"String", "replace", {:any_arity}, 2},
          {"String", "pad_leading", {:any_arity}, 0},
          {"String", "pad_leading", {:any_arity}, 2},
          {"String", "pad_trailing", {:any_arity}, 0},
          {"String", "pad_trailing", {:any_arity}, 2},
          {"Enum", "at", {:any_arity}, 0},
          {"Enum", "fetch", {:any_arity}, 0},
          {"Enum", "fetch!", {:any_arity}, 0},
          {"Enum", "filter", {:any_arity}, 0},
          {"Enum", "reject", {:any_arity}, 0},
          {"Enum", "take", {:any_arity}, 0},
          {"Enum", "drop", {:any_arity}, 0},
          {"Enum", "reverse", {:any_arity}, 0},
          {"Enum", "sort", {:any_arity}, 0},
          {"Enum", "sort_by", {:any_arity}, 0},
          {"Enum", "uniq", {:any_arity}, 0},
          {"Enum", "uniq_by", {:any_arity}, 0},
          {"Enum", "concat", {:any_arity}, 0},
          {"Enum", "to_list", {:any_arity}, 0},
          {"Enum", "slice", {:any_arity}, 0},
          {"Enum", "split", {:any_arity}, 0},
          {"Enum", "chunk_every", {:any_arity}, 0},
          {"Enum", "with_index", {:any_arity}, 0},
          {"Enum", "group_by", {:any_arity}, 0},
          {"Enum", "frequencies", {:any_arity}, 0},
          {"Enum", "min", {:any_arity}, 0},
          {"Enum", "max", {:any_arity}, 0},
          {"Enum", "find", {:any_arity}, 0},
          {"Enum", "zip", {:any_arity}, 0},
          {"Enum", "zip", {:any_arity}, 1},
          {"Enum", "join", {:any_arity}, 0},
          {"Enum", "join", {:any_arity}, 1},
          {"Stream", "with_index", {:any_arity}, 0},
          {"Stream", "into", {:arity, 2}, 0},
          {"Stream", "into", {:arity, 3}, 0},
          {"Enum", "into", {:arity, 2}, 0},
          {"Enum", "into", {:arity, 2}, 1},
          {"Enum", "into", {:arity, 3}, 1},
          {"Enum", "map_join", {:arity, 3}, 1},
          {"Enum", "reduce", {:arity, 2}, 0},
          {"Enum", "reduce", {:arity, 3}, 1},
          {"List", "first", {:any_arity}, 0},
          {"List", "last", {:any_arity}, 0},
          {"List", "flatten", {:any_arity}, 0},
          {"List", "to_string", {:any_arity}, 0},
          {"List", "to_charlist", {:any_arity}, 0},
          {"List", "wrap", {:any_arity}, 0},
          {"List", "delete", {:any_arity}, 0},
          {"List", "to_tuple", {:any_arity}, 0},
          {"List", "zip", {:any_arity}, 0},
          {"List", "keyfind", {:any_arity}, 0},
          {"List", "to_existing_atom", {:any_arity}, 0},
          {"List", "insert_at", {:arity, 3}, 0},
          {"List", "insert_at", {:arity, 3}, 2},
          {"List", "replace_at", {:arity, 3}, 0},
          {"List", "replace_at", {:arity, 3}, 2},
          {"List", "update_at", {:arity, 3}, 0},
          {"Map", "get", {:any_arity}, 0},
          {"Map", "fetch", {:any_arity}, 0},
          {"Map", "fetch!", {:any_arity}, 0},
          {"Map", "keys", {:any_arity}, 0},
          {"Map", "values", {:any_arity}, 0},
          {"Map", "to_list", {:any_arity}, 0},
          {"Map", "take", {:any_arity}, 0},
          {"Map", "drop", {:any_arity}, 0},
          {"Map", "split", {:any_arity}, 0},
          {"Map", "pop", {:any_arity}, 0},
          {"Map", "from_struct", {:any_arity}, 0},
          {"Map", "filter", {:any_arity}, 0},
          {"Map", "reject", {:any_arity}, 0},
          {"Map", "update!", {:any_arity}, 0},
          {"Map", "new", {:arity, 1}, 0},
          {"Map", "get", {:arity, 3}, 0},
          {"Map", "get", {:arity, 3}, 2},
          {"Map", "put", {:arity, 3}, 0},
          {"Map", "put", {:arity, 3}, 2},
          {"Map", "put_new", {:arity, 3}, 0},
          {"Map", "put_new", {:arity, 3}, 2},
          {"Map", "merge", {:any_arity}, 0},
          {"Map", "merge", {:any_arity}, 1},
          {"Map", "update", {:arity, 4}, 0},
          {"Map", "update", {:arity, 4}, 2},
          {"Keyword", "get", {:any_arity}, 0},
          {"Keyword", "fetch", {:any_arity}, 0},
          {"Keyword", "fetch!", {:any_arity}, 0},
          {"Keyword", "keys", {:any_arity}, 0},
          {"Keyword", "values", {:any_arity}, 0},
          {"Keyword", "take", {:any_arity}, 0},
          {"Keyword", "drop", {:any_arity}, 0},
          {"Keyword", "delete", {:any_arity}, 0},
          {"Keyword", "pop", {:any_arity}, 0},
          {"Keyword", "get", {:arity, 3}, 0},
          {"Keyword", "get", {:arity, 3}, 2},
          {"Keyword", "put", {:arity, 3}, 0},
          {"Keyword", "put", {:arity, 3}, 2},
          {"Keyword", "merge", {:arity, 2}, 0},
          {"Keyword", "merge", {:arity, 2}, 1},
          {"Keyword", "merge", {:arity, 3}, 0},
          {"Keyword", "merge", {:arity, 3}, 1},
          {"Keyword", "new", {:arity, 1}, 0},
          {"Keyword", "put_new", {:arity, 3}, 0},
          {"Keyword", "put_new", {:arity, 3}, 2},
          {"Keyword", "update", {:arity, 4}, 0},
          {"Keyword", "update", {:arity, 4}, 2},
          {"Tuple", "to_list", {:any_arity}, 0},
          {"Tuple", "delete_at", {:any_arity}, 0},
          {":erlang", "insert_element", {:arity, 3}, 1},
          {":erlang", "insert_element", {:arity, 3}, 2},
          {"Tuple", "append", {:arity, 2}, 0},
          {"Tuple", "append", {:arity, 2}, 1},
          {"String.Chars", "to_string", {:arity, 1}, 0},
          {"List.Chars", "to_charlist", {:arity, 1}, 0},
          {"Kernel", "inspect", {:any_arity}, 0},
          {"Kernel", "get_in", {:any_arity}, 0},
          {"Kernel", "then", {:any_arity}, 0},
          {"Kernel", "struct", {:arity, 1}, 0},
          {"Kernel", "struct", {:arity, 2}, 0},
          {"Kernel", "struct", {:arity, 2}, 1},
          {"Kernel", "struct!", {:arity, 1}, 0},
          {"Kernel", "struct!", {:arity, 2}, 0},
          {"Kernel", "struct!", {:arity, 2}, 1},
          {"Kernel", "put_in", {:arity, 3}, 0},
          {"Kernel", "put_in", {:arity, 3}, 2},
          {"Jason", "decode", {:any_arity}, 0},
          {"Jason", "decode!", {:any_arity}, 0},
          {"Jason", "encode", {:any_arity}, 0},
          {"Jason", "encode!", {:any_arity}, 0},
          {"JSON", "decode", {:any_arity}, 0},
          {"JSON", "decode!", {:any_arity}, 0},
          {":json", "decode", {:any_arity}, 0},
          {"Base", "decode64", {:any_arity}, 0},
          {"Base", "decode64!", {:any_arity}, 0},
          {"Base", "url_decode64", {:any_arity}, 0},
          {"Base", "url_decode64!", {:any_arity}, 0},
          {"Base", "encode64", {:any_arity}, 0},
          {"Base", "decode16", {:any_arity}, 0},
          {"Base", "decode16!", {:any_arity}, 0},
          {"URI", "decode", {:any_arity}, 0},
          {"URI", "decode_www_form", {:any_arity}, 0},
          {"URI", "decode_query", {:any_arity}, 0},
          {"URI", "parse", {:any_arity}, 0},
          {"URI", "new", {:any_arity}, 0},
          {"Plug.HTML", "html_escape", {:arity, 1}, 0},
          {"Phoenix.HTML", "html_escape", {:arity, 1}, 0},
          {"Phoenix.HTML", "safe_to_string", {:arity, 1}, 0},
          {"Phoenix.HTML", "raw", {:arity, 1}, 0},
          {"Plug.Conn.Query", "decode", {:any_arity}, 0},
          {"Plug.Conn", "get_req_header", {:any_arity}, 0},
          {"Plug.Conn", "fetch_query_params", {:any_arity}, 0},
          {"Plug.Conn", "read_body", {:any_arity}, 0},
          {"Plug.Conn", "fetch_cookies", {:any_arity}, 0},
          {"Phoenix.HTML.Engine", "fetch_assign!", {:arity, 2}, 0},
          {"Phoenix.Component", "assign", {:arity, 2}, 0},
          {"Phoenix.Component", "assign", {:arity, 2}, 1},
          {"Phoenix.Component", "assign", {:arity, 3}, 0},
          {"Phoenix.Component", "assign", {:arity, 3}, 2},
          {"Phoenix.LiveView", "assign", {:arity, 2}, 0},
          {"Phoenix.LiveView", "assign", {:arity, 2}, 1},
          {"Phoenix.LiveView", "assign", {:arity, 3}, 0},
          {"Phoenix.LiveView", "assign", {:arity, 3}, 2},
          {"Phoenix.LiveView.LiveStream", "mark_consumable", {:arity, 1}, 0}
        ]

  @doc """
  A module whose every function's result carries the data of its
  argument `from`, as a row of `propagator_api` says of one function.
  """
  relation propagator_module(mod: symbol, from: number)

  facts propagator_module: [
          {":binary", 0},
          {":string", 0},
          {":unicode", 0},
          {"String", 0},
          {"Plug.Conn.Utils", 0}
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
  `base` as well as of the fun's returns. Either is absent where there
  is none. A call whose fun is a predicate is not here: what a predicate
  returns is not in the result.

  The table has one fun for a call. `Enum.group_by/3`'s is its key
  fun, whose returns are the keys of the result; what its value fun
  returns is stood in for by the collection.
  """
  relation fun_result_api(
             mod: symbol,
             name: symbol,
             arity: number,
             accumulator: optional_arg,
             base: optional_arg
           )

  facts fun_result_api: [
          {"Enum", "flat_map", 2, {:absent}, {:absent}},
          {"Enum", "group_by", 2, {:absent}, {:arg, 0}},
          {"Enum", "group_by", 3, {:absent}, {:arg, 0}},
          {"Enum", "into", 3, {:absent}, {:arg, 1}},
          {"Enum", "map", 2, {:absent}, {:absent}},
          {"Enum", "map_join", 2, {:absent}, {:absent}},
          {"Enum", "map_join", 3, {:absent}, {:arg, 1}},
          {"Enum", "reduce", 2, {:arg, 0}, {:arg, 0}},
          {"Enum", "reduce", 3, {:arg, 1}, {:arg, 1}},
          {"Map", "new", 2, {:absent}, {:absent}},
          {":lists", "flatmap", 2, {:absent}, {:absent}},
          {":lists", "foldl", 3, {:arg, 1}, {:arg, 1}},
          {":lists", "foldr", 3, {:arg, 1}, {:arg, 1}},
          {":lists", "map", 2, {:absent}, {:absent}}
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
          {":erlang", "binary_to_list", 3, "conversion"},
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
  `Base.url_encode64/1,2`, `:base64.encode/1,2` and
  `:base64.decode/1,2` are followed here alone.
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
          {":base64", "encode", 2},
          {":base64", "decode", 1},
          {":base64", "decode", 2}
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
