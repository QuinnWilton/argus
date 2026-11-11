defmodule Argus.Test.Twin do
  @moduledoc """
  The rules that specify the host's reading of a function: what each
  instruction reads and writes and where control goes after it
  (`Argus.Instr`), which writes reach which reads
  (`Argus.Instr.Reaching`), and which blocks dominate which
  (`Argus.Cfg`).

  The host computes these in Elixir because the engine cannot afford to:
  dominance as rules needs a row for every pair of blocks, and reaching
  definitions several times the rows of their result. The rules here are
  what the host code means. `Argus.TwinTest` solves them over small
  modules on the reference engine and on FlowLog and holds the host to
  their rows.

  The rules read a function as the primitive facts of its transcript
  (`rows/1`, `Argus.Rules.Edb`) and the semantics table
  (`Argus.Relations.Semantics`).
  """

  @doc """
  The rows the rules read of a disassembled module, by relation, typed:
  the primitive facts of its transcript (`Argus.Edb`).
  """
  @spec rows(Argus.Transcript.disassembly()) :: %{String.t() => [list()]}
  def rows(%{module: _, functions: _} = disassembly) do
    disassembly
    |> Argus.Transcript.new()
    |> Argus.Edb.rows()
    |> Map.new(fn {relation, rows} -> {Atom.to_string(relation), rows} end)
  end
end

defmodule Argus.Test.Twin.Flow do
  @moduledoc "The registers an instruction writes and reads and its successors, from the semantics table."
  use Herbrand.Rules

  include Argus.Rules.Edb
  include Argus.Relations.Semantics

  relation named(id: symbol)
  relation form(id: symbol, form: symbol)

  rule named(i) do
    instr(id: i, op: op)
    operand_name(id: i, pos: 0, sub: 0, name: name)
    sem_named(op, name, _)
  end

  rule form(i, f) do
    instr(id: i, op: op)
    operand_name(id: i, pos: 0, sub: 0, name: name)
    sem_named(op, name, f)
  end

  rule form(i, op) do
    instr(id: i, op: op)
    not named(i)
  end

  # The greatest sub at a position, for the few forms whose last item is special.
  relation wants_last(id: symbol, pos: number)
  relation last_sub(id: symbol, pos: number, sub: number)

  rule wants_last(i, p) do
    form(i, f)
    sem_def(f, p, "last")
  end

  rule last_sub(i, p, m) do
    wants_last(i, p)
    m = max(s, over: operand_reg(id: i, pos: p, sub: s))
  end

  @doc "A register an instruction writes."
  relation defs(id: symbol, kind: symbol, n: number)
  @doc "A register an instruction reads."
  relation uses(id: symbol, kind: symbol, n: number)

  rule defs(i, k, n) do
    form(i, f)
    sem_def(f, p, "all")
    operand_reg(id: i, pos: p, kind: k, n: n)
  end

  rule defs(i, k, n) do
    form(i, f)
    sem_def(f, p, "odd")
    operand_reg(id: i, pos: p, sub: s, kind: k, n: n)
    rem(s, 2) == 1
  end

  rule defs(i, k, n) do
    last_sub(i, p, m)
    operand_reg(id: i, pos: p, sub: m, kind: k, n: n)
  end

  rule defs(i, "x", n) do
    form(i, f)
    sem_def_x(f, n)
  end

  rule uses(i, k, n) do
    form(i, f)
    sem_use(f, p, "all")
    operand_reg(id: i, pos: p, kind: k, n: n)
  end

  rule uses(i, k, n) do
    form(i, f)
    sem_use(f, p, "even")
    operand_reg(id: i, pos: p, sub: s, kind: k, n: n)
    rem(s, 2) == 0
  end

  rule uses(i, k, n) do
    form(i, f)
    sem_use(f, p, "notlast")
    last_sub(i, p, m)
    operand_reg(id: i, pos: p, sub: s, kind: k, n: n)
    s < m
  end

  rule uses(i, "x", n) do
    form(i, f)
    sem_use_x(f, n)
  end

  # The bounds of a range are gathered into relations of their own first: the range pass
  # asks for every range the atoms binding its bounds allow, whatever else the rule says, so
  # a bound read straight from `operand_count` would ask for a range per untagged operand in the program.
  relation call_args(id: symbol, total: number)

  rule call_args(i, a + extra) do
    form(i, f)
    sem_args(f, p, extra)
    operand_count(id: i, pos: p, sub: 0, n: a)
  end

  rule uses(i, "x", n) do
    call_args(i, total)
    n = range(0, total)
  end

  # trim N, R copies yN..y(N+R-1) down to y0..y(R-1).
  relation trim(id: symbol, drop: number, keep: number)

  rule trim(i, n, r) do
    instr(id: i, op: "trim")
    operand_count(id: i, pos: 0, sub: 0, n: n)
    operand_count(id: i, pos: 1, sub: 0, n: r)
  end

  rule defs(i, "y", k) do
    trim(i, _, r)
    k = range(0, r)
  end

  rule uses(i, "y", k + n) do
    trim(i, n, r)
    k = range(0, r)
  end

  # bs_match: command c has its name at sub 16c and its fields after it.
  relation bs_cmd(id: symbol, at: number, role: symbol)
  relation bs_last(id: symbol, at: number, sub: number)

  rule bs_cmd(i, s0, role) do
    instr(id: i, op: "bs_match")
    operand_name(id: i, pos: 2, sub: s0, name: cmd)
    sem_bs(cmd, role)
  end

  rule bs_last(i, s0, m) do
    bs_cmd(i, s0, "extract")
    m = max(s, over: operand_reg(id: i, pos: 2, sub: s) and s > s0 and s < s0 + 16)
  end

  rule defs(i, k, n) do
    bs_last(i, _, m)
    operand_reg(id: i, pos: 2, sub: m, kind: k, n: n)
  end

  rule uses(i, k, n) do
    bs_last(i, s0, m)
    operand_reg(id: i, pos: 2, sub: s, kind: k, n: n)
    s > s0
    s < m
  end

  rule uses(i, k, n) do
    bs_cmd(i, s0, "check")
    operand_reg(id: i, pos: 2, sub: s, kind: k, n: n)
    s > s0
    s < s0 + 16
  end

  @doc "An instruction control may reach from another other than by falling through."
  relation target(id: symbol, to: symbol)

  rule target(i, j) do
    form(i, f)
    sem_target(f, p, "all")
    operand_label(id: i, pos: p, target: j)
  end

  rule target(i, j) do
    form(i, f)
    sem_target(f, p, "odd")
    operand_label(id: i, pos: p, sub: s, target: j)
    rem(s, 2) == 1
  end

  relation stops(id: symbol)

  rule stops(i) do
    form(i, f)
    sem_flow(f, _)
  end

  relation falls(from: symbol, to: symbol)

  rule falls(i, j) do
    follows(i, j)
    not stops(i)
  end

  @doc "An instruction control may pass to next."
  relation succ(from: symbol, to: symbol)
  rule succ(i, j), do: falls(i, j)

  rule succ(i, j), do: target(i, j)

  output defs
  output uses
  output succ
