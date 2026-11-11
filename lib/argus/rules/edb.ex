defmodule Argus.Rules.Edb do
  @moduledoc """
  The primitive facts of a module: what its transcript says
  (`Argus.Transcript`), one row for each function, instruction and
  operand, and nothing decided. `Argus.Edb` writes them.

  Only the core program reads these relations (`Argus.Rules.Core`): they
  are as many rows as a program has instructions and operands, and every
  one moves with any edit to a function's body. Every other program
  reads what the core program derives from them, and a lint holds that
  (`Argus.Lints.Closure`, `A007`).

  ## Operands

  An operand's `pos` is its position after the opcode, as
  `Argus.Transcript.Layout` lays an instruction out. A scalar operand
  has `sub` 0. An item of a list operand shares its list's `pos` and has
  `sub` 0, 1, and so on, and `operand_list` gives the list's length. A
  `bs_match` holds a list of commands: command `c` has its name at `sub`
  `16c` and its fields after it.

  Each operand is a row of the relation of its kind, so that every
  column has a type: a register joins a register, and a count is a
  number a rule can compute with.

  ## What is not here yet

  A literal operand is its spelling (`operand_literal`), as the facts
  spell literals today; it becomes a term when terms are transcribed. A
  typed register's type is not written until then either. The chunks
  (docs, debug info, specs), the attributes and the imports are still
  read by the extractors that own them.
  """

  use Herbrand.Rules, library: true

  include Argus.Rules.Types

  @doc "A function of a module, and whether the module exports it (1 or 0)."
  relation function(func: func_id, mod: symbol, name: symbol, arity: number, exported: number),
    mode: :mutable

  input function

  @doc """
  The instruction a function is entered at: its entry label. (Not
  `function_entry`, which is still the fact relation that holds the
  label's number.)
  """
  relation function_start(func: func_id, entry: instr_id), mode: :mutable
  input function_start

  @doc "An instruction of `func`, with its opcode."
  relation instr(id: instr_id, func: func_id, op: symbol), mode: :mutable
  input instr

  @doc """
  An instruction's position in its function's layout, from 0. Split from
  `instr` because it is what an edit moves for every later instruction:
  only a rule that orders two instructions reads it.
  """
  relation instr_index(id: instr_id, index: number), mode: :mutable
  input instr_index

  @doc "The instruction laid out after one, whether or not control falls into it."
  relation follows(id: instr_id, next: instr_id), mode: :mutable
  input follows

  @doc "A line marker (`line`, `debug_line`) that names a source line, with the line."
  relation line_marker(id: instr_id, line: number), mode: :mutable
  input line_marker

  @doc "A register operand: `kind` is `x`, `y` or `fr`."
  relation operand_reg(id: instr_id, pos: number, sub: number, kind: symbol, n: number),
    mode: :mutable

  input operand_reg

  @doc "An atom operand, spelled as `inspect/1` spells it (`:ok`, `GenServer`, `nil`)."
  relation operand_atom(id: instr_id, pos: number, sub: number, name: symbol), mode: :mutable
  input operand_atom

  @doc "An integer operand that a 64-bit number holds."
  relation operand_int(id: instr_id, pos: number, sub: number, value: int64), mode: :mutable
  input operand_int

  @doc """
  A literal operand that is no atom and no such integer (a literal term,
  a float, a larger integer, a string), by its spelling.
  """
  relation operand_literal(id: instr_id, pos: number, sub: number, text: symbol), mode: :mutable
  input operand_literal

  @doc "The empty list as an operand."
  relation operand_nil(id: instr_id, pos: number, sub: number), mode: :mutable
  input operand_nil

  @doc """
  A label operand, by the label instruction it names. No label (`{f, 0}`)
  is no row.
  """
  relation operand_label(id: instr_id, pos: number, sub: number, target: instr_id),
    mode: :mutable

  input operand_label

  @doc """
  An untagged number: an arity, a live count, a size, the words of an
  allocation, and the number of a `label` instruction.
  """
  relation operand_count(id: instr_id, pos: number, sub: number, n: number), mode: :mutable
  input operand_count

  @doc "A bare atom: the name of a test or a BIF, of a `bs_match` command, a flag."
  relation operand_name(id: instr_id, pos: number, sub: number, name: symbol), mode: :mutable
  input operand_name

  @doc """
  A function named by module, name and arity: the callee of a call, the
  target of `make_fun3`, the function a `call_fun2` is known to call. `mod` is spelled as `inspect/1` spells it and
  `name` as the atom's text, as a function's ID spells both.
  """
  relation operand_mfa(id: instr_id, pos: number, mod: symbol, name: symbol, arity: number),
    mode: :mutable

  input operand_mfa

  @doc "A list operand, with the number of its items (of its commands, for a `bs_match`)."
  relation operand_list(id: instr_id, pos: number, length: number), mode: :mutable
  input operand_list

  @doc """
  An operand of a shape the transcript does not know, as `inspect/1`
  prints it: a newer compiler's. Nothing reads it; a test holds it empty
  over the modules of the release argus is built with.
  """
  relation operand_other(id: instr_id, pos: number, sub: number, text: symbol), mode: :mutable
  input operand_other
end
