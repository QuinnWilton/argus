defmodule Herbrand.Dl.ParserKeepTest do
  @moduledoc """
  Reading one file alone (`includes: :keep`): what a printer needs beyond
  the program.
  """

  use ExUnit.Case, async: true

  alias Herbrand.Dl.Parser
  alias Herbrand.IR

  @source """
  // Header.
  .include "lib/base.dl" // why
  .decl a(x: symbol)

  // A rule.
  a(x) :- // head
    b(x),
    // between
    !c(x).
  .comp C {
    .decl d(
      x: symbol
    )
  }
  # The end.
  """

  @tag :tmp_dir
  test "a kept include opens no file, and a spliced one must", %{tmp_dir: dir} do
    path = Path.join(dir, "main.dl")
    File.write!(path, @source)

    assert %IR.Program{statements: [%IR.Include{unit: "lib/base.dl"}, %IR.Relation{} | _]} =
             Parser.parse_file!(path, includes: :keep).program

    assert {:error, error} = Parser.parse_file(path)
    assert error.message =~ "cannot read the included file"
  end

  test "every comment is kept by line, alone on it or after a token" do
    assert Parser.parse_string!(@source, includes: :keep).comments == %{
             1 => {:own, "Header."},
             2 => {:trailing, "why"},
             5 => {:own, "A rule."},
             6 => {:trailing, "head"},
             8 => {:own, "between"},
             15 => {:own, "The end."}
           }
  end

  test "a whole program keeps no comments, and has the same ends" do
    source = String.replace(@source, ~s(.include "lib/base.dl" // why\n), "\n")
    assert %{comments: comments, ends: ends} = Parser.parse_string!(source)
    assert comments == %{}
    assert ends[[1]] == 9
  end

  test "each statement ends on the line of its last token" do
    parsed = Parser.parse_string!(@source, includes: :keep)

    assert parsed.ends == %{[0] => 2, [1] => 3, [2] => 9, [3] => 14, [3, 0] => 13}
    assert parsed.spans[[3, 0]].line == 11
  end

  test "an unknown way with includes is refused" do
    assert_raise ArgumentError, ~r/`:includes` is `:splice` or `:keep`/, fn ->
      Parser.parse_string!("", includes: :drop)
    end
  end
end
