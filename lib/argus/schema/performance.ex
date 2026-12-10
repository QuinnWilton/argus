defmodule Argus.Schema.Performance do
  @moduledoc """
  Layer-2 facts of how code spends time: the lists its loops append to,
  and the lists whose length the code fixes. Exposed through
  `Argus.Schema`.
  """

  @doc "The relations, in the order `Argus.Schema.all/0` lists them."
  @spec relations() :: [Argus.Schema.declaration()]
  def relations do
    Argus.Schema.Reads.record("relations #{__MODULE__}", [
      %{
        name: :loop_append,
        layer: 2,
        fields: [
          {:id, :instr_id, "the append (`++`, `:lists.append/2`)"},
          {:func, :func_id, "the function appending"},
          {:pos, :number, "the parameter appended to, or -1 for `body`"},
          {:how, {:one_of, :append_carry}, "how the append is carried on"}
        ],
        doc: """
        An append whose left operand a loop carries, which copies it on every \
        step: `recursion`, parameter `pos` appended to and the result handed \
        back to the function's own call in that position (`f(t, acc ++ [h])`); \
        `answer`, parameter `pos` appended to and the result the function's \
        answer (a fold's fun, `fn x, acc -> acc ++ [x] end`); `body`, the \
        answer of the function's own call appended to (`f(t) ++ [h]`). Through \
        copies of a register, not through other calls.
        """
      },
      %{
        name: :fixed_list,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the fold"},
          {:func, :func_id, "function making it"}
        ],
        doc: """
        A fold (`Enum.reduce/2,3`, `List.foldl/3`, `:lists.foldl/3`, ...) over a list \
        whose length the code fixes: a literal, a struct's fields (`Map.from_struct/1`), \
        or what a function of the same module answering one answers.
        """
      },
      %{
        name: :list_from,
        layer: 2,
        fields: [
          {:id, :instr_id, "instruction ID of the fold"},
          {:func, :func_id, "function making it"},
          {:callee, :func_id, "the function whose answer it folds over"}
        ],
        doc: """
        A fold over what a call of another module's function answers, and nothing \
        else: the list is fixed where `fixed_answer` holds of the callee.
        """
      },
      %{
        name: :fixed_answer,
        layer: 2,
        fields: [{:func, :func_id, "the function"}],
        doc: """
        A function every value of which is a list whose length the code fixes, as \
        `fixed_list` reads one.
        """
      },
      %{
        name: :loop_index,
        layer: 2,
        fields: [
          {:id, :instr_id, "the read by position"},
          {:func, :func_id, "function making it"},
          {:how, {:one_of, :index_loop}, "recursion | captured"}
        ],
        doc: """
        A call that reads a list at a position the code computes (`Enum.at/2`, \
        `:lists.nth/2`, `Enum.drop/2`, ...), on a list a loop keeps unchanged: `recursion`, a parameter every call `func` makes of \
        itself hands back as it was; `captured`, a value the closure `func` captured, \
        the same on every call a library makes of it.
        """
      }
    ])
  end
end
