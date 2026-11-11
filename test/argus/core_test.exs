defmodule Argus.CoreTest do
  @moduledoc """
  `Argus.Core`: the core program solved for one module and for several
  in one engine, whose rows are told apart by module; callers of one
  moment sharing an engine; and what a refused module is reported as.
  """

  use ExUnit.Case, async: true

  alias Argus.Core
  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript

  @moduletag :flowlog

  @modules [
    Argus.Test.Fixtures.ClosureModule,
    Argus.Test.Fixtures.CallbackReceive.TimerFlush,
    Argus.Tsv,
    :proc_lib,
    :timer
  ]

  defp request(module) when is_atom(module) do
    {:ok, [path]} = Disassemble.resolve_paths([module])
    request(path)
  end

  defp request(path) when is_binary(path) do
    {:ok, data} = Disassemble.disassemble_path(path)
    transcript = Transcript.new(data)
    Core.request(transcript.module, transcript.functions)
  end

  # The engines `fun` starts in this process: each solve's number of
  # modules. Other tests' solves run in theirs, and are not counted.
  defp engines(fun) do
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:argus, :core, :solve],
      fn _event, measurements, _metadata, test ->
        if self() == test, do: send(test, {:engine, measurements.modules})
      end,
      self()
    )

    try do
      result = fun.()
      {result, drain([])}
    after
      :telemetry.detach(id)
    end
  end

  defp drain(seen) do
    receive do
      {:engine, modules} -> drain([modules | seen])
    after
      0 -> Enum.reverse(seen)
    end
  end

  describe "the program" do
    test "reads primitive relations and publishes fact relations named by an ID first" do
      assert Core.inputs() != []
      assert Core.inputs() -- Argus.Edb.relations() == []

      # A batch's rows are told apart by the module their first column
      # names: every published relation's must be an ID.
      for relation <- Core.published() do
        assert {:ok, [{_name, type} | _]} = Argus.Schema.columns(relation)
        assert type in [:instr_id, :func_id], inspect(relation)
      end

      assert byte_size(Core.digest()) == 32
      assert File.regular?(Argus.Dl.path(Core.program_file()))
    end
  end

  describe "request/2" do
    test "is a module's name as its IDs spell it, with the relations the program reads" do
      {name, inputs} = request(:timer)
      assert name == ":timer"
      assert Enum.sort(Map.keys(inputs)) == Enum.sort(Core.inputs())
      # Whatever the release compiled `sleep/1` to, its first row is its own.
      assert IO.iodata_to_binary(inputs.instr) =~ ~r/^:timer:sleep\/1#0\t:timer:sleep\/1\t\w+$/m
    end
  end

  describe "solve/2" do
    test "answers every published relation's rows of the module, as sorted lines" do
      assert {:ok, rows} = Core.solve(request(:timer))
      assert Enum.sort(Map.keys(rows)) == Enum.sort(Core.published())

      assert rows.remote_call =~
               ~r/^:timer:start_link\/0#\d+\t:timer:start_link\/0\t:gen_server\tstart_link\t4$/m

      for {_relation, bytes} <- rows, bytes != "" do
        lines = String.split(bytes, "\n", trim: true)
        assert String.ends_with?(bytes, "\n")
        assert lines == Enum.uniq(lines)
        assert Enum.all?(lines, &String.starts_with?(&1, ":timer:"))
      end
    end
  end

  describe "solve_many/2" do
    test "answers each module what it is answered alone, from one engine" do
      requests = Enum.map(@modules, &request/1)
      alone = Enum.map(requests, &Core.solve/1)
      assert Enum.all?(alone, &match?({:ok, _rows}, &1))

      {together, engines} = engines(fn -> Core.solve_many(requests) end)
      assert together == alone
      assert engines == [length(@modules)]
    end

    test "gives two requests of one name an engine each" do
      request = request(:timer)

      {answers, engines} =
        engines(fn -> Core.solve_many([request, request(:proc_lib), request]) end)

      assert [{:ok, rows}, {:ok, other}, {:ok, rows}] = answers
      assert other != rows
      assert Enum.sort(engines) == [1, 2]
    end

    test "answers nothing for no request" do
      assert Core.solve_many([]) == []
    end

    @tag :tmp_dir
    test "tells apart modules whose names begin alike, or hold a colon", %{tmp_dir: dir} do
      # `:core_names`, `:"core_names:b"` and `:"core_names:b:c"`: an ID of
      # the first begins `:core_names:`, and so does no ID of the others,
      # which `inspect/1` quotes.
      paths =
        for name <- [:core_names, :"core_names:b", :"core_names:b:c", CoreNames.Plain] do
          [{^name, beam}] =
            Code.compile_quoted(
              quote do
                defmodule unquote(name) do
                  @moduledoc false
                  def run(list), do: :lists.reverse(helper(list))
                  defp helper(list), do: Enum.map(list, &{unquote(name), &1})
                end
              end
            )

          :code.purge(name)
          :code.delete(name)
          path = Path.join(dir, "#{:erlang.phash2(name)}.beam")
          File.write!(path, beam)
          path
        end

      requests = Enum.map(paths, &request/1)

      assert Enum.map(requests, &elem(&1, 0)) ==
               [":core_names", ~s(:"core_names:b"), ~s(:"core_names:b:c"), "CoreNames.Plain"]

      alone = Enum.map(requests, &Core.solve/1)
      assert Core.solve_many(requests) == alone
      assert Core.solve_many(Enum.reverse(requests)) == Enum.reverse(alone)

      for {:ok, rows} <- alone do
        assert rows.remote_call != ""
        assert rows.local_call != ""
      end
    end
  end

  describe "solve_shared/1" do
    test "answers callers of one moment what each is answered alone" do
      # Each module three times over, so that some batch is asked for a
      # name it already holds.
      requests = Enum.map(@modules ++ @modules ++ @modules, &request/1)
      alone = Map.new(Enum.uniq(requests), &{elem(&1, 0), Core.solve(&1)})

      shared =
        requests
        |> Task.async_stream(&Core.solve_shared/1, max_concurrency: 15, timeout: 60_000)
        |> Enum.map(fn {:ok, answer} -> answer end)

      assert shared == Enum.map(requests, &Map.fetch!(alone, elem(&1, 0)))
    end
  end

  describe "refusal_rows/2" do
    test "is a row of extraction_error that names the module, the step and the reason" do
      rows = Core.refusal_rows(Demo.Big, {:limitsize, "remote_call", 300_000, 250_000})

      assert [["Demo.Big", "core", message]] = Argus.Tsv.decode(rows.extraction_error)
      assert message =~ "the core program was not solved for this module"
      assert message =~ "remote_call"
    end
  end
end
