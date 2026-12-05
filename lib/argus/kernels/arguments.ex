defmodule Argus.Kernels.Arguments do
  @moduledoc false

  # The arguments kernel: what each call of a function is handed, as rows
  # of the argument relations (`Argus.Schema.Arguments`).
  #
  # For every local and remote call, and every `apply`, each argument is
  # asked the questions `Argus.Extractor.Resolve` answers from the writes
  # that reach it (`Argus.Kernels.Reaching`): whether it is one term on
  # every path, the function's own parameter, the result of one earlier
  # call, a list of a known number of cells. The answers are written as
  # they are, and a term with the tuples and lists it is made of. Nothing
  # here knows which call matters or what an argument means to it: that is
  # said by rules, which join these rows with tables of calls
  # (`Argus.Rules.Clientlib.ApiTables`).
  #
  # A term is named by its spelling (`Argus.Extractor.Terms.spell/1`, cut
  # short with a digest of the whole term past a width), so one term has
  # one name in every function and every module, and a row that mentions
  # it joins with the rows that take it apart. A binary has no parts and
  # is its whole spelling, as an atom and a number are: the text every
  # other fact column holds for it.
  #
  # An argument that is neither a parameter nor an atom, a number or a
  # binary is also asked what names it (`Argus.Extractor.Identity`): the
  # map key it was read from, the element of a parameter it is, and what
  # the first two elements of the tuple it is are.
  #
  # That walk reads one table, and its rows are the one place a row here
  # rests on what a call means: a value matched out of a row a read found
  # is named by what the read was asked for, and which calls are such
  # reads is `row_read_api` (`Argus.Rules.Clientlib.RowReads`, `tables/0`).
  # `arg_row_key` is that verdict, and so is a row of `arg_field`,
  # `arg_element` or `arg_tuple` whose answer passes through such a read.
  #
  # A part of a tuple or list that no path agrees on is an element of
  # kind `unknown`. `Resolve` spells that part as the atom `:dynamic`, so
  # a literal `:dynamic` inside a structure reads as unknown too, as it
  # does to every host walk.

  @behaviour Argus.Kernel

  alias Argus.Extractor.Helpers
  alias Argus.Extractor.Identity
  alias Argus.Extractor.Resolve
  alias Argus.Extractor.Runtime
  alias Argus.Extractor.Terms
  alias Argus.Instr.Reaching
  alias Argus.InstrId
  alias Argus.Transcript

  import Argus.Extractor.Facts, only: [is_int64: 1]

  @typedoc "A term as a row names it: its kind, and its spelling or name."
  @type ref :: {kind :: String.t(), value :: String.t()}

  # A name longer than this is its first characters and a digest.
  @name_width 96

  # The elements of a tuple argument that are asked what names them: a
  # record's table and key, a stored object's key.
  @tuple_elements [0, 1]

  # Where the walk keeps the names of the terms it has taken apart, among
  # the rows it gathers: no relation's name.
  @seen :"terms taken apart"

  @impl Argus.Kernel
  def grain, do: :function

  @impl Argus.Kernel
  def relations, do: Argus.Rules.Layer2

  @impl Argus.Kernel
  def requires, do: [Argus.Kernels.Reaching]

  # Read through `Argus.Extractor.Identity`, whose clauses are generated
  # from the table's facts when argus is compiled.
  @impl Argus.Kernel
  def tables, do: [:row_read_api]

  @doc "The argument rows of a function's calls."
  @impl Argus.Kernel
  @spec run(Transcript.Function.t(), map(), Argus.Kernel.rows()) :: Argus.Kernel.rows()
  def run(%Transcript.Function{} = function, _required \\ %{}, _tables \\ %{}) do
    rows(function.module, Transcript.Function.to_disassembled(function))
  end

  @doc """
  The argument rows of a function as `:beam_disasm` prints it, which is
  how the pipeline holds one.
  """
  @spec rows(module(), Transcript.Function.disassembled()) :: Argus.Kernel.rows()
  def rows(module, {:function, name, arity, _entry, instrs}) do
    func = InstrId.func_id(module, name, arity)

    instrs
    |> Enum.with_index()
    |> Enum.reduce(%{}, fn {instr, idx}, rows ->
      case site(instr) do
        {:call, mod, count} ->
          rows
          |> runtime(mod)
          |> arguments(instrs, idx, InstrId.mint(func, idx), count)

        {:apply, count} ->
          id = InstrId.mint(func, idx)

          rows
          |> add(:apply_site, {id, func, count})
          |> arguments(instrs, idx, id, count + 2)

        :none ->
          rows
      end
    end)
    |> Map.delete(@seen)
    |> Map.new(fn {relation, rows} -> {relation, rows |> Enum.uniq() |> Enum.sort()} end)
  end

  @doc """
  The rows that say the argument at `pos` of the call `id` is `value`:
  what `rows/2` writes for an argument that is one term on every path,
  with the rows that take the term apart. For a reader that knows a
  term the function's own code does not spell
  (`Argus.Extractor.Handed`).
  """
  @spec term_rows(String.t(), non_neg_integer(), term()) :: Argus.Kernel.rows()
  def term_rows(id, pos, value) do
    {{kind, name}, rows} = term(value, %{})

    rows =
      if kind == "atom", do: add(rows, :atom_name, {name, Atom.to_string(value)}), else: rows

    rows = add(rows, :arg_term, {id, pos, kind, name})

    # A list's cells are its elements, but for one consed onto a tail
    # nothing read (its last element the placeholder).
    rows =
      if is_list(value) and Terms.proper_list?(value) and List.last(value) != :dynamic,
        do: add(rows, :arg_cells, {id, pos, length(value)}),
        else: rows

    rows
    |> Map.delete(@seen)
    |> Map.new(fn {relation, rows} -> {relation, rows |> Enum.uniq() |> Enum.sort()} end)
  end

  @doc "Whether a function with these instructions can have any row: whether it calls anything."
  @spec candidate_instructions?([Argus.Instr.instr()]) :: boolean()
  def candidate_instructions?(instructions), do: Enum.any?(instructions, &(site(&1) != :none))

  # A call with the number of argument registers it reads: an apply
  # reads two more, the module and the function.
  defp site({:apply, count}), do: {:apply, count}
  defp site({:apply_last, count, _dealloc}), do: {:apply, count}

  defp site(instr) do
    with :none <- Helpers.match_remote_call(instr),
         :none <- Helpers.match_local_call(instr) do
      :none
    else
      {:ok, mod, _name, arity} -> {:call, mod, arity}
    end
  end

  # A called module that is the runtime's and not the program's.
  defp runtime(rows, mod) do
    if Runtime.module?(mod), do: add(rows, :runtime_module, {inspect(mod)}), else: rows
  end

  defp arguments(rows, _instrs, _idx, _id, 0), do: rows

  defp arguments(rows, instrs, idx, id, count) do
    Enum.reduce(0..(count - 1), rows, fn pos, rows ->
      argument(rows, instrs, idx, id, pos, {:x, pos})
    end)
  end

  # Which of a term, a parameter and a call's result an argument is,
  # when it is any: a term rules out the others, since every writer
  # would have to be both. Its cells are asked only where they can be
  # known: of a list, and of an argument that is none of the three (two
  # paths that build lists of one length). A parameter and a call's
  # result are no cells the function conses.
  defp argument(rows, instrs, idx, id, pos, register) do
    case Reaching.sources(instrs, idx, register) do
      # The common argument, answered without a walk: the parameter
      # itself, still where the caller put it.
      [{:param, param}] -> add(rows, :arg_param, {id, pos, param})
      _other -> walked(rows, instrs, idx, id, pos, register)
    end
  end

  defp walked(rows, instrs, idx, id, pos, register) do
    case Resolve.resolve_with_call_fields(instrs, idx, register) do
      {:ok, value} ->
        {{kind, name}, rows} = term(value, rows)

        rows =
          if kind == "atom", do: add(rows, :atom_name, {name, Atom.to_string(value)}), else: rows

        rows = add(rows, :arg_term, {id, pos, kind, name})
        rows = if is_list(value), do: cells(rows, instrs, idx, id, pos, register), else: rows
        if spelled?(value), do: rows, else: named(rows, instrs, idx, id, pos, register)

      :dynamic ->
        case Resolve.arg_position(instrs, idx, register) do
          {:ok, param} ->
            add(rows, :arg_param, {id, pos, param})

          :no ->
            rows
            |> result(instrs, idx, id, pos, register)
            |> named(instrs, idx, id, pos, register)
        end
    end
  end

  # A term whose spelling is its name everywhere a value is named.
  defp spelled?(value), do: is_atom(value) or is_binary(value) or is_integer(value)

  # What names an argument that is no parameter and no spelled term: a
  # map key, an element of a parameter, or the literal key a read was
  # asked for, when the argument is the key matched out of the row the
  # read found. And what the first elements of the tuple it is are
  # named, when it is a tuple the function builds, updates or was
  # handed.
  defp named(rows, instrs, idx, id, pos, register) do
    rows =
      case Identity.key_identity(instrs, idx, register) do
        {"field", key} ->
          add(rows, :arg_field, {id, pos, key})

        {"element " <> index, param} ->
          add(rows, :arg_element, {id, pos, String.to_integer(param), String.to_integer(index)})

        {"literal", value} ->
          add(rows, :arg_row_key, {id, pos, value})

        _other ->
          rows
      end

    Enum.reduce(@tuple_elements, rows, fn index, rows ->
      case Identity.tuple_element_identity(instrs, idx, register, index, nil) do
        {"dynamic", _} -> rows
        identity -> add(rows, :arg_tuple, {id, pos, index, Identity.value(identity)})
      end
    end)
  end

  defp result(rows, instrs, idx, id, pos, register) do
    case Resolve.call_result_origin(instrs, idx, register) do
      {:ok, _mfa, at} ->
        {:ok, func} = InstrId.func_id_of(id)
        add(rows, :arg_result, {id, pos, InstrId.mint(func, at)})

      :no ->
        cells(rows, instrs, idx, id, pos, register)
    end
  end

  defp cells(rows, instrs, idx, id, pos, register) do
    case Resolve.list_length(instrs, idx, register) do
      nil -> rows
      count -> add(rows, :arg_cells, {id, pos, count})
    end
  end

  # A term as a row names it, with the rows that take it apart added
  # once: a term met again is named and not walked.
  @spec term(term(), map()) :: {ref(), map()}
  defp term(:dynamic, rows), do: {{"unknown", ""}, rows}
  defp term(atom, rows) when is_atom(atom), do: {{"atom", inspect(atom)}, rows}

  defp term(n, rows) when is_int64(n) do
    text = Integer.to_string(n)
    {{"int", text}, add(rows, :integer_text, {text, n})}
  end

  defp term(n, rows) when is_integer(n), do: {{"bigint", Integer.to_string(n)}, rows}
  defp term(float, rows) when is_float(float), do: {{"float", Terms.spell(float)}, rows}
  defp term(binary, rows) when is_binary(binary), do: {{"binary", Terms.spell(binary)}, rows}
  defp term([], rows), do: composite("list", [], rows, &list/3)

  defp term([_ | _] = list, rows) do
    if Terms.proper_list?(list),
      do: composite("list", list, rows, &list/3),
      else: composite("improper", list, rows, &improper/3)
  end

  # How `Resolve` names an element of a call's result: no tuple of the
  # code's own.
  defp term({:call_field, callee, index}, rows) when is_binary(callee) and is_integer(index),
    do: {{"call_field", callee <> "#" <> Integer.to_string(index)}, rows}

  defp term(tuple, rows) when is_tuple(tuple), do: composite("tuple", tuple, rows, &tuple/3)
  defp term(map, rows) when is_map(map), do: {{"map", name(map)}, rows}

  defp term(fun, rows) when is_function(fun) do
    name = name(fun)

    rows =
      case Function.info(fun, :type) do
        {:type, :external} ->
          {:module, mod} = Function.info(fun, :module)
          {:name, function} = Function.info(fun, :name)
          {:arity, arity} = Function.info(fun, :arity)
          add(rows, :term_fun, {name, inspect(mod), InstrId.name(function), arity})

        _local ->
          rows
      end

    {{"fun", name}, rows}
  end

  defp term(other, rows), do: {{"other", name(other)}, rows}

  defp composite(kind, value, rows, walk) do
    name = name(value)
    seen = Map.get(rows, @seen, MapSet.new())

    if MapSet.member?(seen, name) do
      {{kind, name}, rows}
    else
      {{kind, name}, walk.(value, name, Map.put(rows, @seen, MapSet.put(seen, name)))}
    end
  end

  # `Resolve` reads a list consed onto a tail it cannot read
  # (`[x | rest]`) as the list with one more, unknown, element. So a
  # list whose last element is unknown may be any length from one less
  # up, and has no size here; its elements before the last are its own.
  defp list(list, name, rows) do
    rows =
      if List.last(list) == :dynamic, do: rows, else: add(rows, :term_size, {name, length(list)})

    elements(rows, name, list)
  end

  defp tuple(tuple, name, rows) do
    rows |> add(:term_size, {name, tuple_size(tuple)}) |> elements(name, Tuple.to_list(tuple))
  end

  defp improper(list, name, rows) do
    {heads, tail} = split(list, [])
    {{kind, value}, rows} = term(tail, rows)
    rows |> add(:term_tail, {name, kind, value}) |> elements(name, heads)
  end

  defp split([head | tail], heads), do: split(tail, [head | heads])
  defp split(tail, heads), do: {Enum.reverse(heads), tail}

  defp elements(rows, name, elements) do
    elements
    |> Enum.with_index()
    |> Enum.reduce(rows, fn {element, index}, rows ->
      {{kind, value}, rows} = term(element, rows)
      add(rows, :term_element, {name, index, kind, value})
    end)
  end

  defp name(value) do
    spelled = Terms.spell(value)

    if String.length(spelled) > @name_width do
      digest =
        :sha256
        |> :crypto.hash(:erlang.term_to_binary(value, [:deterministic]))
        |> binary_part(0, 12)
        |> Base.encode16(case: :lower)

      String.slice(spelled, 0, @name_width - 26) <> " #" <> digest
    else
      spelled
    end
  end

  defp add(rows, relation, row), do: Map.update(rows, relation, [row], &[row | &1])
end
