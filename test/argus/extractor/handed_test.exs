defmodule Argus.Extractor.HandedTest do
  use ExUnit.Case, async: true

  alias Argus.Extractor.Handed
  alias Argus.Extractor.Resolve

  @source """
  defmodule Argus.HandedTest.Callers do
    def one(x), do: single(x, :only)
    defp single(x, tag), do: {x, tag}

    def agree_a(x), do: agreed(x, [:safe], 1)
    def agree_b(x), do: agreed(x, [:safe], 2)
    defp agreed(x, options, n), do: {x, options, n}

    def open_caller(x), do: open(x, :spelled)
    def open(x, tag), do: {x, tag}

    def capture_caller(x), do: captured(x, :spelled)
    def capture, do: &captured/2
    defp captured(x, tag), do: {x, tag}

    def loop_caller(xs), do: loop(xs, :kept, 0)
    defp loop([], _tag, n), do: n
    defp loop([_ | rest], tag, n), do: loop(rest, tag, n + 1)

    def ping_caller(n), do: ping(n, :ball)
    defp ping(0, tag), do: tag
    defp ping(n, tag), do: pong(n - 1, tag)
    defp pong(n, tag), do: ping(n, tag)

    def chain_caller(x), do: outer(x, :through)
    defp outer(x, tag), do: inner(tag, x)
    defp inner(tag, x), do: :erlang.setelement(1, {tag, x}, tag)

    def partly(x), do: built(x, {:local, x})
    defp built(x, name), do: {x, name}

    def own_a(x), do: mine(self(), x)
    def own_b(x), do: mine(self(), {x, x})
    defp mine(pid, x), do: {pid, x}

    def other_a(x), do: either(self(), x)
    def other_b(pid, x), do: either(pid, x)
    defp either(pid, x), do: {pid, x}
  end
  """

  setup_all do
    [{mod, bin}] = Code.compile_string(@source)
    path = Path.join(System.tmp_dir!(), "#{mod}-#{System.unique_integer([:positive])}.beam")
    File.write!(path, bin)
    {:ok, data} = BeamSpy.BeamFile.disassemble(path)
    File.rm!(path)
    :code.purge(mod)
    :code.delete(mod)
    %{data: data, params: Handed.params(data)}
  end

  describe "params/1" do
    test "a function with one caller is handed what that caller spells", %{params: params} do
      assert params[{:single, 2}] == %{1 => :only}
    end

    test "callers that agree on a position hand it, and not the ones they differ on",
         %{params: params} do
      assert params[{:agreed, 3}] == %{1 => [:safe]}
    end

    test "an exported function and one made a fun of are handed nothing known",
         %{params: params} do
      refute Map.has_key?(params, {:open, 2})
      refute Map.has_key?(params, {:captured, 2})
    end

    test "a call of itself that passes the parameter on does not unsettle it",
         %{params: params} do
      assert params[{:loop, 3}] == %{1 => :kept}
    end

    test "a cycle through another function is not followed", %{params: params} do
      refute Map.has_key?(params, {:ping, 2})
      refute Map.has_key?(params, {:pong, 2})
    end

    test "a term is handed on through a helper between", %{params: params} do
      assert params[{:outer, 2}] == %{1 => :through}
      assert params[{:inner, 2}] == %{0 => :through}
    end

    test "a term with a part nothing reads keeps the placeholder there", %{params: params} do
      assert params[{:built, 2}] == %{1 => {:local, :dynamic}}
    end

    test "a parameter every caller hands self() is its process's own pid",
         %{params: params} do
      assert params[{:mine, 2}] == %{{:self, 0} => true}
    end

    test "a parameter one caller hands another pid is nothing known", %{params: params} do
      refute Map.has_key?(params, {:either, 2})
    end
  end

  describe "self?/2" do
    defp instrs(data, name, arity) do
      {:function, _, _, _, instrs} =
        Enum.find(data.functions, &match?({:function, ^name, ^arity, _, _}, &1))

      instrs
    end

    test "holds inside the module's scope, by the callers or by what was computed of them",
         %{data: data, params: params} do
      mine = instrs(data, :mine, 2)
      assert Handed.within(data, fn -> Handed.self?(mine, 0) end)
      refute Handed.within(data, fn -> Handed.self?(mine, 1) end)
      refute Handed.within(data, fn -> Handed.self?(instrs(data, :either, 2), 0) end)

      part = %{module: data.module, functions: [], handed: params}
      assert Handed.within(part, fn -> Handed.self?(mine, 0) end)
    end

    test "does not hold with no module in scope", %{data: data} do
      refute Handed.self?(instrs(data, :mine, 2), 0)
    end
  end

  describe "within/2" do
    defp register_at_call(data, name, arity, register) do
      {:function, _, _, _, instrs} =
        Enum.find(data.functions, &match?({:function, ^name, ^arity, _, _}, &1))

      Resolve.resolve_register(instrs, length(instrs) - 1, register)
    end

    test "a parameter is unknown to a walk with no module in scope", %{data: data} do
      assert register_at_call(data, :single, 2, {:x, 1}) == :dynamic
    end

    test "a parameter is the handed term to a walk inside the module's scope", %{data: data} do
      assert Handed.within(data, fn -> register_at_call(data, :single, 2, {:x, 1}) end) ==
               {:ok, :only}
    end

    test "a part of a module is read with the answers it is given", %{data: data} do
      part = %{
        module: data.module,
        functions: Enum.filter(data.functions, &match?({:function, :single, 2, _, _}, &1)),
        handed: %{{:single, 2} => %{1 => :given}}
      }

      assert Handed.within(part, fn -> register_at_call(data, :single, 2, {:x, 1}) end) ==
               {:ok, :given}

      assert Handed.within(%{part | handed: %{}}, fn ->
               register_at_call(data, :single, 2, {:x, 1})
             end) == :dynamic
    end

    test "outside/1 hides the scope and puts it back", %{data: data} do
      Handed.within(data, fn ->
        assert Handed.outside(fn -> register_at_call(data, :single, 2, {:x, 1}) end) == :dynamic
        assert register_at_call(data, :single, 2, {:x, 1}) == {:ok, :only}
      end)
    end
  end
end
