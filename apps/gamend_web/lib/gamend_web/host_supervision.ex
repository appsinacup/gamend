defmodule GamendWeb.HostSupervision do
  @moduledoc """
  The canonical supervision tree for a Gamend host application.

  A host app owns its own `Application.start/2`, so historically it also owned a
  hand-written children list. That list is not host-specific — it is core's, and
  every core feature that adds a process needs a line in *every* host's copy.
  Nothing enforces that, and nothing fails loudly when it is missed: a missing
  child means enqueues target a process that was never started, so the feature
  silently no-ops while its config still reads "on".

  That is not hypothetical. Before this module existed, one host had drifted by
  six children (`Cache.Stats`, `Cache.Sync`, `IpBanSync`, `Retention`,
  `Tournaments.Ticker`, `Matchmaking.Worker`), an unbounded task supervisor and
  a buffered writer, the last of which cost a full debugging session to find,
  because every other signal said it was working.

  So the list lives here, next to the features that populate it, and hosts call
  `children/1`. Host-specific processes go in `:extra` rather than into a fork
  of the list.

  ## Usage

      def start(_type, _args) do
        GamendWeb.HostSupervision.init_runtime()

        Supervisor.start_link(
          GamendWeb.HostSupervision.children(extra: [MyHost.Thing]),
          strategy: :one_for_one,
          name: MyHost.Supervisor
        )
      end
  """

  alias Gamend.Bans.Cache, as: BanCache
  alias Gamend.Chat.Moderation.Cache, as: ModerationCache
  alias Gamend.Repo.SlowLog
  alias GamendWeb.Plugs.GeoCountry

  @doc """
  Set up the ETS tables and OS services children assume already exist.

  Must run before `children/1` is supervised: the Schedule tick reads the
  registry `Gamend.Schedule.start_link/0` creates, and the ban/geo plugs
  read theirs on the first request. Safe to call more than once.

  ## Options

    * `:host_app` — the host's OTP app, scanned for `Gamend.Settings.Provider`
      declarations. Defaults to the `:host_static_app` config, which a host
      already sets to name itself.
  """
  @spec init_runtime(keyword()) :: :ok
  def init_runtime(opts \\ []) do
    # Before validation, not after: a setting the host declared is invisible
    # until its app is scanned, and an invisible setting is the bad kind of
    # broken. `Gamend.Settings.apps/0` is core's two apps plus whatever is
    # registered, so a host app that declares settings and never registers
    # itself gets no boot validation, no admin Settings row, and nothing in
    # `mix gamend.settings.env_example` — while `Settings.get/2` quietly keeps
    # answering with the compiled default. Someone sets the env var, nothing
    # happens, and nothing says why.
    #
    # Every host hit this, so it is core's job rather than a line each fork has
    # to know to write.
    register_host_app(opts)

    # Before anything starts: a missing required setting should stop the boot
    # here, with a list of what is missing, rather than surface later as a
    # crash-loop in whichever child needed it.
    env = Application.get_env(:gamend_web, :environment, :prod)
    Gamend.Settings.validate!(env)
    Gamend.Clock.validate!()
    refuse_published_secret!(env)

    Application.start(:os_mon)

    # Every host gets the slow query and long transaction lines in its log:
    # without them a "database is locked" names the waiter and never the
    # holder.
    SlowLog.attach()

    # ETS owner for the Schedule registry + protected-callback set — must exist
    # before the Oban Cron tick fires.
    Gamend.Schedule.start_link()
    # Active IP and account bans, read on every request.
    BanCache.init_table()
    GeoCountry.init_table()
    # The crawler token pattern and the DNS-check cache, read per request.
    GamendWeb.Crawlers.init()
    # Word blocklist + active mutes, read on every outgoing chat message.
    ModerationCache.init_table()

    :ok
  end

  # `:gamend_web` is the default of `:host_static_app` and is already scanned,
  # so an unconfigured host registers nothing and nothing changes for it.
  defp register_host_app(opts) do
    host_app =
      Keyword.get_lazy(opts, :host_app, fn ->
        GamendWeb.host_app()
      end)

    if host_app not in Gamend.Settings.apps() do
      Gamend.Settings.add_app(host_app)
    end

    :ok
  end

  # Secrets that have appeared in this repository, and are therefore known to
  # everyone. `docker-compose.yml` shipped the first one as a literal for a long
  # time, so a deployment that started from the stock file is running with a key
  # an attacker can read on GitHub — and since the Guardian secret falls back to
  # `secret_key_base`, that key mints API tokens for any account, admin included.
  #
  # Refusing to boot is the point: this cannot be a warning, because the failure
  # it prevents is silent and total, and a warning in a container log is a
  # warning nobody reads.
  @published_secrets [
    "1DdaMAX56nUh1tvXniEEuQNsGNvgADndawxrJ3YFZlLXc9EOahC/NFDgowCDUFwb"
  ]

  defp refuse_published_secret!(:prod) do
    [
      {"GAMEND_AUTH_SECRET_KEY_BASE", Gamend.Settings.get(Gamend.Accounts, :secret_key_base)},
      {"GAMEND_AUTH_GUARDIAN_SECRET_KEY",
       Gamend.Settings.get(Gamend.Accounts, :guardian_secret_key)}
    ]
    |> Enum.each(fn {name, value} ->
      if value in @published_secrets do
        raise """
        #{name} is set to a value published in the Gamend repository.

        It signs session cookies and API tokens, so anyone who has read the
        repository can forge a token for any account on this server, including
        an administrator.

        Generate a new one and restart:

            #{name}=$(mix phx.gen.secret)

        Treat any data this server has handled as exposed, and revoke sessions
        once the new key is in place.
        """
      end
    end)
  end

  defp refuse_published_secret!(_env), do: :ok

  @doc """
  Core's children, in start order.

  Options:

  - `:plugins` — start `Gamend.Hooks.PluginManager` (default `true`). Hosts
    that ship no plugins, and test configs that load them separately, pass
    `false`.
  - `:extra` — host-specific children, appended after core's. Anything here is
    genuinely host-owned; if it is a core feature it belongs in this list
    instead, so every host gets it.

  Order matters and is deliberate: `Repo` and `Cache` before anything that
  reads them, `PluginManager` before `Endpoint` so hooks resolve on the first
  request, and the periodic workers last so a slow sweep never delays boot.
  """
  @spec children(keyword()) :: [Supervisor.child_spec() | {module(), term()} | module()]
  def children(opts \\ []) when is_list(opts) do
    plugins? = Keyword.get(opts, :plugins, true)
    extra = Keyword.get(opts, :extra, [])

    [
      GamendWeb.Telemetry,
      GamendWeb.PromEx,
      Gamend.Repo,
      # The line callers wait in for `Gamend.Lock` (`Gamend.Lock.Local`)
      Gamend.Lock.Queue,
      {Gamend.Cache, []},
      # Aggregates cache hit/miss + overload counters for the admin dashboard
      Gamend.Cache.Stats,
      # Bounded: when full, Gamend.Async runs work inline (back-pressure)
      {Task.Supervisor, name: Gamend.TaskSupervisor, max_children: 200},
      {DNSCluster, query: Application.get_env(:gamend_web, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Gamend.PubSub, pool_size: pool_size(:pubsub_pool_size)},
      # Who is online, cluster-wide (`Gamend.Presence`). Right after PubSub, its
      # only need: the endpoint's sockets track themselves on it, and the stale
      # sweeper reads it on its first sweep at boot.
      {Gamend.Presence, pool_size: pool_size(:presence_pool_size)},
      # One broadcast for a burst of changes to the same thing
      Gamend.Coalesce,
      # Apply cache invalidations broadcast by other instances
      Gamend.Cache.Sync,
      GamendWeb.ConnectionTracker,
      # Load active bans (IP and account) and mirror ban events from other
      # instances
      Gamend.Bans.Sync,
      # Close a newly banned or deleted account's sockets and open pages
      GamendWeb.AccountKicks,
      # Load the word blocklist + mutes, mirror moderation events from other
      # instances, and sweep expired mutes
      Gamend.Chat.Moderation.Sync,
      {GamendWeb.RateLimit, clean_period: :timer.minutes(5)},
      GamendWeb.AdminLogBuffer,
      # Periodic cleanup of old geo-country minute buckets
      GamendWeb.GeoCountryCleaner
    ] ++
      plugin_children(plugins?) ++
      [
        # Dev only (`:ignore` elsewhere): what changed on disk, so a request
        # reloads code and checks migrations only after a change.
        GamendWeb.DevWatch,
        GamendWeb.Endpoint,
        # Coalesces is_online transitions into one write per window, so a
        # connect storm of distinct players is not one transaction each.
        Gamend.Accounts.PresenceWriter,
        # One watcher per page a player is online in, for a socket with no
        # terminate/2 to rely on (`Gamend.Accounts.Online.watch/2`)
        {Task.Supervisor, name: Gamend.Accounts.Online.Watchers},
        # Gathers analytics counters and events and lands them in batches
        # (`Gamend.Analytics.track/3`), so a page view is never a database
        # write on the request's connection.
        Gamend.Analytics.Buffer,
        # Periodically mark stale online users as offline (safety net for crashes)
        Gamend.Accounts.StalePresenceSweeper,
        # Prune old chat messages / notifications / payment events (RETENTION_* env vars)
        Gamend.Retention,
        # Hourly: Stripe checkouts still open past their session's life are
        # reconciled, for a webhook that never arrived
        Gamend.Payments.StripeSweeper,
        Gamend.Notifications.DigestSweeper,
        # Tournament lifecycle: transitions, draws, match deadlines, recurrence
        Gamend.Tournaments.Ticker,
        # Push delivery processes (Goth + Pigeon dispatchers); supervises
        # nothing when no PUSH_*/APNS_* vars are set. Before Oban so
        # dispatchers are up when push-queue workers start running.
        Gamend.Push.Supervisor,
        # Durable background jobs (Gamend.Jobs) + the per-minute Cron tick
        # that drives Gamend.Schedule.
        {Oban, Gamend.Jobs.oban_config()},
        # Worker that drives the matchmaking sweep
        Gamend.Matchmaking.Worker,
        # Cuts the theme's srcset width variants for a project's own static
        # files, at boot and after a theme reload. Its first pass runs after
        # init returns, so ImageMagick never holds up the boot.
        GamendWeb.ResponsiveImages
      ] ++
      extra
  end

  # Both pools shard by topic and default to 1, which is what a single-node
  # deployment has always run. Read here rather than baked into config so the
  # admin settings page reports the live value.
  defp pool_size(setting) do
    case Gamend.Settings.get(GamendWeb.Realtime, setting) do
      n when is_integer(n) and n > 0 -> n
      _ -> 1
    end
  end

  # Load hook plugins (OTP apps) shipped under modules/plugins/*.
  defp plugin_children(true), do: [Gamend.Hooks.PluginManager]
  defp plugin_children(false), do: []
end
