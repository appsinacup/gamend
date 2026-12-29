defmodule GamendWeb.UserLive.Settings.GroupsPagedList do
  @moduledoc """
  The lists of the account settings' groups tab that `group_list_prev` and
  `group_list_next` page, each on its own.
  """

  use Gamend.Names,
      ~w(my_groups invitations requests sent_invitations join_requests pending_invites)
end
