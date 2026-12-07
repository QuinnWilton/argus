defmodule Argus.Kinds.PlacesTest do
  @moduledoc """
  What the metamorphic relations compare is every finding
  (`Argus.Test.Metamorphic.places/2`): one of a module and no function
  of it has a place as one in a function has, so it cannot appear or
  vanish under a rewriting with nothing failing.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Argus.Test.Metamorphic

  @root "Root"

  defp finding do
    gen all(
          analysis <- member_of([:structure, :startup, :mailbox]),
          kind <- member_of(["supervisor_as_worker", "init_call/unconditional", "other"]),
          module <- member_of([Root.One, Root.Two, nil]),
          function <- member_of([nil, :init, :run])
        ) do
      mfa = if module && function, do: {module, function, 1}
      %{analysis: analysis, kind: kind, module: module, mfa: mfa}
    end
  end

  # A report that differs by one finding differs in its places: there
  # is no finding the comparison does not see.
  property "two reports have the same places only when they hold the same findings" do
    check all(
            findings <- uniq_list_of(finding(), max_length: 8),
            other <- uniq_list_of(finding(), max_length: 8)
          ) do
      same? = MapSet.new(findings) == MapSet.new(other)

      assert Metamorphic.places(findings, @root) == Metamorphic.places(other, @root) == same?
      assert MapSet.size(Metamorphic.places(findings, @root)) == length(findings)
    end
  end

  test "a finding of a module and no function of it is at the module" do
    finding = %{
      analysis: :structure,
      kind: "supervisor_as_worker",
      module: Root.One,
      mfa: nil
    }

    assert MapSet.to_list(Metamorphic.places([finding], @root)) ==
             [{:structure, "supervisor_as_worker", "One", :module, -1}]
  end
end
