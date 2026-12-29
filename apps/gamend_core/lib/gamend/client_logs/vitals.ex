defmodule Gamend.ClientLogs.Vitals do
  @moduledoc """
  What a device's frames cost, read from the `vitals` lines a client sends
  through its logs, so devices and screens can be ranked by it (Admin →
  Vitals).

  The lines stay log lines (`Gamend.ClientLogs` emits them like any other);
  this keeps their numbers too, one row a run and screen (`client_vitals`):

    * `frames n=… p50=… p95=… p99=… max=… over16=… over33=…` (ms, and the
      share of frames over each budget in %), a stretch of a screen;
    * `open settle=…` (ms from the move to the frame it settled on), a
      screen opened.

  Percentiles cannot be merged exactly, so a run's are summed weighted by
  the frames each stretch drew, and read back as the frame-weighted mean
  (`devices/1`, `screens/1`). Other lines in the category are left as lines.
  Rows go with their session (`Gamend.Retention`).
  """

  use Gamend.Schema
  import Ecto.Query

  alias Gamend.ClientLogs.Session
  alias Gamend.Repo

  @category "vitals"
  @frames "frames"
  @open "open"
  # A number past these is a client's mistake or a lie, not a frame.
  @max_ms 600_000.0
  @max_frames 1_000_000

  @type t :: %__MODULE__{}

  schema "client_vitals" do
    field :client_session_id, :string
    field :screen, :string, default: ""
    field :device_id, :string, default: ""
    field :platform, :string, default: ""
    field :app_version, :string, default: ""
    field :build, :string, default: ""
    field :frames, :integer, default: 0
    field :p50_sum, :float, default: 0.0
    field :p95_sum, :float, default: 0.0
    field :p99_sum, :float, default: 0.0
    field :over16_sum, :float, default: 0.0
    field :over33_sum, :float, default: 0.0
    field :max_ms, :float, default: 0.0
    field :opens, :integer, default: 0
    field :open_ms_sum, :float, default: 0.0
    field :open_ms_max, :float, default: 0.0

    timestamps(type: :utc_datetime_usec)
  end

  @doc "The log category whose lines carry vitals."
  @spec category() :: String.t()
  def category, do: @category

  @doc """
  The numbers of one entry's message, `{:frames, map}` or `{:open, map}`,
  or nil for a line that is neither or carries no frames.
  """
  @spec parse(String.t()) :: {:frames | :open, map()} | nil
  def parse(message) when is_binary(message) do
    case String.split(message, " ", trim: true) do
      [@frames | pairs] -> frames(numbers(pairs))
      [@open | pairs] -> open(numbers(pairs))
      _ -> nil
    end
  end

  defp frames(%{"n" => n} = values) when n >= 1 and n <= @max_frames do
    frames = round(n)

    {:frames,
     %{
       frames: frames,
       p50_sum: ms(values, "p50") * frames,
       p95_sum: ms(values, "p95") * frames,
       p99_sum: ms(values, "p99") * frames,
       over16_sum: share(values, "over16") * frames,
       over33_sum: share(values, "over33") * frames,
       # literal-ok: a key of the client's line, as it spells it
       max_ms: ms(values, "max")
     }}
  end

  defp frames(_values), do: nil

  defp open(%{"settle" => _} = values), do: {:open, %{open_ms: ms(values, "settle")}}
  defp open(_values), do: nil

  defp numbers(pairs) do
    for pair <- pairs, [key, value] <- [String.split(pair, "=", parts: 2)], into: %{} do
      {key, number(value)}
    end
  end

  defp number(value) do
    case Float.parse(value) do
      {n, _rest} when n >= 0 -> n
      _ -> 0.0
    end
  end

  defp ms(values, key), do: values |> Map.get(key, 0.0) |> min(@max_ms)
  defp share(values, key), do: values |> Map.get(key, 0.0) |> min(100.0)

  @doc """
  Keep the numbers of a batch's `vitals` entries (`%{category, screen,
  message}` each, as `Gamend.ClientLogs` normalizes them) on their run's row
  per screen. Counts move in the database, so two nodes flushing one run's
  batches at once lose neither.
  """
  @spec record(Session.t(), [map()]) :: :ok
  def record(%Session{} = session, entries) do
    entries
    |> Enum.filter(&(&1.category == @category))
    |> Enum.flat_map(fn entry ->
      case parse(entry.message) do
        nil -> []
        parsed -> [{entry.screen, parsed}]
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.each(fn {screen, lines} -> add(session, screen, sum(lines)) end)
  end

  defp sum(lines) do
    zero = %{
      frames: 0,
      p50_sum: 0.0,
      p95_sum: 0.0,
      p99_sum: 0.0,
      over16_sum: 0.0,
      over33_sum: 0.0,
      max_ms: 0.0,
      opens: 0,
      open_ms_sum: 0.0,
      open_ms_max: 0.0
    }

    Enum.reduce(lines, zero, fn
      {:frames, line}, acc ->
        line
        |> Map.delete(:max_ms)
        |> Enum.reduce(%{acc | max_ms: max(acc.max_ms, line.max_ms)}, fn {key, value}, sums ->
          Map.update!(sums, key, &(&1 + value))
        end)

      {:open, %{open_ms: ms}}, acc ->
        %{
          acc
          | opens: acc.opens + 1,
            open_ms_sum: acc.open_ms_sum + ms,
            open_ms_max: max(acc.open_ms_max, ms)
        }
    end)
  end

  @summed [:frames, :p50_sum, :p95_sum, :p99_sum, :over16_sum, :over33_sum, :opens, :open_ms_sum]

  defp add(session, screen, sums) do
    now = DateTime.utc_now()

    row =
      sums
      |> Map.take(@summed ++ [:max_ms, :open_ms_max])
      |> Map.merge(%{
        id: Gamend.UUIDv7.generate(),
        client_session_id: session.client_session_id,
        screen: screen,
        device_id: session.device_id || "",
        platform: session.platform || "",
        app_version: session.app_version || "",
        build: session.build || "",
        inserted_at: now,
        updated_at: now
      })

    {_count, _} =
      Repo.insert_all(__MODULE__, [row],
        on_conflict: [inc: Enum.map(@summed, &{&1, Map.fetch!(sums, &1)}), set: [updated_at: now]],
        conflict_target: [:client_session_id, :screen]
      )

    # Forward only, as `ClientLogs` moves `max_seq`: `GREATEST` is Postgres's.
    raise_to(session, screen, :max_ms, sums.max_ms)
    raise_to(session, screen, :open_ms_max, sums.open_ms_max)
  end

  defp raise_to(_session, _screen, _field, value) when value <= 0, do: :ok

  defp raise_to(session, screen, field, value) do
    {_count, _} =
      __MODULE__
      |> where([v], v.client_session_id == ^session.client_session_id and v.screen == ^screen)
      |> where([v], field(v, ^field) < ^value)
      |> Repo.update_all(set: [{field, value}])

    :ok
  end

  # ── Reading ────────────────────────────────────────────────────────────────

  # The mean of a column's sum over another's (nil when that is 0), as a
  # float on both adapters: SQLite keeps a whole REAL as an integer, and its
  # integer division would drop the fraction.
  defmacrop ratio(total, count) do
    quote do
      type(
        fragment("(? * 1.0) / NULLIF(?, 0)", sum(unquote(total)), sum(unquote(count))),
        :float
      )
    end
  end

  @doc """
  The devices whose frames cost the most: one row an install (`device_id`,
  with its platform, version and build), frame-weighted p50, p95 and p99,
  the share of frames over 16.7 and 33 ms, the longest frame, the frames and
  the runs, slowest p95 first.

  `opts`: `:platform`, `:app_version`, `:build` (`""` for any), `:since` (a
  `DateTime`; rows updated after it), `:page` and `:page_size` (default 50).
  """
  @spec devices(keyword()) :: [map()]
  def devices(opts \\ []) do
    opts
    |> by_device()
    |> select([v], %{
      device_id: v.device_id,
      platform: v.platform,
      app_version: v.app_version,
      build: v.build,
      frames: type(sum(v.frames), :integer),
      runs: count(v.client_session_id, :distinct),
      p50: ratio(v.p50_sum, v.frames),
      p95: ratio(v.p95_sum, v.frames),
      p99: ratio(v.p99_sum, v.frames),
      over16: ratio(v.over16_sum, v.frames),
      over33: ratio(v.over33_sum, v.frames),
      max: max(v.max_ms)
    })
    |> order_by([v],
      desc: ratio(v.p95_sum, v.frames),
      asc: v.device_id,
      asc: v.platform,
      asc: v.app_version,
      asc: v.build
    )
    |> Gamend.Query.page(page: opts[:page], page_size: Keyword.get(opts, :page_size, 50))
    |> Repo.all()
  end

  @doc "How many rows `devices/1`'s filters hold, every page."
  @spec count_devices(keyword()) :: non_neg_integer()
  def count_devices(opts \\ []) do
    opts
    |> by_device()
    |> select([v], %{device_id: v.device_id})
    |> count_groups()
  end

  defp by_device(opts) do
    opts
    |> filtered()
    |> where([v], v.frames > 0)
    |> group_by([v], [v.device_id, v.platform, v.app_version, v.build])
  end

  defp count_groups(query), do: Repo.one(from(g in subquery(query), select: count()))

  @doc """
  The screens, slowest to open first: how many openings, the mean and the
  longest ms to settle, and the frame-weighted p95 and share over 16.7 ms
  of the frames drawn on them, across every device `opts` (as `devices/1`)
  lets in.
  """
  @spec screens(keyword()) :: [map()]
  def screens(opts \\ []) do
    opts
    |> filtered()
    |> group_by([v], v.screen)
    |> select([v], %{
      screen: v.screen,
      opens: type(sum(v.opens), :integer),
      open_ms: ratio(v.open_ms_sum, v.opens),
      open_max: max(v.open_ms_max),
      frames: type(sum(v.frames), :integer),
      p95: ratio(v.p95_sum, v.frames),
      over16: ratio(v.over16_sum, v.frames),
      devices: count(v.device_id, :distinct)
    })
    |> order_by([v],
      desc: fragment("COALESCE(?, 0)", ratio(v.open_ms_sum, v.opens)),
      asc: v.screen
    )
    |> Gamend.Query.page(page: opts[:page], page_size: Keyword.get(opts, :page_size, 50))
    |> Repo.all()
  end

  @doc "How many screens `screens/1`'s filters hold, every page."
  @spec count_screens(keyword()) :: non_neg_integer()
  def count_screens(opts \\ []) do
    opts
    |> filtered()
    |> group_by([v], v.screen)
    |> select([v], %{screen: v.screen})
    |> count_groups()
  end

  @doc "The platforms, versions and builds seen, for the page's filters."
  @spec options() :: %{platforms: [String.t()], app_versions: [String.t()], builds: [String.t()]}
  def options do
    %{
      platforms: distinct_values(:platform),
      app_versions: distinct_values(:app_version),
      builds: distinct_values(:build)
    }
  end

  defp distinct_values(field) do
    __MODULE__
    |> where([v], field(v, ^field) != "")
    |> select([v], field(v, ^field))
    |> distinct(true)
    |> order_by([v], desc: field(v, ^field))
    |> limit(100)
    |> Repo.all()
  end

  defp filtered(opts) do
    Enum.reduce(opts, from(v in __MODULE__), fn
      {field, value}, query
      when field in [:platform, :app_version, :build] and value not in [nil, ""] ->
        where(query, [v], field(v, ^field) == ^value)

      {:since, %DateTime{} = since}, query ->
        where(query, [v], v.updated_at >= ^since)

      _other, query ->
        query
    end)
  end
end
