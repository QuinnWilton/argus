defmodule Argus.FlowLog.HostedTest do
  @moduledoc """
  `Argus.FlowLog.Hosted` outside a solve: what a written program is
  versioned by.
  """

  use ExUnit.Case, async: true

  # A rule module both VMs find on the code path.
  @rules Argus.Test.Values.Direct

  # A VM that has argus's code on its path and has loaded no
  # application, as an escript's or a sandbox's is: `Argus.Test.Peer`
  # starts Mix, which loads them.
  defp in_bare_vm(fun) do
    {:ok, peer, _node} = :peer.start_link(%{connection: :standard_io})

    try do
      # After the peer's own, in this VM's order: which copy of a module
      # is found first (a protocol's consolidated one) is part of what
      # the code is.
      :ok = :peer.call(peer, :code, :add_pathsz, [:code.get_path()], :infinity)
      fun.(peer)
    after
      :peer.stop(peer)
    end
  end

  test "a program's identity is the same in a VM that has loaded no application" do
    assert {:ok, here} = Argus.FlowLog.identity(@rules)

    in_bare_vm(fn peer ->
      assert :peer.call(peer, :application, :get_key, [:argus_beam, :modules], :infinity) ==
               :undefined

      # The code that lowers a program is found among the application's
      # modules. A VM that had not loaded it versioned the program by
      # this module alone, and would find a program an older pass
      # lowered again.
      assert :peer.call(peer, Argus.FlowLog, :identity, [@rules], :infinity) == {:ok, here}
    end)
  end
end
