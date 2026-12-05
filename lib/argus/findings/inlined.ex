defmodule Argus.Findings.Inlined do
  @moduledoc false

  # One finding for one written instruction.
  #
  # The analyses read a straight-line private helper where it is called
  # (`Argus.Pipeline.Forwarders`), so a call written once in a helper is
  # an instruction of each caller, and what turns on its place is decided
  # caller by caller. Where several callers are reported alike for it,
  # that is one flaw in one line of source, not one for each caller:
  # `once/2` keeps the first such finding and makes each other caller a
  # related frame of it.
  #
  # Two findings are of one written instruction when their instructions
  # are the same instruction of the same helper, by the relation
  # `inlined` at depth 0, and alike when their analysis, kind, severity
  # and title are the same. A finding at a caller's own instruction, or
  # one with no instruction, is left as it is.

  alias Argus.Findings
  alias Argus.InstrId

  @typedoc """
  The instructions that are a helper's, by ID: for each, the helper and
  the instruction's index there, as the `inlined` relation's rows of
  depth 0 hold them.
  """
  @type written :: %{optional(String.t()) => {helper :: String.t(), index :: String.t()}}

  @label "the same call, read here at another caller of the helper that makes it"

  @doc "The label of the frame a folded finding becomes."
  @spec label() :: String.t()
  def label, do: @label

  @doc """
  The depth-0 rows of `inlined` (`[instr, helper, idx, depth, at]`, each
  column as the facts hold it) as `t:written/0`.
  """
  @spec written([[String.t()]]) :: written()
  def written(rows) do
    for [instr, helper, index, "0", _at] <- rows, into: %{}, do: {instr, {helper, index}}
  end

  @doc """
  `findings` with those of one written instruction that are alike made
  one: the first stands, in the order given, and each other is a
  related frame of it, after its own.
  """
  @spec once([Findings.finding()], written()) :: [Findings.finding()]
  def once(findings, written) when map_size(written) == 0, do: findings

  def once(findings, written) do
    {kept, _first} =
      Enum.reduce(findings, {[], %{}}, fn finding, {kept, first} ->
        case key(finding, written) do
          nil ->
            {[finding | kept], first}

          key ->
            case first do
              %{^key => position} ->
                {List.update_at(kept, length(kept) - 1 - position, &beside(&1, finding)), first}

              _ ->
                {[finding | kept], Map.put(first, key, length(kept))}
            end
        end
      end)

    Enum.reverse(kept)
  end

  defp key(%{instr: %InstrId{} = instr} = finding, written) do
    with {helper, index} <- Map.get(written, InstrId.format(instr)) do
      {finding.analysis, finding.kind, finding.severity, finding.title, helper, index}
    end
  end

  defp key(_finding, _written), do: nil

  defp beside(first, other) do
    frame = %{
      label: @label,
      module: other.module,
      mfa: other.mfa,
      instr: other.instr,
      to_instr: nil,
      to_block: nil,
      at_source: other.at_source
    }

    %{first | related: first.related ++ [frame]}
  end
end
