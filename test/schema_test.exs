defmodule Argus.SchemaTest do
  use ExUnit.Case, async: true

  alias Argus.Schema

  describe "the concern modules" do
    defp concerns do
      for mod <- Application.spec(:argus_beam, :modules),
          String.starts_with?(Atom.to_string(mod), "Elixir.Argus.Schema."),
          Code.ensure_loaded?(mod),
          function_exported?(mod, :relations, 0),
          do: mod
    end

    test "declare every relation once, with the flags in_process_only/0 reads" do
      declared = Enum.flat_map(concerns(), & &1.relations())
      names = Enum.map(declared, & &1.name)

      assert Enum.sort(names) == Enum.sort(Schema.names())
      assert names -- Enum.uniq(names) == []

      flagged = for %{in_process: true, name: name} <- declared, do: name
      assert Enum.sort(flagged) == Enum.sort(Schema.in_process_only())
      assert Enum.all?(flagged, &(Schema.fetch(&1) |> elem(1) |> Map.fetch!(:layer) == 1))
    end

    test "each declares one layer" do
      for mod <- concerns() do
        assert [_layer] = mod.relations() |> Enum.map(& &1.layer) |> Enum.uniq(), inspect(mod)
      end
    end
  end

  describe "all/0" do
    test "returns a non-empty list of relations" do
      assert [_ | _] = Schema.all()
    end

    test "every relation has required keys" do
      for rel <- Schema.all() do
        assert is_atom(rel.name), "relation name must be an atom: #{inspect(rel)}"
        assert rel.layer in [1, 2, 3, 4], "layer must be 1 to 4: #{inspect(rel.name)}"
        assert is_list(rel.fields), "fields must be a list: #{inspect(rel.name)}"
        assert rel.fields != [], "fields must be non-empty: #{inspect(rel.name)}"
        assert is_binary(rel.doc), "doc must be a string: #{inspect(rel.name)}"
      end
    end

    test "every field has valid structure" do
      types = MapSet.new(Schema.types(), & &1.name)

      for rel <- Schema.all(), {fname, ftype, fdoc} <- rel.fields do
        assert is_atom(fname),
               "field name must be an atom: #{inspect(rel.name)}.#{inspect(fname)}"

        # A kind, a value of a union type the schema declares, or a word
        # of a closed type it declares.
        known? =
          case ftype do
            {:value, type} -> MapSet.member?(types, type)
            {:one_of, type} -> Enum.any?(Schema.closed(), &(&1.name == type))
            kind -> kind in [:symbol, :number, :int64, :instr_id, :func_id, :label, :module_name]
          end

        assert known?,
               "unknown field type #{inspect(ftype)}: #{inspect(rel.name)}.#{inspect(fname)}"

        assert is_binary(fdoc) and fdoc != "",
               "field doc must be a non-empty string: #{inspect(rel.name)}.#{inspect(fname)}"
      end
    end

    test "relation names are unique" do
      names = Enum.map(Schema.all(), & &1.name)
      assert names == Enum.uniq(names)
    end
  end

  describe "layer_1/0" do
    test "all relations have layer 1" do
      for rel <- Schema.layer_1() do
        assert rel.layer == 1
      end
    end
  end

  describe "layer_2/0" do
    test "all relations have layer 2" do
      for rel <- Schema.layer_2() do
        assert rel.layer == 2
      end
    end
  end

  describe "fetch/1" do
    test "returns {:ok, relation} for known names" do
      assert {:ok, %{name: :instruction}} = Schema.fetch(:instruction)
      assert {:ok, %{name: :function_def}} = Schema.fetch(:function_def)
    end

    test "returns :error for unknown names" do
      assert :error = Schema.fetch(:nonexistent)
    end
  end

  describe "names/0" do
    test "returns all relation names" do
      names = Schema.names()
      assert :instruction in names
      assert :function_def in names
      assert :supervisor in names
      assert :implements_behaviour in names
    end
  end
end
