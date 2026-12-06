defmodule Argus.Extractors.ErrorHandling.CatchClausesTest do
  use ExUnit.Case, async: true

  alias Argus.Extractors.ErrorHandling.CatchClauses

  # A handler at label 5: try_case leaves class, reason and stacktrace in
  # x0-x2, then `body`.
  defp handler(body), do: CatchClauses.analyse([{:label, 5}, {:try_case, {:y, 0}}] ++ body, 5)

  describe "the reason's registers follow Argus.Instr" do
    test "a call destroys every x register, not only its arguments" do
      summary =
        handler([
          {:move, {:x, 1}, {:x, 3}},
          {:call_ext, 1, {:extfunc, :m, :log, 1}},
          {:test, :is_eq_exact, {:f, 6}, [{:x, 3}, {:atom, :noproc}]},
          :return,
          {:label, 6},
          :return
        ])

      # x3 no longer holds the reason: neither path has tested it.
      assert summary.totals == [:*]
    end

    test "an instruction that overwrites the reason's register ends the alias" do
      summary =
        handler([
          {:get_list, {:x, 2}, {:x, 1}, {:x, 4}},
          {:test, :is_eq_exact, {:f, 6}, [{:x, 1}, {:atom, :noproc}]},
          :return,
          {:label, 6},
          :return
        ])

      assert summary.totals == [:*]
    end

    test "a test on the reason, or a copy of it, is a tested catch" do
      summary =
        handler([
          {:swap, {:x, 1}, {:x, 5}},
          {:test, :is_eq_exact, {:f, 6}, [{:x, 5}, {:atom, :noproc}]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.totals == []
      assert summary.tags == [error: :noproc, exit: :noproc, throw: :noproc]
    end
  end

  describe "a tuple's tag, apart from the reason itself" do
    test "an is_tagged_tuple on the reason is a tuple tag" do
      summary =
        handler([
          {:test, :is_tagged_tuple, {:f, 6}, [{:x, 1}, 2, {:atom, :noproc}]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.tags == [error: :noproc, exit: :noproc, throw: :noproc]
      assert summary.tuple_tags == [error: :noproc, exit: :noproc, throw: :noproc]
    end

    test "comparing the reason itself with an atom is not" do
      summary =
        handler([
          {:test, :is_eq_exact, {:f, 6}, [{:x, 1}, {:atom, :noproc}]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.tags == [error: :noproc, exit: :noproc, throw: :noproc]
      assert summary.tuple_tags == []
    end

    test "a comparison on a tuple's first element, through a copy, is a tuple tag" do
      summary =
        handler([
          {:test, :is_tuple, {:f, 6}, [{:x, 1}]},
          {:get_tuple_element, {:x, 1}, 0, {:x, 3}},
          {:move, {:x, 3}, {:x, 4}},
          {:select_val, {:x, 4}, {:f, 6}, {:list, [{:atom, :noproc}, {:f, 7}]}},
          {:label, 7},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.tuple_tags == [error: :noproc, exit: :noproc, throw: :noproc]
    end

    test "a register overwritten after holding the first element is no longer one" do
      summary =
        handler([
          {:get_tuple_element, {:x, 1}, 0, {:x, 3}},
          {:get_tuple_element, {:x, 1}, 1, {:x, 3}},
          {:test, :is_eq_exact, {:f, 6}, [{:x, 3}, {:atom, :noproc}]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.tags == [error: :noproc, exit: :noproc, throw: :noproc]
      assert summary.tuple_tags == []
    end
  end

  describe "a clause that tests no class" do
    test "names its tag under each class" do
      summary =
        handler([
          {:test, :is_tagged_tuple, {:f, 6}, [{:x, 1}, 2, {:atom, :noproc}]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      classes = [:error, :exit, :throw]
      assert summary.tags == for(class <- classes, do: {class, :noproc})
      assert summary.tuple_tags == for(class <- classes, do: {class, :noproc})
      assert summary.handled == [:*]
    end

    test "one that tests the class names it under that class alone" do
      summary =
        handler([
          {:test, :is_eq_exact, {:f, 6}, [{:x, 0}, {:atom, :exit}]},
          {:test, :is_tagged_tuple, {:f, 6}, [{:x, 1}, 2, {:atom, :noproc}]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.tags == [exit: :noproc]
      assert summary.tuple_tags == [exit: :noproc]
    end

    test "a tuple it takes by shape alone is every class's" do
      summary =
        handler([
          {:test, :is_tuple, {:f, 6}, [{:x, 1}]},
          {:test, :test_arity, {:f, 6}, [{:x, 1}, 2]},
          :return,
          {:label, 6},
          {:bif, :raise, {:f, 0}, [{:x, 2}, {:x, 1}], {:x, 0}}
        ])

      assert summary.open_tuples == [:error, :exit, :throw]
    end

    test "one that hands the reason on names its tag under no exit" do
      summary =
        handler([
          {:test, :is_eq_exact, {:f, 6}, [{:x, 1}, {:atom, :noproc}]},
          {:call_ext_only, 3, {:extfunc, :erlang, :raise, 3}},
          {:label, 6},
          :return
        ])

      # An exit handed on is taken by nobody, as where the clause names
      # the class: a reader asking who catches the exit `:noproc` is not
      # answered by a clause that raises it again.
      assert summary.tags == [error: :noproc, throw: :noproc]
    end
  end
end
