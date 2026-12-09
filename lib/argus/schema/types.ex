defmodule Argus.Schema.Types do
  @moduledoc """
  The union types a fact relation's column may be declared with.

  A column declared `{:value, type}` (`t:Argus.Schema.field_type/0`)
  holds a value of one of these: a producer hands the value
  (`{:at, site}`), and a fact file holds its id with its constructors'
  rows beside it (`Argus.Values`). `mix argus.gen.rules` declares each
  in `Argus.Rules.Types`, where the rules read it by pattern.

  `source` is the first: where a value comes from inside one function,
  which term-flow's relations (`Argus.Schema.Processes`) hold in one
  column and the points-to stage follows.

  The types of the columns a stage publishes (`timeout`, `remote_target`)
  and of the tables of calls (`timeout_form`, `arities`, `optional_arg`)
  are here too: every rule module sees `Argus.Rules.Types`, and host
  code reads a table's fact as the tuple a rule writes
  (`Argus.Tables`).

  A value's id is computed from its type's and constructor's names, so a
  change to a constructor here moves the ids a facts directory holds: it
  bumps `Argus.Facts.Format`'s format in the same commit, and a
  directory written before is refused rather than read as other values.
  """

  alias Argus.Schema.Reads

  @doc "The types, in the order `Argus.Schema.types/0` lists them."
  @spec types() :: [Argus.Values.type()]
  def types do
    Reads.record("types #{__MODULE__}", [
      %{
        name: :func_id,
        doc: """
        A function, defined in the program or only called by it: its module as
        `inspect/1` spells it (`Demo`, `:lists`), its name and its arity.
        """,
        constructors: [
          %{name: :mfa, fields: [mod: :module_name, name: :symbol, arity: :number]}
        ]
      },
      %{
        name: :module,
        doc: """
        The module a row names, as `inspect/1` spells it; the registry a process is
        named through, where a call names it with a `via` tuple; or none, where the
        bytecode names neither. Host code holds it as the text an extractor writes
        (`"Demo.Server"`, `"via:Demo.Registry"`, `"dynamic"`). `dynamic` is the one
        word of every type here for what the bytecode does not name, and a term of it
        is of the type its place asks for.
        """,
        constructors: [
          %{name: :mod, fields: [name: :module_name]},
          %{name: :via_registry, fields: [registry: :module_name]},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :runs,
        doc: """
        What a started process runs: the function a spawn enters, the callback module a
        server or an agent is started with, or neither, where the start names none. Host
        code holds it as the text an extractor writes: the function's ID, the module's
        name, or `"dynamic"`. `dynamic` is the word the type `module` has for
        the same thing. The constructor `module` holds the callback module's name, not
        a value of the type `module`, which may be a registry or none.
        """,
        constructors: [
          %{name: :function, fields: [func: {:value, :func_id}]},
          %{name: :module, fields: [mod: :module_name]},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :object,
        doc: """
        An abstract object, what a variable may hold: a term built at an instruction,
        or a part of one a call builds inside its result (by its path inside the
        result); a process started at an instruction, by the kind of start; an ETS
        table made at one; the pair a map's enumeration yields; the instance a call
        keeps of a start its callee makes, and the `{:ok, pid}` it answers; the
        instance a call keeps of a term its callee builds; what a start outside the
        program answers; a supervisor's child, by its position. Host code holds it as
        the text an extractor writes (`"Demo:run/1#3"`, `"server Demo:run/1#3"`,
        `"table Demo:run/1#3"`). The values a rule builds from others are bounded:
        a program that built more would be building them without end. The bound
        counts the facts' objects too, so it is set far past what a program holds
        and is no budget.
        """,
        constructors: [
          %{name: :alloc, fields: [site: :instr_id]},
          %{name: :part, fields: [site: :instr_id, path: :symbol]},
          %{name: :started, fields: [kind: :symbol, site: :instr_id]},
          %{name: :ets, fields: [site: :instr_id]},
          %{name: :pair, fields: [map: {:value, :object}]},
          %{name: :kept, fields: [call: :instr_id]},
          %{name: :kept_result, fields: [call: :instr_id]},
          %{name: :built, fields: [call: :instr_id, term: {:value, :object}]},
          %{name: :outside, fields: [callee: {:value, :func_id}]},
          %{name: :child, fields: [supervisor: :module_name, pos: :number]}
        ],
        limit: 100_000_000
      },
      %{
        name: :source,
        doc: """
        Where a value comes from, as seen inside one function: its own parameter, the
        result of a call it makes, the reply to a call it sends, a field it loads, a
        term it builds, a process or a table it allocates, a name or a literal it
        spells, a key of the process dictionary, the process running it, or a call
        that may answer a pid of another node. `param`, `literal` and `self` are what
        `ident` calls the same three things, and `param` is `origin`'s parameter too:
        the function's own parameter by its position, a literal by its spelling, the
        process running the function.
        """,
        constructors: [
          %{name: :param, fields: [pos: :number]},
          %{name: :result, fields: [call: :instr_id]},
          %{name: :reply, fields: [call: :instr_id]},
          %{name: :load, fields: [load: :symbol]},
          %{name: :term, fields: [term: {:value, :object}]},
          %{name: :process, fields: [process: {:value, :object}]},
          %{name: :table, fields: [table: {:value, :object}]},
          %{name: :name, fields: [name: :symbol]},
          %{name: :literal, fields: [value: :symbol]},
          %{name: :dictionary, fields: [key: :symbol]},
          %{name: :self, fields: []},
          %{name: :remote, fields: [site: :instr_id]}
        ]
      },
      %{
        name: :origin,
        doc: """
        What a value or a decision inside one function depends on: a parameter of the
        function, by its position from 0; the
        result of a call it makes, by the callee; or the result of a shared-state
        operation in it (a name lookup, an ETS or Mnesia read), by the operation's
        instruction. `param` is the parameter `source` and `ident` name by the same
        word.
        """,
        constructors: [
          %{name: :param, fields: [pos: :number]},
          %{name: :call, fields: [callee: {:value, :func_id}]},
          %{name: :site, fields: [site: :instr_id]}
        ]
      },
      %{
        name: :table_ident,
        doc: """
        Which ETS table a row means: one registered under a name, whoever makes it;
        the unnamed table an `:ets.new/2` site makes; one of the tables such a site
        makes per element, by the field it is kept under; one known only by the map
        path a function of the module reads it from; or the table the program's
        users pass a function of its interface, by that function and the parameter's
        position from 0. No producer hands one: the rules build them
        (`Argus.Rules.Clientlib.Tables`).
        """,
        constructors: [
          %{name: :named, fields: [name: :symbol]},
          %{name: :new, fields: [site: :instr_id]},
          %{name: :slice, fields: [site: :instr_id, field: :symbol]},
          %{name: :read_from, fields: [mod: :module_name, path: :symbol]},
          %{name: :handed_in, fields: [pos: :number, way_in: {:value, :func_id}]}
        ]
      },
      %{
        name: :table_shown,
        doc: """
        How a finding names the ETS table it is about: by the name it is registered
        under or its `:ets.new/2` site gives it; by the field one of the tables a site
        makes per element is kept under; by the position, from 0, of the parameter the
        function's callers outside the program hand it in; or as an argument, where no
        one function's parameter says more.
        """,
        constructors: [
          %{name: :by_name, fields: [name: :symbol]},
          %{name: :under_field, fields: [field: :symbol]},
          %{name: :in_param, fields: [pos: :number]},
          %{name: :an_argument, fields: []}
        ]
      },
      %{
        name: :ident,
        doc: """
        What names a value inside one function, in the words two sites can be joined
        on (`Argus.Extractor.Identity`): a literal, by its spelling; the function's
        parameter, by its position from 0; a map field, by its key; element `index`
        (from 0) of the tuple parameter `param` holds; the one instruction that made
        the value; a value the function holds that only its own bytecode names
        (`Argus.Extractors.SharedStore`); the calling process; a tuple of named values,
        by their spelling; nothing (`dynamic`); or every value (`any`: a read of all
        names, a write of all rows). Two sites that agree on it name the same thing.
        The rules build four more around these. `ets_table` is an ETS table as a
        check-then-act's resource (`Argus.Rules.Clientlib.Tables`), and `names` the
        names a registry holds as one (`Argus.Rules.Analyses.Races.Names`). `element_of` is
        element `index` of the value a caller names, and `mapped` is what a pure
        function of one argument makes of the value named: the shared-store rules
        follow a store or a key through both, and the shared-store extractor hands
        `mapped` for a key it sees normalized. Neither is built around a value of the
        recursion that builds it, so no value is deeper than `mapped` of an
        `element_of`. `literal`, `param` and `self` are `source`'s words for the same
        three things, `param` is `origin`'s too, and `dynamic` is `module`'s and
        `runs`'s for what the bytecode does not name. No other constructor here is
        another type's.
        """,
        constructors: [
          %{name: :literal, fields: [value: :symbol]},
          %{name: :param, fields: [pos: :number]},
          %{name: :field, fields: [key: :symbol]},
          %{name: :element, fields: [index: :number, param: :number]},
          %{name: :local, fields: [site: :instr_id]},
          %{name: :held, fields: [func: {:value, :func_id}, value: :symbol]},
          %{name: :self, fields: []},
          %{name: :tuple, fields: [spelled: :symbol]},
          %{name: :dynamic, fields: []},
          %{name: :any, fields: []},
          %{name: :ets_table, fields: [table: {:value, :table_ident}]},
          %{name: :element_of, fields: [index: :number, of: {:value, :ident}]},
          %{name: :mapped, fields: [transform: {:value, :func_id}, of: {:value, :ident}]},
          %{name: :names, fields: [scope: {:value, :name_scope}]}
        ]
      },
      %{
        name: :name_scope,
        doc: """
        Which names a lookup or a registration is about: the node's own registered
        names, which `Process.register/2` and a `name:` option give; those a `Registry`
        holds, by the registry's name as `inspect/1` writes it; or those of a
        registry the bytecode does not name. `dynamic` is the word `module` and
        `ident` have for what the bytecode does not name.
        """,
        constructors: [
          %{name: :registered, fields: []},
          %{name: :registry, fields: [name: :symbol]},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :where,
        doc: """
        The instruction a row points at; or none, where nothing of the kind is there to
        point at (a path's first edge that is no instruction of its function, a
        finding with only its function or its module to go by); or one that is there
        and was not found in the bytecode (a supervisor whose tree is built at run time).
        No rule matches `somewhere`: one extractor writes it (`supervisor_site.site`,
        `Argus.Extractors.Supervision`) and the rules carry it as any `where`. Host
        code places a finding by it as by `nowhere` (`Argus.Findings.Anchor`), and
        tells the two apart only where a row is shown as it is, as `dynamic`
        (`Argus.Findings.Rows`).
        """,
        constructors: [
          %{name: :at, fields: [site: :instr_id]},
          %{name: :nowhere, fields: []},
          %{name: :somewhere, fields: []}
        ]
      },
      %{
        name: :span_end,
        doc: """
        What closes the span a failure's handling is shown over: the handler's own last
        instruction; nothing, for a handler with no line of its own or a failure no
        handler takes; or the wrapper function whose call the failure is reported at.
        """,
        constructors: [
          %{name: :ends_at, fields: [site: :instr_id]},
          %{name: :unended, fields: []},
          %{name: :wrapper, fields: [func: {:value, :func_id}]}
        ]
      },
      %{
        name: :func_or_none,
        doc: """
        A function, by its ID, or none. The type says only that a column may name no
        function: what none means there (no helper in between, no callback, no call)
        is for the column's own doc to say, and a column whose "none" is more than
        one thing wants a type of its own (`acts_through`). `function` is the
        constructor `runs` has too, for the same thing.
        """,
        constructors: [
          %{name: :function, fields: [func: {:value, :func_id}]},
          %{name: :none, fields: []}
        ]
      },
      %{
        name: :acts_through,
        doc: """
        What a function acts through: a callee it names; its own code, where no call
        is in between; or a call whose callee the bytecode does not name (a fun, an
        apply, a remote call or a throw, as the relation says). `dynamic` is the word
        `module` and `runs` have for what the bytecode does not name.
        """,
        constructors: [
          %{name: :callee, fields: [func: {:value, :func_id}]},
          %{name: :own_code, fields: []},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :pid_giver,
        doc: """
        What hands a function a pid that may be another node's: a function it calls (a
        lookup that answers one, a registration whose conflict resolver is handed the
        name's two holders), or syn, which calls the module's own
        `resolve_registry_conflict/4` with them. `function` is the constructor `runs`
        has too, for the same thing.
        """,
        constructors: [
          %{name: :function, fields: [func: {:value, :func_id}]},
          %{name: :syn_resolver, fields: []}
        ]
      },
      %{
        name: :remote_target,
        doc: """
        What an rpc is asked to run: the function its module and function arguments
        name, each as its atom's text and the name empty for `nil`, with no arity (the
        argument list need not be literal; `rpc_arity` holds its length where it is); a
        fun; or neither that the bytecode names. `dynamic` is the word `module` and
        `runs` have for what the bytecode does not name.
        """,
        constructors: [
          %{name: :named, fields: [mod: :symbol, name: :symbol]},
          %{name: :fun, fields: []},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :timeout,
        doc: """
        How long a call waits for its answer: a number of milliseconds the call spells
        or its arity defaults to; for ever, where it spells `:infinity` or leaves out a
        timeout that has no default; whatever the function's own parameter holds, where
        the timeout is that parameter on every path; some bound whose length is not
        kept (a socket call's literal integer); or a timeout the bytecode does not
        show. `param` is the word `source`, `origin` and `ident` have for the
        function's own parameter.
        """,
        constructors: [
          %{name: :ms, fields: [n: :int64]},
          %{name: :forever, fields: []},
          %{name: :param, fields: [pos: :number]},
          %{name: :bounded, fields: []},
          %{name: :unread, fields: []}
        ]
      },
      %{
        name: :timeout_form,
        doc: """
        Where a table of calls says a call's timeout is: the argument at a position;
        nowhere, the call of this arity waiting a default number of milliseconds, or for
        ever; or the argument at a position in one of two forms of the call that share
        an arity, the other form waiting for ever. `if_upgrade` is `:ssl.connect/3`,
        `connect(socket, options, timeout)` beside `connect(host, port, options)`;
        `unless_options` is `:ssl.handshake/2`, `handshake(socket, timeout)` beside
        `handshake(socket, options)`; `unless_nodes` is `:rpc.multicall/4`,
        `multicall(M, F, A, Timeout)` beside `multicall(Nodes, M, F, A)`; `if_address`
        is `:gen_tcp.connect/3`, `connect(socket_address, options, timeout)` beside
        `connect(address, port, options)`, which is what a call is taken for where no
        argument says. `ms` and `forever` are the words `timeout` has for the same things.
        """,
        constructors: [
          %{name: :arg, fields: [pos: :number]},
          %{name: :ms, fields: [n: :int64]},
          %{name: :forever, fields: []},
          %{name: :if_upgrade, fields: [pos: :number]},
          %{name: :unless_options, fields: [pos: :number]},
          %{name: :unless_nodes, fields: [pos: :number]},
          %{name: :if_address, fields: [pos: :number]}
        ]
      },
      %{
        name: :arities,
        doc: """
        The arities a row is of: one, or every one. A row of a table of calls names
        a function at one arity or at every arity it has; a callback clause takes a
        tuple of one size, or of any size where its head tests none; a call a quote
        names is of one arity, or of any where its arguments are not known.
        """,
        constructors: [
          %{name: :arity, fields: [n: :number]},
          %{name: :any_arity, fields: []}
        ]
      },
      %{
        name: :optional_arg,
        doc: """
        Where a table of calls says an argument of a call is: at a position, or
        nowhere, the call of this arity taking no such argument. What the call does
        without it is for the column's doc to say. `arg` is the word `timeout_form` has
        for an argument's position.
        """,
        constructors: [
          %{name: :arg, fields: [pos: :number]},
          %{name: :absent, fields: []}
        ]
      },
      %{
        name: :process_arg,
        doc: """
        The process a table of calls says a call acts on: the one its argument at a
        position names, or the calling process itself. `arg` is the word
        `timeout_form` has for an argument's position, and `self` the word `source`
        and `ident` have for the process running the function.
        """,
        constructors: [
          %{name: :arg, fields: [pos: :number]},
          %{name: :self, fields: []}
        ]
      },
      %{
        name: :options_place,
        doc: """
        Where a table of calls says a socket call's options are: an argument; nowhere,
        an open that takes none; or, for `:ssl.connect/3` and `:gen_tcp.connect/3`, the
        argument at `upgrade` in a `connect(socket, options, timeout)` (for `:gen_tcp`,
        a socket address first) and the one at `host` in a
        `connect(host, port, options)`. `arg` and `absent` are the words
        `optional_arg` has for the same things.
        """,
        constructors: [
          %{name: :arg, fields: [pos: :number]},
          %{name: :absent, fields: []},
          %{name: :by_form, fields: [upgrade: :number, host: :number]}
        ]
      },
      %{
        name: :arg_or_fixed,
        doc: """
        What a table of calls says a call is given for one of its settings: the
        argument at a position; a value the call of this arity fixes, as its text
        (`infinity`, `0`, `cluster`); or nothing, a call the setting is no part of.
        `arg` and `absent` are the words `optional_arg` has for the same things.
        """,
        constructors: [
          %{name: :arg, fields: [pos: :number]},
          %{name: :fixed, fields: [value: :symbol]},
          %{name: :absent, fields: []}
        ]
      },
      %{
        name: :lock_retries,
        doc: """
        How often a `:global` operation tries for its lock: once (zero retries, and
        what a lookup or a send does); a number of retries, as the digits the call
        spells; until it is granted (`:infinity`, and what a call that leaves its
        retries out does); or a retries argument the bytecode does not show.
        """,
        constructors: [
          %{name: :once, fields: []},
          %{name: :times, fields: [count: :symbol]},
          %{name: :until_granted, fields: []},
          %{name: :unread, fields: []}
        ]
      },
      %{
        name: :lock_nodes,
        doc: """
        The nodes a `:global` operation takes its lock on: this node alone, every
        connected node, a node list the bytecode does not show (the three a
        `node_list` names), or none, for an operation that takes no node list.
        """,
        constructors: [
          %{name: :local, fields: []},
          %{name: :cluster, fields: []},
          %{name: :unknown, fields: []},
          %{name: :none, fields: []}
        ]
      },
      %{
        name: :rpc_names,
        doc: """
        How a table of calls says an rpc names the function it runs: by a module at an
        argument's position and a function in the next; by a fun; by nothing the site
        holds; or by which of the call's two forms it is, where two share an arity
        (`:rpc.multicall/4`). `fun` and `dynamic` are the words `remote_target` has
        for the same things.
        """,
        constructors: [
          %{name: :mfa_at, fields: [pos: :number]},
          %{name: :fun, fields: []},
          %{name: :dynamic, fields: []},
          %{name: :either_form, fields: []}
        ]
      },
      %{
        name: :timer_message,
        doc: """
        What a timer sends: a literal the arming call spells, as `inspect/1` writes it;
        the arming function's own parameter; or a term the code computes. `literal`,
        `param` and `dynamic` are the words `ident` has for the same things.
        """,
        constructors: [
          %{name: :literal, fields: [value: :symbol]},
          %{name: :param, fields: [pos: :number]},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :message,
        doc: """
        A message as a clause that takes it tells it apart: what a send or the
        runtime puts in a mailbox, and what a receive clause or a handler waits for.
        An atom (`atom(name)`, the name as `inspect/1` writes it); a tuple whose
        first element is a literal atom, the rest unread (`tagged(tag)`); a tuple a
        timer's arming call spells whole (`literal(value)`); a tuple headed by a
        value the function holds, a ref it made or a pid (`pinned()`); a port's
        output, `{port, {:data, data}}` (`port_data()`); a map; a tuple of no known
        first element (`any_tuple()`); whatever comes (`any()`); and a term the
        bytecode does not name (`dynamic()`).
        One message has one value. A tuple known by its tag is `tagged(tag)`
        whatever the tag and whoever sends it: the runtime's own messages are tags
        like a program's (`tagged(":DOWN")`, `tagged(":EXIT")`, `tagged(":nodeup")`,
        `tagged(":tcp_closed")`, a started timer's `tagged(":timeout")`), since a
        program may build the same tuple and a clause for one takes the other. An
        atom is `atom(name)` and never a `literal`. A `literal` is a tuple only; a
        rule that wants its tag asks the timer that sends it (`timer_tag`).
        `literal`, `any` and `dynamic` are the words `ident` has for the same
        things. A finding shows a message with `Argus.Findings.message_text/1`.
        """,
        constructors: [
          %{name: :atom, fields: [name: :symbol]},
          %{name: :tagged, fields: [tag: :symbol]},
          %{name: :literal, fields: [value: :symbol]},
          %{name: :pinned, fields: []},
          %{name: :port_data, fields: []},
          %{name: :map, fields: []},
          %{name: :any_tuple, fields: []},
          %{name: :any, fields: []},
          %{name: :dynamic, fields: []}
        ]
      },
      %{
        name: :argument_value,
        doc: """
        The one value an argument is on every path to its call: the caller's own
        parameter, or what a path projects out of the result of a remote call in the
        same function (`tuple:1/map:key`). `param` is the word `source` and `origin`
        have for the function's own parameter.
        """,
        constructors: [
          %{name: :param, fields: [pos: :number]},
          %{name: :projected, fields: [callee: {:value, :func_id}, path: :symbol]}
        ]
      },
      %{
        name: :start_place,
        doc: """
        Which start of a child a row is about: the one at a position of its
        supervisor's child list, or the one a function makes with a call of
        `start_child`.
        """,
        constructors: [
          %{name: :listed, fields: [pos: :number]},
          %{name: :started_by, fields: [func: {:value, :func_id}]}
        ]
      },
      %{
        name: :argument_bound,
        doc: """
        How a sink's argument is bounded: by values the program wrote, which holds as
        it stands; as exactly the name of an atom that exists, which makes no atom; as
        an atom made of atoms that exist, which holds where those atoms are not the
        caller's choice; or by the list the function's own parameter at a position
        holds, which holds where every caller hands a literal list there.
        """,
        constructors: [
          %{name: :by_values, fields: []},
          %{name: :atom_name, fields: []},
          %{name: :of_atoms, fields: []},
          %{name: :by_list_param, fields: [pos: :number]}
        ]
      },
      %{
        name: :arg_identity,
        doc: """
        What an argument is on every path that reaches its call: the function's own
        parameter, a literal as `Argus.Extractor.Terms.spell/1` writes it, or a value
        the function derives, which is not named. `param` and `literal` are the words
        `source` and `ident` have for the same things.
        """,
        constructors: [
          %{name: :param, fields: [pos: :number]},
          %{name: :literal, fields: [value: :symbol]},
          %{name: :derived, fields: []}
        ]
      },
      %{
        name: :sink,
        doc: """
        What a sink does with its input: makes an atom of it, runs it as code, runs
        it as a command of the operating system, inflates it, or decodes it as a
        term, with how safe the decode's options are (one of `unsafe`, `atoms_only`, `dynamic`: a
        constructor's field takes no closed type). Only a decode has a safety, so a
        rule that asks one has named a decode.
        """,
        constructors: [
          %{name: :makes_atom, fields: []},
          %{name: :runs_code, fields: []},
          %{name: :runs_command, fields: []},
          %{name: :inflates, fields: []},
          %{name: :decodes, fields: [safety: :symbol]}
        ]
      },
      %{
        name: :site_gate,
        doc: """
        The one literal condition a call site is known to need of its function's
        parameters: the parameter at `param` equals the literal `value`
        (`Argus.Extractor.Terms.spell/1`), or no such condition is proved. A site
        with no proof has a value too, so "ungated" is asked by its name and not by
        a row's absence.
        """,
        constructors: [
          %{name: :when_equal, fields: [param: :number, value: :symbol]},
          %{name: :ungated, fields: []}
        ]
      },
      %{
        name: :socket_mode,
        doc: """
        What a socket call's options say of the `:active` mode: a word for what they
        say (`true`, `false`, `once`, `n` for a count; `default` for an open that says
        nothing and `unset` for a setopts that says nothing; `dynamic` where the
        bytecode does not show it, `dynamic_active` where a part it does show turns
        the mode on), or the function's own parameter the options are. `param` is the
        word `source` and `origin` have for the function's own parameter.
        """,
        constructors: [
          %{name: :says, fields: [mode: :symbol]},
          %{name: :param, fields: [pos: :number]}
        ]
      },
      %{
        name: :option_build,
        doc: """
        How a table of calls says a call builds an option list or map of its
        arguments, each field an argument's position: a merge of the collection `into`
        with the collection `from`, or a put into the collection `into` of the value
        `from` under the key `key`.
        """,
        constructors: [
          %{name: :merge, fields: [into: :number, from: :number]},
          %{name: :put, fields: [into: :number, key: :number, from: :number]}
        ]
      },
      %{
        name: :clause_tag,
        doc: """
        The tag a clause is told apart by, an atom or a tuple's first element as
        `inspect/1` writes it, or any: of the clause of a callback a site is in, every
        clause where no tag is established on the way to it; of a message, a request
        or an inserted event a site makes, whichever its clauses take, where the site
        spells no tag; of a catch clause that takes a tuple reason, any tuple where
        it tests no element. `any` is the word `ident` and `message` have for whatever
        value.
        """,
        constructors: [
          %{name: :tag, fields: [name: :symbol]},
          %{name: :any, fields: []}
        ]
      },
      %{
        name: :code_place,
        doc: """
        A place in the code a row shows where it holds either an instruction or, where
        no one instruction is the place, the function it is in: a handler's own
        answer keeps a state, a start callback leads to a request. `at` is the word
        `where` has for an instruction, and `function` the word `runs` and
        `func_or_none` have for a function.
        """,
        constructors: [
          %{name: :at, fields: [site: :instr_id]},
          %{name: :function, fields: [func: {:value, :func_id}]}
        ]
      },
      %{
        name: :exit_recipient,
        doc: """
        Whom a row of a process nothing supervises has an exit signal sent to: a
        supervisor's child, by its module, which points-to resolved the target to; a
        process the sender holds only as a value; or nobody, the row being a spawn or
        a start, which sends none.
        """,
        constructors: [
          %{name: :supervised, fields: [mod: :module_name]},
          %{name: :a_process, fields: []},
          %{name: :nobody, fields: []}
        ]
      },
      %{
        name: :waited_on,
        doc: """
        What a start waits on: a peer process, by the module, the registry or the
        nothing its call names it with; the nodes a `:global` lock asks, by the word
        for its node list (`local`, `cluster`, `unknown`); or nothing a row names, a
        distributed operation that waits on whichever node answers it.
        """,
        constructors: [
          %{name: :peer, fields: [module: {:value, :module}]},
          %{name: :nodes, fields: [list: :symbol]},
          %{name: :unnamed, fields: []}
        ]
      },
      %{
        name: :peer_detail,
        doc: """
        What a row of a start that waits on a peer adds to its kind: that only some
        paths of `init/1` make the call, or every one; the supervisor management call
        made, by its module and its function's name; the peer's handler that blocks;
        the function that makes the call, a witness of the dependency; the `:global`
        or distributed operation, by its name; or nothing more than that the wait is a
        synchronous call.
        """,
        constructors: [
          %{name: :conditional, fields: []},
          %{name: :unconditional, fields: []},
          %{name: :management, fields: [api: :module_name, operation: :symbol]},
          %{name: :handler, fields: [func: {:value, :func_id}]},
          %{name: :witness, fields: [func: {:value, :func_id}]},
          %{name: :op, fields: [name: :symbol]},
          %{name: :sync_call, fields: []}
        ]
      }
    ])
  end

  @doc """
  The closed types, in the order `Argus.Schema.closed/0` lists them: a
  column declared `{:one_of, type}` holds one of the type's words and
  no other.

  A type is closed where the extractor that writes its column chooses
  the word among literals of argus's own code, whatever the analyzed
  program says. A word read off the program (an atom it spells, a name,
  a number) makes a column open, and such a column stays a `:symbol`
  however few words the code at hand happens to give it. A word added
  to an extractor is added here in the same change: a row that holds a
  word its type does not list is refused where it is handed
  (`Argus.Values.encode/2`), with the relation, the column and the word.
  """
  @spec closed() :: [Argus.Schema.closed()]
  def closed do
    Reads.record("closed #{__MODULE__}", [
      %{
        name: :term_kind,
        doc: """
        What a term a call is handed is: a literal by its sort, a term the function builds by its
        shape, an element of a call's result, or `unknown` for a part no path agrees on.
        """,
        members: [
          "atom",
          "int",
          "bigint",
          "float",
          "binary",
          "list",
          "improper",
          "tuple",
          "map",
          "fun",
          "call_field",
          "other",
          "unknown"
        ]
      },
      %{
        name: :try_kind,
        doc: """
        How a protected region is written: `try`, or Erlang's older `catch Expr`.
        """,
        members: ["try", "catch"]
      },
      %{
        name: :site_kind,
        doc: """
        What stands at a site a block is known by: a call, a receive or a branch.
        """,
        members: ["call", "receive", "branch"]
      },
      %{
        name: :catch_class,
        doc: """
        The class of exception a handler takes, or `*` for every class.
        """,
        members: ["error", "exit", "throw", "*"]
      },
      %{
        name: :exception_class,
        doc: """
        A class an exception is raised with. What a handler says of one
        class is said in this type, which has no word for "every class":
        a clause that tests none has a row for each.
        """,
        members: ["error", "exit", "throw"]
      },
      %{
        name: :dynamic_call_kind,
        doc: """
        How a call names no callee: through a fun value, or through a computed module and function.
        """,
        members: ["call_fun", "apply"]
      },
      %{
        name: :server_handler,
        doc: """
        A GenServer callback that takes a message.
        """,
        members: ["handle_call", "handle_cast", "handle_info"]
      },
      %{
        name: :open_shape,
        doc: """
        What a clause that takes messages it does not name takes: any term, or any tuple.
        """,
        members: ["any", "tuple"]
      },
      %{
        name: :ets_op_kind,
        doc: """
        What an ETS call does to its table, or `unknown` for a call that is neither.
        """,
        members: ["read", "write", "delete", "unknown"]
      },
      %{
        name: :mnesia_op_kind,
        doc: """
        What a Mnesia call does to its table.
        """,
        members: ["read", "write"]
      },
      %{
        name: :dictionary_op,
        doc: """
        A process dictionary call.
        """,
        members: ["put", "get", "erase"]
      },
      %{
        name: :store_op,
        doc: """
        A call of a shared store: one that reads, or one that writes.
        """,
        members: ["get", "put"]
      },
      %{
        name: :pubsub_op,
        doc: """
        A PubSub call: one that subscribes, or one that takes the subscription back.
        """,
        members: ["subscribe", "unsubscribe"]
      },
      %{
        name: :receive_signal_kind,
        doc: """
        The signal a receive clause takes: a monitor's `:DOWN`, or a link's `:EXIT`.
        """,
        members: ["down", "exit"]
      },
      %{
        name: :demonitor_flush,
        doc: """
        Whether a demonitor also takes a `:DOWN` already delivered out of the mailbox.
        """,
        members: ["flush", "no_flush"]
      },
      %{
        name: :monitor_kept_kind,
        doc: """
        Where a monitor's reference is kept: a field of the state, a table, or the function's answer.
        """,
        members: ["field", "table", "returned"]
      },
      %{
        name: :monitor_holds,
        doc: """
        What is kept of a monitor: its reference, or the pid alone.
        """,
        members: ["ref", "pid"]
      },
      %{
        name: :marker_how,
        doc: """
        What a receive does with the marker it takes: binds it, or uses one bound before.
        """,
        members: ["bound", "used"]
      },
      %{
        name: :monitor_option_kind,
        doc: """
        An option a monitor is made with, or `unknown` for options the code does not show.
        """,
        members: ["unknown", "tag", "alias"]
      },
      %{
        name: :tls_setting,
        doc: """
        What a TLS connection's options say of peer verification, or `absent` where they say nothing.
        """,
        members: ["none", "peer", "absent"]
      },
      %{
        name: :index_loop,
        doc: """
        How a loop keeps a list it reads by position unchanged: a parameter its
        recursion hands back as it was, or a value a closure captured.
        """,
        members: ["recursion", "captured"]
      },
      %{
        name: :append_carry,
        doc: """
        How a loop carries what an append answers: back to its own call
        (`recursion`), as its answer (`answer`), or appended to as its own
        call's answer (`body`).
        """,
        members: ["recursion", "answer", "body"]
      },
      %{
        name: :options_form,
        doc: """
        How a call's options are written: a literal list, or a value the code computes.
        """,
        members: ["literal", "dynamic"]
      },
      %{
        name: :timer_target,
        doc: """
        Whom a timer's message goes to: the process that arms it, or another.
        """,
        members: ["self", "other"]
      },
      %{
        name: :timer_ref_flow,
        doc: """
        What becomes of a timer's reference.
        """,
        members: ["returned", "stored", "discarded", "dynamic"]
      },
      %{
        name: :result_test,
        doc: """
        How a call's result is tested.
        """,
        members: ["case", "boolean", "returned"]
      },
      %{
        name: :rpc_handling,
        doc: """
        How an rpc call's result is handled.
        """,
        members: ["badrpc", "boolean", "case", "matched", "returned", "other"]
      },
      %{
        name: :result_fate,
        doc: """
        What becomes of a call's result.
        """,
        members: ["returned", "ignored", "used", "dynamic"]
      },
      %{
        name: :raise_way,
        doc: """
        The class a failing call raises, or `*` for either.
        """,
        members: ["exit", "error", "*"]
      },
      %{
        name: :lookup_api,
        doc: """
        How a name is looked up.
        """,
        members: ["whereis", "registry_lookup", "via_whereis", "registered"]
      },
      %{
        name: :lookup_checked,
        doc: """
        Whether a name lookup's result is tested against nil before it is used.
        """,
        members: ["checked", "unchecked"]
      },
      %{
        name: :nil_fails,
        doc: """
        How a use of a lookup's result fails where the result is nil.
        """,
        members: ["error", "exit", "none", "any"]
      },
      %{
        name: :name_api,
        doc: """
        A call that makes a name stand for a process, or takes the name back.
        """,
        members: [
          "register",
          "start_link",
          "start",
          "start_via",
          "registry_register",
          "start_child",
          "unregister"
        ]
      },
      %{
        name: :spec_shape,
        doc: """
        What a function's spec says of its answer.
        """,
        members: ["can_fail", "total", "constant", "no_return", "returns_pid"]
      },
      %{
        name: :spec_origin,
        doc: """
        Where a spec was read: the analyzed beam, or the code path.
        """,
        members: ["analyzed", "installed"]
      },
      %{
        name: :node_list,
        doc: """
        What a node list argument names, or `unknown` where the code does not show it.
        """,
        members: ["local", "cluster", "unknown"]
      },
      %{
        name: :start_kind,
        doc: """
        The kind of start a process comes of.
        """,
        members: ["spawn", "server", "agent"]
      },
      %{
        name: :handed_via,
        doc: """
        The way a value reaches a callee's parameter.
        """,
        members: ["call", "init", "spawn", "child", "closure", "resolver", "element"]
      },
      %{
        name: :allocation_shape,
        doc: """
        The shape of a term a function builds.
        """,
        members: ["map", "tuple", "list"]
      },
      %{
        name: :fun_answers,
        doc: """
        Whether a call that runs a fun on each element keeps what the fun answers.
        """,
        members: ["kept", "dropped"]
      },
      %{
        name: :quote_context,
        doc: """
        Where a quoted call stands: in a function the quote defines, or at the top of the code a macro returns.
        """,
        members: ["expansion", "function"]
      },
      %{
        name: :tooling_basis,
        doc: """
        Why a module is tooling and no part of the running system.
        """,
        members: ["mix", "test_support", "build"]
      },
      %{
        name: :callback_mode,
        doc: """
        A gen_statem's callback mode, or `unknown` where the code does not show it.
        """,
        members: ["state_functions", "handle_event_function", "unknown"]
      },
      %{
        name: :child_form,
        doc: """
        How a child is listed: a spec written out, or a module's shorthand.
        """,
        members: ["explicit", "shorthand"]
      },
      %{
        name: :admission_control,
        doc: """
        What lets a call through only while less than some amount of work runs
        (`Argus.Extractors.Admission`): a count compared with a bound, a semaphore
        that answered true, or a pool's worker held while a fun runs.
        """,
        members: ["count", "acquire", "pool"]
      },
      %{
        name: :socket_transport_kind,
        doc: """
        A Phoenix socket's transport.
        """,
        members: ["websocket", "longpoll"]
      },
      %{
        name: :result_use_kind,
        doc: """
        What a function does with a checked call's result.
        """,
        members: ["value", "forward", "test", "raise"]
      },
      %{
        name: :result_source,
        doc: """
        What a shared store's result is known by: the site, or the call.
        """,
        members: ["site", "call"]
      },
      %{
        name: :imprecision_reason,
        doc: """
        Why a row holds a placeholder for something the code does not show.
        """,
        members: ["dynamic", "unresolvable", "skipped", "missing"]
      },
      %{
        name: :mnesia_op,
        doc: """
        A Mnesia call that reads or writes a table, by its function's name.
        """,
        members: [
          "dirty_read",
          "dirty_match_object",
          "dirty_select",
          "dirty_index_read",
          "dirty_index_match_object",
          "dirty_write",
          "dirty_delete",
          "dirty_delete_object",
          "write",
          "delete",
          "delete_object",
          "dirty_update_counter"
        ]
      },
      %{
        name: :statem_timeout_kind,
        doc: """
        The kind of timeout a gen_statem sets.
        """,
        members: ["generic", "state_timeout", "event_timeout"]
      },
      %{
        name: :child_spec_kind,
        doc: """
        The child type a module's `child_spec/1` states, or `dynamic` where it cannot be read.
        """,
        members: ["worker", "supervisor", "dynamic"]
      },
      %{
        name: :spawn_variant,
        doc: """
        How a spawned process is tied to the one that spawns it.
        """,
        members: ["spawn", "spawn_link", "spawn_monitor", "start", "spawn_opt"]
      },
      %{
        name: :function_kind,
        doc: """
        What a function's name says wrote it: an anonymous function, an Erlang
        comprehension, another function a compiler lifted out and named with a leading
        `-`, an Elixir macro, a `__name__` function, or a function the program names.
        """,
        members: ["closure", "comprehension", "lifted", "macro", "dunder", "plain"]
      },
      %{
        name: :spawn_source,
        doc: """
        How far a spawn's arguments say what the process runs.
        """,
        members: ["closure", "fun", "param", "mfa", "dynamic"]
      },
      %{
        name: :value_origin_kind,
        doc: """
        Where a value a security check follows comes from inside its function.
        """,
        members: ["param", "call", "literal", "local"]
      },
      %{
        name: :value_field_kind,
        doc: """
        The sort of term a value is projected out of.
        """,
        members: ["map", "tuple"]
      },
      %{
        name: :upload_shape,
        doc: """
        How an uploaded file's name reaches a path: joined onto a directory, or as the name alone.
        """,
        members: ["joined", "filename"]
      },
      %{
        name: :decoded_origin_kind,
        doc: """
        Where bytes that are decoded come from.
        """,
        members: ["file", "artifact", "build"]
      }
    ])
  end
end
