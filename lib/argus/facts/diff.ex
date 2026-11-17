defmodule Argus.Facts.Diff do
  @moduledoc """
  Two facts directories compared relation by relation, each relation as a
  set of rows.

  A facts directory holds one `<relation>.facts` file per relation, one
  row a line (`Argus.Tsv`). Row order and repeated rows are not part of a
  relation's meaning (an engine reads a set), so neither is compared. A
  relation one directory has no file for is the empty relation there: a
  directory written without the relations nothing reads still equals one
  that holds them empty.

  This is the gate of a change that moves who writes a relation, or how,
  and must not move a row: `mix argus.facts diff A B`.

  ## Values

  A directory may hold union values (`Argus.Values`): ids in the columns
  declared of a union type, and each constructor's rows in its given
  relation. An id says nothing to a reader and is another number under
  another salt, so a relation with such a column is compared as the
  values it holds, each spelled as text by a *renaming*
  (`Argus.Values.Renaming`): the columns that stand where the value
  stood. A directory holds a type's values when it has a file for one
  of the type's given relations; a directory written before the column
  was a value's has none, and its rows are compared as they are. So the
  gate of a change that makes a column a value's is the same command
  with the renaming that says how the old rows spelled the value: the
  rows are to be equal after it.

  ## A relation written in another shape

  A change that makes two columns one value's leaves the relation a
  column narrower, and a directory says nothing of the shape it was
  written in. So a row that is not as wide as its relation is declared
  is read by the renaming: a column whose type the renaming names stood
  as the text columns the renaming spells it in (as many as it spells
  the other directory's values in), and every other column is one
  column, a value where the directory holds values of its type. A
  function in a relation that lost a column to an `origin` is then its
  ID on both sides. Where the widths do not add up so, the rows are
  compared as they were written, and differ. Either way the relation is
  listed as reshaped, with each side's columns (`reshaped`).

  A cell that is no id (an id is digits alone) in a column of a type
  the directory holds values of is the text it is: the column was text
  when the directory was written, whatever else it holds of the type.

  A value may hold a value of another type in a field. Where the
  directory holds no value of the field's type, the field is the text
  it was written as, as a column of that type is: a directory written
  before the field was a value's is read, and its rows are compared
  with the field as that text.

  The given relations are read for the values and are not compared.
  Which columns hold values is what the schema declares
  (`Argus.Schema.valued/0`), the relations a stage publishes with one
  (`Argus.Staged.columns/1`) and what the `extractors:` named declare of
  their own.
  """

  alias Argus.Values.Renaming

  @typedoc """
  One relation whose rows differ: how many rows each side holds, how many
  only one side holds, and the first of those in row order, unescaped.
  """
  @type difference :: %{
          relation: String.t(),
          rows: {non_neg_integer(), non_neg_integer()},
          only: {non_neg_integer(), non_neg_integer()},
          first: {[[String.t()]], [[String.t()]]}
        }

  @typedoc """
  What `compare/3` found: the relations both directories hold, compared,
  by name; the ones of them that differ; and the relations only one
  directory holds a file for, the first's and the second's, each with
  its rows.
  """
  @type t :: %{
          required(:compared) => [String.t()],
          required(:differing) => [difference()],
          required(:one_sided) =>
            {[{String.t(), non_neg_integer()}], [{String.t(), non_neg_integer()}]},
          optional(:given) => [String.t()],
          optional(:reshaped) => [reshaped()]
        }

  @typedoc """
  A relation whose rows are not as wide in one directory as in the
  other: the widths each side's rows have, and whether the renaming
  said how to read the side that is not as the relation is declared
  (`read: false` is rows compared as they were written).
  """
  @type reshaped :: %{
          relation: String.t(),
          columns: {[pos_integer()], [pos_integer()]},
          read: boolean()
        }

  @shown 5

  @doc """
  Compares the relations of `left` and `right`: every relation both
  hold a file for, or those of them `only:` names. `shown:` is how many
  rows of each side's own a difference carries (default #{@shown}).
  `renaming:` says how values are spelled (`Argus.Values.Renaming`,
  default each as `Argus.Values.spell/1` writes it) and `extractors:`
  names the extractors whose own relations and types the directories
  hold; the result's `given` lists the given relations read for values
  and left out of the comparison.

  A relation only one directory holds a file for is not compared: it is
  named apart, with its rows (`one_sided`). A change that writes new
  relations then reads as that, and not as rows that moved; `lost/1`
  says which of the first directory's are gone with rows in them.

  Returns `{:error, reason}` when a directory cannot be listed, a file
  cannot be read, `only:` names a relation neither directory holds
  (`{:no_such_relation, names}`) or a given relation, which is read for
  its values and never compared (`{:given_relation, names}`), the
  extractors' declarations cannot stand beside the schema's
  (`{:undeclared, why}`), `renaming:` is no renaming
  (`{:not_a_renaming, why}`), or
  a relation's values cannot be spelled (`{:unspelled, relation,
  why}`: an id whose given row the directory does not hold, a renaming
  that answers no text), or a directory's given rows hold one id for two
  values (`{:values_collide, dir, why}`).
  """
  @spec compare(Path.t(), Path.t(),
          only: [String.t()],
          shown: non_neg_integer(),
          renaming: Renaming.t(),
          extractors: [module()]
        ) :: {:ok, t()} | {:error, term()}
  def compare(left, right, opts \\ []) do
    shown = Keyword.get(opts, :shown, @shown)
    only = Keyword.get(opts, :only, [])

    with {:ok, values} <-
           values(Keyword.get(opts, :extractors, []), Keyword.get(opts, :renaming, %{})),
         {:ok, in_left} <- relations(left),
         {:ok, in_right} <- relations(right),
         given = Enum.filter(values.given, &(&1 in in_left or &1 in in_right)),
         :ok <- none_given(only, given),
         {in_left, in_right} = {in_left -- given, in_right -- given},
         {:ok, held} <- held(left, right, values),
         {:ok, names} <- selected(in_left, in_right, only),
         {both, only_left} = Enum.split_with(names -- (in_right -- in_left), &(&1 in in_right)),
         only_right = Enum.filter(names, &(&1 not in in_left)),
         {:ok, left_rows} <- counted(left, only_left),
         {:ok, right_rows} <- counted(right, only_right) do
      both
      |> Task.async_stream(&relation(&1, left, right, shown, {values, held}),
        ordered: true,
        timeout: :infinity,
        max_concurrency: min(System.schedulers_online(), 4)
      )
      |> Enum.reduce_while({:ok, {[], []}}, fn
        {:ok, {:error, _} = error}, _acc ->
          {:halt, error}

        {:ok, {verdict, reshaped}}, {:ok, {differing, reshapes}} ->
          differing = if verdict == :same, do: differing, else: [verdict | differing]
          {:cont, {:ok, {differing, List.wrap(reshaped) ++ reshapes}}}
      end)
      |> case do
        {:ok, {differing, reshaped}} ->
          result = %{
            compared: both,
            differing: Enum.reverse(differing),
            one_sided: {left_rows, right_rows}
          }

          result = if given == [], do: result, else: Map.put(result, :given, Enum.sort(given))

          {:ok,
           if(reshaped == [],
             do: result,
             else: Map.put(result, :reshaped, Enum.reverse(reshaped))
           )}

        {:error, _} = error ->
          error
      end
    end
  end

  @doc """
  The relations with rows that only the first directory holds: what a
  change that must not move a row has lost.
  """
  @spec lost(t()) :: [String.t()]
  def lost(%{one_sided: {left, _right}}), do: for({name, rows} <- left, rows > 0, do: name)

  defp counted(dir, names) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, counted} ->
      case read(dir, name) do
        {:ok, bytes} -> {:cont, {:ok, [{name, MapSet.size(rows(bytes))} | counted]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, counted} -> {:ok, Enum.reverse(counted)}
      error -> error
    end
  end

  @doc """
  The lines a comparison is reported in: a summary, the relations only
  one directory holds, then each differing relation.
  """
  @spec render(t(), Path.t(), Path.t()) :: [String.t()]
  def render(%{compared: compared, differing: differing} = result, left, right) do
    summary =
      case differing do
        [] ->
          "#{length(compared)} relations compared: no row differs"

        differing ->
          "#{length(compared)} relations compared: #{length(differing)} differ " <>
            "(#{Enum.map_join(differing, ", ", & &1.relation)})"
      end

    {only_left, only_right} = Map.get(result, :one_sided, {[], []})

    given =
      case Map.get(result, :given, []) do
        [] -> []
        given -> ["#{length(given)} given relation(s) read for their values, not compared"]
      end

    [summary] ++
      given ++
      render_reshaped(Map.get(result, :reshaped, []), left, right) ++
      render_one_sided(only_left, left) ++
      render_one_sided(only_right, right) ++
      Enum.flat_map(differing, &render_difference(&1, left, right))
  end

  defp render_reshaped(reshaped, left, right) do
    {read, unread} = Enum.split_with(reshaped, & &1.read)

    listed = fn relations ->
      Enum.map_join(relations, ", ", fn %{relation: name, columns: {a, b}} ->
        "#{name} (#{columns(a)}, #{columns(b)})"
      end)
    end

    for {relations, how} <- [
          {read, "read as the renaming spells their values"},
          {unread, "compared as written"}
        ],
        relations != [] do
      "#{length(relations)} relation(s) of another shape in #{left} than in #{right}, #{how}: " <>
        listed.(relations)
    end
  end

  defp columns([]), do: "no row"
  defp columns(widths), do: Enum.map_join(widths, " or ", &Integer.to_string/1) <> " columns"

  defp render_one_sided([], _dir), do: []

  defp render_one_sided(relations, dir) do
    listed = Enum.map_join(relations, ", ", fn {name, rows} -> "#{name} (#{rows} rows)" end)
    ["#{length(relations)} relation(s) only in #{dir}, not compared: #{listed}"]
  end

  defp render_difference(difference, left, right) do
    %{relation: name, rows: {a, b}, only: {only_a, only_b}, first: {first_a, first_b}} =
      difference

    ["#{name}: #{a} rows in #{left}, #{b} in #{right}"] ++
      render_side(only_a, first_a, left) ++ render_side(only_b, first_b, right)
  end

  defp render_side(0, _first, _dir), do: []

  defp render_side(count, first, dir) do
    more = if count > length(first), do: ["    ..."], else: []
    ["  #{count} only in #{dir}:"] ++ Enum.map(first, &("    " <> inspect(&1))) ++ more
  end

  defp relations(dir) do
    case File.ls(dir) do
      {:ok, files} ->
        {:ok, for(file <- files, Path.extname(file) == ".facts", do: Path.rootname(file))}

      {:error, reason} ->
        {:error, {:not_a_facts_directory, dir, reason}}
    end
  end

  # A given relation is held by a directory and is not compared: its
  # rows are what the ids in other relations are read by. Named in
  # `only:`, it is that, and not a relation neither directory holds.
  defp none_given(only, given) do
    case Enum.filter(only, &(&1 in given)) do
      [] -> :ok
      named -> {:error, {:given_relation, Enum.uniq(named)}}
    end
  end

  defp selected(in_left, in_right, []), do: {:ok, Enum.sort(Enum.uniq(in_left ++ in_right))}

  defp selected(in_left, in_right, only) do
    held = MapSet.new(in_left ++ in_right)

    case Enum.reject(only, &MapSet.member?(held, &1)) do
      [] -> {:ok, only |> Enum.uniq() |> Enum.sort()}
      unknown -> {:error, {:no_such_relation, unknown}}
    end
  end

  defp relation(name, left, right, shown, {values, {held_left, held_right}}) do
    with {:ok, a} <- read(left, name),
         {:ok, b} <- read(right, name) do
      case Map.get(values.columns, name) do
        # Equal bytes are equal sets, and most relations of an unchanged
        # tree are equal bytes: only the rest are split into rows.
        nil when a == b ->
          {:same, nil}

        nil ->
          {rows_differ(name, rows(a), rows(b), shown),
           reshaped(name, widths(Argus.Tsv.decode(a)), widths(Argus.Tsv.decode(b)), false)}

        # A relation that holds values: each side's rows as the values
        # it holds spell them, where the side holds values at all.
        kinds ->
          try do
            valued(name, {Argus.Tsv.decode(a), held_left}, {Argus.Tsv.decode(b), held_right}, %{
              kinds: kinds,
              renaming: values.renaming,
              shown: shown
            })
          rescue
            # An id no given row holds, or a renaming that answers no text.
            error in ArgumentError -> {:error, {:unspelled, name, Exception.message(error)}}
          end
      end
    end
  end

  defp valued(name, {rows_a, held_a}, {rows_b, held_b}, %{kinds: kinds} = how) do
    {declared_a, spans_a} = declared(rows_a, held_a, how)
    {declared_b, spans_b} = declared(rows_b, held_b, how)

    # How wide each column stood as text: what the renaming spelled the
    # rows of the declared shape in, when every one of them agrees.
    spans =
      case Enum.uniq(spans_a ++ spans_b) do
        [spans] -> spans
        _none_or_several -> nil
      end

    {other_a, read_a?} = undeclared(rows_a, held_a, spans, how)
    {other_b, read_b?} = undeclared(rows_b, held_b, spans, how)

    {rows_differ(name, lines(declared_a ++ other_a), lines(declared_b ++ other_b), how.shown),
     reshaped(name, widths(rows_a), widths(rows_b), read_a? and read_b?, length(kinds))}
  end

  # The rows of a side that are as wide as the relation is declared,
  # each id spelled as the value it stands for, and the columns each
  # declared column was spelled in by the rows that hold a value in
  # every column of one. A side that holds no value holds text.
  defp declared(rows, nil, how), do: declared(rows, %{}, how)

  defp declared(rows, tables, %{kinds: kinds, renaming: renaming}) do
    width = length(kinds)

    spelled =
      for row <- rows, length(row) == width do
        Enum.zip_with(row, kinds, fn
          column, nil ->
            {:text, [column]}

          cell, type ->
            case cell(cell, type, tables) do
              {:text, text} -> {:text, [text]}
              {:value, value} -> {:value, Renaming.spell(value, type, renaming)}
            end
        end)
      end

    spans =
      for columns <- spelled,
          kinds
          |> Enum.zip(columns)
          |> Enum.all?(fn {kind, {held, _}} -> kind == nil or held == :value end),
          uniq: true,
          do: Enum.map(columns, fn {_held, columns} -> length(columns) end)

    {Enum.map(spelled, fn columns -> Enum.flat_map(columns, &elem(&1, 1)) end), spans}
  end

  # The rows of a side that are not as wide as the relation is declared:
  # written before a column was a value's. Read by `spans` where they
  # add up to the row (a type the renaming names as its text, any other
  # column as one cell), and as they are where they do not.
  defp undeclared(rows, nil, spans, how), do: undeclared(rows, %{}, spans, how)

  defp undeclared(rows, tables, spans, %{kinds: kinds, renaming: renaming}) do
    width = length(kinds)
    others = Enum.reject(rows, &(length(&1) == width))

    cond do
      others == [] ->
        {[], true}

      spans == nil ->
        {others, false}

      true ->
        layout =
          Enum.zip_with(kinds, spans, fn
            nil, 1 ->
              {nil, 1}

            type, span ->
              if is_map_key(renaming, to_string(type)), do: {nil, span}, else: {type, 1}
          end)

        wide = layout |> Enum.map(&elem(&1, 1)) |> Enum.sum()
        read? = Enum.all?(others, &(length(&1) == wide))

        {if(read?, do: Enum.map(others, &taken(&1, layout, tables)), else: others), read?}
    end
  end

  defp taken(row, layout, tables) do
    {columns, []} =
      Enum.flat_map_reduce(layout, row, fn
        {nil, span}, rest ->
          Enum.split(rest, span)

        {type, 1}, [cell | rest] ->
          case cell(cell, type, tables) do
            {:text, text} -> {[text], rest}
            {:value, value} -> {Renaming.spell(value, type, %{}), rest}
          end
      end)

    columns
  end

  # A cell of a column that holds a value: the value its id stands for,
  # or the text it is where the directory was written before the column
  # held one (no table of the type, or a cell that is no id).
  defp cell(cell, type, tables) do
    if is_map_key(tables, type) and id?(cell),
      do: {:value, Argus.Values.value(cell, type, tables)},
      else: {:text, cell}
  end

  defp id?(cell), do: cell != "" and cell |> String.to_charlist() |> Enum.all?(&(&1 in ?0..?9))

  defp widths(rows), do: rows |> Enum.map(&length/1) |> Enum.uniq() |> Enum.sort()

  # A relation is reshaped where a row is not as wide as the relation is
  # declared, or, of a relation that declares no value, where the two
  # sides' rows are not as wide as each other.
  defp reshaped(name, widths_a, widths_b, read?, declared \\ nil) do
    odd? =
      if declared,
        do: Enum.any?(widths_a ++ widths_b, &(&1 != declared)),
        else: widths_a != [] and widths_b != [] and widths_a != widths_b

    if odd?, do: %{relation: name, columns: {widths_a, widths_b}, read: read?}
  end

  defp lines(rows) do
    MapSet.new(rows, fn row ->
      row |> Argus.Tsv.encode_row() |> IO.iodata_to_binary() |> String.trim_trailing("\n")
    end)
  end

  # What the comparison knows of values: each valued relation's columns
  # by name (the type a column holds, or nil), the given relations'
  # names, and the renaming.
  defp values(extractors, renaming) do
    with {:ok, declared} <- declared(extractors),
         {:ok, renaming} <- renaming(renaming) do
      if Argus.Values.any?(declared) do
        {:ok,
         %{
           declared: declared,
           renaming: renaming,
           given: Enum.map(Argus.Values.given(declared.types), &Atom.to_string(&1.name)),
           columns:
             for {relation, fields} <- Enum.concat(declared.columns, staged()),
                 kinds = Enum.map(fields, fn {_field, kind} -> Argus.Values.type_of(kind) end),
                 Enum.any?(kinds),
                 into: %{} do
               {to_string(relation), kinds}
             end
         }}
      else
        {:ok, %{declared: declared, renaming: %{}, given: [], columns: %{}}}
      end
    end
  end

  # What the caller named is the caller's to get wrong: extractors
  # whose declarations cannot stand beside the schema's, a renaming
  # that is none. Each is an answer, with the reason as it is worded
  # where it is found.
  defp declared(extractors) do
    {:ok, Argus.Values.declared(extractors)}
  rescue
    error in ArgumentError -> {:error, {:undeclared, Exception.message(error)}}
  end

  defp renaming(renaming) do
    {:ok, Renaming.new!(renaming)}
  rescue
    error in ArgumentError -> {:error, {:not_a_renaming, Exception.message(error)}}
  end

  # The relations the stages publish, with their columns: a directory
  # holds a stage's relation as the stage wrote it, a value as its id,
  # with the rows of the values it stands for among the given
  # relations (`Argus.FlowLog.Values.hand_on/3`).
  defp staged do
    for stage <- Argus.Staged.stages(),
        relation <- Argus.Staged.relations(stage),
        {:ok, fields} = Argus.Staged.columns(relation),
        do: {relation, fields}
  end

  # Each directory's values by id (`Argus.Values.tables/2`), or nil for
  # a directory that holds no given relation: one written before any
  # column was a value's.
  defp held(left, right, values) do
    with {:ok, held_left} <- held(left, values),
         {:ok, held_right} <- held(right, values),
         do: {:ok, {held_left, held_right}}
  end

  defp held(_dir, %{given: []}), do: {:ok, nil}

  defp held(dir, %{declared: declared, given: given}) do
    given
    |> Enum.filter(&File.regular?(Path.join(dir, &1 <> ".facts")))
    |> Enum.reduce_while({:ok, %{}}, fn name, {:ok, raw} ->
      case read(dir, name) do
        {:ok, bytes} ->
          {:cont, {:ok, Map.put(raw, String.to_existing_atom(name), Argus.Tsv.decode(bytes))}}

        {:error, _} = error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, raw} when raw == %{} -> {:ok, nil}
      {:ok, raw} -> tables(dir, raw, declared)
      error -> error
    end
  end

  # The tables of the types the directory holds values of: those with a
  # file for one of their given relations. A column of any other type
  # is text there, written before the column was a value's, and so is a
  # field of one inside a value the directory does hold.
  defp tables(dir, raw, declared) do
    held =
      for %{name: name, type: type} <- Argus.Values.given(declared.types),
          is_map_key(raw, name),
          uniq: true,
          do: type

    {:ok,
     raw
     |> Argus.Values.tables(%{declared | types: as_held(declared.types, held)})
     |> Map.take(held)}
  rescue
    # An id that two different given rows hold.
    error in ArgumentError -> {:error, {:values_collide, dir, Exception.message(error)}}
  end

  # The types with each field of a type that is not among `held` as the
  # text it was.
  defp as_held(types, held) do
    Map.new(types, fn {name, type} ->
      constructors =
        Enum.map(type.constructors, fn constructor ->
          fields =
            Enum.map(constructor.fields, fn {field, kind} ->
              inner = Argus.Values.type_of(kind)
              if inner == nil or inner in held, do: {field, kind}, else: {field, :symbol}
            end)

          %{constructor | fields: fields}
        end)

      {name, %{type | constructors: constructors}}
    end)
  end

  defp rows_differ(name, rows_a, rows_b, shown) do
    only_a = MapSet.difference(rows_a, rows_b)
    only_b = MapSet.difference(rows_b, rows_a)

    if MapSet.size(only_a) == 0 and MapSet.size(only_b) == 0 do
      :same
    else
      %{
        relation: name,
        rows: {MapSet.size(rows_a), MapSet.size(rows_b)},
        only: {MapSet.size(only_a), MapSet.size(only_b)},
        first: {first(only_a, shown), first(only_b, shown)}
      }
    end
  end

  defp first(lines, shown) do
    lines
    |> Enum.sort()
    |> Enum.take(shown)
    |> Enum.map(fn line -> line |> String.split("\t") |> Enum.map(&Argus.Tsv.unescape/1) end)
  end

  defp rows(bytes), do: bytes |> String.split("\n", trim: true) |> MapSet.new()

  defp read(dir, name) do
    path = Path.join(dir, name <> ".facts")

    case File.read(path) do
      {:ok, bytes} -> {:ok, bytes}
      {:error, :enoent} -> {:ok, ""}
      {:error, reason} -> {:error, {:read_failed, path, reason}}
    end
  end
end
