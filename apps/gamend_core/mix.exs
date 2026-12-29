defmodule GamendCore.MixProject do
  use Mix.Project

  @version "1.0.7"
  @source_url "https://github.com/appsinacup/gamend"

  def project do
    [
      app: :gamend_core,
      version: System.get_env("GAMEND_CONTENT_APP_VERSION") || @version,
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      dialyzer: [plt_add_apps: [:mix]],
      aliases: aliases(),
      deps: deps(),
      description: description(),
      package: package(),
      docs: docs()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp aliases do
    [
      "deps.get": &deps_get/1,
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"]
    ]
  end

  # Raises :httpc's header limit in the deps that download GitHub release
  # assets with it. Why, and when to remove it: deps_get/1 in the repository's
  # root mix.exs. This app keeps its own deps/, so it needs its own.
  @httpc_downloads [
    rustler_precompiled: "lib/rustler_precompiled.ex",
    elixir_make: "lib/elixir_make/downloader/httpc.ex"
  ]

  defp deps_get(args) do
    Mix.Tasks.Deps.Get.run(args)

    unpatched = "options = [body_format: :binary]"
    patched = "options = [body_format: :binary, max_header_size: 65_536]"

    for {dep, path} <- @httpc_downloads,
        file = Path.join([Mix.Project.deps_path(), Atom.to_string(dep), path]),
        {:ok, source} <- [File.read(file)],
        not String.contains?(source, patched) do
      unless String.contains?(source, unpatched),
        do: Mix.raise("#{dep} changed: revisit deps_get/1 in mix.exs")

      File.write!(file, String.replace(source, unpatched, patched))

      Mix.Project.build_path()
      |> Path.dirname()
      |> Path.join("*/lib/#{dep}")
      |> Path.wildcard()
      |> Enum.each(&File.rm_rf!/1)
    end
  end

  defp deps do
    [
      {:argon2_elixir, "~> 5.0"},
      # Kept so hashes written before the Argon2id switch still verify.
      {:bcrypt_elixir, "~> 4.0"},
      {:nebulex, "~> 3.1"},
      {:nebulex_local, "~> 3.1"},
      {:nebulex_distributed, "~> 3.3"},
      {:nebulex_redis_adapter, "~> 3.1"},
      {:decorator, "~> 1.4"},
      {:phoenix, "~> 1.8.3"},
      {:protobuf, "~> 0.17"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.14"},
      {:ecto_sqlite3, "~> 0.12"},
      {:postgrex, ">= 0.0.0"},
      {:swoosh, "~> 1.20"},
      {:gen_smtp, "~> 1.0"},
      {:req, "~> 0.6"},
      {:stripity_stripe, "~> 3.3"},
      {:ex_aws, "~> 2.5"},
      {:ex_aws_s3, "~> 2.5"},
      {:sweet_xml, "~> 0.7"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.0"},
      {:ueberauth, "~> 0.10"},
      {:ueberauth_apple, "~> 0.7"},
      {:ueberauth_steam_strategy, "~> 0.2.2"},
      {:jose, "~> 1.11"},
      {:guardian, "~> 2.3"},
      {:oban, "~> 2.19"},
      # 2.1.0 is the release that replaced kadabra+httpoison with mint (#296),
      # which also avoids a conflict with ueberauth_steam_strategy's
      # httpoison ~> 3.0 pin. Anything older drags hackney back in.
      {:pigeon, "~> 2.1"},
      {:goth, "~> 1.4"},
      # crontab was pulled in transitively by quantum; the Schedule tick worker
      # still parses/matches cron expressions with it.
      {:crontab, "~> 1.1"},
      # IANA time zone database for the reader's local day
      # (`Gamend.Accounts.TimeZone`). Passed explicitly to `DateTime.shift_zone/3`,
      # so no host has to set `:elixir, :time_zone_database`.
      {:tz, "~> 0.28"},
      {:corsica, "~> 2.0"},
      # MDEx leaves its parser to the app: without `mdex_native` it compiles and
      # raises on the first render. Pinned to the minor, as 0.x minors break.
      {:mdex, "~> 0.16.0"},
      {:mdex_native, "~> 0.5"},
      # Syntax highlighting engine MDEx delegates to; without it fenced code
      # renders as undifferentiated text.
      {:lumis, "~> 0.10"},
      # What lumis and mdex_native build their NIF with when GitHub will not
      # serve the precompiled one (RUSTLER_PRECOMPILED_FORCE_BUILD_ALL=1). The
      # version ex_sctp asks for, in gamend_web.
      {:rustler, "~> 0.37.1", runtime: false},
      # A grammar is its own dependency. One no package supplies renders its
      # fence as plain text, silently, so each language the guides fence is
      # here; `~> 0.26.0` is the tree-sitter series Lumis 0.10 loads.
      {:lumis_wasm_bundle_web, "~> 0.1"},
      {:lumis_wasm_bash, "~> 0.26.0"},
      {:lumis_wasm_c, "~> 0.26.0"},
      {:lumis_wasm_cmake, "~> 0.26.0"},
      {:lumis_wasm_comment, "~> 0.26.0"},
      {:lumis_wasm_cpp, "~> 0.26.0"},
      {:lumis_wasm_dockerfile, "~> 0.26.0"},
      {:lumis_wasm_elixir, "~> 0.26.0"},
      {:lumis_wasm_gleam, "~> 0.26.0"},
      {:lumis_wasm_lua, "~> 0.26.0"},
      {:lumis_wasm_protobuf, "~> 0.26.0"},
      {:lumis_wasm_rust, "~> 0.26.0"},
      {:lumis_wasm_toml, "~> 0.26.0"},
      {:lumis_wasm_wgsl, "~> 0.26.0"},
      {:lumis_wasm_yaml, "~> 0.26.0"},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      # The GDScript transpiler, for the in-process plugin build tests. At runtime
      # the host ships it (a dependency of the root app); the core only calls
      # it when it is loaded, so the core itself does not depend on it.
      {:gamend_plugin_tools, path: "../../sdk_tools", only: :test}
    ]
  end

  defp description do
    """
    Core functionality for Gamend, including user management, authentication, friends, matchmaking, and more.
    """
  end

  defp package do
    [
      name: "gamend_core",
      licenses: ["MIT"],
      links: %{
        "GitHub" => @source_url,
        "Changelog" => "#{@source_url}/blob/main/CHANGELOG.md"
      },
      files: ~w(lib priv/repo .formatter.exs mix.exs README.md LICENSE)
    ]
  end

  defp docs do
    [
      main: "readme",
      source_url: @source_url,
      source_ref: "v#{@version}",
      extras: ["README.md", "../../CHANGELOG.md"],
      # Group Gamend.Hooks callbacks by entity (User / Lobby / Group / …)
      # instead of one alphabetical list. Same classifier as the SDK docs and
      # the admin runtime page.
      groups_for_docs: hook_doc_groups(),
      # Forty-odd modules in one alphabetical list buries the dozen that are
      # actually entry points, so group them the way the guides do.
      groups_for_modules: module_groups()
    ]
  end

  defp module_groups do
    [
      Accounts: [~r/^Gamend\.(Accounts|Apple|OAuth)/],
      Lobbies: [~r/^Gamend\.Lobb(ies|ySnapshots)/],
      Matchmaking: [~r/^Gamend\.(Matchmaking|ReadyChecks)/],
      Social: [~r/^Gamend\.(Friends|Groups|Parties|Chat)/],
      Progression: [~r/^Gamend\.(Quests|Leaderboards|Tournaments)/],
      Economy: [~r/^Gamend\.(Economy|Inventory|Payments)/],
      "Storage & content": [~r/^Gamend\.(KV|Storage|Content|Theme|Settings)/],
      Delivery: [~r/^Gamend\.(Notifications|Push|Realtime)/],
      Plugins: [~r/^Gamend\.Hooks/],
      Operations: [
        ~r/^Gamend\.(Retention|IpBans|Limits|Jobs|Schedule|Cache|Repo|Async|Config|Env|Lock|Mailer)/
      ],
      # Building blocks a plugin rarely touches directly.
      Internals: [~r/^Gamend\.(Schema|Types|UUIDv7|Proto)/]
    ]
  end

  @hook_groups ~w(Lifecycle User Lobby Group Party Chat Quest Leaderboard Tournament
                  Matchmaking ReadyCheck Payments Economy Push KV)

  defp hook_doc_groups do
    for group <- @hook_groups do
      {:"#{group} hooks",
       fn meta -> meta[:kind] == :callback and hook_group(to_string(meta[:name])) == group end}
    end
  end

  defp hook_group(name) do
    cond do
      name in ~w(after_startup before_stop on_custom_hook) -> "Lifecycle"
      String.contains?(name, "kv") -> "KV"
      String.contains?(name, "chat") -> "Chat"
      String.contains?(name, "quest") -> "Quest"
      String.contains?(name, "score") -> "Leaderboard"
      String.contains?(name, "matchmaking") -> "Matchmaking"
      String.contains?(name, "ready_check") -> "ReadyCheck"
      String.contains?(name, "push") -> "Push"
      String.contains?(name, "tournament") -> "Tournament"
      String.contains?(name, "purchase") or String.contains?(name, "entitlement") -> "Payments"
      String.contains?(name, "wallet") or String.contains?(name, "inventory") -> "Economy"
      String.contains?(name, "party") -> "Party"
      String.contains?(name, "group") -> "Group"
      String.contains?(name, "lobby") -> "Lobby"
      String.contains?(name, "user") -> "User"
      true -> "Other"
    end
  end
end
