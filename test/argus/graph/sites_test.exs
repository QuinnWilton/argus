defmodule Argus.Graph.SitesTest do
  @moduledoc """
  The site tables of the graph: every instruction the facts name is
  found by its ID, with the parts its minting gave it, and a table holds
  no line.
  """

  use ExUnit.Case, async: true

  alias Argus.Graph.{FunctionPack, Pack, Sites}
  alias Argus.InstrId
  alias Argus.Test.Graph
  alias Roux.Runtime

  @moduletag :tmp_dir

  defp ids(db, key, relations) do
    {:ok, %{pack: pack}} = FunctionPack.module_facts(db, key)
    {:ok, chunks} = Pack.read_chunks(db, :module_facts, key, pack, relations)
    for {_relation, chunk} <- chunks, [id | _] <- Argus.Tsv.decode(chunk), do: id
  end

  test "every instruction a module's facts name is found, as its ID's parts" do
    paths = Graph.parity!()
    db = Graph.new_db(paths)
    sites = Sites.of_program(db, :test)

    found =
      for {_module, key} <- paths,
          id <- ids(db, key, [:line_info, :instr_at, :receive_start]),
          uniq: true do
        assert Argus.Sites.fetch(sites, id) == InstrId.parse(id)
        id
      end

    assert length(found) > 1_000
    assert Argus.Sites.fetch(sites, "dynamic") == :error
    assert Argus.Sites.fetch(sites, "") == :error
  end

  test "a module's fence is in the program's, and a module outside the program has no table" do
    paths = Graph.parity!()
    db = Graph.new_db(paths)
    key = paths |> Map.values() |> Enum.sort() |> hd()

    assert {:ok, table} = Runtime.query(db, :site_table, key)
    assert {Argus.Sites.fence(table), key} in Runtime.query(db, :site_fences, :test)

    assert {:error, {:external, "/no/such.beam"}} =
             Runtime.query(db, :site_table, "/no/such.beam")
  end

  # One Erlang module from forms, its function at a line of our choosing.
  defp beam!(dir, line, body) do
    forms = [
      {:attribute, 1, :module, :argus_sites_probe},
      {:attribute, 1, :export, [{:f, 1}]},
      {:function, line, :f, 1, [{:clause, line, [{:var, line, :X}], [], body.(line)}]}
    ]

    {:ok, :argus_sites_probe, beam} = :compile.forms(forms, [:debug_info])
    File.mkdir_p!(dir)
    path = Path.join(dir, "argus_sites_probe.beam")
    File.write!(path, beam)
    {path, %{argus_sites_probe: path}}
  end

  defp table(dir, line, body) do
    {path, paths} = beam!(dir, line, body)
    db = Graph.new_db(paths, store: :temporary)
    {:ok, table} = Runtime.query(db, :site_table, path)
    {table, Runtime.query(db, :site_fences, :test), path}
  end

  test "a table is the same across an edit that only moves lines, and moves with the code",
       %{tmp_dir: dir} do
    add = fn line -> [{:op, line, :+, {:var, line, :X}, {:integer, line, 1}}] end

    call = fn line ->
      [
        {:call, line, {:remote, line, {:atom, line, :lists}, {:atom, line, :reverse}},
         [{:var, line, :X}]}
      ]
    end

    {at_3, [{fence, _}], _} = table(Path.join(dir, "a"), 3, add)
    {at_30, [{^fence, _}], _} = table(Path.join(dir, "b"), 30, add)
    assert at_3 == at_30

    {other, _, _} = table(Path.join(dir, "c"), 3, call)
    refute other == at_3
  end
end
