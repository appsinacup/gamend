defmodule Gamend.Accounts.Profile do
  @moduledoc """
  Changing what a user shows the world: display name, username, avatar, age and
  metadata, and the storage that goes with them.

  Split out of `Gamend.Accounts`, which still exposes every function here under
  the same name.
  """

  import Ecto.Query, warn: false
  require Logger
  alias Gamend.Accounts.AgePolicy
  alias Gamend.Accounts.User
  alias Gamend.Repo

  # Upper bound on cross-node staleness for cached user structs: explicit
  # invalidations propagate immediately via `Gamend.Cache.invalidate/1`,
  # and this TTL caps staleness if an invalidation broadcast is ever missed.
  alias Gamend.Accounts

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user display_name.
  """
  @spec change_user_display_name(User.t()) :: Ecto.Changeset.t()
  @spec change_user_display_name(User.t(), map()) :: Ecto.Changeset.t()
  def change_user_display_name(user, attrs \\ %{}) do
    User.display_name_changeset(user, attrs)
  end

  @spec change_username(User.t()) :: Ecto.Changeset.t()
  @spec change_username(User.t(), map()) :: Ecto.Changeset.t()
  def change_username(user, attrs \\ %{}) do
    User.username_changeset(user, attrs)
  end

  @doc """
  Set the user's avatar URL (`profile_url`). Same cache/broadcast/hook path as
  other profile edits: the `before_user_update` hook is asked first, with
  `%{"profile_url" => url}`, and its refusal comes back as
  `{:error, {:hook_rejected, reason}}`.

  For a picture just put in storage use `set_uploaded_avatar/2`, which also
  deletes the picture replaced, or the new one when it is refused.
  """
  @spec update_user_avatar(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def update_user_avatar(%User{} = user, url) when is_binary(url) do
    case Accounts.run_before_user_update(user, %{"profile_url" => url}) do
      {:ok, attrs} -> write_avatar(user, attrs)
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  defp write_avatar(user, attrs) do
    with {:ok, updated} <- user |> User.avatar_changeset(attrs) |> Repo.update() do
      Accounts.user_updated(user, updated)
      {:ok, updated}
    end
  end

  @doc """
  The stored object `key` (`avatars/<user_id>/…`) as the user's avatar, as an
  upload or a copy of a provider's picture sets it.

  The pictures it replaces are deleted from storage. When it is refused, by
  the `before_user_update` hook or the changeset, the object itself is deleted
  instead, unless it is the avatar already.
  """
  @spec set_uploaded_avatar(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def set_uploaded_avatar(%User{} = user, key) when is_binary(key) do
    case update_user_avatar(user, Gamend.Storage.url(key)) do
      {:ok, updated} ->
        _ = prune_replaced_avatars(user.id)
        {:ok, updated}

      {:error, _reason} = error ->
        if stored_avatar_key(user.id) != key, do: Gamend.Storage.delete(key)
        error
    end
  end

  # Keeps what the row names, not what the caller asked for: the hook may have
  # answered another picture, the one worn before among them.
  defp prune_replaced_avatars(user_id),
    do: prune_user_avatars(user_id, stored_avatar_key(user_id) || "")

  defp stored_avatar_key(user_id) do
    case Repo.get(User, user_id) do
      %User{} = user -> User.avatar_key(user_id, user.profile_url)
      nil -> nil
    end
  end

  @doc """
  One of the icons people pick (`Gamend.Icons.picks/0`) as the user's avatar,
  in one of its colours (nil or `""` for none), as the settings page's Save
  sets it: its URL (`Gamend.Icons.path/2`) in `profile_url`, the uploaded
  pictures it replaces gone from storage. The icon stored already is kept as
  it is, nothing written; an icon the user only shows (their id's, while
  `profile_url` holds a provider's picture) is written, so the provider's
  picture never comes back over it. Refused: `:unknown_icon` for a name not
  in the picks, `:unknown_color` for a colour not in `Gamend.Icons.colors/0`,
  and whatever the `before_user_update` hook refuses (`update_user_avatar/2`).
  """
  @spec pick_avatar_icon(User.t(), String.t(), String.t() | nil) ::
          {:ok, User.t()}
          | {:error,
             :unknown_icon | :unknown_color | Ecto.Changeset.t() | {:hook_rejected, term()}}
  def pick_avatar_icon(%User{} = user, name, color) do
    color = if color == "", do: nil, else: color

    cond do
      # A host's own pictures replace the icons (`Gamend.Avatars.icons?/0`).
      not Gamend.Avatars.icons?() or name not in Gamend.Icons.picks() ->
        {:error, :unknown_icon}

      color != nil and not Gamend.Icons.color?(color) ->
        {:error, :unknown_color}

      true ->
        set_avatar_icon(user, Gamend.Icons.path(name, color))
    end
  end

  @doc """
  One of the host's pictures as the user's avatar, or its default icon
  (`Gamend.Avatars.pickable?/1`), as the host's picker page sets it once it
  has checked the picture is theirs to wear: stored in `profile_url` like
  an icon, the uploaded pictures it replaces gone from storage. Refused:
  `:unknown_picture` for any other URL, and whatever the `before_user_update`
  hook refuses (`update_user_avatar/2`).
  """
  @spec pick_avatar_picture(User.t(), String.t()) ::
          {:ok, User.t()}
          | {:error, :unknown_picture | Ecto.Changeset.t() | {:hook_rejected, term()}}
  def pick_avatar_picture(%User{} = user, url) do
    if Gamend.Avatars.pickable?(url),
      do: set_avatar_icon(user, url),
      else: {:error, :unknown_picture}
  end

  defp set_avatar_icon(user, url) do
    written = if url == user.profile_url, do: {:ok, user}, else: update_user_avatar(user, url)

    with {:ok, updated} <- written do
      _ = prune_replaced_avatars(user.id)
      {:ok, updated}
    end
  end

  @doc """
  Removes every stored object belonging to `user_id`.

  Best-effort, like `prune_user_avatars/2`: a storage backend that is down must
  not block an account deletion that has already happened at the database level.
  """
  @spec delete_user_storage(Ecto.UUID.t()) :: :ok
  def delete_user_storage(user_id) when is_binary(user_id) do
    case Gamend.Storage.delete_prefix("avatars/#{user_id}/") do
      {:ok, _count} -> :ok
      {:error, reason} -> log_storage_cleanup_failure(user_id, reason)
    end
  rescue
    e -> log_storage_cleanup_failure(user_id, e)
  end

  defp log_storage_cleanup_failure(user_id, reason) do
    Logger.warning("storage cleanup failed user=#{user_id}: #{inspect(reason)}")
    :ok
  end

  @doc """
  Delete a user's stored avatar objects except `keep_key`.

  Each new avatar gets a fresh random key (`avatars/<user_id>/<rand><ext>`), so
  without this the previous upload or mirror copy lingers in storage forever.
  Best-effort: a failed cleanup leaves the old object rather than failing the
  update that already succeeded.
  """
  @spec prune_user_avatars(Ecto.UUID.t(), String.t()) :: :ok
  def prune_user_avatars(user_id, keep_key) when is_binary(user_id) and is_binary(keep_key) do
    [prefix: "avatars/#{user_id}/", limit: 100]
    |> Gamend.Storage.list_objects()
    |> Enum.reject(&(&1.key == keep_key))
    |> Enum.each(fn %{key: key} -> Gamend.Storage.delete(key) end)

    :ok
  rescue
    e ->
      Logger.warning("avatar prune failed user=#{user_id}: #{inspect(e)}")
      :ok
  end

  @doc """
  Merges `patch` into the user's metadata, leaving untouched every key it does
  not mention.

  The counterpart to `Gamend.Lobbies.merge_metadata/2`, and for the same
  reason: `metadata` is one shared map, so a writer that replaces it wipes keys
  belonging to code it has never heard of. Top-level merge, serialized so two
  concurrent merges cannot lose each other.
  """
  @spec merge_metadata(User.t(), map()) :: {:ok, User.t()} | {:error, term()}
  def merge_metadata(%User{} = user, patch) when is_map(patch) do
    result =
      Gamend.Lock.serialize("user_metadata", user.id, fn ->
        case Repo.get(User, user.id) do
          nil ->
            {:error, :not_found}

          current ->
            merged =
              Map.merge(
                current.metadata || %{},
                Map.new(patch, fn {k, v} -> {to_string(k), v} end)
              )

            current
            |> Ecto.Changeset.change(metadata: merged)
            |> Repo.update()
        end
      end)

    case result do
      {:ok, {:ok, updated}} ->
        Accounts.invalidate_user_cache(updated)
        {:ok, updated}

      {:ok, other} ->
        other

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Updates the user's display name and broadcasts the change. A
  `before_user_update` hook's refusal comes back as
  `{:error, {:hook_rejected, reason}}`.
  """
  @spec update_user_display_name(User.t(), map()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def update_user_display_name(%User{} = user, attrs) do
    case Gamend.Hooks.internal_call(:before_user_update, [user, attrs]) do
      {:ok, returned} ->
        attrs_to_use =
          if is_map(returned) and not is_struct(returned) do
            returned
          else
            attrs
          end

        case User.display_name_changeset(user, attrs_to_use) |> Repo.update() do
          {:ok, updated} = ok ->
            Accounts.user_updated(user, updated)

            ok

          err ->
            err
        end

      {:error, reason} ->
        {:error, {:hook_rejected, reason}}
    end
  end

  @doc """
  Record a user's age answer and re-derive what it permits.

  Three things happen together, and they have to: the answer is stored, the
  denormalised `account_class` is recomputed from it, and `grandfathered_at` is
  cleared. That last one is the point — an account that predated the age gate
  stops being treated as an adult-by-default the moment it tells us what it
  actually is, in whichever direction that goes.

  Refuses with `{:error, :age_change_not_allowed}` when the answer would raise
  the user's age without a stronger signal than the one already recorded. See
  `AgePolicy.may_change_age?/4`: lowering is always allowed, because it only
  ever increases protection.

  `attrs` must carry `birth_year`, `birth_month` and `age_method`, and should
  carry `age_country` — without it the highest digital-consent age in the table
  applies, which is the safe reading but not always the right one.
  """
  @spec set_user_age(User.t(), map()) :: {:ok, User.t()} | {:error, term()}
  def set_user_age(%User{} = user, attrs) when is_map(attrs) do
    attrs = normalize_age_attrs(attrs)

    with {:ok, year} <- fetch_age_field(attrs, "birth_year"),
         {:ok, month} <- fetch_age_field(attrs, "birth_month"),
         method when is_binary(method) <- attrs["age_method"],
         true <- AgePolicy.may_change_age?(user, year, month, method) do
      country = attrs["age_country"] || user.age_country

      class =
        year
        |> AgePolicy.age_in_years(month, Date.utc_today())
        |> AgePolicy.class_for_age(country)

      changeset =
        user
        |> User.age_changeset(attrs)
        |> Ecto.Changeset.put_change(:account_class, Atom.to_string(class))
        |> Ecto.Changeset.put_change(
          :age_locked_at,
          DateTime.utc_now(:second)
        )
        |> Ecto.Changeset.put_change(:grandfathered_at, nil)

      case Repo.update(changeset) do
        {:ok, updated} = ok ->
          Accounts.invalidate_user_cache(user)
          Accounts.invalidate_user_cache(updated)
          ok

        err ->
          err
      end
    else
      false -> {:error, :age_change_not_allowed}
      :error -> {:error, :invalid_age}
      nil -> {:error, :invalid_age}
      other -> other
    end
  end

  # Accepts either string or atom keys, because this is reached from an RPC
  # payload and from internal callers.
  defp normalize_age_attrs(attrs) do
    Map.new(attrs, fn {k, v} -> {to_string(k), v} end)
  end

  defp fetch_age_field(attrs, key) do
    case attrs[key] do
      value when is_integer(value) -> {:ok, value}
      value when is_binary(value) -> parse_age_integer(value)
      _ -> :error
    end
  end

  defp parse_age_integer(value) do
    case Integer.parse(value) do
      {parsed, ""} -> {:ok, parsed}
      _ -> :error
    end
  end

  @doc """
  Re-derive `account_class` for a user whose stored answer has not changed.

  An account graduates on the first of its birth month, and nothing writes to it
  on that day — the derivation is a function of the calendar, not of an event.
  Call this to bring the denormalised column back in step, from a scheduled
  sweep or on login.
  """
  @spec refresh_account_class(User.t()) :: {:ok, User.t()} | {:error, term()}
  def refresh_account_class(%User{} = user) do
    current = user.account_class
    derived = user |> AgePolicy.classify() |> Atom.to_string()

    if current == derived do
      {:ok, user}
    else
      user
      |> Ecto.Changeset.change(account_class: derived)
      |> Repo.update()
      |> case do
        {:ok, updated} = ok ->
          Accounts.invalidate_user_cache(updated)
          ok

        err ->
          err
      end
    end
  end

  @doc """
  Updates the user's unique username handle and broadcasts the change.

  Strict, unlike registration: an invalid or taken username returns
  `{:error, changeset}` with no generated fallback, so the player can pick
  again. Routed through the `before_user_update` hook pipeline, where games
  can forbid changes entirely or reject names (profanity, reserved words):
  its refusal comes back as `{:error, {:hook_rejected, reason}}`.
  """
  @spec update_username(User.t(), map()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | {:hook_rejected, term()}}
  def update_username(%User{} = user, attrs) do
    case Gamend.Hooks.internal_call(:before_user_update, [user, attrs]) do
      {:ok, returned} ->
        attrs_to_use =
          if is_map(returned) and not is_struct(returned) do
            returned
          else
            attrs
          end

        case User.username_changeset(user, attrs_to_use) |> Repo.update() do
          {:ok, updated} = ok ->
            Accounts.user_updated(user, updated)

            ok

          err ->
            err
        end

      {:error, reason} ->
        {:error, {:hook_rejected, reason}}
    end
  end
end
