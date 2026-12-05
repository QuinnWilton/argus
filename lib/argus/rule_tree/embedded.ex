defmodule Argus.RuleTree.Embedded do
  @moduledoc false

  # argus's Datalog rules as the tree of FlowLog files a solve reads,
  # carried in this module's code as one gzipped literal.
  # `Argus.RuleTree.shipped/0` unpacks them when it needs a directory.
  #
  # The tree is written from the rule modules (`Argus.Rules.tree/0`) when
  # this module compiles, so this module is the one place where compiling
  # argus depends on its rules: it waits for every rule module of the
  # build (`Argus.Rules.compiled!/0`) and names each one's source an
  # external resource. An edit to a rule recompiles the rule's module and
  # this one, and moves the tree's digest (`digest/0`), which names the
  # directory it unpacks to. A rule module added or removed is an edit to
  # the module that includes it.

  alias Argus.EmbeddedTree

  for module <- Argus.Rules.compiled!() do
    @external_resource List.to_string(module.module_info(:compile)[:source])
  end

  # Rules that do not link, or do not check, have no tree. The fault is
  # the rule's, so it is reported at the rule's line and not at this
  # module's.
  @files (try do
            Argus.Rules.tree()
          rescue
            error in Herbrand.Link.Error ->
              reraise CompileError,
                      [
                        file: error.file || __ENV__.file,
                        line: error.line || __ENV__.line,
                        description: error.detail || error.message
                      ],
                      __STACKTRACE__

            # Rules that link and do not check: the first error's place,
            # and every error in the description.
            error in Herbrand.Check.Error ->
              span =
                Enum.find_value(error.diagnostics, fn diagnostic ->
                  Herbrand.Diagnostic.error?(diagnostic) && diagnostic.span
                end)

              reraise CompileError,
                      [
                        file: (span && span.file) || __ENV__.file,
                        line: (span && span.line) || __ENV__.line,
                        description: error.message
                      ],
                      __STACKTRACE__
          end)

  @digest EmbeddedTree.digest(@files)
  @payload EmbeddedTree.pack(@files)

  @doc "The digest of the tree of rules: every file by its path and content."
  @spec digest() :: String.t()
  def digest, do: @digest

  @doc "Every file of the tree, by its path relative to its root, with its content."
  @spec files() :: EmbeddedTree.files()
  def files, do: EmbeddedTree.unpack(@payload)

  @doc "The tree unpacked under `base`, at `<base>/<digest>` (`Argus.EmbeddedTree.unpack!/4`)."
  @spec unpack!(Path.t()) :: Path.t()
  def unpack!(base),
    do: EmbeddedTree.unpack!(base, @digest, files(), "install argus's Datalog rules at")
end
