defmodule Argus.Instr do
  @moduledoc """
  What each BEAM instruction reads, writes and where control goes after
  it: the one reading of the instruction set, which the emitter's `def`,
  `use` and `next` facts are made from.

  Instructions are taken as `:beam_disasm` prints them on OTP 28 and 29
  — raw, with typed registers (`{:tr, reg, type}`), or after
  `Argus.Pipeline.Normalize` has stripped them; both read the same. OTP
  29 adds the native-record instructions (`-record #name{...}`), which
  no OTP or Elixir module compiles to yet.

  ## Semantics

  The reading itself is data: the facts of `Argus.Relations.Semantics`,
  which say for each form of instruction the operand positions it reads,
  writes and branches to (`Argus.Transcript.Layout` says where an
  operand sits). This module's clauses are generated from those facts
  when it is compiled, one per shape an instruction is printed in, so a
  rule that reads the facts and a walk that calls `defs/1` read the
  instruction set one way.

  Every form is spelled out there, so an instruction this module has
  never seen is `known?/1` false rather than silently "writes nothing".
  The test suite disassembles OTP, Elixir and the dependencies and
  asserts that every instruction in them is known.

    * `defs/1` — the registers the instruction writes. A non-tail call
      writes `x0` (its result); it also destroys every other `x`
      register, which `clobbers?/2` answers rather than `defs/1`, since
      "every x register" is not a list.
    * `uses/1` — the registers it reads, including a call's argument
      registers and the fun of `call_fun`.
    * `targets/1` — the labels control may reach from it other than by
      falling through: fail labels (a test's, a guard BIF's, a map
      instruction's, a binary match's), select arms, jumps, the receive
      loop's transfers and the handler of a `try` or `catch`.
    * `falls_through?/1` — whether the next instruction can run after it.
      Not after a jump, a select, a return, a tail call, a raise
      (`badmatch`, `case_end`, `if_end`, the `raise` BIF, ...), `wait`,
      `loop_rec_end` or `func_info`. `raw_raise` does fall through: it is
      `erlang:raise/3`, which returns `badarg` for an invalid class.

  Three instructions write registers the operands do not name: at a
  `try`/`catch` handler the VM materializes the exception, so
  `try_case` writes `x0`–`x2` (class, reason, stacktrace) and
  `catch_end` writes `x0`; `build_stacktrace` rewrites `x0`. And `trim`
  renumbers the stack frame, so `trim N, R` writes `y0..y(R-1)` from
  `yN..y(N+R-1)` — it is a copy, like `move` and `swap` (`copy_source/2`).
  """

  @type reg :: {:x, non_neg_integer()} | {:y, non_neg_integer()} | {:fr, non_neg_integer()}
  @type label :: pos_integer()
  @type instr :: tuple() | atom()

  # How control leaves an instruction besides its targets: `:next` falls
  # through, `:exit` leaves the function (a return or a tail call), and
  # `:stop` goes only to the targets, or raises.
  @typep flow :: :next | :exit | :stop
  @typep sem :: {[reg()], [reg()], [label()], flow()}

  # The semantics table, by relation: each fact's columns as a list.
  table =
    Argus.Relations.Semantics.__herbrand__(:ir).statements
    |> Enum.flat_map(fn
      %Herbrand.IR.Fact{relation: relation, args: args} ->
        [{relation, Enum.map(args, & &1.value)}]

      _other ->
        []
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

  @doc """
  The tests that compare two operands for equality or its negation
  (`sem_equality`), as a `test` instruction names them.
  """
  @spec equality_tests() :: [atom()]
  def equality_tests,
    do: unquote(for ["test", name] <- table["sem_equality"], do: String.to_atom(name))

  @doc """
  The guard BIFs that compare two operands for equality or its negation
  (`sem_equality`), as a `bif` instruction names them.
  """
  @spec equality_bifs() :: [atom()]
  def equality_bifs,
    do: unquote(for ["bif", name] <- table["sem_equality"], do: String.to_atom(name))

  # The bs_match commands that extract a segment, naming the destination
  # last; the rest only test or skip.
  @bs_extractors for [command, "extract"] <- table["sem_bs"], do: String.to_atom(command)
  @bs_checks for [command, "check"] <- table["sem_bs"], do: String.to_atom(command)

  @doc "The registers `instr` writes; none for an instruction that is not `known?/1`."
  @spec defs(instr()) :: [reg()]
  def defs(instr), do: field(instr, 0, [])

  @doc "The registers `instr` reads; none for an instruction that is not `known?/1`."
  @spec uses(instr()) :: [reg()]
  def uses(instr), do: field(instr, 1, [])

  @doc "The labels control may reach from `instr` other than by falling through."
  @spec targets(instr()) :: [label()]
  def targets(instr), do: field(instr, 2, [])

  @doc """
  Whether the next instruction can run after `instr`. An instruction that
  is not `known?/1` is taken to fall through, as the emitter always did.
  """
  @spec falls_through?(instr()) :: boolean()
  def falls_through?(instr), do: field(instr, 3, :next) == :next

  @doc """
  Whether `instr` leaves the function: a `return` or a tail call. The
  instruction laid out before a label is often one of these, and the
  code before it belongs to another path.
  """
  @spec exits?(instr()) :: boolean()
  def exits?(instr), do: field(instr, 3, :next) == :exit

  @doc "Whether `instr` is a call that returns here, leaving its result in `x0`."
  @spec call?(instr()) :: boolean()
  def call?({op, _, _}) when op in [:call, :call_ext], do: true
  def call?({:call_fun, _}), do: true
  def call?({:call_fun2, _, _, _}), do: true
  def call?({:apply, _}), do: true
  def call?(_instr), do: false

  @tail_call_ops [:call_only, :call_ext_only, :call_last, :call_ext_last, :apply_last]
  @tail_call_names Enum.map(@tail_call_ops, &Atom.to_string/1)

  @doc "Whether `instr` is a tail call: a call whose callee returns for this function."
  @spec tail_call?(instr()) :: boolean()
  def tail_call?(instr) when is_tuple(instr) and tuple_size(instr) > 0,
    do: tail_call_op?(elem(instr, 0)) and known?(instr)

  def tail_call?(_instr), do: false

  @doc """
  Whether `instr` is a tail call to an `:erlang` function that raises
  rather than returns (`error/1`, `exit/1`, `throw/1`, ...): no value
  leaves the function through it.
  """
  @spec raising_tail_call?(instr()) :: boolean()
  def raising_tail_call?({:call_ext_only, _arity, {:extfunc, mod, name, arity}}),
    do: Argus.Raises.counted?(:instr, {mod, name, arity})

  def raising_tail_call?({:call_ext_last, _arity, {:extfunc, mod, name, arity}, _dealloc}),
    do: Argus.Raises.counted?(:instr, {mod, name, arity})

  def raising_tail_call?(_instr), do: false

  @doc """
  Whether an instruction named `op` (an atom, or the string an
  `instruction` fact's `op` column holds) is a tail call — what a reader
  holding only the name, like `Argus.Cfg`, asks.
  """
  @spec tail_call_op?(atom() | String.t()) :: boolean()
  def tail_call_op?(op) when is_atom(op), do: op in @tail_call_ops
  def tail_call_op?(op) when is_binary(op), do: op in @tail_call_names

  @doc "Whether `instr` writes `reg` (a plain or typed register)."
  @spec defines?(instr(), term()) :: boolean()
  def defines?(instr, reg), do: register(reg) in defs(instr)

  @doc """
  Whether the value `reg` held before `instr` is gone after it: `instr`
  writes it; `instr` is a call and `reg` an `x` register (a call destroys
  them all); `instr` renumbers or drops the stack frame (`trim`,
  `deallocate`) and `reg` is a `y` register, whose slot now means
  another or none; or `instr` is not `known?/1` — an instruction this
  module cannot read might write anything.
  """
  @spec clobbers?(instr(), term()) :: boolean()
  def clobbers?(instr, reg) do
    reg = register(reg)

    case semantics(instr) do
      :unknown ->
        true

      {defs, _uses, _targets, _flow} ->
        reg in defs or (call?(instr) and match?({:x, _}, reg)) or
          (frame_change?(instr) and match?({:y, _}, reg))
    end
  end

  defp frame_change?({:trim, _, _}), do: true
  defp frame_change?({:deallocate, _}), do: true
  defp frame_change?(_instr), do: false

  @doc """
  The operand `instr` copied into `reg`, when `instr` is a copy: the
  source of a `move`/`fmove`, the other register of a `swap`, the
  register a `trim` renumbered into it. `nil` for anything else,
  including a copy that did not write `reg`. The empty list, which BEAM
  assembly spells `nil`, is `{:literal, []}` here, so `nil` means only
  "not a copy".
  """
  @spec copy_source(instr(), term()) :: term() | nil
  def copy_source(instr, reg), do: do_copy_source(instr, register(reg))

  defp do_copy_source({op, src, dst}, reg) when op in [:move, :fmove] do
    cond do
      register(dst) != reg -> nil
      src == nil -> {:literal, []}
      true -> register(src)
    end
  end

  defp do_copy_source({:swap, a, b}, reg) do
    cond do
      register(a) == reg -> register(b)
      register(b) == reg -> register(a)
      true -> nil
    end
  end

  defp do_copy_source({:trim, n, remaining}, {:y, k}) when k < remaining, do: {:y, k + n}
  defp do_copy_source(_instr, _reg), do: nil

  @doc """
  The registers holding a value after `instr`, given the ones holding it
  before: a register `instr` writes stops holding it unless `instr` copied
  it there from one that did (a `move`, `swap` or `trim`), and a call
  destroys every `x` register. What a forward walk that follows a value
  through the registers applies at each instruction it does not handle
  itself.
  """
  @spec carry(instr(), Enumerable.t()) :: [reg()]
  def carry(instr, holding) do
    holding = Enum.map(holding, &register/1)
    copied = for dst <- defs(instr), copy_source(instr, dst) in holding, do: dst
    kept = Enum.reject(holding, &clobbers?(instr, &1))
    Enum.uniq(kept ++ copied)
  end

  @doc "Whether this module can read `instr`."
  @spec known?(instr()) :: boolean()
  def known?(instr), do: semantics(instr) != :unknown

  @doc "A register operand without its type annotation."
  @spec register(term()) :: term()
  def register({:tr, reg, _type}), do: reg
  def register(other), do: other

  @doc """
  The `x` or `y` register `operand` names, its type annotation stripped,
  or nil for any other operand: a literal, a float register, a label.
  """
  @spec slot(term()) :: {:x | :y, non_neg_integer()} | nil
  def slot({:tr, reg, _type}), do: slot(reg)
  def slot({kind, _n} = reg) when kind in [:x, :y], do: reg
  def slot(_operand), do: nil

  @doc """
  `slot/1` spelled as the facts spell a register (`"y3"`), or nil.
  """
  @spec spell_slot(term()) :: String.t() | nil
  def spell_slot(operand) do
    case slot(operand) do
      {kind, n} -> "#{kind}#{n}"
      nil -> nil
    end
  end

  @doc "Each label of the function's `instrs` and the index it sits at."
  @spec labels([tuple()]) :: %{pos_integer() => non_neg_integer()}
  def labels(instrs) do
    for {{:label, l}, idx} <- Enum.with_index(instrs), into: %{}, do: {l, idx}
  end

  # --- the table --------------------------------------------------------

  defp field(instr, n, unknown) do
    case semantics(instr) do
      :unknown -> unknown
      sem -> elem(sem, n)
    end
  end

  @spec semantics(instr()) :: sem() | :unknown

  # The two instructions the table does not read by position
  # (`Argus.Relations.Semantics`): a trim's reads and writes are computed
  # from its counts, a bs_match's from its commands.
  @by_rule [:trim, :bs_match]

  defp semantics({:trim, n, remaining}) when is_integer(n) and is_integer(remaining) do
    kept = 0..(remaining - 1)//1
    {Enum.map(kept, &{:y, &1}), Enum.map(kept, &{:y, &1 + n}), [], :next}
  end

  defp semantics({:bs_match, fail, ctx, {:commands, commands}}) when is_list(commands) do
    case bs_commands(commands, [], []) do
      {defs, uses} -> {defs, regs([ctx]) ++ uses, fail(fail), :next}
      :unknown -> :unknown
    end
  end

  # Every other form, one clause for each shape its instructions are
  # printed in: the laid-out shapes of a test, a BIF and a GC BIF
  # (`Argus.Transcript.Layout.shapes/0`), and for the rest the opcode
  # with its operands where the tuple has them. A named form (the raise
  # BIF, a test that writes) comes before its opcode's own.
  forms = MapSet.new(table["sem_form"], fn [form] -> form end)
  rows = fn relation, form -> for [^form | rest] <- Map.get(table, relation, []), do: rest end

  named =
    for [op, name, form] <- table["sem_named"],
        do: {String.to_atom(op), String.to_atom(name), form}

  positional =
    for [form, size] <- table["sem_width"],
        op = String.to_atom(form),
        op not in @by_rule,
        do: %{op: op, size: size, when: [], at: for(i <- 0..(size - 1)//1, do: {i, {:elem, i}})}

  shaped =
    for shape <- Argus.Transcript.Layout.shapes(),
        {conditions, form} <-
          if(Keyword.has_key?(shape.when, :name),
            do: [{shape.when, Atom.to_string(shape.op)}],
            else:
              for(
                {op, name, form} <- named,
                op == shape.op,
                do: {[name: name] ++ shape.when, form}
              ) ++
                [{shape.when, Atom.to_string(shape.op)}]
          ),
        do: {%{shape | when: conditions}, form}

  var = fn i -> Macro.var(:"e#{i}", __MODULE__) end

  # The items at a position as a list, and its registers under a mode.
  items = fn
    {:elem, i} -> quote(do: items(unquote(var.(i))))
    {:items, i} -> var.(i)
    {:one, i} -> [var.(i)]
    {:cons, i, j} -> quote(do: [unquote(var.(i)) | unquote(var.(j))])
  end

  pick = fn
    "all", list -> list
    "even", list -> quote(do: evens(unquote(list)))
    "odd", list -> quote(do: odds(unquote(list)))
    "last", list -> quote(do: Enum.take(unquote(list), -1))
    "notlast", list -> quote(do: Enum.drop(unquote(list), -1))
  end

  concat = fn
    [] -> []
    [first | rest] -> Enum.reduce(rest, first, &quote(do: unquote(&2) ++ unquote(&1)))
  end

  at = fn shape, relation, form ->
    for [pos, mode] <- Enum.sort_by(rows.(relation, form), &hd/1),
        source = List.keyfind(shape.at, pos, 0),
        source != nil,
        do: {elem(source, 1), mode}
  end

  for {shape, form} <- shaped ++ Enum.map(positional, &{&1, Atom.to_string(&1.op)}),
      MapSet.member?(forms, form) do
    registers = fn relation ->
      for {source, mode} <- at.(shape, relation, form) do
        case {source, mode} do
          {{:elem, i}, "all"} -> quote(do: operand_regs(unquote(var.(i))))
          _ -> quote(do: regs(unquote(pick.(mode, items.(source)))))
        end
      end
    end

    counts =
      for [pos, extra] <- rows.("sem_args", form),
          {_pos, {:elem, i}} = List.keyfind(shape.at, pos, 0),
          do: {i, extra}

    xs = fn relation -> for [n] <- rows.(relation, form), do: {:x, n} end

    defs = concat.(registers.("sem_def") ++ [Macro.escape(xs.("sem_def_x"))])

    uses =
      concat.(
        for({i, extra} <- counts, do: quote(do: args(unquote(var.(i)) + unquote(extra)))) ++
          registers.("sem_use") ++ [Macro.escape(xs.("sem_use_x"))]
      )

    branches = at.(shape, "sem_target", form)

    labels =
      for {source, mode} <- branches do
        case {source, mode} do
          {{:elem, i}, "all"} -> quote(do: fail(unquote(var.(i))))
          _ -> quote(do: arm_labels(unquote(pick.(mode, items.(source)))))
        end
      end

    targets =
      if match?([{_source, "all"}], branches) or branches == [],
        do: concat.(labels),
        else: quote(do: Enum.uniq(unquote(concat.(labels))))

    flow =
      case rows.("sem_flow", form) do
        [["exit"]] -> :exit
        [["stop"]] -> :stop
        [] -> :next
      end

    body = quote(do: {unquote(defs), unquote(uses), unquote(targets), unquote(flow)})

    # An operand the body does not read is matched and not bound.
    {_body, used} =
      Macro.prewalk(body, MapSet.new(), fn
        {name, _meta, __MODULE__} = node, used when is_atom(name) ->
          {node, MapSet.put(used, name)}

        node, used ->
          {node, used}
      end)

    conditions = shape.when

    guards =
      for(
        {kind, i} <- conditions,
        kind in [:list, :tagged],
        do: quote(do: is_list(unquote(var.(i))))
      ) ++
        for({:not_list, i} <- conditions, do: quote(do: not is_list(unquote(var.(i))))) ++
        for({i, _extra} <- counts, do: quote(do: is_integer(unquote(var.(i)))))

    guarded =
      MapSet.new(
        for({kind, i} <- conditions, kind != :name, do: :"e#{i}") ++
          for({i, _} <- counts, do: :"e#{i}")
      )

    elements =
      for i <- 0..(shape.size - 1)//1 do
        bound =
          if MapSet.member?(used, :"e#{i}") or MapSet.member?(guarded, :"e#{i}"),
            do: var.(i),
            else: Macro.var(:"_e#{i}", __MODULE__)

        cond do
          i == 0 and Keyword.has_key?(conditions, :name) -> Keyword.fetch!(conditions, :name)
          Keyword.get(conditions, :tagged) == i -> {:list, bound}
          true -> bound
        end
      end

    pattern = if shape.size == 0, do: shape.op, else: {:{}, [], [shape.op | elements]}
    guard = Enum.reduce(guards, true, &quote(do: unquote(&2) and unquote(&1)))

    defp semantics(unquote(pattern)) when unquote(guard), do: unquote(body)
  end

  defp semantics(_instr), do: :unknown

  defp bs_commands([], defs, uses), do: {Enum.reverse(defs), Enum.reverse(uses)}

  defp bs_commands([command | rest], defs, uses)
       when is_tuple(command) and tuple_size(command) > 1 do
    fields = Tuple.to_list(command)

    case hd(fields) do
      tag when tag in @bs_extractors ->
        {operands, [dst]} = fields |> tl() |> Enum.split(-1)
        bs_commands(rest, regs([dst]) ++ defs, Enum.reverse(regs(operands)) ++ uses)

      tag when tag in @bs_checks ->
        bs_commands(rest, defs, Enum.reverse(regs(tl(fields))) ++ uses)

      _unknown ->
        :unknown
    end
  end

  defp bs_commands(_commands, _defs, _uses), do: :unknown

  # --- operands ---------------------------------------------------------

  defp args(n), do: Enum.map(0..(n - 1)//1, &{:x, &1})

  # The items of an operand: a list operand's, or the operand itself.
  defp items({:list, items}) when is_list(items), do: items
  defp items(operand), do: [operand]

  defp evens([even, _odd | rest]), do: [even | evens(rest)]
  defp evens(rest), do: rest

  defp odds([_even, odd | rest]), do: [odd | odds(rest)]
  defp odds(_rest), do: []

  defp operand_regs({:list, items}) when is_list(items), do: regs(items)
  defp operand_regs(operand), do: regs([operand])

  # The register operands among `operands`, typed ones unwrapped. A
  # literal is never looked into: a `{:literal, [x: 0]}` holds data.
  defp regs(operands) do
    for operand <- operands, reg = register(operand), register?(reg), do: reg
  end

  defp register?({kind, n}) when kind in [:x, :y, :fr] and is_integer(n), do: true
  defp register?(_operand), do: false

  defp fail({:f, label}) when is_integer(label) and label > 0, do: [label]
  defp fail(_no_label), do: []

  defp arm_labels(operands),
    do: for({:f, label} <- operands, is_integer(label), label > 0, do: label)
end
