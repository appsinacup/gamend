defmodule Gamend.Chat.Moderation.Sync do
  @moduledoc """
  Keeps the node-local word blocklist (`Gamend.Chat.Moderation.Cache`) in step
  with the database and the other app instances (`Gamend.CacheSync`). Mutes
  are chat bans, kept in step by `Gamend.Bans.Sync`.

  Its load first imports the game's own lists not in the database yet
  (`Gamend.Chat.Moderation.import_game_lists/0`).
  """

  use Gamend.CacheSync,
    cache: Gamend.Chat.Moderation.Cache,
    tag: :chat_moderation,
    what: "the chat blocklist"

  alias Gamend.Chat.Moderation

  @doc false
  def load do
    _ = Moderation.import_game_lists()
    Moderation.Cache.load_persisted()
  end
end
