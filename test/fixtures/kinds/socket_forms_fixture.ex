defmodule Argus.Test.Fixtures.Kinds.SocketForms do
  @moduledoc """
  Socket calls whose options or timeout the call's form decides, and
  option lists that say a mode in ways only the corpus spelled.
  Distilled from Supavisor's and Postgrex's TLS upgrades of a socket
  they already hold (`:ssl.connect(socket, options, timeout)`), Redix's
  and Blockster's `setopts` with a count or a computed mode.

  Each function makes one call, and is named for what the call says.
  """

  @doc "An upgrade told by its literal timeout: active, and bounded."
  def upgrade_bounded(socket), do: :ssl.connect(socket, [active: true], 5_000)

  @doc "An upgrade told by its literal options, the timeout a parameter."
  def upgrade_timeout_handed_in(socket, timeout),
    do: :ssl.connect(socket, [active: :once], timeout)

  @doc "The other form: a host and a port, which waits for ever."
  def connect_by_host(host), do: :ssl.connect(host, 443, active: false)

  @doc "No argument tells the form: nothing is said of the wait."
  def connect_unknown_form(first, second, third), do: :ssl.connect(first, second, third)

  @doc "A timeout computed where the call is made: nothing is said of the wait."
  def recv_timeout_looked_up(socket, opts),
    do: :gen_tcp.recv(socket, 0, Keyword.fetch!(opts, :timeout))

  @doc "The same wait with the timeout spelled."
  def recv_bounded(socket), do: :gen_tcp.recv(socket, 0, 5_000)

  @doc "A count of messages is an active mode of its own."
  def counted(socket), do: :inet.setopts(socket, active: 10)

  @doc "A count of zero leaves the socket passive."
  def counted_none(socket), do: :inet.setopts(socket, active: 0)

  @doc "A mode handed in decides nothing."
  def mode_handed_in(socket, mode), do: :inet.setopts(socket, active: mode)

  @doc "Passive, then an option the code does not show: it may turn the mode on."
  def passive_then_unknown(socket, option),
    do: :inet.setopts(socket, [{:active, false}, option])

  @doc "Active, then an option the code does not show."
  def active_then_unknown(socket, option),
    do: :inet.setopts(socket, [{:active, :once}, option])

  @doc "A value that is no mode decides nothing."
  def mode_misspelled(socket), do: :inet.setopts(socket, active: :always)

  @doc "Options joined from a list handed in and a spelled one that turns the mode on."
  def joined_active(socket, extra), do: :inet.setopts(socket, extra ++ [active: :once])

  @doc "The same join, the spelled list leaving the socket passive."
  def joined_passive(socket, extra), do: :inet.setopts(socket, extra ++ [active: false])

  @doc "A join of a join: the spelled mode is two joins down."
  def joined_twice(socket, extra, more),
    do: :inet.setopts(socket, (extra ++ [active: true]) ++ more)

  @doc "`:ssl.handshake/2` with a timeout second, which is no list of options."
  def handshake_timeout_handed_in(socket, timeout), do: :ssl.handshake(socket, timeout)

  @doc "`:ssl.handshake/2` with options second waits for ever."
  def handshake_options(socket), do: :ssl.handshake(socket, verify: :verify_none)
end
