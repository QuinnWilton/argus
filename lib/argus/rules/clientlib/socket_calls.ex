defmodule Argus.Rules.Clientlib.SocketCalls do
  @moduledoc """
  TCP and TLS sockets: where a process makes one active, and where it
  waits on one with no deadline. Every call joined with the tables of
  socket calls (`Argus.Rules.Clientlib.SocketTables`), and the options
  and the timeout read off the argument facts (`Argus.Schema.Arguments`).

  An active socket (`active: true`, `:once` or a count) delivers what it
  receives as messages to the process that controls it, and its end the
  same way: `{:tcp_closed, socket}` or `{:ssl_closed, socket}` arrives
  however the connection goes. `:gen_tcp.connect/3,4` and
  `:ssl.connect/3,4` make a socket active unless their options say
  otherwise; `:inet.setopts/2` and `:ssl.setopts/2` (and a transport
  module's `setopts/2` called through a variable, an `apply` of
  `setopts`) make it active again. Where the options are the enclosing
  function's parameter, a wrapper of the program's own, the call that
  hands the literal list down says the mode (`socket_options_arg`).

  Only literal option lists are read. A list built at run time is
  `dynamic`, and a rule treats it as saying nothing: a mode the bytecode
  does not show is no evidence that the socket is active. One joined
  with `++` of parts, a literal part of which asks for an active mode
  (`[:binary, active: true, ip: ip] ++ extra`), is `dynamic_active`: a
  part the bytecode does not show may still turn it off, but the program
  asked for messages. A literal part asking for `active: false` keeps it
  `dynamic`.

  A socket call whose arity leaves out the timeout waits for ever.
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Base
  include Argus.Rules.Layer2
  include Argus.Rules.Clientlib.SocketTables
  include Argus.Rules.Staged.Arguments

  # ── The two forms of `:ssl.connect/3` and `:gen_tcp.connect/3` ─────

  @doc "A call whose options or timeout sit where its form says."
  relation connect_form_site(id: instr_id)

  rule connect_form_site(i) do
    remote_call(id: i, mod: m, func: n, arity: a)
    socket_option_api(mod: m, name: n, arity: a, options: {:by_form, _, _})
  end

  rule connect_form_site(i) do
    remote_call(id: i, mod: m, func: n, arity: a)
    socket_wait_api(mod: m, name: n, arity: a, timeout: {:if_upgrade, _})
  end

  rule connect_form_site(i) do
    remote_call(id: i, mod: m, func: n, arity: a)
    socket_wait_api(mod: m, name: n, arity: a, timeout: {:if_address, _})
  end

  @doc """
  A `connect(socket, options, timeout)`: its third argument is a literal
  timeout, or, that failing and it being no literal list, its second is
  a literal list.
  """
  relation upgrade_form(id: instr_id)

  rule upgrade_form(i) do
    connect_form_site(i)

    arg_term(id: i, pos: 2, kind: "int") or arg_term(id: i, pos: 2, kind: "bigint") or
      arg_term(id: i, pos: 2, kind: "atom", value: ":infinity")
  end

  rule upgrade_form(i) do
    connect_form_site(i)
    not arg_term(id: i, pos: 2, kind: "list")
    arg_term(id: i, pos: 1, kind: "list")
  end

  @doc """
  A `connect(host, port, options)`: its third argument is a literal
  list, or, neither form being told by a literal list or timeout, its
  second is a literal integer. Which form a call is, when no argument
  says, is not guessed.
  """
  relation host_form(id: instr_id)

  rule host_form(i) do
    connect_form_site(i)
    arg_term(id: i, pos: 2, kind: "list")
  end

  rule host_form(i) do
    connect_form_site(i)
    not upgrade_form(i)
    arg_term(id: i, pos: 1, kind: "int") or arg_term(id: i, pos: 1, kind: "bigint")
  end

  # ── What a literal option list says ────────────────────────────────

  @doc """
  A literal list whose `:active` entry is asked for: the options of a
  socket call, a part joined into them, and any list an argument holds
  that has such an entry.
  """
  relation option_list(term: symbol)

  rule option_list(t) do
    options_arg(id: i, pos: p)
    arg_term(id: i, pos: p, kind: "list", value: t)
  end

  rule option_list(t) do
    join(_, c, _)
    arg_term(id: c, pos: p, kind: "list", value: t)
    (p = 0) or (p = 1)
  end

  rule option_list(t), do: active_pair(term: t)

  @doc "An `{:active, value}` element of a list, with the value."
  relation active_pair(term: symbol, index: number, kind: symbol, value: symbol)

  rule active_pair(term: t, index: x, kind: k, value: v) do
    term_element(term: pair, index: 0, kind: "atom", value: ":active")
    term_size(pair, 2)
    term_element(term: t, index: x, kind: "tuple", value: pair)
    term_element(term: pair, index: 1, kind: k, value: v)
  end

  @doc """
  The mode an `:active` entry's literal value asks for: `true`, `once`,
  `false`, or `n` for a positive count (a count of zero or less leaves
  the socket passive).
  """
  relation asked_mode(term: symbol, index: number, mode: symbol)

  rule asked_mode(t, x, "true"), do: active_pair(term: t, index: x, kind: "atom", value: "true")
  rule asked_mode(t, x, "once"), do: active_pair(term: t, index: x, kind: "atom", value: ":once")
  rule asked_mode(t, x, "false"), do: active_pair(term: t, index: x, kind: "atom", value: "false")

  rule asked_mode(t, x, "n") do
    active_pair(term: t, index: x, kind: k, value: digits)
    (k = "int") or (k = "bigint")
    matches?(digits, "[1-9][0-9]*")
  end

  rule asked_mode(t, x, "false") do
    active_pair(term: t, index: x, kind: k, value: digits)
    (k = "int") or (k = "bigint")
    not matches?(digits, "[1-9][0-9]*")
  end

  @doc """
  An element of an option list that decides its mode, with what it
  says: an `:active` entry's mode (`dynamic` for a value that is no
  mode), or `hole` for an entry whose value is unknown and for an
  element that is unknown, which may be such an entry.
  """
  relation deciding(term: symbol, index: number, says: symbol)

  rule deciding(t, x, m), do: asked_mode(t, x, m)

  rule deciding(t, x, "hole"), do: active_pair(term: t, index: x, kind: "unknown")

  rule deciding(t, x, "dynamic") do
    active_pair(term: t, index: x, kind: k)
    k != "unknown"
    not asked_mode(t, x, _)
  end

  rule deciding(t, x, "hole") do
    option_list(t)
    term_element(term: t, index: x, kind: "unknown")
  end

  @doc """
  What an option list says of the mode: its last deciding element's
  word, since a socket applies its options in order. A list with no row
  here has no `:active` entry and no unknown part.
  """
  relation list_says(term: symbol, says: symbol)

  rule list_says(t, says) do
    option_list(t)
    x = max(y, over: deciding(t, y, _))
    deciding(t, x, says)
  end

  @doc "A list one of whose `:active` entries asks for an active mode."
  relation asks_active(term: symbol)

  rule asks_active(t) do
    asked_mode(t, _, m)
    (m = "true") or (m = "once") or (m = "n")
  end

  # ── Options joined with `++` ───────────────────────────────────────

  @doc """
  A `++` whose result is a socket call's options (`root`), and the `++`
  calls whose results are its operands, to a depth.
  """
  relation join(root: instr_id, call: instr_id, depth: number)

  rule join(c, c, 4) do
    options_arg(id: i, pos: p)
    arg_result(i, p, c)
    remote_call(id: c, mod: ":erlang", func: "++", arity: 2)
  end

  rule join(root, inner, d - 1) do
    join(root, c, d)
    d > 1
    arg_result(c, p, inner)
    (p = 0) or (p = 1)
    remote_call(id: inner, mod: ":erlang", func: "++", arity: 2)
  end

  @doc "What a literal part of joined options says."
  relation join_says(root: instr_id, says: symbol)

  rule join_says(root, says) do
    join(root, c, _)
    arg_term(id: c, pos: p, kind: "list", value: t)
    (p = 0) or (p = 1)
    list_says(t, says)
  end

  @doc "Joined options a literal part of which asks for an active mode."
  relation join_asks_active(root: instr_id)

  rule join_asks_active(root) do
    join_says(root, m)
    (m = "true") or (m = "once") or (m = "n")
  end

  # ── Activation ─────────────────────────────────────────────────────

  @doc """
  A call that opens a socket or sets its options: a call the table
  lists, or an `apply` of `setopts/2` through a module in a variable,
  whose transport is whichever the process opened.
  """
  relation option_site(
             id: instr_id,
             func: func_id,
             transport: symbol,
             what: symbol,
             options: options_place
           )

  rule option_site(id: i, func: f, transport: t, what: w, options: o) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    socket_option_api(mod: m, name: n, arity: a, transport: t, what: w, options: o)
  end

  rule option_site(id: i, func: f, transport: "any", what: "setopts", options: {:arg, 1}) do
    apply_site(i, f, 2)
    arg_term(id: i, pos: 3, kind: "atom", value: ":setopts")
  end

  @doc "Such a call with the argument that holds its options."
  relation options_arg(id: instr_id, what: symbol, pos: number)

  rule options_arg(i, w, p), do: option_site(id: i, what: w, options: {:arg, p})

  rule options_arg(i, w, p) do
    option_site(id: i, what: w, options: {:by_form, p, _})
    upgrade_form(i)
  end

  rule options_arg(i, w, p) do
    option_site(id: i, what: w, options: {:by_form, _, p})
    not upgrade_form(i)
  end

  @doc "The mode a socket call's options give, or the parameter they are."
  relation options_mode(id: instr_id, mode: socket_mode)

  # An open that takes no options opens with the defaults.
  rule options_mode(i, {:says, "default"}), do: option_site(id: i, options: {:absent})

  rule options_mode(i, {:says, says}) do
    options_arg(id: i, pos: p)
    arg_term(id: i, pos: p, kind: "list", value: t)
    list_says(t, says)
    says != "hole"
  end

  # A part of the list the bytecode does not show, with no entry after
  # it, leaves the mode unknown.
  rule options_mode(i, {:says, "dynamic_active"}) do
    options_arg(id: i, pos: p)
    arg_term(id: i, pos: p, kind: "list", value: t)
    list_says(t, "hole")
    asks_active(t)
    not asked_mode(t, _, "false")
  end

  rule options_mode(i, {:says, "dynamic"}) do
    options_arg(id: i, pos: p)
    arg_term(id: i, pos: p, kind: "list", value: t)
    list_says(t, "hole")
    asked_mode(t, _, "false")
  end

  rule options_mode(i, {:says, "dynamic"}) do
    options_arg(id: i, pos: p)
    arg_term(id: i, pos: p, kind: "list", value: t)
    list_says(t, "hole")
    not asks_active(t)
  end

  rule options_mode(i, {:says, "default"}) do
    options_arg(i, "open", p)
    arg_term(id: i, pos: p, kind: "list", value: t)
    not list_says(t, _)
  end

  rule options_mode(i, {:says, "unset"}) do
    options_arg(i, "setopts", p)
    arg_term(id: i, pos: p, kind: "list", value: t)
    not list_says(t, _)
  end

  rule options_mode(i, {:param, k}) do
    options_arg(id: i, pos: p)
    arg_param(i, p, k)
  end

  rule options_mode(i, {:says, "dynamic_active"}) do
    join(c, c, 4)
    options_arg(id: i, pos: p)
    arg_result(i, p, c)
    join_asks_active(c)
    not join_says(c, "false")
  end

  rule options_mode(i, {:says, "dynamic"}) do
    join(c, c, 4)
    options_arg(id: i, pos: p)
    arg_result(i, p, c)
    join_says(c, "false")
  end

  rule options_mode(i, {:says, "dynamic"}) do
    join(c, c, 4)
    options_arg(id: i, pos: p)
    arg_result(i, p, c)
    not join_asks_active(c)
  end

  rule options_mode(i, {:says, "dynamic"}) do
    options_arg(id: i, pos: p)
    not arg_term(id: i, pos: p, kind: "list")
    not arg_param(i, p, _)
    not joined_arg(i, p)
  end

  @doc "A socket call's options that are the result of a `++`."
  relation joined_arg(id: instr_id, pos: number)

  rule joined_arg(i, p) do
    options_arg(id: i, pos: p)
    arg_result(i, p, c)
    join(c, c, 4)
  end

  rule socket_active(id: i, func: f, transport: t, mode: m) do
    option_site(id: i, func: f, transport: t)
    options_mode(i, m)
  end

  # ── Options handed down ────────────────────────────────────────────

  @doc """
  A literal list an argument holds whose last deciding element is an
  `:active` entry of a known value. One that ends in an unknown part
  says nothing a wrapper's caller could be held to, and has no row.
  """
  relation handed_options(id: instr_id, pos: number, mode: symbol)

  rule handed_options(i, p, mode) do
    arg_term(id: i, pos: p, kind: "list", value: t)
    list_says(t, mode)
    mode != "hole"
  end

  rule socket_options_arg(
         id: i,
         caller: f,
         callee: {:mfa, m, n, a},
         pos: p,
         mode: mode
       ) do
    handed_options(i, p, mode)
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    not socket_option_api(mod: m, name: n, arity: a)
  end

  rule socket_options_arg(id: i, caller: f, callee: g, pos: p, mode: mode) do
    handed_options(i, p, mode)
    local_call(id: i, caller: f, target: g)
    function_def(func: g, mod: m, name: n, arity: a)
    not socket_option_api(mod: m, name: n, arity: a)
  end

  # ── Waits ──────────────────────────────────────────────────────────

  @doc "A call that waits on a socket, with where its timeout sits."
  relation socket_wait_site(id: instr_id, func: func_id, api: func_id, timeout: timeout_form)

  rule socket_wait_site(id: i, func: f, api: {:mfa, m, n, a}, timeout: t) do
    remote_call(id: i, caller: f, mod: m, func: n, arity: a)
    socket_wait_api(mod: m, name: n, arity: a, timeout: t)
  end

  @doc "Such a call's timeout argument, where it has one."
  relation wait_arg(id: instr_id, pos: number)

  rule wait_arg(i, p), do: socket_wait_site(id: i, timeout: {:arg, p})

  rule wait_arg(i, p) do
    socket_wait_site(id: i, timeout: {:if_upgrade, p})
    upgrade_form(i)
  end

  rule wait_arg(i, p) do
    socket_wait_site(id: i, timeout: {:if_address, p})
    upgrade_form(i)
  end

  # `:ssl.handshake(socket, timeout)`, its second argument being no
  # literal list of options.
  rule wait_arg(i, p) do
    socket_wait_site(id: i, timeout: {:unless_options, p})
    not arg_term(id: i, pos: p, kind: "list")
  end

  @doc "How long a socket call waits."
  relation waits(id: instr_id, timeout: timeout)

  rule waits(i, {:forever}), do: socket_wait_site(id: i, timeout: {:forever})

  rule waits(i, {:forever}) do
    socket_wait_site(id: i, timeout: {:if_upgrade, _})
    host_form(i)
  end

  rule waits(i, {:unread}) do
    socket_wait_site(id: i, timeout: {:if_upgrade, _})
    not host_form(i)
    not upgrade_form(i)
  end

  # `:gen_tcp.connect/3` is the host's form unless an argument says the
  # other: the form with a socket address first is rare.
  rule waits(i, {:forever}) do
    socket_wait_site(id: i, timeout: {:if_address, _})
    not upgrade_form(i)
  end

  rule waits(i, {:forever}) do
    socket_wait_site(id: i, timeout: {:unless_options, p})
    arg_term(id: i, pos: p, kind: "list")
  end

  rule waits(i, {:forever}) do
    wait_arg(i, p)
    arg_term(id: i, pos: p, kind: "atom", value: ":infinity")
  end

  rule waits(i, {:bounded}) do
    wait_arg(i, p)
    arg_term(id: i, pos: p, kind: k)
    (k = "int") or (k = "bigint")
  end

  rule waits(i, {:param, k}) do
    wait_arg(i, p)
    arg_param(i, p, k)
  end

  rule waits(i, {:unread}) do
    wait_arg(i, p)
    not arg_param(i, p, _)
    not literal_wait(i, p)
  end

  @doc "A timeout argument that is `:infinity` or an integer."
  relation literal_wait(id: instr_id, pos: number)

  rule literal_wait(i, p) do
    wait_arg(i, p)

    arg_term(id: i, pos: p, kind: "int") or arg_term(id: i, pos: p, kind: "bigint") or
      arg_term(id: i, pos: p, kind: "atom", value: ":infinity")
  end

  rule socket_wait(id: i, func: f, api: api, timeout: t) do
    socket_wait_site(id: i, func: f, api: api)
    waits(i, t)
  end
end
