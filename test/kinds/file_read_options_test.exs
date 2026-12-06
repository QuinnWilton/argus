defmodule Argus.Kinds.FileReadOptionsTest do
  @moduledoc """
  A file read whole with options is the read its shorter arity is: a
  decode of it at a fixed path is reported as that, and an upload's
  file name joined into its path is a traversal. A catch-all around a
  delete with options guards a release.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.FileReadOptions, as: Fixture
  alias Argus.Test.Memo

  @fixed "fixed_file_decode/deserialization"
  @traversal "upload_filename_path_traversal"

  setup_all do
    %{found: found(nested(Fixture), :unsafe_input)}
  end

  test "a decode of a file read with options at a fixed path is the file's", %{found: found} do
    assert_reports(found, Fixture.FixedPath, {:erlang, 0}, @fixed)
    assert_reports(found, Fixture.FixedPath, {:elixir, 0}, @fixed)
    assert_reports(found, Fixture.FixedPath, {:raising, 0}, @fixed)
  end

  test "at a path the caller names it is the caller's", %{found: found} do
    refute_reports(found, Fixture.NamedByCaller, "fixed_file_decode")

    for function <- [erlang: 1, raising: 1] do
      assert_reports(
        found,
        Fixture.NamedByCaller,
        function,
        "sink_without_request_path/deserialization"
      )
    end
  end

  test "an upload's file name joined into the path a read with options is handed",
       %{found: found} do
    assert [@traversal] = kinds(found, Fixture.UploadRead, {:"-read/2-fun-0-", 3})
    assert [@traversal] = kinds(found, Fixture.UploadRead, {:"-read!/2-fun-0-", 3})
  end

  test "a bare file name joined into it is not", %{found: found} do
    refute_reports(found, Fixture.UploadReadByBasename)
  end

  test "a catch-all around a delete with options alone guards a release" do
    {:ok, results} = Memo.analyze([Fixture.DeletesQuietly], :failure)

    shapes =
      for [func, _site, "rescue", shape, _end] <- results["unhandled_failure"],
          into: %{},
          do: {func, shape}

    assert shapes == %{
             func(Fixture.DeletesQuietly, :with_options, 1) => "release",
             func(Fixture.DeletesQuietly, :without, 1) => "release",
             func(Fixture.DeletesQuietly, :moves, 2) => ""
           }
  end
end
