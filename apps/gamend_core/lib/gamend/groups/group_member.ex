defmodule Gamend.Groups.GroupMember do
  @moduledoc """
  Ecto schema for the `group_members` join table.

  Tracks which users belong to which groups and their role within the group.

  ## Roles

  - `"admin"` – has every permission: edit the group, invite, approve join
    requests, kick, mute, change roles, delete
  - `"member"` – regular participant
  - any role a host or plugin declares between the two (`Gamend.Groups.Roles`)
  """
  use Gamend.Schema
  import Ecto.Changeset

  alias Gamend.Accounts.User
  alias Gamend.Groups.Group
  alias Gamend.Groups.Roles

  require Gamend.Groups.GroupRole, as: GroupRole

  @type t :: %__MODULE__{}

  @derive {Jason.Encoder,
           only: [
             :id,
             :group_id,
             :user_id,
             :role,
             :inserted_at,
             :updated_at
           ]}

  schema "group_members" do
    belongs_to :group, Group
    belongs_to :user, User

    field :role, :string, default: GroupRole.member()

    timestamps(type: :utc_datetime)
  end

  @required_fields ~w(group_id user_id)a
  @optional_fields ~w(role)a

  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(member, attrs) do
    member
    |> cast(attrs, @required_fields ++ @optional_fields)
    |> validate_required(@required_fields)
    |> validate_inclusion(:role, Roles.names())
    |> unique_constraint([:group_id, :user_id])
  end
end
