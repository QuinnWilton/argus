defmodule Argus.Kinds.OptionsTest do
  @moduledoc """
  An option a call writes and the function it calls never reads is
  reported, beside the calls whose options are read, or may be.
  """

  use ExUnit.Case, async: true
  @moduletag :flowlog

  import Argus.Test.Kinds

  alias Argus.Test.Fixtures.Kinds.Options, as: Fixture

  setup_all do
    %{found: found(nested(Fixture), :options)}
  end

  describe "an option nothing reads" do
    test "is reported when the key is misspelt", %{found: found} do
      assert_reports(found, Fixture.Misspells, {:go, 1}, "unread_option")
      refute_reports(found, Fixture.Spells)
    end

    test "is reported when no function the options are handed on to reads it",
         %{found: found} do
      assert_reports(found, Fixture.ThreadsWrong, {:go, 0}, "unread_option")
      refute_reports(found, Fixture.ThreadsRight)
    end

    test "is reported when the function validates other keys", %{found: found} do
      assert_reports(found, Fixture.HandsValidated, {:wrong, 0}, "unread_option")
      assert kinds(found, Fixture.HandsValidated, {:go, 0}) == []
    end

    test "is not when the list is handed to others too, or a generated function hands it",
         %{found: found} do
      refute_reports(found, Fixture.SharesBag)
      refute_reports(found, Fixture.Generates)
    end

    test "is not when the options reach a library, a closure, or the result", %{found: found} do
      refute_reports(found, Fixture.StartsForwarder)
      refute_reports(found, Fixture.HandsCaptured)
      refute_reports(found, Fixture.HandsReturned)
    end
  end
end
