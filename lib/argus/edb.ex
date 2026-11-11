defmodule Argus.Edb do
  @moduledoc """
  Writes a transcript as the rows of the primitive facts
  (`Argus.Rules.Edb`): each function, instruction and operand
  restated, and nothing decided.

  Rows are typed (strings and integers, in the relation's column order)
  and keyed by the relation's name as an atom. `encode/1` writes them as
  the lines of the files an engine reads.

  An instruction's ID is positional, `Mod:name/arity#index`
  (`Argus.InstrId`), as every other fact's is. A label operand is the ID
  of the label instruction it names, so no rule joins through a table of
  label numbers; a label's number is still there, as the `label`
  instruction's own operand, for the relations that carry one today.
  """

  alias Argus.InstrId
  alias Argus.Transcript
  alias Argus.Transcript.Function
  alias Argus.Transcript.Layout

  @typedoc "Typed rows by relation: strings and integers, in column order."
  @type rows :: %{optional(atom()) => [[String.t() | integer()]]}

  @relations ~w(function function_start instr instr_index follows line_marker operand_reg
                operand_atom operand_int operand_literal operand_nil operand_label
                operand_count operand_name operand_mfa operand_list operand_other)a

  @min_int64 -0x8000000000000000
  @max_int64 0x7FFFFFFFFFFFFFFF

  @doc "Every relation this module writes, in the order `Argus.Rules.Edb` declares them."
  @spec relations() :: [atom()]
  def relations, do: @relations

  @doc """
  The rows of a module's transcript, or of one of its functions. `only:`
  names the relations wanted (default every one): a relation left out
  has no key in the result, and costs nothing to leave out.
  """
  @spec rows(Transcript.t() | Function.t(), only: [atom()]) :: rows()
  def rows(transcript, opts \\ [])

  def rows(%Transcript{functions: functions}, opts) do
    functions
    |> Enum.reduce(empty(opts), &function/2)
    |> finish()
  end

  def rows(%Function{} = function, opts) do
    function |> function(empty(opts)) |> finish()
  end

  @doc """
  Rows as the lines of the files an engine reads, by relation
  (`Argus.Tsv`).
  """
  @spec encode(rows()) :: %{optional(atom()) => binary()}
  def encode(rows) do
    Map.new(rows, fn {relation, rows} ->
      {relation, rows |> Enum.map(&text/1) |> Argus.Tsv.encode() |> IO.iodata_to_binary()}
    end)
  end

  @doc """
  Writes the primitive facts of the modules at `beams` into `dir`: a
  `.facts` file for every relation (`relations/0`), each module's rows
  in the order of `beams`. What a facts directory holds beside the
  relations programs read, for a person or a tool that wants a module
  as rows (`mix argus.flowlog facts`).
  """
  @spec write([Path.t()], Path.t()) :: :ok | {:error, term()}
  def write(beams, dir) when is_list(beams) and is_binary(dir) do
    with :ok <- File.mkdir_p(dir) do
      devices =
        Map.new(@relations, fn relation ->
          path = Path.join(dir, "#{relation}.facts")

          {relation,
           File.open!(path, [:write, :raw, :binary, {:delayed_write, 1_048_576, 2_000}])}
        end)

      try do
        beams
        |> Task.async_stream(&module/1, ordered: true, timeout: :infinity)
        |> Enum.reduce_while(:ok, fn
          {:ok, {:ok, encoded}}, :ok ->
            Enum.each(encoded, fn {relation, bytes} ->
              :ok = :file.write(devices[relation], bytes)
            end)

            {:cont, :ok}

          {:ok, {:error, _reason} = error}, :ok ->
            {:halt, error}
        end)
      after
        Enum.each(devices, fn {_relation, device} -> File.close(device) end)
      end
    end
  end

  defp module(beam) do
    with {:ok, data} <- Argus.Pipeline.Disassemble.disassemble_path(beam) do
      {:ok, data |> Transcript.new() |> rows() |> encode()}
    end
  end

  defp text(row) do
    Enum.map(row, fn
      value when is_integer(value) -> Integer.to_string(value)
      value when is_binary(value) -> value
    end)
  end

  defp empty(opts) do
    wanted = Keyword.get(opts, :only, @relations)

    case wanted -- @relations do
      [] -> Map.new(wanted, &{&1, []})
      unknown -> raise ArgumentError, "no primitive relation #{inspect(unknown)}"
    end
  end

  # Rows are gathered last first.
  defp finish(acc), do: Map.new(acc, fn {relation, rows} -> {relation, Enum.reverse(rows)} end)

  defp add(acc, relation, row) do
    case acc do
      %{^relation => rows} -> %{acc | relation => [row | rows]}
      _not_wanted -> acc
    end
  end

  defp function(%Function{} = function, acc) do
    func = InstrId.func_id(function.module, function.name, function.arity)
    instructions = function.instructions

    labels =
      for {{:label, label}, index} <- Enum.with_index(instructions),
          into: %{},
          do: {label, InstrId.mint(func, index)}

    acc =
      add(acc, :function, [
        func,
        inspect(function.module),
        InstrId.name(function.name),
        function.arity,
        if(function.exported?, do: 1, else: 0)
      ])

    acc =
      case Map.fetch(labels, function.entry) do
        {:ok, entry} -> add(acc, :function_start, [func, entry])
        :error -> acc
      end

    ctx = %{func: func, labels: labels, lines: function.lines}
    instructions(instructions, 0, ctx, acc)
  end

  defp instructions([], _index, _ctx, acc), do: acc

  defp instructions([instr | rest], index, ctx, acc) do
    id = InstrId.mint(ctx.func, index)

    acc =
      acc
      |> add(:instr, [id, ctx.func, Atom.to_string(Layout.op(instr))])
      |> add(:instr_index, [id, index])

    acc =
      if rest == [], do: acc, else: add(acc, :follows, [id, InstrId.mint(ctx.func, index + 1)])

    instructions(rest, index + 1, ctx, instruction(instr, id, ctx, acc))
  end

  # A line marker holds the rank of its line among its function's own
  # (`Argus.Transcript.Function`), which is no number of the program's:
  # the row is the line. Its other operands are the debugger's.
  defp instruction({:line, rank}, id, ctx, acc), do: marker(rank, id, ctx, acc)

  defp instruction({:debug_line, _kind, rank, _index, _live}, id, ctx, acc),
    do: marker(rank, id, ctx, acc)

  defp instruction(instr, id, ctx, acc) do
    Enum.reduce(Layout.operands(instr), acc, fn {pos, operand}, acc ->
      operand(operand, id, pos, 0, ctx, acc)
    end)
  end

  defp marker(rank, id, ctx, acc) do
    case ctx.lines do
      %{^rank => line} -> add(acc, :line_marker, [id, line])
      _no_location -> acc
    end
  end

  # One operand, by its shape, into the relation of its kind.
  defp operand({kind, n}, id, pos, sub, _ctx, acc)
       when kind in [:x, :y, :fr] and is_integer(n),
       do: add(acc, :operand_reg, [id, pos, sub, Atom.to_string(kind), n])

  defp operand({:tr, {kind, n}, _type}, id, pos, sub, _ctx, acc)
       when kind in [:x, :y, :fr] and is_integer(n),
       do: add(acc, :operand_reg, [id, pos, sub, Atom.to_string(kind), n])

  defp operand({:atom, atom}, id, pos, sub, _ctx, acc) when is_atom(atom),
    do: add(acc, :operand_atom, [id, pos, sub, inspect(atom)])

  defp operand({:integer, n}, id, pos, sub, _ctx, acc)
       when is_integer(n) and n >= @min_int64 and n <= @max_int64,
       do: add(acc, :operand_int, [id, pos, sub, n])

  defp operand({tag, _value} = literal, id, pos, sub, _ctx, acc)
       when tag in [:integer, :float, :literal],
       do: literal(literal, id, pos, sub, acc)

  defp operand({:string, text}, id, pos, sub, _ctx, acc) when is_binary(text),
    do: literal({:literal, text}, id, pos, sub, acc)

  defp operand(nil, id, pos, sub, _ctx, acc), do: add(acc, :operand_nil, [id, pos, sub])

  defp operand({:f, 0}, _id, _pos, _sub, _ctx, acc), do: acc

  defp operand({:f, label} = operand, id, pos, sub, ctx, acc) when is_integer(label) do
    case ctx.labels do
      %{^label => target} -> add(acc, :operand_label, [id, pos, sub, target])
      _another_function -> other(operand, id, pos, sub, acc)
    end
  end

  defp operand(n, id, pos, sub, _ctx, acc) when is_integer(n),
    do: add(acc, :operand_count, [id, pos, sub, n])

  defp operand({:alloc, counts}, id, pos, sub, _ctx, acc) when is_list(counts),
    do: add(acc, :operand_count, [id, pos, sub, words(counts)])

  defp operand({:field_flags, flags}, id, pos, sub, _ctx, acc) when is_integer(flags),
    do: add(acc, :operand_count, [id, pos, sub, flags])

  defp operand({:field_flags, flags}, id, pos, sub, _ctx, acc) when is_list(flags),
    do: literal({:literal, flags}, id, pos, sub, acc)

  defp operand({:extfunc, mod, name, arity}, id, pos, _sub, _ctx, acc)
       when is_atom(mod) and is_atom(name) and is_integer(arity),
       do: mfa(mod, name, arity, id, pos, acc)

  defp operand({mod, name, arity}, id, pos, _sub, _ctx, acc)
       when is_atom(mod) and is_atom(name) and is_integer(arity),
       do: mfa(mod, name, arity, id, pos, acc)

  # The function a `call_fun2` is known to call, as the transcript
  # names it (`Argus.Transcript.Function`).
  defp operand({:function, {mod, name, arity}}, id, pos, _sub, _ctx, acc)
       when is_atom(mod) and is_atom(name) and is_integer(arity),
       do: mfa(mod, name, arity, id, pos, acc)

  defp operand({:list, items}, id, pos, 0, ctx, acc) when is_list(items) do
    acc = add(acc, :operand_list, [id, pos, length(items)])
    items(items, id, pos, 0, ctx, acc)
  end

  defp operand({:commands, commands}, id, pos, 0, ctx, acc) when is_list(commands) do
    acc = add(acc, :operand_list, [id, pos, length(commands)])
    commands(commands, id, pos, 0, ctx, acc)
  end

  defp operand(name, id, pos, sub, _ctx, acc) when is_atom(name),
    do: add(acc, :operand_name, [id, pos, sub, Atom.to_string(name)])

  defp operand(unknown, id, pos, sub, _ctx, acc), do: other(unknown, id, pos, sub, acc)

  defp mfa(mod, name, arity, id, pos, acc),
    do: add(acc, :operand_mfa, [id, pos, inspect(mod), InstrId.name(name), arity])

  defp items([], _id, _pos, _sub, _ctx, acc), do: acc

  defp items([item | rest], id, pos, sub, ctx, acc),
    do: items(rest, id, pos, sub + 1, ctx, operand(item, id, pos, sub, ctx, acc))

  # Command `c` has its name at `sub` 16c and its fields after it.
  defp commands([], _id, _pos, _at, _ctx, acc), do: acc

  defp commands([command | rest], id, pos, at, ctx, acc) when is_tuple(command) do
    [name | fields] = Tuple.to_list(command)
    acc = add(acc, :operand_name, [id, pos, 16 * at, Atom.to_string(name)])
    acc = items(fields, id, pos, 16 * at + 1, ctx, acc)
    commands(rest, id, pos, at + 1, ctx, acc)
  end

  defp commands([command | rest], id, pos, at, ctx, acc),
    do: commands(rest, id, pos, at + 1, ctx, operand(command, id, pos, 16 * at, ctx, acc))

  # The spelling is the work, so it is made only for a caller that wants it.
  defp literal(literal, id, pos, sub, acc) do
    case acc do
      %{operand_literal: _rows} ->
        add(acc, :operand_literal, [id, pos, sub, Argus.Pipeline.Emit.spell_operand(literal)])

      _not_wanted ->
        acc
    end
  end

  defp other(operand, id, pos, sub, acc) do
    case acc do
      %{operand_other: _rows} ->
        text = inspect(operand, limit: 5, printable_limit: 40)
        add(acc, :operand_other, [id, pos, sub, text])

      _not_wanted ->
        acc
    end
  end

  defp words([{:words, n} | _]) when is_integer(n), do: n
  defp words([_ | rest]), do: words(rest)
  defp words(_none), do: 0
end
