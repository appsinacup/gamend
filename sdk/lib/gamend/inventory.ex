defmodule Gamend.Inventory do
  @moduledoc ~S"""
  Player item stacks — the non-fungible companion to `Gamend.Economy`.

  Items are free-form string codes (`"health_potion"`, `"sword"`, `"card_374"`);
  each `(user, item)` pair holds a quantity and per-stack `metadata`. Grants and
  consumes are atomic — a consume can never take a stack below zero — and every
  change is recorded in the `inventory_ledger`.

  ## Usage (server-side / hooks)

      Inventory.grant_item(user_id, "health_potion", 3)
      case Inventory.consume_item(user_id, "health_potion", 1) do
        {:ok, remaining} -> :ok
        {:error, :insufficient_items} -> :none_left
      end

      Inventory.quantity(user_id, "health_potion")  #=> 2
      Inventory.inventory(user_id)                  #=> %{"health_potion" => 2}

  ## Idempotency

  Pass `:idempotency_key` so a retried request (network retry, at-least-once
  job) can't double-apply — the second call is a no-op that returns the current
  quantity:

      Inventory.grant_item(user_id, "loot_crate", 1, idempotency_key: "quest:#{progress_id}:1")

  Like the economy these are **server-authoritative**: expose them from hooks and
  admin tools, never as a raw client "give me items" endpoint.


  **Note:** This is an SDK stub. Calling these functions will raise an error.
  The actual implementation runs on the Gamend.
  """

  @type item() :: String.t()
  @type user_id() :: Ecto.UUID.t()

  @doc ~S"""
    Remove `qty` of `item`, atomically. `{:error, :insufficient_items}` if the user
    doesn't hold enough — the stack never goes negative. Options and the hook are
    `grant_item/4`'s.
    
  """
  @spec consume_item(user_id(), item(), pos_integer(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, :insufficient_items | term()}
  def consume_item(_user_id, _item, _qty, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Inventory.consume_item/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    How many stacks `list_items/1`'s filters hold, every page.
  """
  @spec count_items(keyword()) :: non_neg_integer()
  def count_items(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Inventory.count_items/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Add `qty` of `item` to a user's inventory.
    
    Options: `:reason` (ledger label), `:idempotency_key`, `:metadata`, and
    `:skip_hooks` (true: `before_inventory_change/2` is not asked).
    Returns `{:ok, new_quantity}`, or `{:error, {:hook_rejected, reason}}` when that
    hook refuses. The hook may change the quantity.
    
  """
  @spec grant_item(user_id(), item(), pos_integer(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, term()}
  def grant_item(_user_id, _item, _qty, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Inventory.grant_item/4 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    All held items for a user, as a `%{item => quantity}` map.
    
    Cached in `Gamend.Cache` and evicted by every change that commits (the
    post-commit step of `grant_item/4` and `consume_item/4`), as the
    entitlement rows are: a host drawing something from a player's items on
    every row of a list (a title on a leaderboard) read it once per player,
    not once per row per render. Inside a transaction the cache is skipped
    both ways: a read there may see a write a rollback would undo.
    
  """
  @spec inventory(user_id()) :: %{required(item()) => non_neg_integer()}
  def inventory(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Inventory.inventory/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Item stacks by item code, a page of them (`:page`, `:page_size`), of one
    user (`:user_id`) or every one's, of one `:item`, and with `held: true`
    only those with some left: the Items tab, `GET /api/v1/me/inventory` and
    the admin's list. Each with its `user`, but with `preload: false`.
    
  """
  @spec list_items(keyword()) :: [Gamend.Inventory.Item.t()]
  def list_items(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Inventory.list_items/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Quantity of one item a user holds (0 when they have none).
  """
  @spec quantity(user_id(), item()) :: non_neg_integer()
  def quantity(_user_id, _item) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Inventory.quantity/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Set (overwrite) the per-stack metadata for a user's item.
  """
  @spec set_metadata(user_id(), item(), map()) :: {:ok, map()} | {:error, term()}
  def set_metadata(_user_id, _item, _metadata) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Inventory.set_metadata/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Subscribe the calling process to a user's live inventory updates.
  """
  @spec subscribe(user_id()) :: :ok | {:error, term()}
  def subscribe(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.Inventory.subscribe/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Stop receiving a user's inventory updates.
  """
  @spec unsubscribe(user_id()) :: :ok
  def unsubscribe(_user_id) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :ok

      _ ->
        raise "Gamend.Inventory.unsubscribe/1 is a stub - only available at runtime on Gamend"
    end
  end
end
