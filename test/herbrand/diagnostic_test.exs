defmodule Herbrand.DiagnosticTest do
  use ExUnit.Case, async: true

  alias Herbrand.Diagnostic
  alias Herbrand.Diagnostic.Label
  alias Herbrand.Diagnostic.Span

  describe "format/2 renders" do
    test "with no excerpt when the source is not to be had" do
      diagnostic = %Diagnostic{
        severity: :warning,
        code: "H0613",
        message: "the variable `z` is used once in this rule",
        span: %Span{file: "lib/nowhere.ex", line: 3, token: "z"},
        help: "write `_`, or leave the field out"
      }

      rendered = Diagnostic.format(diagnostic, root: "/nonexistent")
      assert rendered =~ "warning[H0613]: the variable `z` is used once in this rule"
      assert rendered =~ "lib/nowhere.ex"
      assert rendered =~ "help: write `_`, or leave the field out"
    end

    test "with no place for a fault of the program as a whole" do
      diagnostic = %Diagnostic{
        severity: :error,
        code: "H0309",
        message: "the program has no output"
      }

      assert Diagnostic.format(diagnostic) == "error[H0309]: the program has no output"
    end

    test "from the file on disk, under the root given" do
      dir =
        Path.join(System.tmp_dir!(), "herbrand-diagnostic-#{System.unique_integer([:positive])}")

      File.mkdir_p!(Path.join(dir, "lib"))
      on_exit(fn -> File.rm_rf!(dir) end)
      File.write!(Path.join(dir, "lib/r.ex"), "rule out(x) do\n  edge(x, y)\nend\n")

      diagnostic = %Diagnostic{
        severity: :warning,
        code: "H0613",
        message: "the variable `y` is used once in this rule",
        span: %Span{file: "lib/r.ex", line: 2, token: "y"}
      }

      assert Diagnostic.format(diagnostic, root: dir) =~ "lib/r.ex:2:11"
    end
  end

  describe "locate/2" do
    @source """
    rule next(x, next_x) do
      step(from: x,
           to: next_x)
      walk.reaches(x, 1_000)
    end
    """

    defp locate(line, token, until \\ nil),
      do: Diagnostic.locate(%Span{file: "r.ex", line: line, token: token, until: until}, @source)

    test "finds a variable where it stands alone" do
      assert locate(1, "x") == {1, 11, 12}
      assert locate(1, "next_x") == {1, 14, 20}
    end

    test "looks on the lines the literal reaches, and no further" do
      assert locate(2, "next_x", 3) == {3, 12, 18}
      assert locate(2, "next_x", 2) == {2, 3, 16}
      assert locate(2, "next_x") == {2, 3, 16}
    end

    test "finds an instance's relation by its own name" do
      assert locate(4, "walk.reaches") == {4, 3, 15}
      assert locate(4, "other.reaches") == {4, 8, 15}
    end

    test "finds a number however its digits are grouped" do
      assert locate(4, "1000") == {4, 19, 24}
    end

    test "is the line's own text with no token, or one the line does not hold" do
      assert locate(2, nil) == {2, 3, 16}
      assert locate(2, "nowhere") == {2, 3, 16}
      assert Diagnostic.locate(%Span{file: "r.ex", line: 2, token: "x"}, nil) == {2, 1, 1}
    end
  end

  test "a diagnostic is an error or a warning, and a label a place and what it shows" do
    span = %Span{file: "lib/r.ex", line: 1}
    assert %Label{span: ^span, message: "here"} = %Label{span: span, message: "here"}
    assert Diagnostic.error?(%Diagnostic{severity: :error, code: "H0101", message: "m"})
    refute Diagnostic.error?(%Diagnostic{severity: :warning, code: "H0613", message: "m"})
  end
end
