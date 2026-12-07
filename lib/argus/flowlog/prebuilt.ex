defmodule Argus.FlowLog.Prebuilt do
  @moduledoc false

  # Engines built ahead of time for argus's own programs, published with
  # each release: one bundle per platform, holding the tool and the engine
  # of every built-in program, named in the package with its SHA-256
  # (`priv/flowlog/prebuilt.json`, compiled into this module so an escript
  # has it too). A machine without Rust runs the built-in analyses from a
  # bundle, and one with Rust skips building them; a program of a user's
  # own is always built (`Argus.FlowLog.Program`).
  #
  # A bundle is used only when everything about it checks out:
  #
  #   * the package names one for this platform, built from these
  #     toolchain sources (`Argus.FlowLog.Native.digest/0`);
  #   * the file's SHA-256 is the one the package names, checked before
  #     anything in it is unpacked;
  #   * it holds only regular files where a bundle keeps them: its
  #     `bundle.json`, the tool at `bin/`, and each engine and its manifest
  #     at `engines/<digest>/`;
  #   * its `bundle.json` names the same sources and platform;
  #   * its tool runs on this machine (a cache on a filesystem mounted
  #     `noexec` runs nothing).
  #
  # An engine is found by its program's digest, which argus computes for
  # itself (`Argus.FlowLog.program_digest/2`): a bundle's engine for
  # another version of a program is never used, and `Argus.FlowLog.Engine`
  # refuses one that answers for another digest. When a bundle is
  # unavailable or fails a check, argus builds the engine with Rust, or
  # without it says why it cannot.
  #
  # `ARGUS_FLOWLOG_PREBUILT=0` turns bundles off: argus downloads nothing.
  # A bundle is unpacked once per machine, under the cache root's
  # `prebuilt/<sha256>/`, and only once the root is the user's own, as
  # the toolchain's must be (`Argus.FlowLog.Toolchain.owned_dir/1`):
  # argus runs the bundle's tool from there. Offline (`Argus.Offline`),
  # argus uses a bundle already unpacked and downloads none.
  #
  # A download that fails is not tried again for an hour: a machine
  # without Rust and without a network would otherwise try at every run,
  # and wait out the connection's timeout each time. The failure is kept
  # beside the bundles (`prebuilt/<sha256>.failed`); `mix argus.flowlog
  # build` forgets it and tries at once (`forget_failures/0`).

  alias Argus.FlowLog.Native
  alias Argus.FlowLog.Toolchain

  @manifest_path Path.expand("../../../priv/flowlog/prebuilt.json", __DIR__)
  @external_resource @manifest_path
  @manifest (case File.read(@manifest_path) do
               {:ok, text} -> :json.decode(text)
               {:error, :enoent} -> nil
             end)

  @format 1
  @digest ~r/\A[0-9a-f]{64}\z/
  @failure ~r/\A[0-9a-f]{64}\.failed\z/

  # How long a failed download stands before a run tries again, in seconds.
  @retry_after 3600

  @typedoc "A bundle the package offers for this platform."
  @type offer :: %{
          triple: String.t(),
          url: String.t(),
          sha256: String.t(),
          bytes: non_neg_integer()
        }

  @typedoc "Why no bundle is used."
  @type reason ::
          :disabled
          | :none
          | {:unsupported_platform, String.t()}
          | {:no_bundle, String.t()}
          | {:other_sources, String.t()}
          | {:download_failed, String.t(), term()}
          | {:checksum_mismatch, String.t(), String.t()}
          | {:bad_bundle, String.t()}
          | {:unrunnable, String.t()}
          | :offline
          | {:recently_failed, String.t(), non_neg_integer(), String.t(), Path.t()}
          | {:untrusted_root, Path.t(), String.t()}
          | {:unwritable_root, Path.t(), String.t()}
          | {:needs_target, String.t()}

  @doc """
  The platform a bundle must be built for, as a Rust target triple:
  `{:ok, triple}`, or `{:error, {:unsupported_platform, architecture}}`
  for one no bundle is built for. Every Linux of an architecture shares
  one, built for musl and linked static: it needs no dynamic loader and
  no C library of the system's, so it runs on glibc and musl systems
  alike, of any age, and on NixOS.
  """
  @spec platform() :: {:ok, String.t()} | {:error, reason()}
  def platform, do: platform(to_string(:erlang.system_info(:system_architecture)))

  @doc "`platform/0` for the system architecture `arch`, as the VM names it."
  @spec platform(String.t()) :: {:ok, String.t()} | {:error, reason()}
  def platform(arch) do
    cond do
      arch =~ ~r/\Aaarch64-apple-darwin/ -> {:ok, "aarch64-apple-darwin"}
      arch =~ ~r/\Ax86_64-apple-darwin/ -> {:ok, "x86_64-apple-darwin"}
      arch =~ ~r/\Ax86_64-.*-linux-(gnu|musl)/ -> {:ok, "x86_64-unknown-linux-musl"}
      arch =~ ~r/\Aaarch64-.*-linux-(gnu|musl)/ -> {:ok, "aarch64-unknown-linux-musl"}
      true -> {:error, {:unsupported_platform, arch}}
    end
  end

  @doc """
  The bundle the package offers for this platform, or why there is none.
  """
  @spec offer() :: {:ok, offer()} | {:error, reason()}
  def offer do
    arch = to_string(:erlang.system_info(:system_architecture))

    with :ok <- enabled(),
         {:ok, manifest} <- manifest(),
         :ok <- same_sources(manifest),
         {:ok, [triple | _] = triples} <- triples(arch) do
      bundles = manifest["bundles"] || %{}

      Enum.find_value(triples, {:error, {:no_bundle, triple}}, fn candidate ->
        case bundles do
          %{^candidate => %{"url" => url, "sha256" => sha, "bytes" => bytes}} ->
            {:ok, %{triple: candidate, url: url, sha256: String.downcase(sha), bytes: bytes}}

          _ ->
            nil
        end
      end)
    end
  end

  @doc """
  The triples of the bundles that run on a machine of the architecture
  `arch`, the one to prefer first: `platform/1`'s, and on a glibc Linux
  the glibc build too, which a package naming no static bundle (0.22.0's)
  offers.
  """
  @spec triples(String.t()) :: {:ok, [String.t()]} | {:error, reason()}
  def triples(arch) do
    with {:ok, triple} <- platform(arch) do
      glibc =
        case Regex.run(~r/\A(x86_64|aarch64)-.*-linux-gnu/, arch) do
          [_, cpu] -> ["#{cpu}-unknown-linux-gnu"]
          nil -> []
        end

      {:ok, [triple | glibc]}
    end
  end

  defp enabled do
    if Argus.Env.get(:flowlog_prebuilt) == "0", do: {:error, :disabled}, else: :ok
  end

  # The package's offer, or a test's (application env), which never
  # widens what is checked.
  defp manifest do
    case Application.get_env(:argus_beam, :flowlog_prebuilt, @manifest) do
      %{"format" => @format} = manifest -> {:ok, manifest}
      _ -> {:error, :none}
    end
  end

  defp same_sources(%{"native" => native}) do
    if native == Native.digest(), do: :ok, else: {:error, {:other_sources, native}}
  end

  defp same_sources(_), do: {:error, :none}

  @doc """
  The unpacked bundle for this platform: `{:ok, dir}` once it is
  downloaded, checked and unpacked (once per machine), and its tool runs
  here, or why it cannot be used. `opts` take `:progress`
  (`Argus.FlowLog.Toolchain.announce/2`).
  """
  @spec fetch(keyword()) :: {:ok, Path.t()} | {:error, reason()}
  def fetch(opts \\ []) do
    with {:ok, offer} <- offer(),
         {:ok, prebuilt} <- Toolchain.owned_dir("prebuilt") do
      dir = Path.join(prebuilt, offer.sha256)

      fetched =
        if unpacked?(dir) do
          {:ok, dir}
        else
          Toolchain.locked({:prebuilt, offer.sha256}, fn ->
            if unpacked?(dir), do: {:ok, dir}, else: obtain(offer, dir, opts)
          end)
        end

      with {:ok, dir} <- fetched, :ok <- runnable(dir), do: {:ok, dir}
    end
  end

  @doc """
  What this machine holds of the bundle `offer`, downloading nothing:
  `{:ok, dir}` when it is unpacked and runs here, `:absent` when it is
  not downloaded, or why it is not used (a download that failed within
  the hour, a tool that does not run here).
  """
  @spec local(offer()) :: {:ok, Path.t()} | :absent | {:error, reason()}
  def local(offer) do
    with {:ok, prebuilt} <- Toolchain.owned_dir("prebuilt") do
      dir = Path.join(prebuilt, offer.sha256)

      cond do
        unpacked?(dir) -> with :ok <- runnable(dir), do: {:ok, dir}
        failure = recent_failure(offer) -> {:error, failure}
        true -> :absent
      end
    end
  end

  # Checked once per VM, whatever the answer: a solve that finds no
  # compiled engine installed asks the bundle for one, and on a machine
  # that cannot run it (NixOS) would otherwise start its tool every time.
  # The next VM checks again, so a system that has since learned to load
  # it (nix-ld) uses it.
  defp runnable(dir) do
    memo = {__MODULE__, :runs, dir}

    case :persistent_term.get(memo, nil) do
      nil ->
        verdict = check_runs(dir)
        # A bundle in use says so, once per VM: a collection keeps one
        # of another release for as long as runs use it (`stale/2`).
        _ = File.touch(dir)
        :persistent_term.put(memo, verdict)
        verdict

      verdict ->
        verdict
    end
  end

  defp check_runs(dir) do
    with {:ok, tool} <- tool(dir),
         :ok <- Toolchain.runs(tool) do
      :ok
    else
      :error -> {:error, {:bad_bundle, "it holds no tool"}}
      {:error, detail} -> {:error, {:unrunnable, detail}}
    end
  end

  defp unpacked?(dir), do: File.regular?(Path.join(dir, "bundle.json"))

  defp obtain(offer, dir, opts) do
    cond do
      Argus.Offline.offline?() ->
        {:error, :offline}

      failure = recent_failure(offer) ->
        {:error, failure}

      true ->
        case download(offer, dir, opts) do
          {:ok, _dir} = ok ->
            _ = File.rm(failure_path(offer))
            ok

          {:error, reason} = error ->
            remember_failure(offer, reason)
            error
        end
    end
  end

  defp failure_path(offer),
    do: Path.join([Toolchain.root(), "prebuilt", offer.sha256 <> ".failed"])

  # The failure's age is its file's: what it holds is only what to say.
  defp recent_failure(offer) do
    path = failure_path(offer)

    with {:ok, %File.Stat{type: :regular, mtime: at}} <- File.stat(path, time: :posix),
         age = System.os_time(:second) - at,
         true <- age in 0..(@retry_after - 1),
         {:ok, detail} <- File.read(path) do
      {:recently_failed, offer.url, age, String.trim(detail), path}
    else
      _ -> nil
    end
  end

  defp remember_failure(offer, reason) do
    File.write!(failure_path(offer), failure_detail(reason))
  end

  @doc """
  Forgets every failed download, so the next run that needs a bundle
  tries again at once rather than an hour after the failure.
  """
  @spec forget_failures() :: :ok
  def forget_failures do
    dir = Path.join(Toolchain.root(), "prebuilt")

    case File.ls(dir) do
      {:ok, names} ->
        for name <- names, name =~ @failure, do: File.rm(Path.join(dir, name))
        :ok

      {:error, _} ->
        :ok
    end
  end

  @doc """
  What a collection removes of the bundles under the toolchain root
  `root`: the unpacked bundles other than the one this package offers
  that no run has used since `unused_since` (seconds since the epoch;
  another version of argus on this machine may be running on one), the
  failed downloads of other releases an hour on, and what a download
  stopped in the middle (a VM killed) left, an hour on.
  """
  @spec stale(Path.t(), integer()) :: [Path.t()]
  def stale(root, unused_since) do
    keep =
      case offer() do
        {:ok, offer} -> offer.sha256
        {:error, _} -> nil
      end

    dir = Path.join(root, "prebuilt")

    case File.ls(dir) do
      {:ok, names} ->
        for(
          name <- Enum.sort(names),
          name not in [keep, "#{keep}.failed"],
          path = Path.join(dir, name),
          (name =~ @digest and modified(path) < unused_since) or
            (name =~ @failure and idle?(path)),
          do: path
        ) ++ abandoned(dir)

      {:error, _} ->
        []
    end
  end

  defp modified(path) do
    case File.lstat(path, time: :posix) do
      {:ok, %File.Stat{mtime: at}} -> at
      {:error, _} -> 0
    end
  end

  # A download's scratch (`.fetch-*`, the file and the directory it is
  # unpacked in) untouched for an hour: one a run was stopped in the
  # middle of. A live download writes its file as it comes, and gives up
  # after half an hour.
  defp abandoned(dir) do
    case File.ls(dir) do
      {:ok, names} ->
        for name <- Enum.sort(names),
            String.starts_with?(name, ".fetch-"),
            path = Path.join(dir, name),
            idle?(path),
            do: path

      {:error, _} ->
        []
    end
  end

  defp idle?(path) do
    case File.lstat(path, time: :posix) do
      {:ok, %File.Stat{mtime: at}} -> System.os_time(:second) - at >= @retry_after
      {:error, _} -> false
    end
  end

  @doc "The tool in the unpacked bundle at `dir`, when it holds one."
  @spec tool(Path.t()) :: {:ok, Path.t()} | :error
  def tool(dir), do: regular(Path.join([dir, "bin", "argus-flowlog-tool"]))

  @doc """
  The engine and its manifest for `digest` in the unpacked bundle at
  `dir`, when it holds them.
  """
  @spec engine(Path.t(), String.t()) :: {:ok, Path.t(), Path.t()} | :error
  def engine(dir, digest) do
    base = Path.join([dir, "engines", digest])

    with {:ok, engine} <- regular(Path.join(base, "engine")),
         {:ok, manifest} <- regular(Path.join(base, "manifest.json")),
         do: {:ok, engine, manifest}
  end

  defp regular(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular}} -> {:ok, path}
      _ -> :error
    end
  end

  # ── Downloading and unpacking ───────────────────────────────────────

  defp download(offer, dir, opts) do
    Toolchain.announce(
      opts,
      "fetching argus's prebuilt FlowLog engines (#{div(offer.bytes, 1_000_000)} MB, once per release)"
    )

    parent = Path.dirname(dir)
    Enum.each(abandoned(parent), &File.rm_rf/1)
    scratch = Path.join(parent, ".fetch-#{:os.getpid()}-#{System.unique_integer([:positive])}")
    file = scratch <> ".tar.gz"

    try do
      with :ok <- get(offer.url, file),
           :ok <- check_sum(file, offer.sha256),
           :ok <- check_entries(file),
           :ok <- unpack(file, scratch),
           :ok <- check_bundle(scratch, offer.triple) do
        case File.rename(scratch, dir) do
          :ok -> {:ok, dir}
          # Another VM unpacked the same bundle first.
          {:error, :eexist} -> {:ok, dir}
          {:error, :enotempty} -> {:ok, dir}
          {:error, reason} -> {:error, {:bad_bundle, "cannot install it: #{inspect(reason)}"}}
        end
      end
    after
      File.rm(file)
      File.rm_rf(scratch)
    end
  end

  defp get("file://" <> path, file) do
    case File.cp(path, file) do
      :ok -> :ok
      {:error, reason} -> {:error, {:download_failed, "file://" <> path, reason}}
    end
  end

  defp get("https://" <> _ = url, file) do
    with {:ok, _} <- Application.ensure_all_started(:inets),
         {:ok, _} <- Application.ensure_all_started(:ssl),
         {:ok, cacerts} <- cacerts() do
      request = {String.to_charlist(url), [{~c"user-agent", ~c"argus"}]}

      http = [
        timeout: 1_800_000,
        connect_timeout: 30_000,
        autoredirect: true,
        ssl: [
          verify: :verify_peer,
          cacerts: cacerts,
          depth: 4,
          customize_hostname_check: [
            match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
          ]
        ]
      ]

      case :httpc.request(:get, request, http, stream: String.to_charlist(file)) do
        {:ok, :saved_to_file} -> :ok
        {:ok, {{_, status, _}, _, _}} -> {:error, {:download_failed, url, {:http, status}}}
        {:error, reason} -> {:error, {:download_failed, url, reason}}
      end
    else
      {:error, reason} -> {:error, {:download_failed, url, reason}}
    end
  end

  defp get(url, _file), do: {:error, {:download_failed, url, :unsupported_scheme}}

  # The system's CA certificates, which a minimal system (a slim container)
  # may not have: :public_key.cacerts_get/0 raises then (on OTP 28, in its
  # own error handling), and a download must fail, not the run.
  defp cacerts do
    {:ok, :public_key.cacerts_get()}
  rescue
    _ -> {:error, :no_ca_certificates}
  end

  defp check_sum(file, expected) do
    actual =
      file
      |> File.stream!(1_048_576)
      |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
      |> :crypto.hash_final()
      |> Base.encode16(case: :lower)

    if actual == expected, do: :ok, else: {:error, {:checksum_mismatch, expected, actual}}
  end

  # Every entry is a regular file or a directory where a bundle keeps
  # them, so unpacking writes nothing else, and nowhere else.
  defp check_entries(file) do
    case :erl_tar.table(String.to_charlist(file), [:compressed, :verbose]) do
      {:ok, entries} ->
        Enum.find_value(entries, :ok, fn entry ->
          {name, type} = {to_string(elem(entry, 0)), elem(entry, 1)}
          if allowed?(name, type), do: nil, else: {:error, {:bad_bundle, "unexpected #{name}"}}
        end)

      {:error, reason} ->
        {:error, {:bad_bundle, "not a gzipped tar: #{inspect(reason)}"}}
    end
  end

  defp allowed?(name, :directory),
    do: String.trim_trailing(name, "/") in ["bin", "engines"] or engine_dir?(name)

  defp allowed?("bundle.json", :regular), do: true
  defp allowed?("bin/argus-flowlog-tool", :regular), do: true

  defp allowed?("engines/" <> rest, :regular) do
    case String.split(rest, "/") do
      [digest, file] when file in ["engine", "manifest.json"] -> digest =~ @digest
      _ -> false
    end
  end

  defp allowed?(_name, _type), do: false

  defp engine_dir?("engines/" <> rest), do: String.trim_trailing(rest, "/") =~ @digest
  defp engine_dir?(_), do: false

  defp unpack(file, dir) do
    File.mkdir_p!(dir)

    case :erl_tar.extract(String.to_charlist(file), [:compressed, {:cwd, String.to_charlist(dir)}]) do
      :ok ->
        File.chmod!(dir, 0o700)
        for {:ok, path} <- [tool(dir)], do: File.chmod!(path, 0o755)

        for engine <- Path.wildcard(Path.join([dir, "engines", "*", "engine"])),
            do: File.chmod!(engine, 0o755)

        :ok

      {:error, reason} ->
        {:error, {:bad_bundle, "cannot unpack it: #{inspect(reason)}"}}
    end
  end

  defp check_bundle(dir, triple) do
    with {:ok, text} <- File.read(Path.join(dir, "bundle.json")),
         %{"format" => @format, "native" => native, "triple" => ^triple} <- :json.decode(text) do
      if native == Native.digest(),
        do: :ok,
        else: {:error, {:bad_bundle, "built from other toolchain sources (#{native})"}}
    else
      _ ->
        {:error, {:bad_bundle, "its bundle.json is missing, unreadable or for another platform"}}
    end
  rescue
    _ -> {:error, {:bad_bundle, "its bundle.json is not JSON"}}
  end

  # ── Making bundles (a release's CI) ─────────────────────────────────

  @doc """
  Writes the bundle of `engines` (`{program, digest, executable,
  manifest_json_path}`) and the tool at `tool` to
  `out_dir/argus-flowlog-<triple>.tar.gz`, with its offer beside it
  (`.json`: the asset's name, SHA-256 and size, and the sources and
  platform it was built for), and returns the offer's path.
  """
  @spec write_bundle(Path.t(), [{Path.t(), String.t(), Path.t(), Path.t()}], Path.t()) ::
          {:ok, Path.t()} | {:error, reason()}
  def write_bundle(tool, engines, out_dir) do
    with {:ok, triple} <- platform() do
      File.mkdir_p!(out_dir)
      asset = "argus-flowlog-#{triple}.tar.gz"
      archive = Path.join(out_dir, asset)
      staging = Path.join(out_dir, ".bundle-#{System.unique_integer([:positive])}")
      File.mkdir_p!(staging)

      try do
        bundle = %{
          "format" => @format,
          "native" => Native.digest(),
          "triple" => triple,
          "engines" => Map.new(engines, fn {program, digest, _, _} -> {digest, program} end)
        }

        File.write!(Path.join(staging, "bundle.json"), :json.encode(bundle))

        files =
          [{"bundle.json", Path.join(staging, "bundle.json")}, {"bin/argus-flowlog-tool", tool}] ++
            Enum.flat_map(engines, fn {_program, digest, executable, manifest} ->
              [
                {"engines/#{digest}/engine", executable},
                {"engines/#{digest}/manifest.json", manifest}
              ]
            end)

        entries =
          for {name, path} <- files, do: {String.to_charlist(name), String.to_charlist(path)}

        :ok = :erl_tar.create(String.to_charlist(archive), entries, [:compressed])

        sha =
          archive
          |> File.stream!(1_048_576)
          |> Enum.reduce(:crypto.hash_init(:sha256), &:crypto.hash_update(&2, &1))
          |> :crypto.hash_final()
          |> Base.encode16(case: :lower)

        offer = %{
          "asset" => asset,
          "triple" => triple,
          "native" => Native.digest(),
          "sha256" => sha,
          "bytes" => File.stat!(archive).size
        }

        path = archive <> ".json"
        File.write!(path, :json.encode(offer))
        {:ok, path}
      after
        File.rm_rf(staging)
      end
    end
  end

  @doc """
  Whether this machine's builds make the bundle `platform/0` names: `:ok`,
  or `{:error, {:needs_target, triple}}` on Linux, whose bundle is the
  static build for a musl target, unless builds are for it
  (`Argus.FlowLog.Toolchain.build_target/0`).
  """
  @spec bundles_here() :: :ok | {:error, reason()}
  def bundles_here do
    with {:ok, triple} <- platform() do
      cond do
        not String.ends_with?(triple, "-linux-musl") -> :ok
        Toolchain.build_target() == triple -> :ok
        true -> {:error, {:needs_target, triple}}
      end
    end
  end

  @doc """
  The package's offer (`priv/flowlog/prebuilt.json`) for the bundles a
  release's builds wrote (`write_bundle/3`'s `.json` files), each at
  `base_url/<asset>`. Every bundle must be built from these sources.
  """
  @spec offer_json([Path.t()], String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def offer_json(offer_paths, base_url) do
    offers = Enum.map(offer_paths, &(&1 |> File.read!() |> :json.decode()))

    case Enum.reject(offers, &(&1["native"] == Native.digest())) do
      [] ->
        bundles =
          Map.new(offers, fn offer ->
            {offer["triple"],
             %{
               "url" => String.trim_trailing(base_url, "/") <> "/" <> offer["asset"],
               "sha256" => offer["sha256"],
               "bytes" => offer["bytes"]
             }}
          end)

        json = %{"format" => @format, "native" => Native.digest(), "bundles" => bundles}
        {:ok, IO.iodata_to_binary(:json.format(json)) <> "\n"}

      other ->
        {:error,
         "built from other toolchain sources than these: " <>
           Enum.map_join(other, ", ", &(&1["asset"] || "?"))}
    end
  end

  @doc """
  Whether `reason` is about a bundle the package offers this machine,
  which it could use once the reason is gone (a download that failed,
  one that does not run here), rather than about there being none.
  """
  @spec offered?(reason()) :: boolean()
  def offered?(reason) when reason in [:disabled, :none], do: false

  def offered?({tag, _}) when tag in [:unsupported_platform, :no_bundle, :other_sources],
    do: false

  def offered?(_reason), do: true

  @doc "A sentence for a user saying why no bundle was used."
  @spec describe(reason()) :: String.t()
  def describe(:disabled), do: "prebuilt engines are turned off (ARGUS_FLOWLOG_PREBUILT=0)"
  def describe(:none), do: "this build of argus offers no prebuilt engines"

  def describe({:unsupported_platform, arch}),
    do: "argus publishes no prebuilt engines for #{arch}"

  def describe({:no_bundle, triple}), do: "this release has no prebuilt engines for #{triple}"

  def describe({:other_sources, _}),
    do: "the prebuilt engines this package names were built from other toolchain sources"

  def describe({:download_failed, url, reason}),
    do: "downloading #{url} failed: #{download_error(reason)}"

  def describe({:checksum_mismatch, expected, actual}),
    do:
      "the download's SHA-256 is #{actual}, not the #{expected} the package names; it was not used"

  def describe({:bad_bundle, detail}), do: "the downloaded bundle was refused: #{detail}"

  def describe(:offline),
    do:
      "argus is offline (#{Argus.Offline.env_var()} or --offline), and has not downloaded " <>
        "the prebuilt engines yet"

  def describe({:recently_failed, url, age, detail, path}),
    do:
      "downloading #{url} failed #{minutes(age)} ago (#{detail}); argus tries again an " <>
        "hour after, or at once on `mix argus.flowlog build` or once #{path} is removed"

  def describe({tag, _, _} = reason) when tag in [:untrusted_root, :unwritable_root],
    do: Toolchain.describe(reason)

  def describe({:unrunnable, "it needs glibc" <> _ = detail}),
    do: "the prebuilt engines do not run on this machine (the bundle's tool: #{detail})"

  def describe({:unrunnable, detail}),
    do:
      "the prebuilt engines do not run on this machine (the bundle's tool: #{detail})" <>
        unrunnable_hint(detail)

  def describe({:needs_target, triple}),
    do:
      "a Linux bundle is the static build for #{triple}: build it with " <>
        "ARGUS_FLOWLOG_TARGET=#{triple} (`rustup target add #{triple}`, and musl-gcc as " <>
        "CC_#{String.replace(triple, "-", "_")})"

  defp unrunnable_hint(detail) do
    cond do
      detail =~ "permission denied" ->
        "; the cache may be on a filesystem mounted noexec: set ARGUS_FLOWLOG_DIR to " <>
          "one that runs programs"

      detail =~ ~r/dynamic/ ->
        "; it is linked for a generic system, which NixOS, for one, loads only with " <>
          "nix-ld (programs.nix-ld.enable)"

      true ->
        ""
    end
  end

  # What went wrong, as a failed download keeps it: its URL is the
  # offer's, said again when the failure is.
  defp failure_detail({:download_failed, _url, reason}), do: download_error(reason)
  defp failure_detail(reason), do: describe(reason)

  defp download_error({:failed_connect, info}) when is_list(info) do
    to =
      case List.keyfind(info, :to_address, 0) do
        {:to_address, {host, port}} -> " to #{host}:#{port}"
        _ -> ""
      end

    case List.keyfind(info, :inet, 0) do
      {:inet, _, reason} -> "cannot connect#{to}: #{posix(reason)}"
      _ -> "cannot connect#{to}: #{inspect(info)}"
    end
  end

  defp download_error({:http, status}), do: "the server answered HTTP #{status}"

  defp download_error(:no_ca_certificates),
    do:
      "this system has no CA certificates to check the server with (install them: " <>
        "ca-certificates on Debian, Ubuntu and Alpine)"

  defp download_error(:timeout), do: "it timed out"
  defp download_error(reason) when is_atom(reason), do: posix(reason)
  defp download_error(reason), do: inspect(reason)

  # A POSIX error's sentence (`nxdomain`: "non-existing domain"), or the
  # term itself for one that is not.
  defp posix(reason) when is_atom(reason) do
    case :inet.format_error(reason) do
      ~c"unknown POSIX error" ++ _ -> inspect(reason)
      text -> "#{text} (#{reason})"
    end
  end

  defp posix(reason), do: inspect(reason)

  defp minutes(seconds) when seconds < 60, do: "less than a minute"
  defp minutes(seconds) when seconds < 120, do: "a minute"
  defp minutes(seconds), do: "#{div(seconds, 60)} minutes"
end
