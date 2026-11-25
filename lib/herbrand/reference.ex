defmodule Herbrand.Reference.Error do
  @moduledoc """
  A program or its inputs that the reference engine cannot solve: what
  kind of fault, and a message that says it.

    * `:unresolved` — a name that resolves to no declaration, or to two;
    * `:unknown_type` — a column or a cast names no type;
    * `:unstratified` — a negation or an aggregate inside its own
      recursion;
    * `:unsafe` — a rule with a variable nothing binds;
    * `:unsupported` — a feature the reference does not hold (`mean`,
      a `sum` of floats, a float `^`, `ord`, external functions);
    * `:bad_input` — rows for a relation that is no input of the
      program, a row that is not of its relation's columns, a string
      that is no member of the closed type its column holds (the
      message names the input, the column and the string), a name that
      is no string or rows that are no list, or rows given twice for one
      relation under names that differ only in case;
    * `:missing_input` — no rows given for an input an output depends
      on;
    * `:no_fixpoint` — a recursion that is not solved within the
      solve's rounds (`:max_rounds`): one that builds new strings or
      improves a lattice value for ever. Also a recursion through a
      lattice that comes back to rows it held, in a program solved
      unchecked (`Herbrand.Elaborated.unchecked/1`): the checker refuses the reads that
      cause one (`H0703`);
    * `:value_size` — a rule built a value of more parts than the solve
      allows (`:max_value_size`): a recursion that holds a value inside
      the next one more than once, whose values double.
  """

  defexception [:kind, :message]

  @type kind ::
          :unresolved
          | :unknown_type
          | :unstratified
          | :unsafe
          | :unsupported
          | :bad_input
          | :missing_input
          | :no_fixpoint
          | :value_size

  @type t :: %__MODULE__{
          kind: kind(),
          message: String.t()
        }
end