end

defmodule Argus.Test.Twin.Blocks do
  @moduledoc """
  Basic blocks by the leader algorithm, as `Argus.Cfg` has them: a
  function's first instruction, every label, and the instruction after
  one that branches or does not fall through. A block is named by its
  first instruction.
  """
  use Herbrand.Rules

  include Argus.Test.Twin.Flow

  relation control(id: symbol)
  rule control(i), do: target(i, _)
  rule control(i), do: stops(i)

  relation leader(id: symbol)
  rule leader(i), do: instr_index(id: i, index: 0)
  rule leader(i), do: instr(id: i, op: "label")

  rule leader(j) do
    control(i)
    follows(i, j)
  end

  @doc "The block an instruction is in."
  relation block_of(id: symbol, block: symbol)
  rule block_of(b, b), do: leader(b)

  rule block_of(j, b) do
    block_of(i, b)
    follows(i, j)
    not leader(j)
  end

  @doc "Control passes from the end of one block to the start of another."
  relation bsucc(from: symbol, to: symbol)

  rule bsucc(b, c) do
    succ(i, c)
    leader(c)
    block_of(i, b)
  end

  output block_of
  output bsucc
end

defmodule Argus.Test.Twin.DefUse do
  @moduledoc """
  Reaching definitions per block, keeping at a block's start only the
  registers some path reads before writing, and the parameters that
  reach a read: parameter k arrives in xk at the instruction after
  `func_info` and is killed by a write like any definition.
  """
  use Herbrand.Rules

  include Argus.Test.Twin.Blocks

  @doc "A definition of a register in a block, by its index."
  relation def_in(block: symbol, kind: symbol, n: number, idx: number)

  rule def_in(block: b, kind: k, n: n, idx: x) do
    defs(d, k, n)
    block_of(d, b)
    instr_index(id: d, index: x)
  end

  @doc "The last definition of a register in a block: what the block leaves in it."
  relation gen(block: symbol, kind: symbol, n: number, idx: number)

  rule gen(block: b, kind: k, n: n, idx: m) do
    def_in(block: b, kind: k, n: n)
    m = max(x, over: def_in(block: b, kind: k, n: n, idx: x))
  end

  relation kills(block: symbol, kind: symbol, n: number)
  rule kills(b, k, n), do: gen(block: b, kind: k, n: n)

  @doc "A read, and the index of the definition before it in its own block, when there is one."
  relation local(u: symbol, kind: symbol, n: number, idx: number)
  relation has_local(u: symbol, kind: symbol, n: number)

  rule local(u: u, kind: k, n: n, idx: m) do
    uses(u, k, n)
    block_of(u, b)
    instr_index(id: u, index: ui)
    m = max(x, over: def_in(block: b, kind: k, n: n, idx: x) and x < ui)
  end

  rule has_local(u, k, n), do: local(u: u, kind: k, n: n)

  @doc "A read of a register its block did not write first."
  relation exposed(block: symbol, kind: symbol, n: number, u: symbol)

  rule exposed(block: b, kind: k, n: n, u: u) do
    uses(u, k, n)
    not has_local(u, k, n)
    block_of(u, b)
  end

  @doc "Registers read on some path from a block's start before being written."
  relation live_in(block: symbol, kind: symbol, n: number)
  rule live_in(b, k, n), do: exposed(block: b, kind: k, n: n)

  rule live_in(b, k, n) do
    bsucc(b, c)
    live_in(c, k, n)
    not kills(b, k, n)
  end

  @doc "The definitions that reach a block's start, for the registers live there."
  relation bin(block: symbol, kind: symbol, n: number, d: symbol)
  relation bout(block: symbol, kind: symbol, n: number, d: symbol)

  rule bout(block: b, kind: k, n: n, d: d) do
    gen(block: b, kind: k, n: n, idx: x)
    instr(id: b, func: f)
    instr(id: d, func: f)
    instr_index(id: d, index: x)
  end

  rule bout(block: b, kind: k, n: n, d: d) do
    bin(block: b, kind: k, n: n, d: d)
    not kills(b, k, n)
  end

  rule bin(block: c, kind: k, n: n, d: d) do
    bsucc(b, c)
    bout(block: b, kind: k, n: n, d: d)
    live_in(c, k, n)
  end

  @doc "A definition that reaches a read, with the register it travels in."
  relation reach_use(u: symbol, kind: symbol, n: number, d: symbol)

  rule reach_use(u: u, kind: k, n: n, d: d) do
    local(u: u, kind: k, n: n, idx: x)
    instr(id: u, func: f)
    instr(id: d, func: f)
    instr_index(id: d, index: x)
  end

  rule reach_use(u: u, kind: k, n: n, d: d) do
    exposed(block: b, kind: k, n: n, u: u)
    bin(block: b, kind: k, n: n, d: d)
  end

  relation def_use(d: symbol, u: symbol)
  rule def_use(d, u), do: reach_use(u: u, d: d)

  relation pin(block: symbol, n: number, param: number)
  relation pout(block: symbol, n: number, param: number)

  rule pin(e, k, k) do
    instr(id: fi, func: f, op: "func_info")
    follows(fi, e)
    function(func: f, arity: a)
    k = range(0, a)
  end

  rule pout(b, n, p) do
    pin(b, n, p)
    not kills(b, "x", n)
  end

  rule pin(c, n, p) do
    bsucc(b, c)
    pout(b, n, p)
    live_in(c, "x", n)
  end

  @doc "A parameter that reaches a read of an x register."
  relation reach_param(u: symbol, n: number, param: number)

  rule reach_param(u, n, p) do
    exposed(block: b, kind: "x", n: n, u: u)
    pin(b, n, p)
  end

  output reach_use
  output reach_param
end

defmodule Argus.Test.Twin.Dom do
  @moduledoc """
  Dominators of every block its function's entry reaches: `d` dominates
  `n` when `n` cannot be reached from the entry while avoiding `d`.
  """
  use Herbrand.Rules

  include Argus.Test.Twin.Blocks

  relation entry(func: symbol, block: symbol)

  rule entry(f, e), do: function_start(f, e)

  @doc "A block the entry reaches, with its function."
  relation reach(func: symbol, block: symbol)
  rule reach(f, e), do: entry(f, e)

  rule reach(f, c) do
    reach(f, b)
    bsucc(b, c)
  end

  @doc "`block` is reachable from the entry on a path that avoids `avoid`."
  relation avoids(avoid: symbol, block: symbol)

  rule avoids(d, e) do
    reach(f, d)
    entry(f, e)
    d != e
  end

  rule avoids(d, m) do
    avoids(d, n)
    bsucc(n, m)
    m != d
  end

  # A row budget, as the design gives dominance one: past it the solve refuses.
  limit avoids, 1_000_000

  relation dom(d: symbol, n: symbol)

  rule dom(d, n) do
    reach(f, d)
    reach(f, n)
    not avoids(d, n)
  end

  output dom
end
