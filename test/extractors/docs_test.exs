defmodule Argus.Extractors.DocsTest do
  use ExUnit.Case, async: true

  alias Argus.Extractors.Docs
  alias Argus.Test.Fixtures.ApiSurface

  defp hidden(input) do
    {:ok, facts} = Argus.Pipeline.extract([input], extractors: [Docs])
    facts = Argus.Test.Facts.decode(facts)
    facts |> Map.get(:doc_hidden, []) |> Enum.map(fn [func] -> func end) |> Enum.sort()
  end

  test "a @doc false function of a documented module, at each arity its defaults make" do
    assert hidden(ApiSurface) ==
             ["#{inspect(ApiSurface)}:describe/1", "#{inspect(ApiSurface)}:describe/2"]
  end

  test "every function of a @moduledoc false module, and no function the compiler adds" do
    expected =
      for fun <- ~w(event/1 keyword/1 keywords/1 orphan/1 param/1 rules/0 rules/1 word/1),
          do: "#{inspect(ApiSurface.Grammar)}:#{fun}"

    assert hidden(ApiSurface.Grammar) == expected
  end

  test "@impl true hides a callback" do
    assert hidden(ApiSurface.Plug) ==
             ["#{inspect(ApiSurface.Plug)}:call/2", "#{inspect(ApiSurface.Plug)}:init/1"]
  end

  # An Erlang module with no `-doc`, compiled without a Docs chunk.
  defp plain(name) do
    forms =
      for source <- [~c"-module(#{name}).", ~c"-export([f/1]).", ~c"f(X) -> X."] do
        {:ok, tokens, _} = :erl_scan.string(source)
        {:ok, form} = :erl_parse.parse_form(tokens)
        form
      end

    {:ok, _mod, bin} = :compile.forms(forms, [:binary])
    bin
  end

  test "a beam without a Docs chunk hides nothing" do
    assert hidden(plain(:argus_docs_test_plain)) == []
  end

  # Before OTP 29, `:beam_lib` says which file lacks a chunk by an atom
  # of its path, and a path longer than an atom may be raised
  # `system_limit` in place of the answer.
  @tag :tmp_dir
  test "nor does one at a path longer than an atom may be, and nothing fails", %{tmp_dir: dir} do
    deep = Path.join([dir, String.duplicate("a", 120), String.duplicate("b", 120)])
    File.mkdir_p!(deep)
    path = Path.join(deep, "argus_docs_test_deep.beam")
    File.write!(path, plain(:argus_docs_test_deep))
    assert String.length(path) > 255

    {:ok, facts} = Argus.Pipeline.extract([path], extractors: [Docs])
    assert Map.get(facts, :doc_hidden, []) == []
    assert Map.get(facts, :extraction_error, []) == []
  end
end
