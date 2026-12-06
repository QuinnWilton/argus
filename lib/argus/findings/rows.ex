defmodule Argus.Findings.Rows do
  @moduledoc false

  # An output relation's rows as findings see them: which rows are one
  # finding, and where a column sits.
  #
  # A relation with witness columns yields one row per witnessing site;
  # its `:key` (`t:Argus.Analysis.row_key/0`) names the columns that make
  # a row one finding, and `dedupe/2` keeps one row per key. Every
  # consumer that turns rows into findings goes through it — `run/2`,
  # `Argus.Findings.build/2`, and embedders that count rows themselves —
  # so a finding count is the same whoever counts.
  #
  # `Argus.Findings.dedupe_rows/2` delegates to `dedupe/2`.

  alias Argus.Analysis
  alias Argus.Findings.Names
  alias Argus.Findings.Scope
  alias Argus.InstrId

  @doc """
  Deduplicates a relation's rows down to one per logical finding.

  Relations with witness columns yield one row per witnessing site; rows
  that agree on the relation's declared `:key` fields describe the same
  finding. Keeps the lexicographically least row of each group — a
  deterministic representative, so finding counts and anchors never
  depend on an engine's row order or on how many sites witness the same
  defect. Relations without a `:key` pass through unchanged.

  A key chosen by the value of a discriminating column
  (`{column, %{value => key, default: key}}`) lets each kind of row in a
  merged relation say what identifies it. A kind the map does not name,
  with no `:default`, keeps every column: one finding per row, never two
  rows folded into one on a guess.

  A relation that declares `earliest: column` keeps, of each group, the
  row whose `column` is the earliest instruction in its function instead
  (a row whose column is empty or not an instruction ID comes last, the
  least row breaking ties). "The call that starts the path" is the first
  such call, and an instruction's ID says nothing of its position: the
  index is looked up in the table of the build in scope
  (`Argus.Findings.Scope`).

      iex> relation = %{
      ...>   name: :r,
      ...>   doc: "",
      ...>   key: [:mod],
      ...>   fields: [{:mod, :symbol, ""}, {:site, :symbol, ""}]
      ...> }
      iex> Argus.Findings.Rows.dedupe(relation, [["B", "2"], ["A", "9"], ["A", "1"]])
      [["A", "1"], ["B", "2"]]
  """
  @spec dedupe(Analysis.output_relation(), [Analysis.row()]) :: [Analysis.row()]
  def dedupe(%{key: key} = relation, rows) when is_list(key) or is_tuple(key) do
    rows
    |> Enum.group_by(row_key(relation))
    |> Enum.map(fn {_key, group} -> representative(relation, group) end)
    |> sort()
  end

  def dedupe(_relation, rows), do: rows

  # What makes two rows one finding: the values of the key columns, or,
  # for a key chosen by a column's value, that value and the columns it
  # chooses (every column for a value the key does not name).
  defp row_key(%{key: key_fields} = relation) when is_list(key_fields) do
    positions = positions(relation, key_fields)
    &values_at(&1, positions)
  end

  defp row_key(%{key: {column, keys}, fields: fields} = relation) when is_map(keys) do
    discriminator = position(relation, column)

    default =
      case Map.fetch(keys, :default) do
        {:ok, key_fields} -> positions(relation, key_fields)
        :error -> Enum.to_list(0..(length(fields) - 1)//1)
      end

    by_value =
      for {value, key_fields} <- keys,
          value != :default,
          into: %{},
          do: {value, positions(relation, key_fields)}

    fn row ->
      value = Enum.at(row, discriminator)
      {value, values_at(row, Map.get(by_value, value, default))}
    end
  end

  defp positions(relation, columns), do: Enum.map(columns, &position(relation, &1))
  defp values_at(row, positions), do: Enum.map(positions, &Enum.at(row, &1))

  defp representative(%{earliest: column} = relation, group) do
    at = position(relation, column)
    Enum.min_by(group, fn row -> {instr_rank(Enum.at(row, at)), spelled(row)} end)
  end

  defp representative(_relation, group), do: Enum.min_by(group, &spelled/1)

  @doc """
  Rows in the order findings are built in: by their columns as text. A
  column that holds a value orders as the text it stood for before it
  was one (`{:nowhere}` as `""`), and a number as its digits, so a
  row's place does not move with the type of its columns: the row kept
  of the rows one key folds together is the one it always was.

      iex> Argus.Findings.Rows.sort([["M", {:at, "M:f/1#2"}], ["M", {:nowhere}], ["A", "x"]])
      [["A", "x"], ["M", {:nowhere}], ["M", {:at, "M:f/1#2"}]]

      iex> Argus.Findings.Rows.sort([["M", 9], ["M", 10]])
      [["M", 10], ["M", 9]]
  """
  @spec sort([[term()]]) :: [[term()]]
  def sort(rows) when is_list(rows), do: Enum.sort_by(rows, &spelled/1)

  defp spelled(row), do: Enum.map(row, &text/1)

  defp instr_rank({:at, id}), do: instr_rank(id)

  defp instr_rank(id) when is_binary(id) do
    case Scope.fetch(id) do
      {:ok, %InstrId{idx: idx}} -> {0, idx}
      :error -> {1, 0}
    end
  end

  defp instr_rank(none) when none in [{:nowhere}, {:somewhere}], do: {1, 0}

  @doc """
  The position of `column` among a relation's fields. A column the
  relation does not have is a bug in the analysis module declaring it,
  and raises.
  """
  @spec position(Analysis.output_relation(), atom()) :: non_neg_integer()
  def position(relation, column) do
    Enum.find_index(relation.fields, fn {name, _kind, _doc} -> name == column end) ||
      raise ArgumentError, "column #{inspect(column)} is not in #{inspect(relation.name)}"
  end

  @doc """
  A row as `name=value` pairs, for the generic rendering of a row no
  builder rendered.

      iex> relation = %{name: :r, doc: "", fields: [{:mod, :symbol, ""}, {:count, :number, ""}]}
      iex> Argus.Findings.Rows.raw_columns(relation, ["M", 3])
      "mod=M, count=3"
  """
  @spec raw_columns(Analysis.output_relation(), Analysis.row()) :: String.t()
  def raw_columns(relation, row) do
    relation.fields
    |> Enum.zip(row)
    |> Enum.map_join(", ", fn {{name, _kind, _doc}, value} -> "#{name}=#{text(value)}" end)
  end

  # A column as text, for the generic rendering and for order: text as it
  # is, a number as its digits (which is how rows were ordered while a
  # number was text: the order must not move), a float as its shortest
  # decimal, a `where` as the instruction's ID or the word the column held
  # before it was a value (a `sink` as the kind it was, so the row kept
  # of two with one key is the row kept before), a message as a finding
  # shows it (the constructors only `message` has: a row is handed no
  # type), any other value as its constructor's term.
  defp text(value) when is_binary(value), do: value
  defp text(value) when is_integer(value), do: Integer.to_string(value)
  defp text(value) when is_float(value), do: Float.to_string(value)
  defp text(:nan), do: "NaN"
  defp text(:infinity), do: "inf"
  defp text(:neg_infinity), do: "-inf"
  defp text({:at, id}) when is_binary(id), do: id
  defp text({:nowhere}), do: ""
  defp text({:somewhere}), do: "dynamic"
  defp text({:ends_at, id}) when is_binary(id), do: id
  defp text({:unended}), do: ""
  defp text({:wrapper, func}) when is_binary(func), do: func
  defp text({:function, func}) when is_binary(func), do: func
  defp text({:none}), do: ""
  defp text({:supervised, mod}) when is_binary(mod), do: mod
  defp text({:a_process}), do: "other"
  defp text({:nobody}), do: ""
  defp text({:peer, module}) when is_binary(module), do: module
  defp text({:nodes, list}) when is_binary(list), do: list
  defp text({:unnamed}), do: ""
  defp text({word}) when word in [:conditional, :unconditional], do: Atom.to_string(word)
  defp text({:management, api, operation}), do: api <> "." <> operation
  defp text({:handler, func}) when is_binary(func), do: func
  defp text({:witness, func}) when is_binary(func), do: func
  defp text({:op, name}) when is_binary(name), do: name
  defp text({:sync_call}), do: ""
  defp text({:makes_atom}), do: "atom"
  defp text({:runs_code}), do: "code"
  defp text({:runs_command}), do: "command"
  defp text({:inflates}), do: "decompression"
  defp text({:decodes, safety}) when is_binary(safety), do: "deserialization"

  defp text({shape, _name} = message) when shape in [:atom, :tagged],
    do: Names.message_text(message)

  defp text({shape} = message) when shape in [:pinned, :port_data, :map, :any_tuple],
    do: Names.message_text(message)

  defp text(value) when is_tuple(value), do: Argus.Values.spell(value)
  defp text(other), do: other
end
