defmodule Argus.Clientlib.ApiFormsTest do
  @moduledoc """
  Every form of a call a table names is seen as the table's
  (`Argus.Test.ApiForms`): each arity the module exports it with, the
  call the compiler emits for it, and the same function under each
  module the table lists a like call under. The forms are derived from
  the tables and from the modules as compiled here, one small function
  is generated for each, and all are solved once.

  A form argus does not see as its table's is either an omission to
  fix in the table or a difference that is meant. The second kind is
  listed with its reason in `test/clientlib/api_forms_exceptions.exs`;
  a form that disagrees and is not listed fails, and so does a listed
  form that no longer disagrees.
  """

  use ExUnit.Case, async: true

  alias Argus.Test.ApiForms

  @moduletag :flowlog

  @exceptions_file Path.expand("api_forms_exceptions.exs", __DIR__)
  @external_resource @exceptions_file
  @exceptions ApiForms.read_exceptions(@exceptions_file)

  test "the forms of a call are all seen as its table's, but for the named disagreements" do
    disagreements = ApiForms.disagreements()
    found = MapSet.new(disagreements, &ApiForms.show(&1.form))

    unlisted = Enum.reject(disagreements, &Map.has_key?(@exceptions, ApiForms.show(&1.form)))

    # A listed form this build does not have (an arity another release
    # of Elixir or OTP exports) is not asked about here, so it cannot
    # be said to agree.
    asked = MapSet.new(ApiForms.forms(), &ApiForms.show/1)

    stale =
      for {form, reason} <- @exceptions,
          MapSet.member?(asked, form),
          not MapSet.member?(found, form),
          do: {form, reason}

    assert unlisted == [] and stale == [], message(unlisted, Enum.sort(stale))
  end

  test "the tables are found, and each has forms beyond the ones it lists to ask about" do
    forms = ApiForms.forms()

    # Derived, so a table moved or a column renamed must not empty the
    # check without anyone seeing it.
    tables = ApiForms.tables()
    assert "spawn_api" in Enum.map(tables, & &1.relation)
    # A table that holds the function in one column, and one only its
    # own module may name.
    assert %{key: {:function, "callee"}} = Enum.find(tables, &(&1.relation == "fun_sink"))
    assert Enum.any?(tables, &(&1.relation == "verification_payload_api"))
    for origin <- [:listed, :sibling, :twin], do: assert(Enum.any?(forms, &(&1.origin == origin)))
  end

  defp message(unlisted, stale) do
    unlisted_text =
      Enum.map_join(unlisted, "", fn %{form: form, compiled_to: compiled_to} ->
        "  #{ApiForms.show(form)} (#{describe(form.origin)}; a call of it compiles to " <>
          "#{compiled(compiled_to)})\n"
      end)

    stale_text =
      Enum.map_join(stale, "", fn {form, reason} ->
        "  #{form} no longer disagrees: remove it from the exceptions (#{reason})\n"
      end)

    if(unlisted == [],
      do: "",
      else:
        "argus does not see these forms of a call as their table's. Add the row to the " <>
          "table where the form means what the table says, or list the form with its " <>
          "reason in #{Path.relative_to_cwd(@exceptions_file)}:\n" <> unlisted_text
    ) <> stale_text
  end

  defp describe(:listed), do: "a row of the table"
  defp describe(:sibling), do: "an arity the module exports and the table does not list"
  defp describe(:twin), do: "the call under a module the table lists a like call under"

  defp compiled([]), do: "no call: the name is a macro"
  defp compiled(calls), do: Enum.join(calls, ", ")
end