defmodule Herbrand.Reference do
  @moduledoc """
  The reference engine: an evaluator of `Herbrand.IR` that is the
  written semantics (`docs/herbrand/semantics.md`) made to run.

  It is the oracle other engines are held to, so it is written to be
  read, not to be fast: relations are maps, a rule is a loop over
  bindings, and nothing is kept between solves. `solve/3` takes a whole
  program and every input's rows, and answers every output's.

  ## What it accepts

  Everything `Herbrand.Check` accepts but `mean`, a `sum` of floats, a
  float `^`, `ord` and external functions: components and instances,
  demand, inline relations, ranges,
  floats, tuples, nominal types, union values and lists, `min` and `max`
  lattice columns, witness columns, preference, aggregates, negation,
  disjunction, several heads, head expressions, `hash`, `min`, `max`,
  `to_float`, `trunc`, facts and limits.

  Every feature another engine needs lowered is evaluated here from its
  definition, and through none of the passes that lower it
  (`Herbrand.Pass`): a demanded relation's rules are read with their
  guard; an atom of an inline relation is its rules' bodies with an
  equality for each column, and a negated predicate is each rule
  holding in no way (`Herbrand.Reference.Inline`); a range gives its
  numbers; a relation with witnesses keeps, for each key, the row that
  is best by its lattice value and then least by its witnesses, round
  by round as any lattice relation; a relation with a preference is
  solved tier by tier, a tier's rows standing where no earlier tier has
  a row of their group, and inside a recursion round by round, each
  round keeping so; a union value is a tuple of its constructor's name
  and its fields' values and a list is a list (`Herbrand.Values`), a
  term in a head builds one, and a term matched with one is taken apart
  field by field. No value has an id here. A pass is held to the
  definition by solving a program here before and after it, and `hash`,
  `hash128`, `id_with` and `id_low` are FlowLog's (`Herbrand.Values`),
  so a lowered program computes here the ids it computes there.

  What it shares with the passes is what comes before any of them: a
  component's instances are made as the checker elaborates a program
  (`Herbrand.Elaborated`), and a rule is read as one head and one
  conjunction by `Herbrand.Check.Normal`.

  An input's rows may hold values, written as `Herbrand.Values` writes
  them. An engine that holds ids is given them as ids and constructor
  rows (`Herbrand.Values.encode/2`).

  ## How it solves

  The program's relations are put in strata (`Herbrand.Reference.Plan`)
  and each stratum is solved in turn, in rounds.

  The `:naive` mode is the semantics as written. A round evaluates every
  rule of the stratum over the relations of the round before, and its
  relations are the stratum's seeds and what the rules derived, lattice
  relations merged per key. The stratum is solved at the first round
  that equals the one before it. A recursion through a lattice that
  comes back to an earlier round instead is `:no_fixpoint`.

  The `:semi_naive` mode is the same loop over a smaller delta. A rule
  is evaluated once for each of its atoms that reads the stratum, with
  that atom reading only the rows the last round added, and a round's
  rows are added to the relations. In the naive mode the delta is every
  row. A stratum with no lattice relation is solved when a round adds
  nothing, and that is the naive mode's answer.

  A stratum that derives a relation with a preference is solved in
  whole rounds in either mode: each round's relations are the stratum's
  seeds and what the rules derive from the round before, and of the
  relation with the preference the rows that some tier derives with no
  earlier tier deriving a row of their group. Outside a recursion the
  first round is the answer. Inside one the rounds end where the
  checker accepted the program (`H0805`), and `:no_fixpoint` is the
  answer for one solved unchecked whose rounds come back to rows they
  held.

  A lattice relation holds one row for each value of its other columns:
  adding a row whose lattice value is better replaces the one held.
  What an earlier round derived from the replaced row stays, which the
  semantics do not allow unless the final rows derive it too. So a
  recursion through a lattice is finished by naive rounds, started from
  where adding left off.

  ## What the two modes are guaranteed to agree on

  For a program `Herbrand.Check` accepts, both modes give one answer
  wherever the naive mode gives one:

    * In a stratum with no lattice relation, every rule only adds rows
      as the relations it reads grow (negation and aggregates read
      earlier strata: `H0701`, `H0702`). Adding rounds reach the least
      relations closed under the rules, which is where rounds as
      written stop.
    * In a stratum with a lattice relation, the checker holds every
      read of a lattice value to the monotone reads (`H0703`,
      `Herbrand.Check.Monotone`). Then a rule derives, from better
      values and more rows, the rows it derived before or better ones.
      Adding rounds never pass the least relations closed under the
      rules, so the whole rounds that finish them change nothing, and
      rounds as written climb to the same relations.

  The argument reads arithmetic over the integers. It does not cover a
  value that leaves its type's width on the way round a recursion, and
  it says nothing of a recursion that has no last round (one that builds
  a longer string each round, or whose lattice values improve for ever):
  either mode gives it up after `:max_rounds` rounds, as `:no_fixpoint`.

  The generated-program property (`Herbrand.ReferencePropertyTest`)
  holds the two modes to each other on programs the checker accepts,
  monotone reads in recursion among them, and a host with a FlowLog
  engine holds both to it on the same programs.

  A program solved unchecked (`Herbrand.Elaborated.unchecked/1`) is
  outside the guarantee. Where
  a read is not monotone, a program can have more than one set of
  relations that its rules derive from themselves, or none that rounds
  reach: the naive mode is the definition, and answers `:no_fixpoint`
  for rounds that come back to rows they held before.

  ## Limits

  A relation a rule derives and the program holds to a number of rows
  (`Herbrand.IR.Limit`) stops the solve as it outgrows them:
  `{:limit, exceeded}`, with no output.

  An engine that holds a program's rows can do more at a stop than say
  so: FlowLog ends every recursion at the round it has reached, derives
  the rest of the program once from what it holds, and writes that. With
  `stopped: :published` a solve answers the same way, `{:stopped,
  exceeded, published}` (`t:published/0`), so that code which reads an
  engine's stop can be held to this one in an engine's place. Each
  relation has a standing, which is all its rows may be taken for:

    * `:whole` — the relation's rows: nothing it is derived from was
      cut short;
    * `:prefix` — rows of the relation and no others, some perhaps
      missing: it is derived from a recursion cut short, by rules that
      only gain rows as what they read does;
    * `:bound` — a lattice relation derived from one: each row's value
      was derived for its key, and the whole relation holds that key
      with that value or a better one;
    * `:withheld` — its rules negate or count a relation cut short, read
      a `:bound` value outside a lattice, or read a withheld relation.
      No row of it is derived or answered.

  The recursion that held the relation past its limit is cut at the
  round that found it there, and every recursion after it at its first
  round: any prefix is a stop an engine may publish, and where an engine
  cuts is its own. A type's bound reached while the rest is derived is
  the solve's answer, as it is of any solve.

  ## Bounds

  A list type may bound its length and a union or list type may limit
  its values. The values a solve builds are those that stand, at any
  depth, in a row a rule derives, a fact states or an input gives, of a
  relation the solve computes. They are held here by type as rows are
  found, and a list longer than its type's bound, or one value more
  than a type's limit, stops the solve: `{:bound, type}`, with no
  output. A recursion that would build values for ever stops there too.
  """

  alias Herbrand.Elaborated
  alias Herbrand.IR
  alias Herbrand.Reference.Error
  alias Herbrand.Reference.Plan
  alias Herbrand.Reference.Value
  alias Herbrand.Values
  alias Herbrand.Values.Closed
  alias Herbrand.Values.Schema

  # The values built so far, by type, for the types that limit theirs:
  # held in the database under a key no relation has.
  @built :"herbrand built values"

  @typedoc """
  A value of a column: a number, a string, a boolean, a float (or an
  infinity, or the one NaN), a record as a tuple of its fields, a union
  value as a tuple of its constructor's name and its fields, or a list
  (`Herbrand.Values`).
  """
  @type value ::
          integer()
          | float()
          | :infinity
          | :neg_infinity
          | :nan
          | String.t()
          | boolean()
          | tuple()
          | [value()]

  @typedoc "One row: a value for each column."
  @type row :: [value()]

  @typedoc "Rows by relation, named as the program declares them."
  @type rows :: %{String.t() => [row()]}

  @typedoc "A relation that outgrew its limit: it held `rows` when the solve stopped."
  @type exceeded :: %{relation: String.t(), limit: non_neg_integer(), rows: pos_integer()}

  @typedoc "What a relation's rows are worth after a stop (see \"Limits\")."
  @type standing :: :whole | :prefix | :bound | :withheld

  @typedoc """
  What a solve stopped at a limit held, with `stopped: :published`: the
  standing of each relation answered (`:relations`), by its name, and
  the rows of each that is not withheld, sorted.
  """
  @type published :: %{standing: %{String.t() => standing()}, rows: rows()}

  # A recursion over rows a test or a host gives ends long before this
  # many rounds; one that builds for ever would otherwise never return.
  @max_rounds 100_000

  # A value is held as a term, and is hashed and compared part by part.
  # One that holds another twice doubles with every round, and is past
  # any memory long before the rounds run out or a type's `bound:`
  # counts enough of them.
  @max_value_size 100_000

  @typedoc """
  Options of `solve/3`:

    * `:mode` — `:semi_naive` (the default) or `:naive`;
    * `:relations` — `:outputs` (the default) to answer the program's
      outputs, or `:all` for every relation an output depends on;
    * `:max_rounds` — how many rounds a stratum's recursion may take
      before the solve gives it up as `:no_fixpoint`: a positive number
      (the default is #{@max_rounds}), or `:infinity` for no end;
    * `:max_value_size` — how many parts a value a rule builds may
      have before the solve gives it up as `:value_size`: its
      constructors, its lists' cells and the strings and numbers they
      hold (the default is #{@max_value_size}), or `:infinity`. An
      engine that holds a value as an id has no such end: it stops at
      the type's `bound:`, or not at all;
    * `:stopped` — what a limit reached answers: `:limit` (the default),
      which is `{:limit, exceeded}` and no row, or `:published`, which
      is `{:stopped, exceeded, published}` with what the solve held, as
      an engine publishes a stop ("Limits").
  """
  @type option ::
          {:mode, :semi_naive | :naive}
          | {:relations, :outputs | :all}
          | {:max_rounds, pos_integer() | :infinity}
          | {:max_value_size, pos_integer() | :infinity}
          | {:stopped, :limit | :published}

  @doc """
  Solves `program` over `inputs`: each output's rows, sorted.

  The program is one the checker accepted (`Herbrand.Elaborated`; a
  lowered one as `Herbrand.Lowered.elaborated/1` gives it). Any other
  raises `ArgumentError`: nothing here checks a program.

  `inputs` holds every input relation's rows by the relation's name.
  An input no output depends on may be left out, and is not read.

  A limit reached is not an error: it is the program's own answer about
  its inputs, `{:limit, exceeded}`, or with `stopped: :published`
  `{:stopped, exceeded, published}`.

  Raises `ArgumentError` for inputs that are no map, and for an option
  it does not have or a value an option does not take.
  """
  @spec solve(Elaborated.t(), rows(), [option()]) ::
          {:ok, rows()}
          | {:limit, exceeded()}
          | {:stopped, exceeded(), published()}
          | {:bound, String.t()}
          | {:error, Error.t()}
  def solve(program, inputs, opts \\ [])

  def solve(%Elaborated{program: %IR.Program{} = program}, inputs, opts) do
    opts = options!(opts)

    if not is_map(inputs) or is_struct(inputs) do
      raise ArgumentError,
            "the inputs are a map of each input relation's name to its rows, got: " <>
              inspect(inputs)
    end

    ctx = %{naive: opts.mode == :naive, max_rounds: opts.max_rounds}

    plan = sized(Plan.build(program), opts.max_value_size)

    # A bound reached ends the solve from wherever a row is found.
    try do
      solved(plan, load(plan, inputs), ctx, opts)
    catch
      {:bound, type} -> {:bound, type}
    end
  rescue
    error in Error -> {:error, error}
  end

  def solve(other, _inputs, _opts), do: Elaborated.required!(other, "Herbrand.Reference.solve/3")

  # The plan with each rule told how large a value it may build: a
  # rule is what derives, wherever in a solve it is run.
  defp sized(%Plan{strata: strata} = plan, size) do
    strata =
      for stratum <- strata do
        %{stratum | rules: Enum.map(stratum.rules, &Map.put(&1, :max_value_size, size))}
      end

    %{plan | strata: strata}
  end

  defp solved(plan, db, ctx, opts) do
    named =
      case opts.relations do
        :outputs -> plan.outputs
        :all -> for {key, relation} <- plan.relations, do: {relation.name, key}
      end

    rows = fn db, named ->
      Map.new(named, fn {name, key} -> {name, db[key].rows |> Map.keys() |> Enum.sort()} end)
    end

    stopped =
      plan.strata
      |> Enum.with_index()
      |> Enum.reduce_while(db, fn {stratum, at}, db ->
        case stratum(stratum, db, plan, ctx) do
          {:ok, db} -> {:cont, db}
          {:limit, exceeded, db} -> {:halt, {:limit, exceeded, db, at}}
        end
      end)

    case stopped do
      {:limit, exceeded, _db, _at} when opts.stopped == :limit ->
        {:limit, exceeded}

      {:limit, exceeded, db, at} ->
        standing = standings(plan, at)
        db = rest(plan, db, at, standing)
        answered = Enum.reject(named, fn {_name, key} -> standing[key] == :withheld end)

        {:stopped, exceeded,
         %{
           standing: Map.new(named, fn {name, key} -> {name, Map.fetch!(standing, key)} end),
           rows: rows.(db, answered)
         }}

      db ->
        {:ok, rows.(db, named)}
    end
  end

  # ---------------------------------------------------------------------------
  # A stop, published
  # ---------------------------------------------------------------------------

  # The strata cut short by a stop in the stratum at `at`: that one,
  # where it is a recursion (a relation past its limit outside any
  # recursion is whole), and every recursion after it.
  defp cut?(stratum, index, at), do: index >= at and stratum.recursive

  # Each relation's standing after a stop in the stratum at `at`, by
  # key. The rule is FlowLog's (`flowlog_runtime::limit::standings`): a
  # relation is short when a cut recursion derives it or it reads one
  # that is; a short relation is withheld when it needs whole a relation
  # that is short (it negates or counts it, or prefers among its rows),
  # reads a withheld one, or reads a short lattice's value and is no
  # lattice itself.
  defp standings(plan, at) do
    strata = Enum.with_index(plan.strata)

    read =
      for {stratum, _index} <- strata, rule <- stratum.rules, reduce: %{} do
        read ->
          {reads, needs} = read(rule.full, {[], []})
          # A preference keeps a row where an earlier tier has none of
          # its group: what it reads, it needs whole. What it reads of
          # its own recursion (in a program the checker did not hold,
          # `prefer.refused`) it only reads.
          {reads, needs} =
            if rule.head in stratum.prefer do
              {own, below} = Enum.split_with(reads, &(&1 in stratum.relations))
              {own, below ++ needs}
            else
              {reads, needs}
            end

          Map.update(read, rule.head, {reads, needs}, fn {r, n} -> {reads ++ r, needs ++ n} end)
      end

    derived = for {stratum, index} <- strata, key <- stratum.relations, do: {key, index}

    short =
      close(
        for({key, index} <- derived, cut?(Enum.at(plan.strata, index), index, at), do: key),
        fn short ->
          for {key, {reads, needs}} <- read, Enum.any?(reads ++ needs, &(&1 in short)), do: key
        end
      )

    lattice? = fn key -> plan.relations[key].lattice != nil end

    withheld =
      close([], fn withheld ->
        for {key, {reads, needs}} <- read,
            key in short,
            Enum.any?(needs, &(&1 in short)) or
              Enum.any?(reads, fn read ->
                read in withheld or (read in short and lattice?.(read) and not lattice?.(key))
              end),
            do: key
      end)

    Map.new(plan.relations, fn {key, _relation} ->
      standing =
        cond do
          key not in short -> :whole
          key in withheld -> :withheld
          lattice?.(key) -> :bound
          true -> :prefix
        end

      {key, standing}
    end)
  end

  # The relations a rule's steps read rows of, and those they must read
  # whole: one they hold absent, and every one an aggregate reads.
  defp read(steps, acc) do
    Enum.reduce(steps, acc, fn
      {:scan, key, _which, _columns, _positions}, {reads, needs} ->
        {[key | reads], needs}

      {:absent, key, _columns, _positions}, {reads, needs} ->
        {reads, [key | needs]}

      {:aggregate, _var, _op, _expr, steps, _group, _type}, {reads, needs} ->
        {inner_reads, inner_needs} = read(steps, {[], []})
        {reads, inner_reads ++ inner_needs ++ needs}

      _test, acc ->
        acc
    end)
  end

  # The least set that holds `seed` and whatever `more` finds for it.
  defp close(seed, more) do
    found = Enum.uniq(seed ++ more.(seed))
    if length(found) == length(Enum.uniq(seed)), do: found, else: close(found, more)
  end

  # What the strata after a stop derive once from what the solve holds:
  # a stratum outside any recursion whole, and a recursion its first
  # round, the rules that read nothing of it. No rule of a withheld
  # relation is run, so no row is derived from a reading that is not
  # sound; no limit is tested, since the stop is the one already found.
  defp rest(plan, db, at, standing) do
    plan.strata
    |> Enum.drop(at + 1)
    |> Enum.reduce(db, fn stratum, db ->
      once =
        Enum.filter(stratum.rules, &(standing[&1.head] != :withheld and &1.deltas == []))

      cond do
        once == [] ->
          db

        stratum.prefer != [] ->
          base = Map.take(db, stratum.relations)
          preferred_round(%{stratum | rules: once}, db, base, plan)

        true ->
          derived = Enum.reduce(once, %{}, &derive(&1.full, &1, db, %{}, &2))
          {db, _added} = merge(db, derived, plan)
          db
      end
    end)
  end

  @options %{
    mode: {:semi_naive, "`:semi_naive` or `:naive`"},
    relations: {:outputs, "`:outputs` or `:all`"},
    max_rounds: {@max_rounds, "a positive integer or `:infinity`"},
    max_value_size: {@max_value_size, "a positive integer or `:infinity`"},
    stopped: {:limit, "`:limit` or `:published`"}
  }

  # The options as a map with every default, or an `ArgumentError`: an
  # option misspelt or given a value it does not take would otherwise
  # be read as its default, and the solve would answer another question.
  defp options!(opts) do
    if not Keyword.keyword?(opts) do
      raise ArgumentError, "the options are a keyword list, got: " <> inspect(opts)
    end

    Enum.reduce(opts, Map.new(@options, fn {name, {default, _takes}} -> {name, default} end), fn
      {name, value}, acc when is_map_key(@options, name) ->
        if not option?(name, value) do
          {_default, takes} = @options[name]

          raise ArgumentError,
                "the option `#{inspect(name)}` takes #{takes}, got: " <> inspect(value)
        end

        Map.put(acc, name, value)

      {name, _value}, _acc ->
        raise ArgumentError,
              "`#{inspect(name)}` is no option of `Herbrand.Reference.solve/3`, which has " <>
                Enum.map_join(Enum.sort(Map.keys(@options)), ", ", &"`#{inspect(&1)}`")
    end)
  end

  defp option?(:mode, value), do: value in [:semi_naive, :naive]
  defp option?(:relations, value), do: value in [:outputs, :all]
  defp option?(:stopped, value), do: value in [:limit, :published]

  defp option?(name, value) when name in [:max_rounds, :max_value_size],
    do: value == :infinity or (is_integer(value) and value > 0)

  # ---------------------------------------------------------------------------
  # Relations
  # ---------------------------------------------------------------------------

  # A relation's rows, and the same rows by the values of each set of
  # columns some rule finds them by. A lattice relation's rows are also
  # held by their other columns.
  defp empty(relation, indexes) do
    %{
      rows: %{},
      indexes: Map.new(indexes, &{&1, %{}}),
      lattice: relation.lattice,
      witnesses: relation.witnesses,
      best: %{}
    }
  end

  defp load(plan, inputs) do
    by_key =
      Enum.reduce(inputs, %{}, fn {name, rows}, by_key ->
        if not is_binary(name) do
          raise Error,
            kind: :bad_input,
            message: "an input is named by a string, and rows are given for #{inspect(name)}"
        end

        if not is_list(rows) or List.improper?(rows) do
          raise Error,
            kind: :bad_input,
            message: "the rows given for `#{name}` are no list: #{inspect(rows)}"
        end

        # Names are matched without regard to case, so two that differ
        # only by it are one relation given twice.
        key = Herbrand.Name.key(name)

        case by_key do
          %{^key => {other, _rows}} ->
            raise Error,
              kind: :bad_input,
              message: "rows are given for `#{other}` and for `#{name}`, which are one relation"

          _first ->
            Map.put(by_key, key, {name, rows})
        end
      end)

    # An input no output depends on is not in the plan, and its rows are
    # not read: only rows for what is no input at all are refused.
    for {key, {name, _rows}} <- by_key, key not in plan.inputs do
      raise Error, kind: :bad_input, message: "rows are given for `#{name}`, which is no input"
    end

    relations =
      Map.new(plan.relations, fn {key, relation} ->
        given =
          case {relation.input, by_key} do
            {true, %{^key => {_name, rows}}} ->
              given = Enum.map(rows, &row!(&1, relation, plan))
              members!(plan, key, rows)
              given

            {true, _missing} ->
              raise Error,
                kind: :missing_input,
                message: "no rows are given for the input `#{relation.name}`"

            {false, _} ->
              []
          end

        seeded =
          add(
            empty(relation, Map.get(plan.indexes, key, [])),
            given ++ Map.get(plan.facts, key, [])
          )

        {key, {elem(seeded, 0), given ++ Map.get(plan.facts, key, [])}}
      end)

    db = Map.new(relations, fn {key, {relation, _stated}} -> {key, relation} end)

    Enum.reduce(relations, Map.put(db, @built, %{}), fn {key, {_relation, stated}}, db ->
      built(db, key, stated, plan)
    end)
  end

  # ---------------------------------------------------------------------------
  # Bounds
  # ---------------------------------------------------------------------------

  # The database with the values that stand in `rows` of a relation
  # counted, where the program bounds any type: a list past its type's
  # bound, or a value past its type's limit, ends the solve.
  defp built(db, _key, _rows, %Plan{bounds: bounds}) when map_size(bounds) == 0, do: db

  defp built(db, key, rows, plan) do
    types = plan.relations[key].types

    counted =
      for row <- rows, {value, type} <- Enum.zip(row, types), reduce: db[@built] do
        counted -> count(value, type, plan, counted)
      end

    %{db | @built => counted}
  end

  defp count(value, {:tuple, types}, plan, counted) do
    value
    |> Tuple.to_list()
    |> Enum.zip(types)
    |> Enum.reduce(counted, fn {value, type}, counted -> count(value, type, plan, counted) end)
  end

  defp count(value, {:union, name}, plan, counted) do
    [tag | fields] = Tuple.to_list(value)

    %{fields: declared} = constructor(plan, name, tag)

    counted = one(value, name, plan, counted)

    fields
    |> Enum.zip(declared)
    |> Enum.reduce(counted, fn {value, {_field, type}}, counted ->
      count(value, Plan.type(plan, type), plan, counted)
    end)
  end

  # The empty list is no value a solve builds. Every other list is its
  # head and a list, which is a value of the type too.
  defp count([], {:list, _name}, _plan, counted), do: counted

  defp count([head | tail] = list, {:list, name} = type, plan, counted) do
    case plan.bounds do
      %{^name => %{max: max}} when max != nil and length(list) > max -> throw({:bound, name})
      _within -> :ok
    end

    [%{fields: [{_head, element}, _tail]}] = Schema.constructors(plan.schema, name)
    counted = one(list, name, plan, counted)
    counted = count(head, Plan.type(plan, element), plan, counted)
    count(tail, type, plan, counted)
  end

  defp count(_scalar, _type, _plan, counted), do: counted

  defp one(value, name, plan, counted) do
    case plan.bounds do
      %{^name => %{limit: limit}} when limit != nil ->
        held = counted |> Map.get(name, %{}) |> Map.put(value, true)
        if map_size(held) > limit, do: throw({:bound, name})
        Map.put(counted, name, held)

      _unlimited ->
        counted
    end
  end

  # A closed type's values are its members, and a rule reads one only
  # from a column of the type: a string that is none is refused where
  # it is given, the one place it could come in.
  defp members!(plan, key, rows) do
    case Closed.stray(plan.closed, key, rows) do
      nil -> :ok
      stray -> raise Error, kind: :bad_input, message: Closed.message(stray)
    end
  end

  defp row!(row, relation, plan) do
    if is_list(row) and length(row) == length(relation.types) and
         Enum.all?(Enum.zip(row, relation.types), fn {value, type} ->
           of_type?(value, type, plan)
         end) do
      held(row, relation.types, plan)
    else
      raise Error,
        kind: :bad_input,
        message: "#{inspect(row)} is not a row of `#{relation.name}`"
    end
  end

  # A row as it is held: a float as its type holds it, zero as one zero,
  # at any depth of a tuple, a union value or a list. A value never holds
  # a float it was not given so.
  defp held(row, types, plan),
    do: row |> Enum.zip(types) |> Enum.map(fn {v, t} -> hold(v, t, plan) end)

  defp hold(value, type, _plan) when type in [:f32, :f64], do: Value.float(value, type)

  defp hold(value, {:tuple, types}, plan),
    do: value |> Tuple.to_list() |> held(types, plan) |> List.to_tuple()

  defp hold(value, {:union, name}, plan) do
    [tag | fields] = Tuple.to_list(value)
    %{fields: declared} = constructor(plan, name, tag)
    types = for {_field, type} <- declared, do: Plan.type(plan, type)
    List.to_tuple([tag | held(fields, types, plan)])
  end

  defp hold(value, {:list, name}, plan) do
    [%{fields: [{_head, element}, _tail]}] = Schema.constructors(plan.schema, name)
    element = Plan.type(plan, element)
    Enum.map(value, &hold(&1, element, plan))
  end

  defp hold(value, _scalar, _plan), do: value

  # The constructor of a union a value's tag names, or `nil`.
  defp constructor(plan, union, tag) do
    Enum.find(
      Schema.constructors(plan.schema, union),
      &(is_atom(tag) and &1.name == Atom.to_string(tag))
    )
  end

  # A string is text: FlowLog reads an input's file as UTF-8, and a
  # string's length and substrings count its characters.
  defp of_type?(value, :symbol, _plan), do: is_binary(value) and String.valid?(value)
  defp of_type?(value, type, _plan) when type in [:f32, :f64], do: Value.float?(value)
  defp of_type?(value, :bool, _plan), do: is_boolean(value)
  defp of_type?(value, :id128, _plan), do: Values.id?(value)

  defp of_type?(value, {:tuple, fields}, plan) do
    is_tuple(value) and tuple_size(value) == length(fields) and
      Enum.all?(Enum.zip(Tuple.to_list(value), fields), fn {v, t} -> of_type?(v, t, plan) end)
  end

  # A union value is its constructor's name and a value for each field.
  defp of_type?(value, {:union, name}, plan) do
    with true <- is_tuple(value) and tuple_size(value) > 0,
         [tag | given] = Tuple.to_list(value),
         %{fields: fields} when length(fields) == length(given) <- constructor(plan, name, tag) do
      Enum.all?(Enum.zip(given, fields), fn {v, {_field, type}} ->
        of_type?(v, Plan.type(plan, type), plan)
      end)
    else
      _no -> false
    end
  end

  defp of_type?(value, {:list, name}, plan) do
    [%{fields: [{_head, element}, _tail]}] = Schema.constructors(plan.schema, name)
    element = Plan.type(plan, element)

    is_list(value) and not List.improper?(value) and
      Enum.all?(value, &of_type?(&1, element, plan))
  end

  defp of_type?(value, type, _plan), do: is_integer(value) and Value.fits?(value, type)

  # Adds rows to a relation: the relation, and the rows that are new to
  # it. A lattice relation takes a row whose lattice value is better
  # than the one it holds for the row's other columns, in its place.
  defp add(relation, rows) do
    Enum.reduce(rows, {relation, []}, fn row, {relation, added} ->
      cond do
        is_map_key(relation.rows, row) ->
          {relation, added}

        relation.lattice == nil ->
          {insert(relation, row), [row | added]}

        true ->
          {at, direction} = relation.lattice
          witnesses = relation.witnesses

          group =
            for {value, index} <- Enum.with_index(row),
                index != at and index not in witnesses,
                do: value

          case relation.best do
            %{^group => held} ->
              if better?(row, held, at, direction, witnesses) do
                relation = relation |> delete(held) |> insert(row)
                {%{relation | best: Map.put(relation.best, group, row)}, [row | added]}
              else
                {relation, added}
              end

            _none ->
              relation = insert(relation, row)
              {%{relation | best: Map.put(relation.best, group, row)}, [row | added]}
          end
      end
    end)
  end

  # A row is better than the one held for its key when its lattice
  # value is, or when the two values are one and its witnesses are less,
  # compared in the columns' order.
  defp better?(row, held, at, direction, witnesses) do
    case {Value.compare(Enum.at(row, at), Enum.at(held, at)), direction} do
      {:eq, _direction} -> Value.compare_all(at(row, witnesses), at(held, witnesses)) == :lt
      {:lt, :min} -> true
      {:gt, :max} -> true
      {_worse, _direction} -> false
    end
  end

  defp insert(relation, row) do
    indexes =
      Map.new(relation.indexes, fn {positions, index} ->
        {positions, Map.update(index, at(row, positions), [row], &[row | &1])}
      end)

    %{relation | rows: Map.put(relation.rows, row, true), indexes: indexes}
  end

  defp delete(relation, row) do
    indexes =
      Map.new(relation.indexes, fn {positions, index} ->
        {positions, Map.update!(index, at(row, positions), &List.delete(&1, row))}
      end)

    %{relation | rows: Map.delete(relation.rows, row), indexes: indexes}
  end

  defp at(row, positions), do: Enum.map(positions, &Enum.at(row, &1))

  # ---------------------------------------------------------------------------
  # One stratum
  # ---------------------------------------------------------------------------

  # A stratum that holds a relation with a preference is solved in
  # whole rounds, in either mode: which rows stand is said of the rows a
  # round's tiers derive (`preferred_round/4`), and no round's rows are
  # added to the last's. Outside a recursion the first round is the
  # answer.
  defp stratum(%{prefer: [_ | _]} = stratum, db, plan, ctx) do
    base = Map.take(db, stratum.relations)

    if stratum.recursive do
      round = %{
        rules: stratum.rules,
        base: base,
        stratum: stratum,
        plan: plan,
        returns: true,
        max_rounds: ctx.max_rounds
      }

      whole_rounds(db, %{}, round, 0)
    else
      within_limits(preferred_round(stratum, db, base, plan), stratum, plan)
    end
  end

  defp stratum(stratum, db, plan, ctx) do
    {once, recursive} = Enum.split_with(stratum.rules, &(&1.deltas == []))

    # Rules that read nothing of the stratum are evaluated once. Their
    # rows and the stratum's seeds are what every round starts from.
    derived = Enum.reduce(once, %{}, &derive(&1.full, &1, db, %{}, &2))
    {db, _added} = merge(db, derived, plan)
    base = Map.take(db, stratum.relations)

    lattice = Enum.any?(stratum.relations, &(plan.relations[&1].lattice != nil))

    round = %{
      rules: recursive,
      base: base,
      stratum: stratum,
      plan: plan,
      returns: lattice,
      max_rounds: ctx.max_rounds
    }

    with {:ok, db} <- within_limits(db, stratum, plan) do
      cond do
        recursive == [] ->
          {:ok, db}

        ctx.naive ->
          whole_rounds(db, %{}, round, 0)

        # Adding alone is the answer where no row can be replaced. A
        # recursion through a lattice is finished by whole rounds, which
        # drop what only a replaced value derived.
        lattice ->
          with {:ok, db} <- adding_rounds(db, rows(db, stratum.relations), round, 0),
               do: whole_rounds(db, %{}, round, 0)

        true ->
          adding_rounds(db, rows(db, stratum.relations), round, 0)
      end
    end
  end

  # One round of a stratum that holds a preference, as the preference
  # is written (`prefer.keeps`): every rule's rows over the relations of
  # the round before, and of a relation with a preference those that
  # some tier derives with no earlier tier deriving a row of their
  # group. `base` is the stratum's relations before any round: their
  # input rows and facts, which are of tier 0.
  #
  # The checker refuses a preference derived inside a recursion
  # (`prefer.refused`). Of a program it did not hold, the rounds are
  # all there is: they may never settle, and the solve says so
  # (`:no_fixpoint`).
  defp preferred_round(stratum, db, base, plan) do
    by_tier =
      stratum.rules
      |> Enum.group_by(& &1.tier)
      |> Map.put_new(0, [])
      |> Enum.sort()
      |> Enum.map(fn {tier, rules} ->
        {tier, Enum.reduce(rules, %{}, &derive(&1.full, &1, db, %{}, &2))}
      end)

    Enum.reduce(stratum.relations, Map.merge(db, base), fn key, db ->
      # The rows each tier derives, earliest first.
      tiers =
        for {tier, derived} <- by_tier do
          seeds = if tier == 0, do: Map.keys(base[key].rows), else: []
          seeds ++ Map.get(derived, key, [])
        end

      # Outside a recursion a row a later tier derives for a group an
      # earlier one reaches is not kept, and its values were built all
      # the same. Inside one the later rule holds only where no earlier
      # rule's condition does, and builds nothing elsewhere.
      db = if stratum.recursive, do: db, else: built(db, key, Enum.concat(tiers), plan)
      {db, _added} = merge(db, %{key => standing(tiers, plan.relations[key].prefer)}, plan)
      db
    end)
  end

  # Of the rows each tier derives, those that stand: every row of a
  # relation with no preference, and of one with a preference each row
  # no earlier tier has a row of the group of.
  defp standing(tiers, nil), do: Enum.concat(tiers)

  defp standing(tiers, by) do
    {kept, _groups} =
      Enum.flat_map_reduce(tiers, %{}, fn rows, earlier ->
        kept = Enum.reject(rows, &is_map_key(earlier, at(&1, by)))
        {kept, Enum.reduce(rows, earlier, &Map.put(&2, at(&1, by), true))}
      end)

    kept
  end

  defp rows(db, relations), do: Map.new(relations, &{&1, Map.keys(db[&1].rows)})

  # One round of the stratum's recursive rules: each rule once for each
  # of its atoms that reads the stratum, that atom reading `delta`.
  defp round(db, delta, round) do
    for rule <- round.rules, steps <- rule.deltas, reduce: %{} do
      derived -> derive(steps, rule, db, delta, derived)
    end
  end

  # The semi-naive rounds: `delta` is what the last round added, and a
  # round's rows are added to the relations. Done when a round adds
  # nothing. `taken` counts the rounds so far.
  defp adding_rounds(db, delta, round, taken) do
    if Enum.all?(delta, fn {_key, rows} -> rows == [] end) do
      {:ok, db}
    else
      within_rounds!(taken, round)
      {db, added} = merge(db, round(db, delta, round), round.plan)

      with {:ok, db} <- within_limits(db, round.stratum, round.plan),
           do: adding_rounds(db, added, round, taken + 1)
    end
  end

  # A recursion that has no last round (it builds a longer string each
  # time, or improves a lattice value for ever) is given up by a count of
  # its rounds, which is the same on every machine.
  defp within_rounds!(taken, %{max_rounds: max} = round) do
    if max != :infinity and taken >= max do
      raise Error,
        kind: :no_fixpoint,
        message:
          "the recursion of #{Enum.map_join(round.stratum.relations, ", ", &"`#{&1}`")} is not " <>
            "solved after #{max} rounds (`:max_rounds`)"
    end
  end

  # The naive rounds, which are the semantics as written: the delta is
  # every row, and a round's relations are the base and what the rules
  # derive from the round before, and nothing else of it. Done when a
  # round equals the one before. A round that equals an earlier one
  # instead will never be done. `seen` holds the rounds so far, a plain
  # map as a set: dialyzer reads a `MapSet` threaded through this
  # recursion as a broken opaque term.
  defp whole_rounds(db, seen, round, taken) do
    within_rounds!(taken, round)
    relations = round.stratum.relations
    next = whole_round(db, round)

    with {:ok, next} <- within_limits(next, round.stratum, round.plan) do
      cond do
        Enum.all?(relations, &(next[&1].rows == db[&1].rows)) ->
          {:ok, db}

        # With no lattice and no preference a round only adds rows, and
        # cannot come back.
        not round.returns ->
          whole_rounds(next, seen, round, taken + 1)

        true ->
          digest = digest(next, relations)

          if is_map_key(seen, digest) do
            raise Error,
              kind: :no_fixpoint,
              message:
                "the recursion of #{Enum.map_join(relations, ", ", &"`#{&1}`")} comes back to " <>
                  "rows it has held before, and never settles"
          end

          whole_rounds(next, Map.put(seen, digest, true), round, taken + 1)
      end
    end
  end

  defp whole_round(db, %{stratum: %{prefer: [_ | _]} = stratum} = round),
    do: preferred_round(stratum, db, round.base, round.plan)

  defp whole_round(db, round) do
    derived = round(db, rows(db, round.stratum.relations), round)
    {next, _added} = merge(Map.merge(db, round.base), derived, round.plan)
    next
  end

  defp digest(db, relations) do
    held = for relation <- relations, do: db[relation].rows |> Map.keys() |> Enum.sort()
    :crypto.hash(:sha256, :erlang.term_to_binary(held))
  end

  # Adds what a round derived, and says what of it was new. Every row
  # derived builds its values, whether or not its relation keeps it.
  defp merge(db, derived, plan) do
    Enum.reduce(derived, {db, %{}}, fn {key, rows}, {db, added} ->
      db = built(db, key, rows, plan)
      {relation, new} = add(db[key], rows)
      {Map.put(db, key, relation), Map.put(added, key, new)}
    end)
  end

  defp within_limits(db, stratum, plan) do
    # Only a relation some rule derives is held to its limit.
    exceeded =
      for key <- Enum.uniq(Enum.map(stratum.rules, & &1.head)),
          %{limit: limit, name: name} = plan.relations[key],
          limit != nil,
          rows = map_size(db[key].rows),
          rows > limit,
          do: %{relation: name, limit: limit, rows: rows}

    # The rows held are handed back with the stop: what an engine that
    # publishes at a limit would write of them.
    case exceeded do
      [] -> {:ok, db}
      [first | _] -> {:limit, first, db}
    end
  end

  # ---------------------------------------------------------------------------
  # One rule
  # ---------------------------------------------------------------------------

  # Every row the rule's head has over the bindings its steps give, added
  # to `derived`.
  defp derive(steps, rule, db, delta, derived) do
    env = %{db: db, delta: delta, max_value_size: rule.max_value_size}

    rows =
      run(steps, %{}, env, [], fn binding, rows ->
        case values(rule.args, binding, env) do
          :none -> rows
          row -> [row | rows]
        end
      end)

    if rows == [], do: derived, else: Map.update(derived, rule.head, rows, &(rows ++ &1))
  end

  defp run([], binding, _env, acc, found), do: found.(binding, acc)

  defp run([{:scan, relation, source, columns, positions} | rest], binding, env, acc, found) do
    rows =
      case source do
        :delta -> Map.get(env.delta, relation, [])
        :full -> lookup(env.db[relation], columns, positions, binding)
      end

    Enum.reduce(rows, acc, fn row, acc ->
      case read(columns, row, binding, env) do
        :no -> acc
        binding -> run(rest, binding, env, acc, found)
      end
    end)
  end

  # A negated atom holds when no row is one its arguments spell. A term
  # among them that is no constant is matched against each row an index
  # finds, and a term with no value makes the atom hold for nothing.
  defp run([{:absent, relation, columns, positions} | rest], binding, env, acc, found) do
    rows = lookup(env.db[relation], columns, positions, binding)

    absent =
      if Enum.any?(columns, &match?({:match, _}, &1)) do
        # With no row to match, nothing has asked whether the terms have
        # values: one that has none holds of nothing here too.
        valued?(columns, binding, env) and
          Enum.reduce_while(rows, true, fn row, true ->
            case read(columns, row, binding, env) do
              :no -> {:cont, true}
              :none -> {:halt, false}
              _matched -> {:halt, false}
            end
          end)
      else
        rows == []
      end

    if absent, do: run(rest, binding, env, acc, found), else: acc
  end

  defp run([{:test, op, left, right} | rest], binding, env, acc, found) do
    with left when left != :none <- value(left, binding, env),
         right when right != :none <- value(right, binding, env),
         true <- compare(op, left, right) do
      run(rest, binding, env, acc, found)
    else
      _no -> acc
    end
  end

  defp run([{:string, op, negated, left, right} | rest], binding, env, acc, found) do
    with right when right != :none <- value(right, binding, env),
         {:ok, holds} <- string(op, left, right, binding, env),
         true <- holds != negated do
      run(rest, binding, env, acc, found)
    else
      _no -> acc
    end
  end

  defp run([{:unify, pattern, expr} | rest], binding, env, acc, found) do
    with value when value != :none <- value(expr, binding, env),
         binding when binding not in [:no, :none] <- unify(pattern, value, binding, env) do
      run(rest, binding, env, acc, found)
    else
      _no -> acc
    end
  end

  # A value held apart from a term: it holds where the value is none the
  # term spells, and binds nothing.
  defp run([{:apart, pattern, expr} | rest], binding, env, acc, found) do
    with value when value != :none <- value(expr, binding, env),
         :no <- unify(pattern, value, binding, env) do
      run(rest, binding, env, acc, found)
    else
      _spelled_or_no_value -> acc
    end
  end

  # A range holds for each whole number from `low` toward `high`, and not
  # for `high`: it gives its variable each, or tests the value it has.
  defp run([{:range, target, low, high, type} | rest], binding, env, acc, found) do
    with low when low != :none <- value(low, binding, env),
         high when high != :none <- value(high, binding, env),
         true <- Value.range?(low, high, type) do
      case target do
        {:test, tested} ->
          case value(tested, binding, env) do
            :none ->
              acc

            tested ->
              if Value.in_range?(tested, low, high),
                do: run(rest, binding, env, acc, found),
                else: acc
          end

        {:bind, var} ->
          low
          |> Value.range(high)
          |> Enum.reduce(acc, fn value, acc ->
            run(rest, Map.put(binding, var, value), env, acc, found)
          end)
      end
    else
      _no_value -> acc
    end
  end

  defp run([{:aggregate, var, op, target, steps, locals, type} | rest], binding, env, acc, found) do
    # The distinct bindings of the variables the aggregate's body names.
    matches =
      run(steps, binding, env, %{}, fn inner, matches ->
        case target && value(target, inner, env) do
          :none -> matches
          value -> Map.put(matches, Enum.map(locals, &Map.fetch!(inner, &1)), value)
        end
      end)

    case aggregate(op, Map.values(matches), type) do
      :none -> acc
      value -> run(rest, Map.put(binding, var, value), env, acc, found)
    end
  end

  # Whether every value a negated atom's terms compute has a value.
  defp valued?(columns, binding, env) do
    Enum.all?(columns, fn
      {:match, pattern} -> pattern_valued?(pattern, binding, env)
      _plain -> true
    end)
  end

  defp pattern_valued?({:value, expr}, binding, env), do: value(expr, binding, env) != :none

  defp pattern_valued?({kind, patterns}, binding, env) when kind == :tuple,
    do: Enum.all?(patterns, &pattern_valued?(&1, binding, env))

  defp pattern_valued?({:union, _tag, patterns}, binding, env),
    do: Enum.all?(patterns, &pattern_valued?(&1, binding, env))

  defp pattern_valued?({:cons, head, tail}, binding, env),
    do: pattern_valued?(head, binding, env) and pattern_valued?(tail, binding, env)

  defp pattern_valued?(skip_or_bind, _binding, _env) when skip_or_bind == :skip, do: true
  defp pattern_valued?({:bind, _name}, _binding, _env), do: true

  defp aggregate(:count, values, type),
    do: Value.sum(Enum.map(values, fn _ -> 1 end), type)

  defp aggregate(:sum, values, type), do: Value.sum(values, type)
  defp aggregate(_least_or_greatest, [], _type), do: :none
  defp aggregate(:min, values, _type), do: Value.least(values)
  defp aggregate(:max, values, _type), do: Value.greatest(values)

  defp lookup(relation, _columns, [], _binding), do: Map.keys(relation.rows)

  defp lookup(relation, columns, positions, binding) do
    key =
      Enum.map(positions, fn position ->
        case Enum.at(columns, position) do
          {:const, value} -> value
          {:check, name} -> Map.fetch!(binding, name)
        end
      end)

    Map.get(Map.fetch!(relation.indexes, positions), key, [])
  end

  # A row read against an atom's columns: the binding with the atom's
  # variables, or `:no` when the row is not one the atom matches.
  defp read([], [], binding, _env), do: binding
  defp read([:skip | columns], [_value | row], binding, env), do: read(columns, row, binding, env)

  defp read([{:const, constant} | columns], [value | row], binding, env),
    do: if(value == constant, do: read(columns, row, binding, env), else: :no)

  defp read([{:bind, name} | columns], [value | row], binding, env),
    do: read(columns, row, Map.put(binding, name, value), env)

  defp read([{:match, pattern} | columns], [value | row], binding, env) do
    case unify(pattern, value, binding, env) do
      :no -> :no
      :none -> :none
      binding -> read(columns, row, binding, env)
    end
  end

  defp read([{_check_or_same, name} | columns], [value | row], binding, env),
    do: if(Map.fetch!(binding, name) == value, do: read(columns, row, binding, env), else: :no)

  # A pattern against a value: the binding with the pattern's variables,
  # `:no` when the value is not one the pattern spells, or `:none` when a
  # part of the pattern has no value to compare.
  defp unify(:skip, _value, binding, _env), do: binding
  defp unify({:bind, name}, value, binding, _env), do: Map.put(binding, name, value)

  defp unify({:value, expr}, value, binding, env) do
    case value(expr, binding, env) do
      :none -> :none
      ^value -> binding
      _other -> :no
    end
  end

  defp unify({:union, tag, patterns}, value, binding, env)
       when is_tuple(value) and tuple_size(value) == length(patterns) + 1 and
              elem(value, 0) == tag do
    [_tag | fields] = Tuple.to_list(value)
    unify_all(patterns, fields, binding, env)
  end

  defp unify({:union, _tag, _patterns}, _value, _binding, _env), do: :no

  defp unify({:cons, head, tail}, [value | rest], binding, env),
    do: unify_all([head, tail], [value, rest], binding, env)

  defp unify({:cons, _head, _tail}, _value, _binding, _env), do: :no

  defp unify({:tuple, patterns}, value, binding, env)
       when is_tuple(value) and tuple_size(value) == length(patterns),
       do: unify_all(patterns, Tuple.to_list(value), binding, env)

  defp unify({:tuple, _patterns}, _value, _binding, _env), do: :no

  defp unify_all(patterns, values, binding, env) do
    patterns
    |> Enum.zip(values)
    |> Enum.reduce_while(binding, fn {pattern, value}, binding ->
      case unify(pattern, value, binding, env) do
        failed when failed in [:no, :none] -> {:halt, failed}
        binding -> {:cont, binding}
      end
    end)
  end

  defp compare(:eq, left, right), do: left == right
  defp compare(:ne, left, right), do: left != right
  defp compare(:lt, left, right), do: Value.compare(left, right) == :lt
  defp compare(:le, left, right), do: Value.compare(left, right) != :gt
  defp compare(:gt, left, right), do: Value.compare(left, right) == :gt
  defp compare(:ge, left, right), do: Value.compare(left, right) != :lt

  defp string(:contains, needle, haystack, binding, env) do
    case value(needle, binding, env) do
      :none -> :none
      needle -> {:ok, Value.contains?(needle, haystack)}
    end
  end

  # A pattern that is a constant was compiled with the plan.
  defp string(:match, {:ok, _compiled} = pattern, text, _binding, _env),
    do: {:ok, Value.match?(pattern, text)}

  defp string(:match, :invalid, _text, _binding, _env), do: {:ok, false}

  defp string(:match, pattern, text, binding, env) do
    case value(pattern, binding, env) do
      :none -> :none
      source -> {:ok, Value.match?(Value.pattern(source), text)}
    end
  end

  # ---------------------------------------------------------------------------
  # Expressions
  # ---------------------------------------------------------------------------

  # The values of expressions, or `:none` when any has none.
  defp values(exprs, binding, env) do
    Enum.reduce_while(exprs, [], fn expr, acc ->
      case value(expr, binding, env) do
        :none -> {:halt, :none}
        value -> {:cont, [value | acc]}
      end
    end)
    |> case do
      :none -> :none
      reversed -> Enum.reverse(reversed)
    end
  end

  defp value({:const, value}, _binding, _env), do: value
  defp value({:var, name}, binding, _env), do: Map.fetch!(binding, name)

  defp value({:arith, op, type, left, right}, binding, env) do
    with left when left != :none <- value(left, binding, env),
         right when right != :none <- value(right, binding, env) do
      Value.arith(op, type, left, right)
    end
  end

  defp value({:tuple, elements}, binding, env) do
    case values(elements, binding, env) do
      :none -> :none
      values -> List.to_tuple(values)
    end
  end

  defp value({:construct, tag, fields}, binding, env) do
    case values(fields, binding, env) do
      :none -> :none
      values -> sized!(List.to_tuple([tag | values]), env)
    end
  end

  defp value({:cons, head, tail}, binding, env) do
    with head when head != :none <- value(head, binding, env),
         tail when tail != :none <- value(tail, binding, env) do
      sized!([head | tail], env)
    end
  end

  defp value({:convert, name, from, arg}, binding, env) do
    case value(arg, binding, env) do
      :none -> :none
      value -> convert(name, value, from)
    end
  end

  defp value({:extremum, which, args}, binding, env) do
    case values(args, binding, env) do
      :none -> :none
      values when which == :min -> Value.least(values)
      values when which == :max -> Value.greatest(values)
    end
  end

  defp value({:hash128, args}, binding, env) do
    case values(Enum.map(args, &elem(&1, 1)), binding, env) do
      :none ->
        :none

      values ->
        args
        |> Enum.zip_with(values, fn {id?, _expr}, value ->
          if id?, do: {:id, value}, else: value
        end)
        |> Values.hash128()
    end
  end

  defp value({:call, name, args}, binding, env) do
    case values(args, binding, env) do
      :none -> :none
      values -> call(name, values)
    end
  end

  defp convert("to_string", value, from), do: Value.to_string(value, from)
  defp convert("to_float", value, from), do: Value.to_float(value, from)
  defp convert("trunc", value, _from), do: Value.truncate(value)

  defp call("cat", parts), do: IO.iodata_to_binary(parts)
  defp call("strlen", [text]), do: Value.strlen(text)
  defp call("to_number", [text]), do: Value.to_number(text)
  defp call("substr", [text, start, len]), do: Value.substr(text, start, len)
  defp call("hash", values), do: Values.hash(values)
  defp call("id_with", [id, width, low]), do: Values.id_with(id, width, low)
  defp call("id_low", [id]), do: Values.id_low(id)

  # A value a rule built, or the solve's end where it has more parts
  # than the solve allows. The walk stops where the allowance does, so
  # a value that shares its parts costs no more to refuse than the
  # allowance.
  defp sized!(value, %{max_value_size: :infinity}), do: value

  defp sized!(value, %{max_value_size: size}) do
    if parts(value, size) < 0 do
      raise Error,
        kind: :value_size,
        message:
          "a rule built a value of more than #{size} parts: a recursion that holds a value " <>
            "inside the next more than once doubles it each round (`:max_value_size`)"
    end

    value
  end

  # What is left of an allowance of parts once a value's are taken from
  # it, negative as soon as it is spent.
  defp parts(_value, left) when left < 0, do: left
  defp parts([head | tail], left), do: parts(tail, parts(head, left - 1))

  defp parts(value, left) when is_tuple(value),
    do: value |> Tuple.to_list() |> Enum.reduce(left - 1, &parts/2)

  defp parts(_scalar, left), do: left - 1
end
