defmodule Argus.Findings.AnchorTest do
  use ExUnit.Case, async: true

  alias Argus.Findings
  alias Argus.Findings.Anchor
  alias Argus.InstrId

  doctest Argus.Findings.Anchor

  describe "from_row/1" do
    test "takes the first value that parses, an instruction or a function" do
      assert %{instr: %InstrId{idx: 2}} = Anchor.from_row(["M", "M:f/1#2", "M:g/0"])
      assert %{mfa: {M, :g, 0}, instr: nil} = Anchor.from_row(["M", "dynamic", "M:g/0"])
    end

    test "a module string alone is not an anchor for a row" do
      assert Anchor.from_row(["M", ":lists"]) == Anchor.empty()
      assert Anchor.from_row([]) == Anchor.empty()
    end
  end

  describe "a where" do
    # What each constructor stood as while the column was text.
    @spelled [{{:at, "M:f/1#2"}, "M:f/1#2"}, {{:nowhere}, ""}, {{:somewhere}, "dynamic"}]

    test "anchors where the text it stood for did, at every fallback" do
      for {where, text} <- @spelled do
        assert Anchor.at_where(where) == Anchor.at_instr(text)
        assert Anchor.at_site(where, "M") == Anchor.at_site(text, "M")

        for func <- ["M:g/0", ":lists:map/2", "dynamic"], module <- [nil, "N"] do
          assert Anchor.at_site_in_func(where, func, module) ==
                   Anchor.at_site_in_func(text, func, module)
        end

        assert Findings.at_where(where) == Anchor.at_where(where)
        assert Findings.at_site(where, "M") == Anchor.at_site(where, "M")
      end
    end

    test "that holds an instruction the table does not hold falls back as none does" do
      sites = Argus.Sites.of_table(Argus.Sites.table(Demo, [{:run, 1, 3}]))

      Argus.Findings.Scope.with_sites(sites, fn ->
        assert Anchor.at_site({:at, "Demo:gone/1#3"}, "M") == Anchor.at_module("M")
        assert Anchor.at_site_in_func({:at, "Demo:gone/1#3"}, "M:f/1").mfa == {M, :f, 1}
        assert Anchor.at_site_in_func({:at, "Demo:run/1#2"}, "M:f/1").instr.idx == 2
      end)
    end

    test "is a row's anchor when it holds an instruction, and none otherwise" do
      assert %{instr: %InstrId{idx: 2}} = Anchor.from_row(["M", {:at, "M:f/1#2"}, "M:g/0"])
      assert %{mfa: {M, :g, 0}, instr: nil} = Anchor.from_row(["M", {:nowhere}, "M:g/0"])
      assert Anchor.from_row([{:somewhere}, "M"]) == Anchor.empty()
    end
  end

  test "the Argus.Findings delegates are the anchor constructors" do
    for id <- ["M:f/1#2", "M:f/1", ":lists", "dynamic", ""] do
      assert Findings.at_instr(id) == Anchor.at_instr(id)
      assert Findings.at_func(id) == Anchor.at_func(id)
      assert Findings.at_module(id) == Anchor.at_module(id)
      assert Findings.at_site(id, "M") == Anchor.at_site(id, "M")
      assert Findings.at_site_in_func(id, "M:g/0") == Anchor.at_site_in_func(id, "M:g/0")
      assert Findings.module_atom(id) == Anchor.module_atom(id)
    end

    assert Findings.at_mfa("M", :init, 1) == Anchor.at_mfa("M", :init, 1)
  end
end
