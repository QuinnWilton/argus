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
  """

  @doc "The types, in the order `Argus.Schema.types/0` lists them."
  @spec types() :: [Argus.Values.type()]
  def types do
    Argus.Schema.Reads.record("types #{__MODULE__}", [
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
        (`"Demo.Server"`, `"via:Demo.Registry"`, `"dynamic"`).
        """,
        constructors: [
          %{name: :mod, fields: [name: :module_name]},
          %{name: :via_registry, fields: [registry: :module_name]},
          %{name: :dynamic_module, fields: []}
        ]
      },
      %{
        name: :runs,
        doc: """
        What a started process runs: the function a spawn enters, the callback module a
        server or an agent is started with, or neither, where the start names none. Host
        code holds it as the text an extractor writes: the function's ID, the module's
        name, or `"dynamic"`.
        """,
        constructors: [
          %{name: :runs_function, fields: [func: {:value, :func_id}]},
          %{name: :runs_module, fields: [mod: :module_name]},
          %{name: :runs_dynamic, fields: []}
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
        that may answer a pid of another node.
        """,
        constructors: [
          %{name: :param, fields: [pos: :symbol]},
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
        instruction.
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
          %{name: :field, fields: [mod: :module_name, path: :symbol]},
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
        The rules build three more around these. `table` is an ETS table as a
        check-then-act's resource (`Argus.Rules.Clientlib.Tables`). `part` is element
        `index` of the value a caller names, and `mapped` is what a pure function of
        one argument makes of the value named: the shared-store rules follow a store
        or a key through both, and the shared-store extractor hands `mapped` for a
        key it sees normalized. Neither is built around a value of the recursion that
        builds it, so no value is deeper than `mapped` of a `part`.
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
          %{name: :table, fields: [table: {:value, :table_ident}]},
          %{name: :part, fields: [index: :number, of: {:value, :ident}]},
          %{name: :mapped, fields: [transform: {:value, :func_id}, of: {:value, :ident}]}
        ]
      },
      %{
        name: :where,
        doc: """
        The instruction a row points at; or none, where nothing of the kind is there to
        point at (a path's first edge that is no instruction of its function, a
        finding with only its function or its module to go by); or one that is there
        and was not found in the bytecode (a supervisor whose tree is built at run time).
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
        name: :some_func,
        doc: """
        A function a row names, or none: the callback that runs an exit (none for a
        spawn), the function whose call starts a child (none for a child list), the
        helper an argument is passed through (none for one passed as it is), the call a
        value is projected out of (none for a parameter).
        """,
        constructors: [
          %{name: :func, fields: [func: {:value, :func_id}]},
          %{name: :no_func, fields: []}
        ]
      },
      %{
        name: :via,
        doc: """
        What a function acts through: a callee it names; its own code, where no call
        is in between; or a call whose callee the bytecode does not name (a fun, an
        apply, a remote call or a throw, as the relation says).
        """,
        constructors: [
          %{name: :callee, fields: [func: {:value, :func_id}]},
          %{name: :own_code, fields: []},
          %{name: :dynamic_callee, fields: []}
        ]
      }
    ])
  end
end
