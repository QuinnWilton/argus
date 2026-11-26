defmodule Argus.Schema.Otp do
  @moduledoc """
  Layer-2 OTP facts: registered names, links, behaviours, calls, casts, and callback \
  returns. Exposed through `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :named_process,
        layer: 2,
        fields: [
          {:mod, :module_name, "module"},
          {:name, :symbol, "registered process name"}
        ],
        doc: "Named process registration detected in code."
      },
      %{
        name: :implements_behaviour,
        layer: 2,
        fields: [
          {:mod, :module_name, "implementing module"},
          {:behaviour, :module_name, "behaviour module"}
        ],
        doc: """
        A declared behaviour in `inspect/1` format. Rules use `behaves_as` in \
        `Argus.Rules.Clientlib.Behaviours`, which also incorporates `started_as`.
        """
      },
      %{
        name: :callback_return,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the tuple construction"},
          {:func, :func_id, "the callback function"},
          {:callback, :symbol, "callback name: 'handle_call' | 'init' | ..."},
          {:tag, :symbol, "the literal return tag, e.g. ':reply' | ':noreply' | ':stop'"}
        ],
        doc: """
        A literal OTP callback return tag built into `{x,0}` immediately before return. \
        Tail calls have no row because the callee supplies the shape. Absence means \
        unknown: `callback_return_opaque` says where a return is.
        """
      },
      %{
        name: :callback_return_opaque,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the return"},
          {:func, :func_id, "the callback function"},
          {:callback, :symbol, "callback name: 'handle_call' | 'init' | ..."}
        ],
        doc: """
        A return of an OTP callback that may hand back a value the callback did not \
        build with a literal tag: a parameter, a term read out of one, the result of a \
        call that is no tail call (a fun applied, a call inside a `try`), or a tuple \
        whose first element is computed. No `callback_return` row says what such a \
        return answers, so a rule that needs every return's tag reads this as "any". \
        A tail call has no row here either: `tail_call` says where one is.
        """
      },
      %{
        name: :callback_drops_from,
        layer: 2,
        fields: [
          {:id, :instr_id, "the {:noreply, _} return site"},
          {:func, :func_id, "the handle_call/3 function"}
        ],
        doc: """
        A `handle_call/3` `{:noreply, _}` return reachable without reading `from`. \
        Traces paths that do not read `{x,1}` or call with arity at least two. Recorded \
        per return site so a correctly deferred sibling clause cannot hide a missing \
        reply.
        """
      },
      %{
        name: :callback_stop_reason,
        layer: 2,
        fields: [
          {:id, :instr_id, "the {:stop, ...} return site"},
          {:func, :func_id, "the callback function"},
          {:reason, :symbol, "the literal reason: ':normal', ':shutdown', or another atom"}
        ],
        doc: """
        A literal reason in an OTP callback's `{:stop, reason, ...}` return: an atom or \
        `{:shutdown, term}` literal. Computed reasons have no row; absence means \
        unknown.
        """
      },
      %{
        name: :callback_timeout,
        layer: 2,
        fields: [
          {:id, :instr_id, "the return site"},
          {:func, :func_id, "the callback function"},
          {:callback, :symbol, "callback name: 'init' | 'handle_call' | ..."},
          {:timeout_ms, :int64, "the literal timeout in milliseconds"}
        ],
        doc: """
        A literal integer idle timeout in an OTP callback return. Schedules `:timeout`, \
        cancelled if another message arrives first.
        """
      }
    ])
  end
end
