defmodule Argus.TranscriptTest do
  use ExUnit.Case, async: true

  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript

  defp disassembled(module) do
    {:ok, [path]} = Disassemble.resolve_paths([module])
    {:ok, data} = Disassemble.disassemble_path(path)
    data
  end

  describe "new/1" do
    test "every function is canonical, in the module's order" do
      data = disassembled(Argus.Tsv)
      transcript = Transcript.new(data)

      assert transcript.module == Argus.Tsv

      assert Enum.map(transcript.functions, &{&1.name, &1.arity}) ==
               for({:function, name, arity, _entry, _instrs} <- data.functions, do: {name, arity})

      for function <- transcript.functions do
        labels = for {:label, label} <- function.instructions, do: label
        assert labels == Enum.to_list(1..length(labels)//1)
        assert function.entry in labels
        assert function.module == Argus.Tsv

        ranks = for {:line, rank} <- function.instructions, rank != 0, uniq: true, do: rank
        assert Enum.sort(ranks) == Enum.sort(Map.keys(function.lines))
      end
    end

    test "each function's labels read back as the labels the file numbers them" do
      for module <- [Argus.Tsv, :lists, Argus.Test.Fixtures.ClosureModule] do
        data = disassembled(module)
        transcript = Transcript.new(data)

        for {{:function, name, arity, entry, instructions}, function} <-
              Enum.zip(data.functions, transcript.functions) do
          file = for {:label, label} <- instructions, do: label
          own = for {:label, label} <- function.instructions, do: label

          assert Enum.map(own, &Transcript.Function.file_label(function, &1)) == file,
                 "#{inspect(module)}.#{name}/#{arity}"

          assert Transcript.Function.file_label(function, function.entry) == entry
        end

        # A module's labels are its functions' between them, each once.
        all = Enum.flat_map(transcript.functions, &Map.values(&1.labels))
        assert all == Enum.uniq(all)
      end
    end

    test "says which functions the module exports" do
      transcript = Transcript.new(disassembled(Argus.Tsv))

      assert Transcript.function(transcript, :encode, 1).exported?
      assert Enum.any?(transcript.functions, &(not &1.exported?))
      assert Transcript.function(transcript, :no_such_function, 9) == nil
    end

    test "a closure names the function it runs, whatever the module numbers it" do
      transcript = Transcript.new(disassembled(Argus.Test.Fixtures.ClosureModule))

      targets =
        for function <- transcript.functions,
            {:make_fun3, target, index, uniq, _dst, _env} <- function.instructions,
            do: {target, index, uniq}

      assert targets != []

      for {target, index, uniq} <- targets do
        assert {Argus.Test.Fixtures.ClosureModule, name, arity} = target
        assert Transcript.function(transcript, name, arity) != nil
        assert {index, uniq} == {0, 0}
      end
    end

    test "keeps the module's exports, attributes and imports as it was given them" do
      data = disassembled(Argus.Tsv)
      transcript = Transcript.new(data)

      assert transcript.exports == data.exports
      assert transcript.attributes == data.attributes
      assert transcript.imports == data.imports
    end
  end

  # The transcript moves to beam_spy, which knows nothing of argus: its
  # modules may name no module of argus's but their own, not in a call,
  # a struct or a literal.
  describe "the boundary" do
    defp transcript_modules do
      for module <- Application.spec(:argus_beam, :modules),
          name = Atom.to_string(module),
          name == "Elixir.Argus.Transcript" or
            String.starts_with?(name, "Elixir.Argus.Transcript."),
          do: module
    end

    defp atoms(module) do
      {:ok, {^module, [atoms: atoms, literals: literals]}} =
        :beam_lib.chunks(:code.which(module), [:atoms, :literals])

      Enum.map(atoms, fn {_index, atom} -> atom end) ++ term_atoms(literals, [])
    end

    defp term_atoms(term, acc) when is_atom(term), do: [term | acc]
    defp term_atoms([head | tail], acc), do: term_atoms(tail, term_atoms(head, acc))
    defp term_atoms(term, acc) when is_tuple(term), do: term_atoms(Tuple.to_list(term), acc)
    defp term_atoms(term, acc) when is_map(term), do: term_atoms(Map.to_list(term), acc)
    defp term_atoms(_term, acc), do: acc

    test "the transcript's modules are found" do
      modules = transcript_modules()

      for module <- [Transcript, Transcript.Function, Transcript.Layout] do
        assert module in modules
      end
    end

    test "no module of the transcript names a module of argus outside it" do
      for module <- transcript_modules(),
          atom <- atoms(module),
          name = Atom.to_string(atom),
          String.starts_with?(name, "Elixir.Argus"),
          not (name == "Elixir.Argus.Transcript" or
                 String.starts_with?(name, "Elixir.Argus.Transcript.")) do
        flunk("#{inspect(module)} names #{inspect(atom)}")
      end
    end
  end
end
