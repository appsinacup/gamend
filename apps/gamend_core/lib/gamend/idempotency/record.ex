defmodule Gamend.Idempotency.Record do
  @moduledoc """
  One call a client sent with an idempotency key.

  Fields:

  - `user_id` – the caller. A key is its caller's own
  - `key_hash` – SHA-256 of the caller, the scope and the client's key; the
    lookup key, unique per caller
  - `scope` – what was called (`POST /api/v1/lobbies`, `hook:shop.buy`), cut
    to 255 characters, for whoever reads the table
  - `fingerprint` – SHA-256 of the request, so a key sent again with another
    request is refused
  - `status` – `Gamend.Idempotency.Status`
  - `reply` – the reply as an Erlang term, once `finished`

  See `Gamend.Idempotency`.
  """
  use Gamend.Schema

  schema "idempotency_keys" do
    field :user_id, Ecto.UUID
    field :key_hash, :binary
    field :scope, :string
    field :fingerprint, :binary
    field :status, :string
    field :reply, :binary

    timestamps(type: :utc_datetime)
  end

  @typedoc "A keyed call and, once it finished, its reply."
  @type t :: %__MODULE__{
          id: String.t() | nil,
          user_id: String.t() | nil,
          key_hash: binary() | nil,
          scope: String.t() | nil,
          fingerprint: binary() | nil,
          status: String.t() | nil,
          reply: binary() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }
end
