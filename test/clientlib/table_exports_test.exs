defmodule Argus.Clientlib.TableExportsTest do
  @moduledoc """
  Every row of every table of calls names a function that exists: one
  the toolchain running the test exports, at the row's arity or, for a
  row of every arity, at some arity.

  A row that names no function matches no call a compiler writes, so
  nothing else notices it: a call to a function that does not exist
  compiles to itself, and `Argus.Clientlib.ApiFormsTest` sees it as its
  table's. Such rows were `File.rename/3`, `:erlang.cancel_timer/3`
  and the calls of the removed `:pg2`.

  The tables are found, not listed: every relation of a rule module
  under `Argus.Rules` that states facts and names a call, in columns
  `mod` and `name` (with an `arity` after them, or at every arity
  without one) or in a column that holds a function.

  A module is asked about where this toolchain ships it: Erlang/OTP's
  and Elixir's own applications, read from their directories, whether
  or not the test's code path holds them. A row of a library argus does
  not depend on (`Phoenix.PubSub`, `:ranch`) is not asked about: there
  is no one version of it to ask. A module both supported toolchains
  have dropped whole is not asked about either, which is this test's
  one blind spot.

  A call only a newer toolchain exports is listed with the toolchain it
  starts on in `test/clientlib/table_exports_exceptions.exs`, and is
  held to that: missing before it, exported from it on. A call an older
  compiler's modules still make is listed with the toolchain it is gone
  from, and must be missing from there on.
  """

  use ExUnit.Case, async: true

  @exceptions_file Path.expand("table_exports_exceptions.exs", __DIR__)
  @external_resource @exceptions_file
  @exceptions (
                {entries, _} = Code.eval_file(@exceptions_file)

                for entry <- entries,
                    call <- entry.calls,
                    into: %{},
                    do: {call, Map.take(entry, [:since, :until])}
              )

  test "every row of a table of calls names a function this toolchain exports" do
    shipped = shipped_modules()

    missing =
      for {relation, mod, name, arity} <- named_calls(),
          path = Map.get(shipped, Argus.Tables.module(mod)),
          path != nil,
          exports = exports(path),
          not exported?(exports, name, arity),
          call = "#{mod}.#{name}/#{arity}",
          not ahead?(Map.get(@exceptions, call)),
          do: "  #{relation}: #{call} (#{mod} exports #{name} at #{arities(exports, name)})\n"

    assert missing == [],
           "these rows name a function Elixir #{System.version()} on OTP " <>
             "#{System.otp_release()} does not export. Delete the row, or, where a " <>
             "newer toolchain exports the function, list it with that toolchain in " <>
             "#{Path.relative_to_cwd(@exceptions_file)}:\n" <> Enum.join(Enum.sort(missing))
  end

  test "a call listed as another toolchain's is missing on this one, or this is that one" do
    shipped = shipped_modules()
    named = MapSet.new(named_calls(), fn {_relation, mod, name, arity} -> {mod, name, arity} end)

    stale =
      for {mod, name, arity} <- named,
          call = "#{mod}.#{name}/#{arity}",
          ahead?(Map.get(@exceptions, call)),
          path = Map.get(shipped, Argus.Tables.module(mod)),
          path != nil,
          exported?(exports(path), name, arity),
          do: call

    unnamed =
      for {call, _since} <- @exceptions,
          not Enum.any?(named, fn {mod, name, arity} -> "#{mod}.#{name}/#{arity}" == call end),
          do: call

    assert stale == [],
           "exported here, where their entry says they are missing: #{inspect(stale)}"

    assert unnamed == [], "listed, and no table names them: #{inspect(unnamed)}"
  end

  test "the tables and the toolchain's modules are found" do
    calls = named_calls()
    relations = MapSet.new(calls, &elem(&1, 0))

    # Derived, so a table moved or a column renamed must not empty the
    # check unseen: a table of three columns, one whose arity is an
    # `arities`, one with a column before the call, one of no arity and
    # one that holds a function.
    for relation <- ~w(spawn_api propagator_api pubsub_uncounted store_operation_api fun_sink) do
      assert relation in relations, relation
    end

    shipped = shipped_modules()
    for module <- [:erlang, :mnesia, :ssl, File, Logger, Mix.Project], do: assert(shipped[module])
    refute shipped[Phoenix.PubSub]
  end

  # ── The calls the tables name ────────────────────────────────────

  # {relation, module, name, arity}: the module and the name as the
  # table spells them, the arity a number or `:any`.
  defp named_calls do
    for module <- rule_modules(),
        rows = Argus.Tables.rows(module),
        %Herbrand.IR.Relation{name: relation, fields: fields} <-
          module.__herbrand__(:ir).statements,
        row <- Map.get(rows, relation, []),
        call <- calls(fields, row),
        uniq: true,
        do: Tuple.insert_at(call, 0, relation)
  end

  defp rule_modules do
    {:ok, modules} = :application.get_key(:argus_beam, :modules)

    for module <- Enum.sort(modules),
        String.starts_with?(Atom.to_string(module), "Elixir.Argus.Rules."),
        Code.ensure_loaded?(module),
        function_exported?(module, :__herbrand__, 1),
        do: module
  end

  # The calls a row names: one in its `mod` and `name` columns, with the
  # `arity` after them where there is one, and one in each column that
  # holds a function.
  defp calls(fields, row) do
    columns = Enum.zip(fields, row)

    in_columns =
      for [{%{name: "mod"}, mod}, {%{name: "name"}, name}, after_name] <-
            Enum.chunk_every(columns, 3, 1, [nil]),
          is_binary(mod) and is_binary(name),
          do: {mod, name, arity(after_name)}

    in_functions =
      for {%{type: {:named, "func_id"}}, id} <- columns,
          {:mfa, mod, name, arity} <- [Argus.Values.function(id)],
          do: {mod, name, arity}

    in_columns ++ in_functions
  end

  defp arity({%{name: "arity"}, arity}) when is_integer(arity) and arity >= 0, do: arity
  defp arity({%{name: "arity"}, {:arity, arity}}), do: arity
  defp arity(_column), do: :any

  # ── What the toolchain exports ───────────────────────────────────

  # %{module => beam path}, for the modules of Erlang/OTP's and Elixir's
  # own applications.
  defp shipped_modules do
    otp = Path.join([List.to_string(:code.root_dir()), "lib", "*", "ebin", "*.beam"])
    elixir = Path.join([List.to_string(:code.lib_dir(:elixir)), "..", "*", "ebin", "*.beam"])

    for path <- Path.wildcard(otp) ++ Path.wildcard(elixir),
        into: %{},
        do: {path |> Path.basename(".beam") |> String.to_atom(), path}
  end

  defp exports(path) do
    {:ok, {_module, [exports: exports]}} = :beam_lib.chunks(String.to_charlist(path), [:exports])
    exports
  end

  # A macro is exported under `MACRO-name`, with the caller's
  # environment as one more argument.
  defp exported?(exports, name, :any), do: arities(exports, name) != []
  defp exported?(exports, name, arity), do: arity in arities(exports, name)

  defp arities(exports, name) do
    function = String.to_atom(name)
    macro = String.to_atom("MACRO-" <> name)

    Enum.sort(
      for({^function, arity} <- exports, do: arity) ++
        for({^macro, arity} <- exports, do: arity - 1)
    )
  end

  # Whether this toolchain lacks a listed call by its entry: the call
  # starts on a toolchain ahead of this one, or is gone from one this
  # one has reached.
  defp ahead?(nil), do: false
  defp ahead?(%{since: since}), do: Enum.any?(since, &before?/1)
  defp ahead?(%{until: until}), do: not Enum.any?(until, &before?/1)

  defp before?({:elixir, version}), do: Version.compare(System.version(), version) == :lt
  defp before?({:otp, release}), do: String.to_integer(System.otp_release()) < release
end
