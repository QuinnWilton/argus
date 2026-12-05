defmodule Argus.Kinds.KindTitleTest do
  @moduledoc """
  A kind names one title (`t:Argus.Findings.kind/0`): the findings of
  one analysis and kind are headed alike, whatever they are of. So a
  test that names a finding's kind holds its title too, and none need
  quote the title; what a kind does not decide (a severity, which
  several kinds take from what feeds them) a test names beside it.
  Held of the kinds fixtures by every run, and of every fixture module
  the suite compiles under `:parity`.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.Metamorphic
  alias Argus.Test.Metamorphic.Relations

  @moduletag :flowlog

  defp check!(findings) do
    assert findings != []

    for finding <- findings do
      assert is_binary(finding.kind) and finding.kind != "",
             "a finding with no kind: #{inspect(finding)}"
    end

    several =
      for {{analysis, kind}, titles} <-
            Enum.group_by(findings, &{&1.analysis, &1.kind}, & &1.title),
          titles = Enum.uniq(titles),
          match?([_, _ | _], titles),
          do: {analysis, kind, titles}

    assert several == [],
           "findings of one kind headed differently: a title that says more than its " <>
             "kind does is two kinds (`kind/2` of the analysis), or says in its title " <>
             "what belongs in its detail\n" <> inspect(several, pretty: true, limit: :infinity)
  end

  test "the findings of a kind have one title, over the kinds fixtures" do
    check!(Relations.fixtures().findings)
  end

  @tag :parity
  test "and over every fixture module the suite compiles" do
    check!(Metamorphic.suite_fixtures().findings)
  end
end
