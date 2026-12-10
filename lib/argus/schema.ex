defmodule Argus.Schema do
  @moduledoc """
  Fact relation definitions for Argus analysis.

  Each relation describes a table of facts that Argus extracts from BEAM
  bytecode or domain extractors. Relations map directly to FlowLog `.decl`
  declarations and to the tab-separated rows the engine loads.

  ## Layers

  - **Layer 1** — generic bytecode facts extracted from any BEAM module.
  - **Layer 2** — domain-specific facts from pluggable extractors.
  - **Layer 3** — priors, a classifier's answers (`Argus.Priors`).
  - **Layer 4** — the project: what its build tool says about the
    modules, which no beam does (`Argus.Schema.Project`).

  ## Reading the schema

  The schema is data, read only through the functions of this module
  and of its concern modules, each of which records the entry it
  returns (`Argus.Schema.Reads`): a producer's facts are kept keyed on
  the entries it read, not on this module's code (`Argus.Graph.Reads`),
  so an edit to a relation no producer reads re-extracts nothing. A new
  accessor records what it returns, as the others do —
  `Argus.Graph.Identity.SchemaReadsTest` calls every export and fails
  otherwise — and `columns/1` is the read to make when a relation's
  columns are all a caller needs: its prose is then no part of the key.
  """

  alias Argus.Schema.Reads
  alias Argus.Schema.Types

  @typedoc """
  The semantic kind of a relation field.

  `:symbol` and `:number` are the raw Datalog types, a `number` a 32-bit
  integer; `:int64` is a 64-bit one, for a column whose values come from
  the code's own literals and so have no bound short of that (a timeout,
  a size limit). The richer kinds drive `Argus.Facts.decode/1` for
  in-process consumers. To the rules each is a type of its own
  (`datalog_types/0`, `types/0`): `instr_id` is a subtype of `symbol`
  and `label` of `number`, and a function is a value, so a rule that
  joins an instruction's column against a function's does not compile.

  - `:instr_id` — an instruction ID (`"Mod:func/arity#idx"`), decoded to
    `Argus.InstrId.t()`.
  - `:func_id` — a function: its ID (`"Mod:func/arity"`) where a
    producer hands a fact and where a reader is given one. To the rules
    it is the value `mfa(mod, name, arity)` of the type `func_id`, so a
    fact file holds the value's id, with the rows of
    `func_id__mfa__given` beside it (`Argus.Values`, "A function").
  - `:label` — a BEAM label number (0 conventionally means "no label").
  - `:module_name` — a module's name as `inspect/1` spells it (`Demo.Server`,
    `:gen_server`), and nothing else: a column that may also hold a word
    for none (`"dynamic"`) is a `:symbol`. To the rules it is the sealed
    subtype `module_name` of `symbol` (`sealed/0`), so a rule makes one
    from text only through the relation the type names.
  - `{:value, type}` — a value of the union type named (`types/0`,
    `Argus.Values`): a producer hands the value, a fact file holds its
    id with the rows of its constructors beside it, and
    `Argus.Facts.decode/2` reads the value back. To the rules the
    column is of the type by its name.
  - `{:one_of, type}` — one of the words the closed type named lists
    (`closed/0`), and no other text: an extractor that hands a fact
    another word in the column is at fault, and the fact is refused
    where it is handed (`Argus.Values.encode/2`). To the rules the
    column is of the closed type by its name, so a rule that compares
    it with a word the type does not list does not compile.
  """
  @type field_type ::
          :symbol
          | :number
          | :int64
          | :instr_id
          | :func_id
          | :label
          | :module_name
          | {:value, atom()}
          | {:one_of, atom()}
  @type field :: {atom(), field_type(), String.t()}

  @type relation :: %{
          name: atom(),
          layer: 1 | 2 | 3 | 4,
          fields: [field()],
          doc: String.t()
        }

  @typedoc """
  A relation as a concern module declares it (`Argus.Schema.Bytecode` and
  its siblings): the relation, and `in_process: true` when only the
  in-process passes read it (`in_process_only/0`).
  """
  @type declaration :: %{
          required(:name) => atom(),
          required(:layer) => 1 | 2 | 3 | 4,
          required(:fields) => [field()],
          required(:doc) => String.t(),
          optional(:in_process) => true
        }

  # Each relation is declared once, in the module of its concern, with its
  # flags; the order of the modules and of the relations in each is the
  # order `all/0` lists them.
  @concerns [
    Argus.Schema.Bytecode,
    Argus.Schema.Supervision,
    Argus.Schema.Monitors,
    Argus.Schema.Web,
    Argus.Schema.Otp,
    Argus.Schema.Tls,
    Argus.Schema.Callbacks,
    Argus.Schema.OwnedResources,
    Argus.Schema.UnsafeInput,
    Argus.Schema.SecurityValues,
    Argus.Schema.SharedStore,
    Argus.Schema.ResultChecks,
    Argus.Schema.EtfAllocation,
    Argus.Schema.TermValidation,
    Argus.Schema.CodeInjection,
    Argus.Schema.SqlInjection,
    Argus.Schema.HtmlInjection,
    Argus.Schema.PathTraversal,
    Argus.Schema.Options,
    Argus.Schema.Performance,
    Argus.Schema.ErrorHandling,
    Argus.Schema.Distribution,
    Argus.Schema.GenStatem,
    Argus.Schema.CallValues,
    Argus.Schema.Arguments,
    Argus.Schema.Processes,
    Argus.Schema.Dependence,
    Argus.Schema.Coverage,
    Argus.Schema.Priors,
    Argus.Schema.Project
  ]

  @declared Enum.flat_map(@concerns, & &1.relations())

  @all_relations Enum.map(@declared, &Map.delete(&1, :in_process))
  @layer_1_relations Enum.filter(@all_relations, &(&1.layer == 1))
  @layer_2_relations Enum.filter(@all_relations, &(&1.layer == 2))
  @layer_3_relations Enum.filter(@all_relations, &(&1.layer == 3))
  @layer_4_relations Enum.filter(@all_relations, &(&1.layer == 4))

  # Layer-1 relations no program of argus's reads. They exist for the
  # in-process passes over a module's typed facts — `Argus.Cfg`,
  # `Argus.Dataflow`, the extractors' walks, gloss's alignment — and are
  # the bulk of the fact volume (instruction, next, def and use alone are
  # more than half of it on a large project). The query graph extracts
  # them only for a program of a caller's own that reads one
  # (`module_in_process`), and `Argus.FactsDir.extract/3` writes
  # them only for such a program; `Argus.InProcessRelationsTest` fails if
  # a rule of argus's starts reading one.
  @in_process_only for %{in_process: true, name: name} <- @declared, do: name

  @relations_by_name Map.new(@all_relations, fn r -> {r.name, r} end)

  @columns_by_name Map.new(@all_relations, fn r ->
                     {r.name, Enum.map(r.fields, fn {name, kind, _doc} -> {name, kind} end)}
                   end)

  @names Enum.map(@all_relations, & &1.name)

  # The union types a column may be declared with (`t:field_type/0`'s
  # `{:value, type}`), and the relations that have such a column.
  @types Argus.Schema.Types.types()

  # A function's column is one of the type `func_id` to whoever writes
  # and reads values (`Argus.Values`, "A function").
  @valued (for %{name: name, fields: fields} <- @all_relations,
               Enum.any?(fields, fn {_field, kind, _doc} ->
                 match?({:value, _type}, kind) or kind == :func_id
               end),
               into: %{} do
             {name,
              Enum.map(fields, fn
                {field, :func_id, _doc} -> {field, {:value, :func_id}}
                {field, kind, _doc} -> {field, kind}
              end)}
           end)

  # The kinds of column that hold an integer, and the relations that
  # have such a column, each with its columns.
  @number_kinds [:number, :int64, :label]

  @numeric (for %{name: name, fields: fields} <- @all_relations,
                Enum.any?(fields, fn {_field, kind, _doc} -> kind in @number_kinds end),
                into: %{} do
              {name, Enum.map(fields, fn {field, kind, _doc} -> {field, kind} end)}
            end)

  # Every column of a type names a type that is declared: held here,
  # once, so that no run checks the schema's own columns again
  # (`Argus.Values.declared/1`).
  for {relation, fields} <- @valued,
      {field, {:value, type}} <- fields,
      not Enum.any?(@types, &(&1.name == type)) do
    raise CompileError,
      description:
        "the column #{field} of #{relation} is of the type #{type}, which " <>
          "Argus.Schema.Types does not declare"
  end

  # The closed types a column may be declared with (`t:field_type/0`'s
  # `{:one_of, type}`), and where the relations hold one: each such
  # column by its place in the row.
  @closed Argus.Schema.Types.closed()

  for %{name: name, members: members} <- @closed do
    if members == [] or members != Enum.uniq(members) or not Enum.all?(members, &is_binary/1) do
      raise CompileError,
        description:
          "the closed type #{name} lists #{inspect(members)}: its members are different " <>
            "strings, and at least one"
    end

    if Enum.any?(@types, &(&1.name == name)) do
      raise CompileError, description: "#{name} is declared a closed type and a union type"
    end
  end

  @closed_columns @all_relations
                  |> Enum.flat_map(fn %{name: relation, fields: fields} ->
                    held =
                      for {{field, {:one_of, type}, _doc}, at} <- Enum.with_index(fields) do
                        case Enum.find(@closed, &(&1.name == type)) do
                          %{members: members} ->
                            {at, field, type, members}

                          nil ->
                            raise CompileError,
                              description:
                                "the column #{field} of #{relation} is of the closed type " <>
                                  "#{type}, which Argus.Schema.Types does not declare"
                        end
                      end

                    if held == [], do: [], else: [{relation, held}]
                  end)
                  |> Map.new()

  # Every accessor records the entry it returns (`Argus.Schema.Reads`):
  # a producer's facts are keyed on the entries it read, not on this
  # module's code, and an accessor that returned schema data without
  # recording it would leave stale facts in place after an edit to that
  # entry. `Argus.Graph.Identity.SchemaReadsTest` calls every export here
  # and in the concern modules, and fails unless each records a read
  # naming exactly what it returned; `reread/1` answers each read again.

  @doc """
  Returns all relation definitions.
  """
  @spec all() :: [relation()]
  def all, do: Reads.record("all", @all_relations)

  @doc """
  Returns layer 1 (generic bytecode) relation definitions.
  """
  @spec layer_1() :: [relation()]
  def layer_1, do: Reads.record("layer_1", @layer_1_relations)

  @doc """
  Returns layer 2 (domain extractor) relation definitions.
  """
  @spec layer_2() :: [relation()]
  def layer_2, do: Reads.record("layer_2", @layer_2_relations)

  @doc """
  Returns layer 3 (prior) relation definitions: facts a classifier
  supplies, not an extractor. See `Argus.Priors`.
  """
  @spec layer_3() :: [relation()]
  def layer_3, do: Reads.record("layer_3", @layer_3_relations)

  @doc """
  Returns layer 4 (project) relation definitions: facts a frontend
  supplies from the build tool, not an extractor. See
  `Argus.Schema.Project`.
  """
  @spec layer_4() :: [relation()]
  def layer_4, do: Reads.record("layer_4", @layer_4_relations)

  @doc """
  Looks up a relation by name.
  """
  @spec fetch(atom()) :: {:ok, relation()} | :error
  def fetch(name) when is_atom(name),
    do: Reads.record("fetch #{name}", Map.fetch(@relations_by_name, name))

  @doc """
  A relation's columns: each field's name and kind, in order, without
  the prose. What a reader of facts needs (`Argus.Facts.decode/1`), and
  all it depends on: an edit to a relation's documentation moves no
  key that reads only its columns.
  """
  @spec columns(atom()) :: {:ok, [{atom(), field_type()}]} | :error
  def columns(name) when is_atom(name),
    do: Reads.record("columns #{name}", Map.fetch(@columns_by_name, name))

  @doc """
  The union types a fact relation's column may be declared with
  (`{:value, type}` in `t:field_type/0`), each as `Argus.Values`
  declares one, in the order `Argus.Schema.Types` lists them.
  """
  @spec types() :: [Argus.Values.type()]
  def types, do: Reads.record("types", @types)

  @doc """
  The relations with a column of a union type or of a function, each
  with its columns (`columns/1`'s, a function's as a column of the type
  `func_id`, `{:value, :func_id}`): the relations whose facts a producer
  hands values in (`Argus.Values.encode/2`).
  """
  @spec valued() :: %{atom() => [{atom(), field_type()}]}
  def valued, do: Reads.record("valued", @valued)

  @doc """
  The relations with a column of a number (`:number`, `:int64` or
  `:label`), each with its columns (`columns/1`'s): the relations whose
  facts a producer hands integers in, which `Argus.Values.encode/2`
  spells as text.
  """
  @spec numeric() :: %{atom() => [{atom(), field_type()}]}
  def numeric, do: Reads.record("numeric", @numeric)

  @typedoc "A closed type: its name, the words it lists and what it is for."
  @type closed :: %{name: atom(), members: [String.t(), ...], doc: String.t()}

  @doc """
  The closed types a fact relation's column may be declared with
  (`{:one_of, type}` in `t:field_type/0`), in the order
  `Argus.Schema.Types` lists them.
  """
  @spec closed() :: [closed()]
  def closed, do: Reads.record("closed", @closed)

  @doc """
  The columns of a closed type, by relation: each as its place in the
  row (from 0), its name, its type and the words the type lists. What
  `Argus.Values.encode/2` holds a producer's facts to.
  """
  @spec closed_columns() :: %{
          atom() => [{non_neg_integer(), atom(), atom(), [String.t(), ...]}]
        }
  def closed_columns, do: Reads.record("closed_columns", @closed_columns)

  @doc """
  Renders a layer's declarations as FlowLog text.

  Every relation in the layer gets a `.decl` and a matching `.input`, so a
  program that includes the layer never has to declare a fact relation itself.
  Each is declared `mutable`: an engine keeps its dataflow between solves and
  takes the rows a relation gained and lost (`Argus.FlowLog.Engine`), so every
  fact relation must accept deletions as well as insertions.

  Declaring more than a given analysis reads is free: FlowLog prunes input
  relations no rule that reaches an output reads, which is why each
  analysis's true input set (`Argus.FactsDir.input_relations/1`, read from
  the program's manifest) stays narrow regardless of what was declared.

  `mix argus.gen.rules` prints this text as the layer's rule module
  (`Argus.Rules.Base` and its siblings), and the test suite checks the
  committed modules against it. Hand-editing the generated modules is the
  failure mode this exists to remove: a fact's columns are positional, and
  FlowLog will not notice a field reordered against what the emitter
  actually writes.

  `layer` is `:layer_1`, `:layer_2`, `:layer_3`, `:layer_4`, or `:all`.
  """
  @spec datalog_decls(:layer_1 | :layer_2 | :layer_3 | :layer_4 | :all) :: String.t()
  def datalog_decls(layer) when layer in [:layer_1, :layer_2, :layer_3, :layer_4, :all],
    do: Reads.record("datalog_decls #{layer}", render_decls(layer))

  @types_file "types.dl"

  defp render_decls(layer) do
    {relations, title, source} =
      case layer do
        :layer_1 ->
          {@layer_1_relations, "Layer 1 — generic bytecode facts", "Argus.Schema.layer_1/0"}

        :layer_2 ->
          {@layer_2_relations, "Layer 2 — domain extractor facts", "Argus.Schema.layer_2/0"}

        :layer_3 ->
          {@layer_3_relations, "Layer 3 — priors, a classifier's answers",
           "Argus.Schema.layer_3/0"}

        :layer_4 ->
          {@layer_4_relations, "Layer 4 — the project, what its build tool says",
           "Argus.Schema.layer_4/0"}

        :all ->
          {@all_relations, "All fact relations", "Argus.Schema.all/0"}
      end

    body =
      relations
      |> Enum.sort_by(& &1.name)
      |> Enum.map_join("\n\n", fn rel ->
        """
        #{comment(rel.doc)}
        #{datalog_decl(rel)}
        .input #{rel.name}\
        """
      end)

    """
    // #{title}.
    //
    // GENERATED by `mix argus.gen.rules` from #{source} — do not edit.
    //
    // Include this instead of declaring fact relations by hand. FlowLog
    // prunes input relations no rule reads, so including the whole layer
    // costs nothing in the solve.

    .include "#{@types_file}"

    #{body}
    """
  end

  @doc """
  The file `datalog_decls/1`'s text includes for the types its columns
  name, relative to the layer's own file.
  """
  @spec types_file() :: String.t()
  def types_file, do: Reads.record("types_file", @types_file)

  @doc """
  The FlowLog declarations of the types a fact relation's column can
  have beyond a string and a number: one nominal subtype for each of
  `t:field_type/0`'s richer kinds. A value of one is the string or the
  number it always was, and a rule cannot join it against a column of
  another: an instruction's ID is never a function's.

  Every layer's declarations include this text's file (`types_file/0`),
  so a program that includes a layer has the types, once.
  """
  @spec datalog_types() :: String.t()
  def datalog_types, do: Reads.record("datalog_types", render_types())

  defp render_types do
    """
    // The types of the fact relations' columns.
    //
    // GENERATED by `mix argus.gen.rules` from Argus.Schema — do not edit.
    //
    // Each is the string or the number it is a subtype of, and a type of
    // its own: a column of one joins a column of its parent and never a
    // column of another. A rule that means one value as two types says so
    // with `as(value, type)`.

    // An instruction's ID: "Mod:func/arity#idx".
    .type instr_id <: symbol

    // A BEAM label's number within its function; 0 conventionally means none.
    .type label <: number

    // A module's name as `inspect/1` spells it, and no word for none.
    .type module_name <: symbol
    """
  end

  @doc """
  The nominal types that are sealed, each with the relations whose rules
  may make a value of the type (`Herbrand.Rules`, `made_by:`).

  A `module_name` comes from a fact's column: one an extractor wrote, or
  one a table of the rules states (a fact needs no maker, so a table
  that lists a library's modules is none). Text is read as a name only
  through `module_named` (`Argus.Rules.Clientlib.Functions`), which holds
  the word `"dynamic"` to be no module's name, and no other rule casts
  or writes a name in its head: a rule that means one module reads it
  from a column and tests it (`m = "Task"`).
  """
  @spec sealed() :: [{atom(), [atom()]}]
  def sealed, do: Reads.record("sealed", module_name: [:module_named])

  defp datalog_decl(rel) do
    fields_str =
      Enum.map_join(rel.fields, ", ", fn {fname, ftype, _doc} ->
        "#{fname}: #{datalog_type(ftype)}"
      end)

    ".decl #{rel.name}(#{fields_str}) mutable"
  end

  # Relation docs are prose and frequently run to several lines. Every line
  # needs its own `//`, or the second line lands in the parser as a bare
  # identifier and the whole program fails to compile.
  defp comment(doc) do
    doc
    |> String.split("\n")
    |> Enum.map_join("\n", fn
      "" -> "//"
      line -> "// " <> line
    end)
  end

  # A richer kind is the nominal type of its own name (`datalog_types/0`).
  defp datalog_type(:symbol), do: :symbol
  defp datalog_type(:instr_id), do: :instr_id
  defp datalog_type(:func_id), do: :func_id
  defp datalog_type(:number), do: :number
  defp datalog_type(:int64), do: :int64
  defp datalog_type(:label), do: :label
  defp datalog_type(:module_name), do: :module_name
  # A value's type by its name: FlowLog's text spells no union, and the
  # generated rule module declares the type (`mix argus.gen.rules`).
  defp datalog_type({:value, type}), do: type
  # A closed type's likewise: the text has no word for its members.
  defp datalog_type({:one_of, type}), do: type

  @doc """
  Returns all relation names.
  """
  @spec names() :: [atom()]
  def names, do: Reads.record("names", @names)

  @doc """
  Relations that only the in-process passes read; no program of argus's
  does. The query graph extracts them for a program of a caller's own
  that reads one (`Argus.Graph.Extraction`'s `module_in_process`).
  """
  @spec in_process_only() :: [atom()]
  def in_process_only, do: Reads.record("in_process_only", @in_process_only)

  @doc """
  What `read` (`t:Argus.Schema.Reads.read/0`) names now: the answer the
  accessor that recorded it gives today, asked again (and recorded
  again). How a store checks the reads a producer made
  (`Argus.Graph.Reads.entry_digest/1`); a read no accessor makes names
  `{:unknown_read, read}`.

  A read's relation name that is no atom in this VM names no relation:
  every relation's name is an atom of this module's literals, made when
  it was loaded.
  """
  @spec reread(Reads.read()) :: term()
  def reread(read) when is_binary(read) do
    case String.split(read, " ", parts: 2) do
      [whole] -> reread_whole(read, whole)
      ["fetch", name] -> by_name(read, name, &fetch/1)
      ["columns", name] -> by_name(read, name, &columns/1)
      ["datalog_decls", layer] -> reread_decls(read, layer)
      ["relations", module] -> reread_concern(read, module)
      ["types", "Elixir.Argus.Schema.Types"] -> Types.types()
      ["closed", "Elixir.Argus.Schema.Types"] -> Types.closed()
      _ -> {:unknown_read, read}
    end
  end

  # A read of one word: an accessor of no argument.
  defp reread_whole(read, whole) do
    case whole do
      "all" -> all()
      "layer_1" -> layer_1()
      "layer_2" -> layer_2()
      "layer_3" -> layer_3()
      "layer_4" -> layer_4()
      "names" -> names()
      "in_process_only" -> in_process_only()
      "types" -> types()
      "valued" -> valued()
      "numeric" -> numeric()
      "datalog_types" -> datalog_types()
      "types_file" -> types_file()
      "sealed" -> sealed()
      _ -> reread_closed(read, whole)
    end
  end

  defp reread_closed(read, whole) do
    case whole do
      "closed" -> closed()
      "closed_columns" -> closed_columns()
      _ -> {:unknown_read, read}
    end
  end

  defp by_name(read, name, accessor) do
    accessor.(String.to_existing_atom(name))
  rescue
    ArgumentError -> Reads.record(read, :error)
  end

  defp reread_decls(read, layer) do
    case Enum.find([:layer_1, :layer_2, :layer_3, :layer_4, :all], &(Atom.to_string(&1) == layer)) do
      nil -> {:unknown_read, read}
      layer -> datalog_decls(layer)
    end
  end

  defp reread_concern(read, module) do
    case Enum.find(@concerns, &(Atom.to_string(&1) == module)) do
      nil -> {:unknown_read, read}
      concern -> concern.relations()
    end
  end
end
