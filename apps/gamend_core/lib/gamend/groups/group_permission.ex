defmodule Gamend.Groups.GroupPermission do
  @moduledoc """
  What a role lets a member do in their group (`Gamend.Groups.Roles`).

  - `edit` - change the group: title, type, icon, slowdown
  - `invite` - invite players, see and cancel invites, run the invite link
  - `approve_requests` - see, approve and reject join requests
  - `kick` - remove a member ranked below
  - `mute` - mute a member ranked below in the group's chat
  - `manage_roles` - give a member ranked below a role ranked below
  - `delete` - delete the group
  """

  use Gamend.Names, ~w(edit invite approve_requests kick mute manage_roles delete)
end
