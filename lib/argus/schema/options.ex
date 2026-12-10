defmodule Argus.Schema.Options do
  @moduledoc """
  Layer-2 facts of keyword options: the keys a function reads of a list
  it is handed, where it hands the list on, and the keys a call writes in
  the list it hands. What they say of a list's parameter (read, tested,
  handed on, used otherwise) they say of any parameter. Exposed through
  `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :option_read,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:pos, :number, "its parameter holding the list, from 0"},
          {:key, :symbol, "the key, as its atom is spelled"}
        ],
        doc: """
        `func` reads `key` of the keyword list its parameter `pos` holds \
        (`Keyword.get/2,3`, `fetch/2`, `pop/2,3`, `opts[:key]`, \
        `:proplists.get_value/2,3`, ...), or names it among the keys it takes, \
        drops or validates. Through the lists `Keyword.merge/2`, `put/3`, `++` and \
        the rest `Keyword.pop/2` answers make of it.
        """
      },
      %{
        name: :option_handed,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:pos, :number, "its parameter holding the list"},
          {:callee, :func_id, "the function it hands the list to"},
          {:callee_pos, :number, "the callee's parameter it hands it as"}
        ],
        doc: """
        `func` hands the keyword list its parameter `pos` holds, whole or changed, \
        to `callee`'s parameter `callee_pos`.
        """
      },
      %{
        name: :option_open,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:pos, :number, "its parameter holding the list"}
        ],
        doc: """
        `func` uses the keyword list its parameter `pos` holds in a way that may \
        read any key: it returns it, stores it, captures it in a closure, walks it, \
        or reads a key it computes. Only for a parameter `func` reads a key of or \
        hands on.
        """
      },
      %{
        name: :option_given,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call"},
          {:caller, :func_id, "the function making it"},
          {:callee, :func_id, "the function called"},
          {:pos, :number, "the callee's parameter the list is handed as"},
          {:key, :symbol, "a key the code writes in the list"}
        ],
        doc: """
        The call at `id` hands `callee`'s parameter `pos` a keyword list holding \
        `key`, written in the code (`f(x, timeout: 5)`, `[timeout: t | opts]`).
        """
      },
      %{
        name: :option_shared,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call"},
          {:pos, :number, "the callee's parameter the list is handed as"}
        ],
        doc: """
        The keyword list the call at `id` hands as `pos` is read elsewhere too: a \
        bag of options for every function it reaches, whose keys are not all the \
        callee's.
        """
      },
      %{
        name: :option_listed,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call"},
          {:pos, :number, "the callee's parameter the list is handed as"}
        ],
        doc: """
        The call at `id` hands as `pos` a list whose every key the code writes \
        (`[]`, `[timeout: 5]`, `[timeout: t | opts]`), over the caller's parameters \
        `option_tail` names: the keys are `option_given`'s and the parameters'.
        """
      },
      %{
        name: :option_tail,
        layer: 2,
        fields: [
          {:id, :instr_id, "the call"},
          {:pos, :number, "the callee's parameter the list is handed as"},
          {:param, :number, "the caller's parameter, from 0"}
        ],
        doc: """
        The list the call at `id` hands as `pos` is, on some path, the caller's \
        parameter `param`, or a list the code writes keys over it.
        """
      },
      %{
        name: :param_tested,
        layer: 2,
        fields: [
          {:func, :func_id, "the function"},
          {:pos, :number, "its parameter, from 0"}
        ],
        doc: """
        `func` matches its parameter `pos` against a pattern or a guard, or takes \
        an element of it: a read of the value, though of no key of a list.
        """
      }
    ])
  end
end
