defmodule Argus.Rules.Clientlib.FileTables do
  @moduledoc """
  The calls that read a file or name a path, as facts: what the host's
  walks of where bytes came from and where a path goes read
  (`Argus.Extractors.DecodedOrigin`, `Argus.Extractors.PathTraversal`).

  Each walk reads its table when argus is compiled, and a fact a
  package adds does not reach it.

  A module is spelled as `inspect/1` spells it and a function by its
  name, as `remote_call` spells both. A position is 0-based.
  """

  use Herbrand.Rules, library: true

  @doc "A call that answers the contents of the file its first argument names."
  relation file_read_api(mod: symbol, name: symbol, arity: number)

  facts file_read_api: [
          {"File", "read", 1},
          {"File", "read", 2},
          {"File", "read!", 1},
          {"File", "read!", 2},
          {":file", "read_file", 1},
          {":file", "read_file", 2}
        ]

  @doc "A call that reads a build artifact: the chunks of a BEAM file, a loaded module's object code."
  relation artifact_read_api(mod: symbol, name: symbol, arity: number)

  facts artifact_read_api: [
          {":beam_lib", "chunks", 2},
          {":beam_lib", "chunks", 3},
          {":beam_lib", "all_chunks", 1},
          {":code", "get_object_code", 1}
        ]

  @doc "A call that answers a directory of the build: what is read from under it the build wrote."
  relation build_dir_api(mod: symbol, name: symbol, arity: number)

  facts build_dir_api: [
          {"Mix.Project", "manifest_path", 0},
          {"Mix.Project", "manifest_path", 1},
          {"Mix.Project", "build_path", 0},
          {"Mix.Project", "build_path", 1},
          {"Mix.Project", "app_path", 0},
          {"Mix.Project", "app_path", 1},
          {"Mix.Project", "compile_path", 0},
          {"Mix.Project", "compile_path", 1}
        ]

  @doc """
  A `File` call that acts on the path in its argument `arg`: on that
  one file (`leaf`: a path that is a bare file name is safe there), or
  on what is under it or wherever a rename lands (`tree`). `cp`
  copies to a file, unlike `cp_r`: a directory destination fails. It
  keeps both of its positions, since a source an attacker chooses can
  disclose a file.
  """
  relation path_argument_api(mod: symbol, name: symbol, arity: number, arg: number, reach: symbol)

  facts path_argument_api: [
          {"File", "cp", 2, 0, "leaf"},
          {"File", "cp", 2, 1, "leaf"},
          {"File", "cp", 3, 0, "leaf"},
          {"File", "cp", 3, 1, "leaf"},
          {"File", "cp!", 2, 0, "leaf"},
          {"File", "cp!", 2, 1, "leaf"},
          {"File", "cp!", 3, 0, "leaf"},
          {"File", "cp!", 3, 1, "leaf"},
          {"File", "write", 2, 0, "leaf"},
          {"File", "write", 3, 0, "leaf"},
          {"File", "write!", 2, 0, "leaf"},
          {"File", "write!", 3, 0, "leaf"},
          {"File", "read", 1, 0, "leaf"},
          {"File", "read!", 1, 0, "leaf"},
          {"File", "read", 2, 0, "leaf"},
          {"File", "read!", 2, 0, "leaf"},
          {"File", "rm", 1, 0, "leaf"},
          {"File", "rm!", 1, 0, "leaf"},
          {"File", "cp_r", 2, 0, "tree"},
          {"File", "cp_r", 2, 1, "tree"},
          {"File", "cp_r", 3, 0, "tree"},
          {"File", "cp_r", 3, 1, "tree"},
          {"File", "cp_r!", 2, 0, "tree"},
          {"File", "cp_r!", 2, 1, "tree"},
          {"File", "cp_r!", 3, 0, "tree"},
          {"File", "cp_r!", 3, 1, "tree"},
          {"File", "rename", 2, 0, "tree"},
          {"File", "rename", 2, 1, "tree"},
          {"File", "rename", 3, 0, "tree"},
          {"File", "rename", 3, 1, "tree"},
          {"File", "rename!", 2, 0, "tree"},
          {"File", "rename!", 2, 1, "tree"},
          {"File", "rename!", 3, 0, "tree"},
          {"File", "rename!", 3, 1, "tree"},
          {"File", "rm_rf", 1, 0, "tree"},
          {"File", "rm_rf!", 1, 0, "tree"},
          {"File", "rmdir", 1, 0, "tree"},
          {"File", "rmdir!", 1, 0, "tree"},
          {"File", "mkdir", 1, 0, "tree"},
          {"File", "mkdir!", 1, 0, "tree"},
          {"File", "mkdir_p", 1, 0, "tree"},
          {"File", "mkdir_p!", 1, 0, "tree"}
        ]
end
