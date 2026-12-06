defmodule Gamend.Accounts.NameSweep do
  @moduledoc """
  The names taken before a word was on the blocklist
  (`Gamend.Chat.Moderation.name_allowed?/1`), which only a change of their
  own would otherwise check.

  `run/1` lists every username, display name, group title or description
  and lobby title the blocklist refuses. With `apply: true` a username is
  replaced with a generated one and a display name is cleared, through
  `Gamend.Accounts.update_username/2` and `update_user_display_name/2` (the
  caches and the live updates as for a player's own change); groups and
  lobbies are only listed, for a moderator to rename.

  It needs the blocklist loaded, so it runs in the running app, never in a
  bare `eval`:

      bin/gamend_host rpc "Gamend.Accounts.NameSweep.run() |> IO.inspect()"
      bin/gamend_host rpc "Gamend.Accounts.NameSweep.run(apply: true) |> IO.inspect()"

  Under Mix, `mix gamend.names.sweep [--apply]`.
  """

  import Ecto.Query

  require Logger

  alias Gamend.Accounts
  alias Gamend.Accounts.User
  alias Gamend.Accounts.UsernameGenerator
  alias Gamend.Chat.Moderation
  alias Gamend.Groups.Group
  alias Gamend.Lobbies.Lobby
  alias Gamend.Repo

  @batch 1_000
  @username_attempts 4

  @type found :: %{
          usernames: [{Ecto.UUID.t(), String.t()}],
          display_names: [{Ecto.UUID.t(), String.t()}],
          groups: [{Ecto.UUID.t(), String.t()}],
          lobbies: [{Ecto.UUID.t(), String.t()}],
          changed: non_neg_integer()
        }

  @doc """
  Every name the blocklist refuses, as `{id, name}`, and with `apply: true`
  the players' ones changed (`changed` counts them).
  """
  @spec run(keyword()) :: found()
  def run(opts \\ []) do
    apply? = Keyword.get(opts, :apply, false)

    users = refused(User, [:username, :display_name])
    usernames = for {id, %{username: name}} <- users, refused?(name), do: {id, name}
    display_names = for {id, %{display_name: name}} <- users, refused?(name), do: {id, name}

    changed =
      if apply?,
        do: count_ok(usernames, &rename/1) + count_ok(display_names, &clear_display_name/1),
        else: 0

    %{
      usernames: usernames,
      display_names: display_names,
      groups: for({id, row} <- refused(Group, [:title, :description]), do: {id, row.title}),
      lobbies: for({id, row} <- refused(Lobby, [:title]), do: {id, row.title}),
      changed: changed
    }
  end

  # The rows of `schema` with a refused value in one of `fields`, a batch of
  # ids at a time.
  defp refused(schema, fields, after_id \\ nil, acc \\ []) do
    rows =
      schema
      |> where([r], ^after_condition(after_id))
      |> order_by([r], asc: r.id)
      |> limit(@batch)
      |> select([r], map(r, ^[:id | fields]))
      |> Repo.all()

    found =
      for row <- rows, Enum.any?(fields, &refused?(Map.get(row, &1))), do: {row.id, row}

    case rows do
      [] -> Enum.reverse(acc)
      rows -> refused(schema, fields, List.last(rows).id, Enum.reverse(found, acc))
    end
  end

  defp after_condition(nil), do: dynamic(true)
  defp after_condition(id), do: dynamic([r], r.id > ^id)

  defp refused?(name) when is_binary(name) and name != "", do: not Moderation.name_allowed?(name)
  defp refused?(_name), do: false

  defp count_ok(found, fun), do: Enum.count(found, fn {id, _name} -> fun.(id) == :ok end)

  defp rename(id, attempt \\ 1) do
    with %User{} = user <- Accounts.get_user(id) do
      case Accounts.update_username(user, %{"username" => UsernameGenerator.generate()}) do
        {:ok, _user} ->
          :ok

        {:error, reason} when attempt < @username_attempts ->
          Logger.info("name sweep: #{id} generated name refused (#{inspect(reason)}), again")
          rename(id, attempt + 1)

        {:error, reason} ->
          Logger.error("name sweep: #{id} username not replaced: #{inspect(reason)}")
          :error
      end
    end
  end

  defp clear_display_name(id) do
    with %User{} = user <- Accounts.get_user(id) do
      case Accounts.update_user_display_name(user, %{"display_name" => nil}) do
        {:ok, _user} ->
          :ok

        {:error, reason} ->
          Logger.error("name sweep: #{id} display name not cleared: #{inspect(reason)}")
          :error
      end
    end
  end
end
