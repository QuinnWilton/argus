defmodule Argus.Rules.Clientlib.Order do
  @moduledoc """
  Site ordering within one function iteration. `runs_after(before, after)` means some
  control-flow path connects the sites; it does not prove the later site always
  executes.
  Seed `asked` with calls or receives. Targets may also be branches. BIFs, fun/apply
  calls, and sends lack ordered-site facts; supporting them requires pipeline changes.
  Order helper work by its call site, including the receiving call for a closure.
  Exclude loop back edges. Try-handler edges originate at the try, not each protected
  instruction. No post-dominance is computed.
  Instantiate RunsAfter, add asked(before), and read runs_after(before, after).
  Traversal starts only from requested blocks. Component declarations stay indented for
  dl_declarations_test and add no inputs.
  """

  use Herbrand.Rules

  component RunsAfter do
    relation asked(before: instr_id)
    relation runs_after(before: instr_id, after: instr_id)

    @doc "The blocks holding an asked instruction, and what their flow reaches."
    relation asked_block(block: instr_id)
    relation flows_to(from: instr_id, to: instr_id)

    rule asked_block(b) do
      asked(a)
      site_block(id: a, block: b)
    end

    rule flows_to(b, c) do
      asked_block(b)
      block_flow(b, c)
    end

    rule flows_to(b, d) do
      flows_to(b, c)
      block_flow(c, d)
    end

    rule runs_after(a, z) do
      asked(a)
      site_block(id: a, block: b, idx: i)
      site_block(id: z, block: b, idx: j)
      i < j
    end

    rule runs_after(a, z) do
      asked(a)
      site_block(id: a, block: b)
      flows_to(b, c)
      site_block(id: z, block: c)
    end
  end
end
