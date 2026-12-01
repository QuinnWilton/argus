defmodule Argus.Test.ApiForms do
  @moduledoc """
  The forms of each call the tables name, and whether argus sees every
  one of them as the table means it to.

  A table of calls (`Argus.Rules.Clientlib.ApiTables` and the tables
  beside it) names a call by module, function and arity, in three
  columns or in one that holds the function (a `func_id`). A table whose
  `arity` column is an `arities` names a function at one arity
  (`arity(n)`) or at every one (`any_arity()`). One API has
  several such names: an arity for each argument it defaults, the
  Erlang function an Elixir wrapper is compiled to, the same function
  under the module it is also exported from. A table that lists some
  and not the others reports the same code differently by how it is
  spelled, which is how `spawn_api` came to miss the five-argument
  starts of `Task.Supervisor`.

  So the forms are derived, not listed by hand (`forms/0`):

  - `:listed`: each row of each table whose first three columns are a
    module, a name and an arity, or whose first column is a function.
  - `:sibling`: each other arity the module exports the function with,
    read from the module as compiled here.
  - `:twin`: the same function and arity under each module the table
    lists some other call under with the same columns (`GenServer` and
    `:gen_server`), where that module exports it.

  Each form becomes a function that makes the call and nothing else,
  all of them are compiled and solved once, and a form's verdict is
  whether a call of the table's relation is found in its function
  (`verdicts/1`): the call the compiler emitted for it, joined with the
  table as the rules join it, or the instruction a compiler writes for
  a call of the table's where it writes no call (`call_instruction`:
  `:maps.put/3` is a map update under OTP 28). A listed form with no such call names a
  call the compiler never emits under that name; a sibling or a twin
  with none is a spelling the table does not know.

  Whether an unlisted form should be listed is a judgement (an arity
  may take a node first, or no handle), so the test holds the
  disagreements against a list of named ones and fails on a new one,
  and on a listed one that no longer disagrees.
  """

  alias Argus.Test.Files
  alias Argus.Test.Metamorphic

  @typedoc """
  A table: the rule module that states it, its relation, how it names
  a call (`key`: in the three columns `mod`, `name` and `arity`, the
  arity a number; in those three, the arity an `arities`; or in the one
  named column that holds a function), and its rows, each with the call
  in its first three columns however the table holds it: a module, a
  name, and an arity or `:any` for a row of every arity.
  """
  @type table :: %{
          module: module(),
          relation: String.t(),
          key: :columns | :arities | {:function, String.t()},
          rows: [[term()]]
        }

  @typedoc """
  One way of spelling a call a table names: the table's relation, the
  module and function as the table spells them, an arity, and where
  the form comes from.
  """
  @type form :: %{
          relation: String.t(),
          mod: String.t(),
          name: String.t(),
          arity: non_neg_integer(),
          origin: :listed | :sibling | :twin
        }

  @typedoc """
  A form argus does not see as its table's: the form, and the calls
  its function was compiled to, each as `Mod.fun/arity`.
  """
  @type disagreement :: %{form: form(), compiled_to: [String.t()]}

  @doc """
  The tables of calls: every relation of a rule module under
  `Argus.Rules` whose first three columns are `mod`, `name` and
  `arity`, or whose first column is a function (`func_id`), with the
  facts the module states for it.
  """
  @spec tables() :: [table()]
  def tables do
    for module <- rule_modules(),
        ir = module.__herbrand__(:ir),
        %Herbrand.IR.Relation{name: relation, fields: fields} <- ir.statements,
        key = key(fields),
        rows = Map.get(Argus.Tables.rows(module), relation, []),
        rows != [] do
      %{module: module, relation: relation, key: key, rows: Enum.map(rows, &spread(key, &1))}
    end
  end

  # How a relation's columns name a call, or `nil` for one that names
  # none.
  defp key([%{name: "mod"}, %{name: "name"}, %{name: "arity", type: {:named, "arities"}} | _]),
    do: :arities

  defp key([%{name: "mod"}, %{name: "name"}, %{name: "arity"} | _rest]), do: :columns
  defp key([%{name: column, type: {:named, "func_id"}} | _rest]), do: {:function, column}
  defp key(_fields), do: nil

  # A row with its call in three columns: a function's column is read
  # as its ID (`Argus.Tables.rows/1`), and is spread into its parts.
  defp spread(:columns, [mod, name, arity | rest]) when is_integer(arity) and arity >= 0,
    do: [mod, name, arity | rest]

  # A table yet to say so with an `arities` writes -1 for every arity.
  defp spread(:columns, [mod, name, -1 | rest]), do: [mod, name, :any | rest]

  defp spread(:arities, [mod, name, {:arity, arity} | rest]), do: [mod, name, arity | rest]
  defp spread(:arities, [mod, name, {:any_arity} | rest]), do: [mod, name, :any | rest]

  defp spread({:function, _column}, [id | rest]) do
    {:mfa, mod, name, arity} = Argus.Values.function(id)
    [mod, name, arity | rest]
  end

  defp rule_modules do
    {:ok, modules} = :application.get_key(:argus_beam, :modules)

    for module <- Enum.sort(modules),
        String.starts_with?(Atom.to_string(module), "Elixir.Argus.Rules."),
        Code.ensure_loaded?(module),
        function_exported?(module, :__herbrand__, 1),
        do: module
  end

  @doc "Every form of every call the tables name (see the moduledoc), each once."
  @spec forms() :: [form()]
  def forms, do: Enum.flat_map(tables(), &forms/1)

  @doc "The forms of the calls one table names."
  @spec forms(table()) :: [form()]
  def forms(%{relation: relation, rows: rows}) do
    listed =
      for [mod, name, arity | _rest] <- rows,
          is_integer(arity),
          uniq: true,
          do: {mod, name, arity}

    # A row of every arity leaves no arity unlisted.
    open = for [mod, name, :any | _rest] <- rows, into: MapSet.new(), do: {mod, name}
    known = MapSet.new(listed)

    siblings =
      for {mod, name} <- Enum.uniq(for {mod, name, _arity} <- listed, do: {mod, name}),
          not MapSet.member?(open, {mod, name}),
          arity <- exported_arities(mod, name),
          not MapSet.member?(known, {mod, name, arity}),
          do: {mod, name, arity}

    twins =
      for {mod, twin} <- aliases(rows),
          [^mod, name, arity | _rest] <- rows,
          is_integer(arity),
          not MapSet.member?(known, {twin, name, arity}),
          not MapSet.member?(open, {twin, name}),
          arity in exported_arities(twin, name),
          uniq: true,
          do: {twin, name, arity}

    form = fn {mod, name, arity}, origin ->
      %{relation: relation, mod: mod, name: name, arity: arity, origin: origin}
    end

    Enum.map(listed, &form.(&1, :listed)) ++
      Enum.map(Enum.sort(siblings), &form.(&1, :sibling)) ++
      Enum.map(Enum.sort(twins -- siblings), &form.(&1, :twin))
  end

  # The pairs of modules a table lists one call under with the same
  # columns: each is the other's twin for the table's other calls.
  defp aliases(rows) do
    rows
    |> Enum.group_by(fn [_mod | rest] -> rest end, &hd/1)
    |> Enum.flat_map(fn {_call, mods} -> for a <- mods, b <- mods, a != b, do: {a, b} end)
    |> Enum.uniq()
  end

  # The arities a module exports a function with, as compiled here;
  # none for a module that is not loaded (another library's).
  defp exported_arities(mod, name) do
    module = Argus.Tables.module(mod)

    if Code.ensure_loaded?(module) do
      Enum.sort(for {^name, arity} <- exports(module), do: arity)
    else
      []
    end
  end

  defp exports(module),
    do:
      for(
        {function, arity} <- module.module_info(:exports),
        do: {Atom.to_string(function), arity}
      )

  @doc "A form as a reader spells it: `relation: Mod.fun/arity`."
  @spec show(form()) :: String.t()
  def show(form), do: "#{form.relation}: #{call(form)}"

  @doc "A form's call as a reader spells it: `Mod.fun/arity`."
  @spec call(form()) :: String.t()
  def call(%{mod: mod, name: name, arity: arity}), do: "#{mod}.#{name}/#{arity}"

  @doc """
  The forms argus does not see as their table's, in the forms' order:
  every form is compiled into a function that makes its call, the
  functions are solved once, and a form is kept when no call in its
  function is one of its table's.

  A form whose listed name is a macro makes no call a program could
  be written for, and is kept with nothing compiled.
  """
  @spec disagreements() :: [disagreement()]
  def disagreements do
    forms = forms()
    {macros, calls} = Enum.split_with(forms, &macro?/1)
    seen = verdicts(calls)

    for form <- forms, reduce: [] do
      acc ->
        cond do
          form in macros ->
            [%{form: form, compiled_to: []} | acc]

          form.relation in Map.fetch!(seen, form).relations ->
            acc

          true ->
            [%{form: form, compiled_to: Map.fetch!(seen, form).calls} | acc]
        end
    end
    |> Enum.reverse()
  end

  defp macro?(%{mod: mod, name: name, arity: arity}) do
    module = Argus.Tables.module(mod)

    Code.ensure_loaded?(module) and macro_exported?(module, String.to_atom(name), arity) and
      not function_exported?(module, String.to_atom(name), arity)
  end

  @typedoc "What argus sees in a form's function: the tables that name a call in it, and its calls."
  @type verdict :: %{relations: [String.t()], calls: [String.t()]}

  @doc """
  What argus sees in each form's function, from one solve of them all
  in the layer's throwaway store (`Argus.Test.Metamorphic.store/0`).
  """
  @spec verdicts([form()]) :: %{form() => verdict()}
  def verdicts(forms) do
    dir = Files.tmp_dir!("argus_api_forms")
    indexed = Enum.with_index(forms)

    beams =
      indexed
      |> Enum.group_by(fn {form, _index} -> form.relation end)
      |> Enum.map(fn {relation, forms} -> compile(relation, forms, dir) end)

    {:ok, rows} =
      Argus.analyze(Enum.sort(beams), {:rules, rules()}, store: Metamorphic.store())

    relations = by_function(rows["api_form_hit"], fn [relation, _function] -> relation end)

    calls =
      by_function(rows["api_form_call"], fn [_function, mod, name, arity] ->
        "#{mod}.#{name}/#{arity}"
      end)

    for {form, index} <- indexed, into: %{} do
      function = "form_#{index}"

      {form, %{relations: Map.get(relations, function, []), calls: Map.get(calls, function, [])}}
    end
  end

  # Rows by the name of the function each is about, a row's function
  # being the column that is a function's ID (`Mod:form_3/2`). A row
  # about another function is about one the compiler adds to every
  # module, and is left out.
  defp by_function(rows, value) do
    for row <- rows, function = form_function(row), reduce: %{} do
      acc -> Map.update(acc, function, [value.(row)], &[value.(row) | &1])
    end
    |> Map.new(fn {function, values} -> {function, Enum.sort(Enum.uniq(values))} end)
  end

  defp form_function(row) do
    Enum.find_value(row, fn column ->
      with true <- is_binary(column),
           [_all, function] <- Regex.run(~r/:(form_\d+)\/\d+$/, column) do
        function
      else
        _other -> nil
      end
    end)
  end

  # One module a table, each of its forms a function that hands its
  # parameters to the call.
  defp compile(relation, forms, dir) do
    module = Module.concat(Argus.Test.ApiForms.Program, Macro.camelize(relation))

    functions =
      for {form, index} <- forms do
        params = Macro.generate_arguments(form.arity, __MODULE__)
        target = Argus.Tables.module(form.mod)

        quote do
          def unquote(:"form_#{index}")(unquote_splicing(params)) do
            unquote({{:., [], [target, String.to_atom(form.name)]}, [], params})
          end
        end
      end

    quoted =
      quote do
        defmodule unquote(module) do
          @moduledoc false
          unquote_splicing(functions)
        end
      end

    # A form may call a function this build does not have (another
    # library's, another release's): the compiler says so, and the
    # call is compiled all the same.
    {[{^module, beam}], _diagnostics} =
      Code.with_diagnostics(fn -> Code.compile_quoted(quoted, "api_forms/#{relation}.ex") end)

    path = Path.join(dir, "#{module}.beam")
    File.write!(path, beam)
    :code.purge(module)
    :code.delete(module)
    path
  end

  @doc """
  The named disagreements a file lists: the file is a list of maps,
  each a reason and the forms it holds of, spelled as `show/1` spells
  them.
  """
  @spec read_exceptions(Path.t()) :: %{String.t() => String.t()}
  def read_exceptions(path) do
    {groups, _bindings} = Code.eval_file(path)
    for %{reason: reason, forms: forms} <- groups, form <- forms, into: %{}, do: {form, reason}
  end

  # ── The rules a form's verdict is read by ──────────────────────────

  # Built from the tables when first asked for, one rule a table, so
  # that a table added later is asked about without being named here.
  defp rules do
    Metamorphic.once(:api_form_rules, fn ->
      tables = tables()

      {:module, module, _binary, _exports} =
        Module.create(
          Argus.Test.ApiForms.Rules,
          quote do
            @moduledoc """
            Which calls are calls of which table: every call an
            instruction makes, as a call or as a BIF, joined with every
            table of calls by module, function and arity, as the rules
            that read a table join it (`Argus.Test.ApiForms`).
            """
            use Herbrand.Rules

            include Argus.Rules.Base

            unquote_splicing(
              for module <-
                    Enum.uniq(for %{key: key} = table <- tables, is_atom(key), do: table.module) do
                quote(do: include(unquote(module)))
              end
            )

            # A table that holds the function in one column is asked
            # about through a copy of its rows: its module may let no
            # other name it, or be a part of an analysis that stands
            # only within its program. Its rules join it on the whole
            # function, which the copy does as well.
            unquote_splicing(
              for %{key: {:function, _column}} = table <- tables do
                copy = copy(table)

                rows =
                  for [mod, name, arity | _rest] <- table.rows,
                      uniq: true,
                      do: quote(do: {{:mfa, unquote(mod), unquote(name), unquote(arity)}})

                quote do
                  relation unquote(copy)(callee: func_id)
                  facts [{unquote(copy), unquote(rows)}]
                end
              end
            )

            relation api_form_call(func: func_id, mod: symbol, name: symbol, arity: number)
            output api_form_call

            rule api_form_call(func: f, mod: m, name: n, arity: a),
              do: remote_call(caller: f, mod: m, func: n, arity: a)

            rule api_form_call(func: f, mod: m, name: n, arity: a),
              do: bif_call(caller: f, mod: m, func: n, arity: a)

            relation api_form_hit(relation: symbol, func: func_id)
            output api_form_hit

            unquote_splicing(Enum.map(tables, &hit_rules/1))
          end,
          Macro.Env.location(__ENV__)
        )

      module
    end)
  end

  defp copy(%{module: module, relation: relation}) do
    owner = module |> Module.split() |> List.last() |> Macro.underscore()
    String.to_atom("api_form_copy_#{owner}_#{relation}")
  end

  # The rules that say a form's function holds a call of the table's.
  defp hit_rules(%{relation: relation, key: :columns}) do
    table = String.to_atom(relation)

    quote do
      rule api_form_hit(unquote(relation), f) do
        api_form_call(func: f, mod: m, name: n, arity: a)
        unquote(table)(mod: m, name: n, arity: a)
      end

      rule api_form_hit(unquote(relation), f) do
        api_form_call(func: f, mod: m, name: n)
        unquote(table)(mod: m, name: n, arity: -1)
      end

      rule api_form_hit(unquote(relation), f) do
        unquote(table)(mod: m, name: n, arity: a)
        call_instruction(mod: m, name: n, arity: a, op: op)
        instruction(func: f, op: op)
      end
    end
  end

  # A row of every arity is of the call at whatever arity it has.
  defp hit_rules(%{relation: relation, key: :arities}) do
    table = String.to_atom(relation)

    quote do
      rule api_form_hit(unquote(relation), f) do
        api_form_call(func: f, mod: m, name: n, arity: a)
        unquote(table)(mod: m, name: n, arity: {:arity, a})
      end

      rule api_form_hit(unquote(relation), f) do
        api_form_call(func: f, mod: m, name: n)
        unquote(table)(mod: m, name: n, arity: {:any_arity})
      end

      rule api_form_hit(unquote(relation), f) do
        unquote(table)(mod: m, name: n, arity: {:arity, a})
        call_instruction(mod: m, name: n, arity: a, op: op)
        instruction(func: f, op: op)
      end
    end
  end

  # A function's column holds one arity, so no row is of every arity.
  defp hit_rules(%{relation: relation, key: {:function, _column}} = table) do
    copy = copy(table)

    quote do
      rule api_form_hit(unquote(relation), f) do
        api_form_call(func: f, mod: m, name: n, arity: a)
        unquote(copy)(callee: {:mfa, m, n, a})
      end

      rule api_form_hit(unquote(relation), f) do
        unquote(copy)(callee: {:mfa, m, n, a})
        call_instruction(mod: m, name: n, arity: a, op: op)
        instruction(func: f, op: op)
      end
    end
  end
end
