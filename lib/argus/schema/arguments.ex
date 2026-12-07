defmodule Argus.Schema.Arguments do
  @moduledoc """
  Layer-2 facts for what a call is handed: each argument of each call as \
  a value, and the terms those values are made of. They say what the \
  code does and name no analysis; which calls matter, and what an \
  argument means there, is said by rules over them. Exposed through \
  `Argus.Schema`.
  """

  @kinds ~s("atom" (its value as `inspect/1` spells it\), "int" (decimal digits, an integer of at most 64 bits\), "bigint" (the digits of a larger one\), "float", "binary" (its spelling\), "list" (a proper list\), "improper", "tuple", "map", "fun" (an external fun\), "call_field" (an element of a call's result\), "other", or "unknown" for a part no path agrees on)

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :arg_term,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:kind, {:one_of, :term_kind}, "what the term is: " <> @kinds},
          {:value, :symbol,
           "an atom's, a number's or a binary's spelling; for every other kind the term's name in term_element, term_size, term_tail and term_fun"}
        ],
        doc: """
        A call argument that is one term on every path that reaches the call: a \
        literal, or a tuple, list or map the function builds, whose parts no path \
        agrees on are `unknown`. Every argument of every local and remote call, and \
        of an `apply` (`apply_site`). An argument with no row here is no one term.
        """
      },
      %{
        name: :arg_param,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:param, :number, "0-based parameter of the calling function"}
        ],
        doc: """
        A call argument that is the calling function's own parameter on every path \
        that reaches the call, through copies.
        """
      },
      %{
        name: :arg_result,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:call, :instr_id, "instruction ID of the call whose result the argument is"}
        ],
        doc: """
        A call argument that is the result of one earlier local or remote call of the \
        same function on every path that reaches the call, through copies.
        """
      },
      %{
        name: :arg_cells,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:cells, :number, "the number of elements"}
        ],
        doc: """
        A call argument that is a list of the same number of elements on every path \
        that reaches the call, whatever the elements are: a literal list, or cells \
        the function conses onto a list of known length.
        """
      },
      %{
        name: :arg_field,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:key, :symbol, "the map key, as `inspect/1` spells it"}
        ],
        doc: """
        A call argument that was read from a map under a literal key on every path \
        that reaches the call (`state.ref`, a `%{ref: ref}` pattern), or that is the \
        key matched out of a row a read found when the read was asked for such a \
        value. Only an argument that is no parameter and no atom, number or binary.
        """
      },
      %{
        name: :arg_element,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:param, :number, "0-based parameter of the calling function"},
          {:index, :number, "0-based position of the element in that parameter's tuple"}
        ],
        doc: """
        A call argument that is an element of the calling function's parameter on \
        every path that reaches the call (`elem(record, 1)`), under the conditions of \
        `arg_field`.
        """
      },
      %{
        name: :arg_row_key,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:value, :symbol,
           "the key the read was asked for, as arg_term spells an atom, a number or a binary"}
        ],
        doc: """
        A call argument that is the key matched out of a row a read found, where the \
        read was asked for a literal: the argument is that literal, though no \
        instruction says so. Which calls are such reads, and which element of a row \
        is which argument, is the table `row_read_api` \
        (`Argus.Rules.Clientlib.RowReads`: `:ets.lookup/2`'s element 0, \
        `:mnesia.dirty_read`'s elements 0 and 1). The row is the host's verdict from \
        that table, not a fact about the call alone.
        """
      },
      %{
        name: :arg_tuple,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position"},
          {:index, :number, "0-based position of the element in the tuple (0 or 1)"},
          {:value, {:value, :ident},
           "what names the element: `literal`, `param`, `field`, or `element` of a parameter"}
        ],
        doc: """
        What one of the first two elements of a tuple argument is: a tuple the \
        function builds, a literal one, a record updated in place, or one taken from \
        a row a read found. Only an argument that is no parameter and no atom, number \
        or binary, and only an element that is named.
        """
      },
      %{
        name: :arg_made,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the call"},
          {:pos, :number, "0-based argument position (the first four)"},
          {:value, {:value, :ident},
           "what names the argument in the caller: `local`, the one instruction that " <>
             "made it, or `tuple`, the spelling of a tuple of named values"}
        ],
        doc: """
        An argument that is a value the calling function made: a tuple it builds of \
        values that each have a name, or the result of one instruction, named as a \
        shared-state operation in that function on the same value is \
        (`Argus.Extractor.Identity`). Only at a call of a function that is not the \
        runtime's, and only an argument that is no parameter, literal, map field or \
        element of a parameter, which the other argument relations name.
        """
      },
      %{
        name: :runtime_module,
        layer: 2,
        fields: [
          {:mod, :module_name, "the module, as remote_call spells it"}
        ],
        doc: """
        A module a local or remote call names that belongs to the runtime every \
        program runs on (ERTS, Kernel, STDLIB, Elixir, Logger) and not to the program.
        """
      },
      %{
        name: :apply_site,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the apply"},
          {:func, :func_id, "containing function ID"},
          {:arity, :number, "the number of arguments the applied function is handed"}
        ],
        doc: """
        An `apply` instruction: a call whose module and function are values. Its \
        arguments are positions 0 to `arity` - 1, the module is position `arity` and \
        the function position `arity` + 1, each with the rows any argument has.
        """
      },
      %{
        name: :term_element,
        layer: 2,
        fields: [
          {:term, :symbol, "a tuple's or a list's name"},
          {:index, :number, "0-based position of the element"},
          {:kind, {:one_of, :term_kind}, "what the element is, as arg_term's kind"},
          {:value, :symbol, "the element, as arg_term's value"}
        ],
        doc: """
        An element of a tuple or of a list an argument holds, at any depth. An \
        improper list's elements are those before its tail (`term_tail`).
        """
      },
      %{
        name: :term_size,
        layer: 2,
        fields: [
          {:term, :symbol, "a tuple's or a proper list's name"},
          {:size, :number, "the number of elements"}
        ],
        doc: """
        The number of elements of a tuple or a proper list an argument holds. A list whose last \
        element is unknown has no row: it may be a list consed onto a tail nobody read \
        (`[x | rest]`), of any length.
        """
      },
      %{
        name: :term_tail,
        layer: 2,
        fields: [
          {:term, :symbol, "an improper list's name"},
          {:kind, {:one_of, :term_kind}, "what the tail is, as arg_term's kind"},
          {:value, :symbol, "the tail, as arg_term's value"}
        ],
        doc: "What an improper list ends in, in place of the empty list."
      },
      %{
        name: :term_fun,
        layer: 2,
        fields: [
          {:term, :symbol, "an external fun's name"},
          {:mod, :module_name, "the module, as remote_call spells it"},
          {:name, :symbol, "the function's name"},
          {:arity, :number, "the function's arity"}
        ],
        doc: "The function an external fun (`&Mod.fun/1`) an argument holds names."
      },
      %{
        name: :atom_name,
        layer: 2,
        fields: [
          {:atom, :symbol, "an atom as `inspect/1` spells it"},
          {:name, :symbol, "the atom's own text"}
        ],
        doc: """
        The text of an atom an argument is: `inspect/1` spells `:run` and `Mod`, a \
        function ID spells `run` and a module's name `Elixir.Mod`.
        """
      },
      %{
        name: :integer_text,
        layer: 2,
        fields: [
          {:text, :symbol, "decimal digits"},
          {:value, :int64, "the integer they spell"}
        ],
        doc: """
        The value of an integer an argument holds, at any depth, for the ones of at \
        most 64 bits (kind `int`).
        """
      },
      %{
        name: :closure_param,
        layer: 2,
        fields: [
          {:closure, :func_id, "a closure's function ID"},
          {:param, :number, "0-based parameter of the closure"}
        ],
        doc: """
        A parameter of a closure that holds a captured variable, not an argument of \
        the closure's caller. Only for a closure its module builds in one place.
        """
      },
      %{
        name: :closure_param_origin,
        layer: 2,
        fields: [
          {:closure, :func_id, "a closure's function ID"},
          {:param, :number, "0-based parameter of the closure holding a captured variable"},
          {:holder, :func_id, "the function whose parameter the variable is"},
          {:holder_param, :number, "0-based parameter of that function"}
        ],
        doc: """
        A captured variable that is, on every path to where the closure is built, a \
        parameter of the function that builds it, or of the function that builds \
        that one when it is a closure too.
        """
      }
    ])
  end
end
