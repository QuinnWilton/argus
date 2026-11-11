defmodule Argus.CoreBudgetTest do
  @moduledoc """
  A module past the core program's budget: it is refused by itself, a
  module solved beside it is not, and both extraction paths keep the
  emitter's rows for it and say so in a row of `extraction_error`.

  The budget is the program's own (`limit` in `Argus.Rules.Core`), far
  above any module's rows. So the program is run here from a copy of
  the rules' tree in which `remote_call`'s limit is six rows
  (`:dl_root`, `Argus.Dl`), which is why this file is not async.
  """

  use ExUnit.Case, async: false

  alias Argus.Core
  alias Argus.Pipeline.Disassemble
  alias Argus.Transcript

  @moduletag :flowlog
  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    root = Path.join(dir, "dl")
    File.cp_r!(Argus.Dl.shipped(), root)
    program = Path.join(root, Core.program_file())
    text = File.read!(program)
    assert text =~ ~r/\.limitsize remote_call\(n=\d+\)/
    File.write!(program, Regex.replace(~r/(\.limitsize remote_call\(n=)\d+\)/, text, "\\g{1}6)"))

    Application.put_env(:argus_beam, :dl_root, root)
    on_exit(fn -> Application.delete_env(:argus_beam, :dl_root) end)

    beams =
      for {name, calls} <- [{CoreBudget.Small, 1}, {CoreBudget.Big, 6}], into: %{} do
        body =
          for n <- 1..calls do
            quote do: :erlang.display(unquote(n))
          end

        [{^name, beam}] =
          Code.compile_quoted(
            quote do
              defmodule unquote(name) do
                @moduledoc false
                def run do
                  unquote_splicing(body)
                  :ok
                end
              end
            end
          )

        :code.purge(name)
        :code.delete(name)
        path = Path.join(dir, "#{inspect(name)}.beam")
        File.write!(path, beam)
        {name, path}
      end

    %{beams: beams}
  end

  defp request(path) do
    {:ok, data} = Disassemble.disassemble_path(path)
    transcript = Transcript.new(data)
    Core.request(transcript.module, transcript.functions)
  end

  test "a batch past a limit is solved a module at a time, and only the module past it refused",
       %{beams: beams} do
    small = request(beams[CoreBudget.Small])
    big = request(beams[CoreBudget.Big])

    assert [{:ok, rows}, {:error, {:limitsize, "remote_call", _held, 6}}] =
             Core.solve_many([small, big])

    assert rows.remote_call =~ "CoreBudget.Small:run/0#"
    assert {:ok, ^rows} = Core.solve(small)
  end

  test "the pipeline keeps the emitter's rows for a refused module, and reports it",
       %{beams: beams} do
    assert {:ok, facts} =
             Argus.Pipeline.extract([beams[CoreBudget.Big], beams[CoreBudget.Small]], core: true)

    assert [["CoreBudget.Big", "core", message]] = facts.extraction_error
    assert message =~ "the core program was not solved for this module"
    assert message =~ "remote_call"

    by_module = Enum.group_by(facts.remote_call, fn [_id, caller | _] -> caller end)
    assert length(by_module["CoreBudget.Big:run/0"]) == 6
    assert length(by_module["CoreBudget.Small:run/0"]) == 1

    # The rows of the module that was refused are the emitter's.
    assert {:ok, emitted} = Argus.Pipeline.extract([beams[CoreBudget.Big]], core: false)
    big = Enum.filter(facts.remote_call, &String.starts_with?(hd(&1), "CoreBudget.Big:"))
    assert Enum.sort(big) == Enum.sort(emitted.remote_call)
    refute Map.has_key?(emitted, :extraction_error)
  end

  test "the query graph keeps the emitter's rows for a refused module, and reports it",
       %{beams: beams, tmp_dir: dir} do
    assert {:ok, facts} =
             Argus.Analysis.extract_facts(Map.values(beams), [:structure],
               store: Path.join(dir, "store"),
               core: true
             )

    on_exit(fn -> File.rm_rf(Path.dirname(facts)) end)

    rows = fn relation ->
      facts |> Path.join("#{relation}.facts") |> File.read!() |> Argus.Tsv.decode()
    end

    assert [["CoreBudget.Big", "core", message]] = rows.(:extraction_error)
    assert message =~ "the core program was not solved for this module"

    by_module = Enum.group_by(rows.(:remote_call), fn [_id, caller | _] -> caller end)
    assert length(by_module["CoreBudget.Big:run/0"]) == 6
    assert length(by_module["CoreBudget.Small:run/0"]) == 1
  end
end
