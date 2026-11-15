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
          %{name: :term, fields: [term: :symbol]},
          %{name: :process, fields: [process: :symbol]},
          %{name: :table, fields: [table: :symbol]},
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
        function, by its position from 0 (in digits, as a `source` spells one); the
        result of a call it makes, by the callee; or the result of a shared-state
        operation in it (a name lookup, an ETS or Mnesia read), by the operation's
        instruction.
        """,
        constructors: [
          %{name: :param, fields: [pos: :symbol]},
          %{name: :call, fields: [callee: {:value, :func_id}]},
          %{name: :site, fields: [site: :instr_id]}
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
