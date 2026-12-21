defmodule Gamend.Accounts.Preferences do
  @moduledoc """
  A user's private settings (`users.preferences`): what only they see and
  change — notification choices (`Gamend.Notifications.Preferences`), their
  time zone (`Gamend.Accounts.TimeZone`) and the site language they last used
  (`locale/1`, for email written to them).

  Kept out of `metadata` on purpose: metadata is sent to friends, lobby and
  party members (`User.serialize_brief/1`), and a user's time zone or email
  choices are nobody else's business. Every user serializer lists its fields,
  and this one is in none of them.

  Writes are serialized per user (`Gamend.Lock`) and re-read the row, so two
  settings changed at once cannot lose each other.

  Some are set by the page itself (`put_client/3`, `PUT /preferences`): the
  site's theme, and whatever a host adds to
  `config :gamend_core, :client_preferences` (a map of key to allowed
  values, e.g. `%{"game_sounds" => ~w(on off)}`, or to a `{module,
  function}` answering them, e.g. the languages the site serves). Only
  those keys, with only those values, can be written that way. A client
  also says its device's time zone that way (`"timezone"`, an IANA name):
  kept as the browser's is (`Gamend.Accounts.TimeZone.put_device/2`),
  unless the user chose one by hand.

  `"friend_requests"` is core's too, `"on"` or `"off"`: off, nobody can send
  the user a friend request (`friend_requests?/1`,
  `Gamend.Friends.create_request/2`). On until they say otherwise.

  Those, and the time zone, are what a client reads back, as the row
  `preferences` (`row/1`, `Gamend.KV.Computed`): its owner's only, moved by
  every change here, so a second device sees the theme or the sound change
  the first made.
  """

  alias Gamend.Accounts
  alias Gamend.Accounts.TimeZone
  alias Gamend.Accounts.User
  alias Gamend.Repo

  require Gamend.Accounts.ThemeName, as: ThemeName

  @doc "A user's preferences map (string keys), empty when none are set."
  @spec get(User.t() | nil) :: map()
  def get(%User{preferences: %{} = prefs}), do: prefs
  def get(_user), do: %{}

  @doc "The site language the user last read in (a locale code), or nil."
  @spec locale(User.t() | nil) :: String.t() | nil
  def locale(user) do
    case get(user)["locale"] do
      locale when is_binary(locale) -> locale
      _ -> nil
    end
  end

  @friend_requests "friend_requests"
  @on "on"
  @off "off"
  @client %{"theme" => ~w(dark light system), @friend_requests => [@on, @off]}
  @row "preferences"
  @time_zone "timezone"

  @doc """
  The preferences a page may set (`put_client/3`) from a list: core's
  `theme` and `friend_requests`, and the host's `:client_preferences`, each with its allowed
  values. The device's `"timezone"` is set there too, from any known zone.
  """
  @spec client_keys() :: %{String.t() => [String.t()]}
  def client_keys do
    :gamend_core
    |> Application.get_env(:client_preferences, %{})
    |> Map.new(fn {key, values} -> {key, allowed(values)} end)
    |> then(&Map.merge(@client, &1))
  end

  defp allowed({mod, fun}) when is_atom(mod) and is_atom(fun), do: apply(mod, fun, [])
  defp allowed(values) when is_list(values), do: values
  defp allowed(_values), do: []

  @doc """
  Save a preference a page set: `{:ok, user}`, or `{:error, :invalid}` for a
  key or value not in `client_keys/0`. The theme's `"system"` removes the
  saved theme, so the device decides again. `"timezone"` is no key of
  `client_keys/0`: its value is any known IANA zone, the device's, saved
  unless the user picked one by hand (`TimeZone.put_device/2`); a host's
  `:client_preferences` entry for it is not read.
  """
  @spec put_client(User.t(), String.t(), String.t()) :: {:ok, User.t()} | {:error, term()}
  def put_client(%User{} = user, @time_zone, zone) when is_binary(zone) do
    case TimeZone.put_device(user, zone) do
      {:ok, user} -> {:ok, user}
      {:error, _reason} -> {:error, :invalid}
    end
  end

  def put_client(%User{} = user, key, value) when is_binary(key) and is_binary(value) do
    cond do
      value not in Map.get(client_keys(), key, []) -> {:error, :invalid}
      key == "theme" and value == ThemeName.system() -> update(user, &Map.delete(&1, key))
      true -> update(user, &Map.put(&1, key, value))
    end
  end

  def put_client(_user, _key, _value), do: {:error, :invalid}

  @doc """
  The row `preferences` (`Gamend.KV.Computed`) for the user in `scope`:
  what they set of `client_keys/0` (no theme where the device decides) and
  their `"timezone"`, or nil with no such user.
  """
  @spec row(%{user_id: String.t() | nil}) :: map() | nil
  def row(%{user_id: id}) when is_binary(id) do
    case Accounts.get_user(id) do
      %User{} = user -> Map.take(get(user), [@time_zone | Map.keys(client_keys())])
      _none -> nil
    end
  end

  def row(_scope), do: nil

  @doc ~s[The theme the user saved, `"dark"` or `"light"`, or nil.]
  @spec theme(User.t() | nil) :: String.t() | nil
  def theme(user) do
    case get(user)["theme"] do
      theme when theme in [ThemeName.dark(), ThemeName.light()] -> theme
      _ -> nil
    end
  end

  @doc "Whether other players may send the user a friend request: yes, unless they turned it off."
  @spec friend_requests?(User.t() | nil) :: boolean()
  def friend_requests?(user), do: get(user)[@friend_requests] != @off

  @doc "Let other players send the user friend requests, or not. Requests already waiting stay."
  @spec put_friend_requests(User.t(), boolean()) :: {:ok, User.t()} | {:error, term()}
  def put_friend_requests(%User{} = user, on?) when is_boolean(on?),
    do: put_client(user, @friend_requests, if(on?, do: @on, else: @off))

  @doc """
  Change a user's preferences: `fun` gets the current map and returns the
  new one. `{:ok, user}` with the saved user; the row `preferences` moves.
  """
  @spec update(User.t(), (map() -> map())) :: {:ok, User.t()} | {:error, term()}
  def update(%User{id: id}, fun) when is_function(fun, 1) do
    result =
      Gamend.Lock.serialize("user_preferences", id, fn ->
        case Repo.get(User, id) do
          nil ->
            {:error, :not_found}

          current ->
            current
            |> Ecto.Changeset.change(preferences: fun.(current.preferences || %{}))
            |> Repo.update()
        end
      end)

    case result do
      {:ok, {:ok, updated}} ->
        Accounts.invalidate_user_cache(updated)
        Gamend.KV.refresh(@row, user_id: id)
        {:ok, updated}

      {:ok, other} ->
        other

      {:error, reason} ->
        {:error, reason}
    end
  end
end
