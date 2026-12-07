defmodule Argus.Extractors.AdmissionTest do
  @moduledoc """
  The calls a function makes only once an admission control lets it
  (`Argus.Extractors.Admission`): which edge of a comparison admits,
  what is a count, and that the rows say "every".
  """

  use ExUnit.Case, async: true

  alias Argus.Extractors.Admission

  setup_all do
    [{_module, beam} | _] =
      Code.compile_string("""
      defmodule Argus.AdmissionTest.Shapes do
        @compile {:no_warn_undefined, [Semaphore, :poolboy, Limits]}
        @limit 10

        # The count and the start are written where they are used: a
        # helper that held one would be the function a row is of.
        defmacrop count do
          quote do: :counters.get(:persistent_term.get(__MODULE__), 1)
        end

        defmacrop start(job) do
          quote do: DynamicSupervisor.start_child(Sup, {Agent, fn -> unquote(job) end})
        end

        def below(job), do: if(count() < @limit, do: start(job), else: :busy)
        def refuses_first(job), do: if(count() >= @limit, do: :busy, else: start(job))
        def bound_first(job), do: if(@limit > count(), do: start(job), else: :busy)
        def at_most(job), do: if(count() <= @limit, do: start(job), else: :busy)

        # The start is on the side where the count is at or above the bound.
        def above(job), do: if(count() >= @limit, do: start(job), else: :idle)
        def some_running(job), do: if(count() > 0, do: start(job), else: :idle)

        # No number is a bound, and equality is no ordering.
        def infinite(job), do: if(count() < :infinity, do: start(job), else: :busy)
        def unequal(job), do: if(count() != @limit, do: start(job), else: :busy)

        # A comparison of what is no count.
        def of_the_job(job), do: if(byte_size(job) < @limit, do: start(job), else: :busy)

        # Every start, or none.
        def one_of_two(job) do
          if job == :urgent do
            start(job)
          else
            if count() < @limit, do: start(job), else: :busy
          end
        end

        def through_a_map(job) do
          if DynamicSupervisor.count_children(Sup).active < @limit, do: start(job), else: :busy
        end

        def through_a_length(job) do
          if length(DynamicSupervisor.which_children(Sup)) + 1 <= @limit,
            do: start(job),
            else: :busy
        end

        def table_size(job), do: if(:ets.info(:jobs, :size) < @limit, do: start(job), else: :busy)
        def table_memory(job), do: if(:ets.info(:jobs, :memory) < @limit, do: start(job), else: :busy)

        def acquired(job), do: if(Semaphore.acquire(:jobs, @limit), do: start(job), else: :busy)

        def pooled(job), do: :poolboy.transaction(:workers, fn _worker -> start(job) end)

        def pooled_and_called(job) do
          run = fn _worker -> start(job) end
          run.(nil)
          :poolboy.transaction(:workers, run)
        end

        # A call into the program under the control, and one beside it.
        def calls_under(job), do: if(count() < @limit, do: launch(job), else: :busy)

        def calls_beside(job) do
          launch(job)
          if count() < @limit, do: launch(job), else: :busy
        end

        def asks(job) do
          case admit() do
            :ok -> start(job)
            {:error, :busy} -> :busy
          end
        end

        def asks_truthy(job), do: if(Limits.admit?(), do: start(job), else: :busy)

        def asks_tagged(job) do
          case Limits.reserve() do
            {:ok, _slot} -> launch(job)
            :full -> :busy
          end
        end

        def admit do
          running = count()
          :erlang.yield()
          if running < @limit, do: :ok, else: {:error, :busy}
        end

        def admit_tagged do
          running = count()
          :erlang.yield()
          if running < @limit, do: {:ok, running}, else: :full
        end

        def admit? do
          running = count()
          :erlang.yield()
          running < @limit
        end

        def admit_at_most? do
          running = count()
          :erlang.yield()
          running <= @limit
        end

        # True at the limit: an answer that admits nothing.
        def full? do
          running = count()
          :erlang.yield()
          running >= @limit
        end

        # An answer made on both sides, and one handed back from a call.
        def admits_always do
          running = count()
          :erlang.yield()
          if running < @limit, do: :ok, else: :ok
        end

        def admits_or_asks(other) do
          running = count()
          :erlang.yield()
          if running < @limit, do: :ok, else: other.()
        end

        defp launch(job) do
          :erlang.yield()
          start(job)
        end

      end
      """)

    {:ok, facts} =
      Argus.Pipeline.extract([beam], extractors: [Admission], inline_helpers: true)

    %{facts: Argus.Test.Facts.decode(facts)}
  end

  @module "Argus.AdmissionTest.Shapes"

  defp rows(facts, relation, function) do
    for [func | rest] <- Map.get(facts, relation, []), func == "#{@module}:#{function}", do: rest
  end

  describe "a count compared with a bound" do
    test "admits on the side where the count is below it, however it is spelled", %{facts: facts} do
      for function <- ~w(below/1 refuses_first/1 bound_first/1 at_most/1) do
        assert rows(facts, :admitted_start, function) == [["count"]], function
      end
    end

    test "admits nothing on the other side, by no number, or by equality", %{facts: facts} do
      for function <- ~w(above/1 some_running/1 infinite/1 unequal/1 of_the_job/1) do
        assert rows(facts, :admitted_start, function) == [], function
      end
    end

    test "is every start's, or no row", %{facts: facts} do
      assert rows(facts, :admitted_start, "one_of_two/1") == []
    end

    test "follows the count through a map key, a length and arithmetic", %{facts: facts} do
      assert rows(facts, :admitted_start, "through_a_map/1") == [["count"]]
      assert rows(facts, :admitted_start, "through_a_length/1") == [["count"]]
    end

    test "reads a table's size, and no other item of its info", %{facts: facts} do
      assert rows(facts, :admitted_start, "table_size/1") == [["count"]]
      assert rows(facts, :admitted_start, "table_memory/1") == []
    end
  end

  test "a semaphore's true answer admits", %{facts: facts} do
    assert rows(facts, :admitted_start, "acquired/1") == [["acquire"]]
  end

  test "a fun handed to a pool's checkout alone is admitted", %{facts: facts} do
    assert [[fun, "pool"]] = rows(facts, :admitted_call, "pooled/1")
    assert fun =~ "-pooled/1-fun-"
    assert rows(facts, :admitted_call, "pooled_and_called/1") == []
  end

  test "a call into the program is admitted when each of its sites is", %{facts: facts} do
    assert rows(facts, :admitted_call, "calls_under/1") == [["#{@module}:launch/1", "count"]]
    assert rows(facts, :admitted_call, "calls_beside/1") == []
  end

  describe "an admission function's answer" do
    test "is named with the function, for the rules to ask it", %{facts: facts} do
      # The compiler tests for the refusal it knows `admit/0` gives, and
      # leaves the admitting clause to whatever remains.
      assert ["#{@module}:admit/0", "not {:error, :busy}"] in rows(
               facts,
               :admitted_start_if,
               "asks/1"
             )

      assert ["Limits:admit?/0", "truthy"] in rows(facts, :admitted_start_if, "asks_truthy/1")

      assert ["#{@module}:launch/1", "Limits:reserve/0", ":ok"] in rows(
               facts,
               :admitted_call_if,
               "asks_tagged/1"
             )
    end

    test "is given only where the function's own control admits", %{facts: facts} do
      # `:ok` only below the limit, and so is whatever is not the one
      # refusal; a refusal is truthy too, so "any answer but false" is not.
      assert Enum.sort(rows(facts, :admits_by_answer, "admit/0")) ==
               [[":ok", "count"], ["not {:error, :busy}", "count"]]

      # A tuple built around the count is known by its tag alone.
      assert Enum.sort(rows(facts, :admits_by_answer, "admit_tagged/0")) ==
               [[":ok", "count"], ["not :full", "count"], ["truthy", "count"]] --
                 [["truthy", "count"]]

      # A comparison that is the answer: true under the limit.
      assert ["true", "count"] in rows(facts, :admits_by_answer, "admit?/0")
      assert ["truthy", "count"] in rows(facts, :admits_by_answer, "admit?/0")
      assert ["truthy", "count"] in rows(facts, :admits_by_answer, "admit_at_most?/0")
      assert rows(facts, :admits_by_answer, "full?/0") == []
    end

    test "is none where both sides give it, or a call may", %{facts: facts} do
      assert rows(facts, :admits_by_answer, "admits_always/0") == []
      assert rows(facts, :admits_by_answer, "admits_or_asks/1") == []
    end
  end

  test "the count reads and pool calls the scenarios ask are the extractor's" do
    assert {:counters, :get, 2} in Admission.count_reads()
    assert {:ets, :info, 2} in Admission.count_reads()
    assert Admission.pool_calls()[{:poolboy, :transaction, 2}] == 1
  end
end
