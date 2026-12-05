defmodule Argus.Transcript.Layout do
  @moduledoc false

  # Where each operand of an instruction sits: the one thing transcription
  # makes uniform across the shapes `:beam_disasm` prints.
  #
  # An instruction is its opcode and its operands at positions counted from
  # 0 after the opcode. Nearly every instruction keeps its operands where
  # its tuple has them. A `test`, a `bif` and a `gc_bif` are printed in
  # several shapes (with or without a live count, a destination, a subject
  # beside its fields), and are laid out alike:
  #
  # | Position | Operand |
  # |---|---|
  # | 0 | the test's or BIF's name, a bare atom |
  # | 1 | the fail label |
  # | 2 | the live count, when the shape has one |
  # | 3 | the arguments, a list |
  # | 4 | the destination, when the shape has one |
  # | 5, 6 | what an OTP 29 native-record test asks after |
  #
  # With that, one row of the semantics table (`Argus.Relations.Semantics`)
  # reads every test: its arguments are at position 3 whatever shape it was
  # printed in.
  #
  # A list operand is `{:list, items}`, as `:beam_disasm` tags most of
  # them; the bare lists of a test's and a BIF's arguments are tagged the
  # same way here. Nothing else about an operand changes: registers keep
  # their type annotations, literals their values.
  #
  # This module reads no other part of argus, so that it can move with the
  # rest of the transcript into `beam_spy`.

  @typedoc "An instruction as `:beam_disasm` prints it: a tuple led by its opcode, or a bare opcode."
  @type instr :: tuple() | atom()

  @typedoc "An operand position, counted from 0 after the opcode."
  @type pos :: non_neg_integer()

  @typedoc """
  Where a laid-out operand comes from in the printed tuple, by the index
  of an element after the opcode: the element itself (`:elem`), a bare
  list tagged as a list operand (`:items`), one element as a one-item
  list (`:one`), or one element put before the items of a tagged list
  (`:cons`).
  """
  @type source ::
          {:elem, non_neg_integer()}
          | {:items, non_neg_integer()}
          | {:one, non_neg_integer()}
          | {:cons, non_neg_integer(), non_neg_integer()}

  @typedoc """
  One printed shape of a laid-out opcode: the number of elements after
  the opcode, what must hold of them (`name:` the atom element 0 is,
  `list:` an element that is a bare list, `not_list:` one that is not,
  `tagged:` one that is `{:list, items}`), and each position's source.
  A shape is tried only when the ones before it did not match.
  """
  @type shape :: %{
          op: atom(),
          size: non_neg_integer(),
          when: keyword(),
          at: [{pos(), source()}]
        }

  # In the order they are tried. The native-record tests name their
  # subject bare and come first: `is_record_accessible`'s shape is also
  # the shape of a test with a live count.
  @shapes [
    %{
      op: :test,
      size: 3,
      when: [name: :is_record, not_list: 2],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {3, {:one, 2}}]
    },
    %{
      op: :test,
      size: 5,
      when: [name: :is_record],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {3, {:one, 2}}, {5, {:elem, 3}}, {6, {:elem, 4}}]
    },
    %{
      op: :test,
      size: 4,
      when: [name: :is_record_accessible],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {3, {:one, 2}}, {5, {:elem, 3}}]
    },
    %{
      op: :test,
      size: 6,
      when: [name: :get_record_field],
      at: [
        {0, {:elem, 0}},
        {1, {:elem, 1}},
        {3, {:one, 2}},
        {4, {:elem, 5}},
        {5, {:elem, 3}},
        {6, {:elem, 4}}
      ]
    },
    %{
      op: :test,
      size: 3,
      when: [list: 2],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {3, {:items, 2}}]
    },
    %{
      op: :test,
      size: 4,
      when: [tagged: 3],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {3, {:cons, 2, 3}}]
    },
    %{
      op: :test,
      size: 4,
      when: [list: 3],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {2, {:elem, 2}}, {3, {:items, 3}}]
    },
    %{
      op: :test,
      size: 5,
      when: [list: 3],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {2, {:elem, 2}}, {3, {:items, 3}}, {4, {:elem, 4}}]
    },
    %{
      op: :bif,
      size: 4,
      when: [list: 2],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {3, {:items, 2}}, {4, {:elem, 3}}]
    },
    %{
      op: :gc_bif,
      size: 5,
      when: [list: 3],
      at: [{0, {:elem, 0}}, {1, {:elem, 1}}, {2, {:elem, 2}}, {3, {:items, 3}}, {4, {:elem, 4}}]
    }
  ]

  @laid_out @shapes |> Enum.map(& &1.op) |> Enum.uniq()

  @doc "The printed shapes of the opcodes that are laid out, in the order they are tried."
  @spec shapes() :: [shape()]
  def shapes, do: @shapes

  @doc "The opcodes whose operands do not sit where their tuple has them."
  @spec laid_out() :: [atom()]
  def laid_out, do: @laid_out

  @doc "An instruction's opcode."
  @spec op(instr()) :: atom()
  def op(instr) when is_atom(instr), do: instr
  def op(instr) when is_tuple(instr) and tuple_size(instr) > 0, do: elem(instr, 0)

  @doc """
  An instruction's operands by position, in position order.

  A `test`, `bif` or `gc_bif` printed in a shape this module does not
  know keeps its operands where the tuple has them, like any other
  instruction: nothing is dropped, and nothing reads it by position
  (`Argus.Instr.known?/1` is false of it).

      iex> Argus.Transcript.Layout.operands({:move, {:x, 1}, {:y, 0}})
      [{0, {:x, 1}}, {1, {:y, 0}}]

      iex> Argus.Transcript.Layout.operands({:test, :is_tuple, {:f, 3}, [{:x, 0}]})
      [{0, :is_tuple}, {1, {:f, 3}}, {3, {:list, [{:x, 0}]}}]

      iex> Argus.Transcript.Layout.operands({:gc_bif, :length, {:f, 0}, 1, [{:x, 0}], {:x, 1}})
      [{0, :length}, {1, {:f, 0}}, {2, 1}, {3, {:list, [{:x, 0}]}}, {4, {:x, 1}}]

      iex> Argus.Transcript.Layout.operands(:return)
      []
  """
  @spec operands(instr()) :: [{pos(), term()}]
  def operands(instr) when is_atom(instr), do: []

  for %{op: op, size: size, when: conditions, at: at} <- @shapes do
    elements =
      for i <- 0..(size - 1) do
        var = Macro.var(:"e#{i}", __MODULE__)

        cond do
          i == 0 and Keyword.has_key?(conditions, :name) -> Keyword.fetch!(conditions, :name)
          Keyword.get(conditions, :tagged) == i -> {:list, var}
          true -> var
        end
      end

    guards =
      for {kind, i} <- conditions, kind != :name do
        var = Macro.var(:"e#{i}", __MODULE__)

        case kind do
          :list -> quote(do: is_list(unquote(var)))
          :tagged -> quote(do: is_list(unquote(var)))
          :not_list -> quote(do: not is_list(unquote(var)))
        end
      end

    guard =
      Enum.reduce(guards, true, fn guard, acc -> quote(do: unquote(acc) and unquote(guard)) end)

    laid =
      for {pos, source} <- at do
        operand =
          case source do
            {:elem, 0} when is_map_key(conditions, :name) ->
              Keyword.fetch!(conditions, :name)

            {:elem, i} ->
              if i == 0 and Keyword.has_key?(conditions, :name),
                do: Keyword.fetch!(conditions, :name),
                else: Macro.var(:"e#{i}", __MODULE__)

            {:items, i} ->
              {:list, Macro.var(:"e#{i}", __MODULE__)}

            {:one, i} ->
              {:list, [Macro.var(:"e#{i}", __MODULE__)]}

            {:cons, i, j} ->
              {:list,
               quote(
                 do: [
                   unquote(Macro.var(:"e#{i}", __MODULE__))
                   | unquote(Macro.var(:"e#{j}", __MODULE__))
                 ]
               )}
          end

        {pos, operand}
      end

    def operands({unquote(op), unquote_splicing(elements)}) when unquote(guard),
      do: unquote(laid)
  end

  def operands(instr) when is_tuple(instr) and tuple_size(instr) > 0 do
    [_op | operands] = Tuple.to_list(instr)
    Enum.with_index(operands, fn operand, pos -> {pos, operand} end)
  end
end
