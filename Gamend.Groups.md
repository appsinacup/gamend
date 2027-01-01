# `Gamend.Groups`
[🔗](https://github.com/appsinacup/gamend/blob/v1.0.7/lib/gamend/groups.ex#L1)

Context module for group management: creating, updating, listing, joining,
leaving, kicking, promoting/demoting members, and handling join requests.

Groups are persistent communities (unlike ephemeral lobbies). They support
three visibility types:

- **public** – anyone can join directly
- **private** – anyone can request to join; an admin must approve
- **hidden** – only invited users can join (via notifications / invite API)

A host picks which of them players may use (`types`), whom an admin may
invite (`invites`), how long an invite link lasts (`link_days`) and whether
every group holds the same number of members (`max_members`). Forge and
Gamend Cloud, whose groups are teams of colleagues, allow `hidden` alone,
invite `anyone` and hold 100.

A title is a display name and two groups may share one; the slug names a
group.

A group's slug is its name in a URL, unique per creator, and reads
`<owner>/<slug>` with the creator's username (`full_slug/1`,
`get_group_by_full_slug/1`). One is made from the title when none is
given.

A group's icon is its `icon_url`: an uploaded image (`set_icon_url/3`), or
one of the site's own icons, `/icons/<name>.svg` (`Gamend.Icons`), which
create and update take as any other value. A new group given none gets one
of them at random, and forms start a new group from a random title and icon
(`change_new_group/0`).

## Usage

    # Create a group (creator becomes admin)
    {:ok, group} = Groups.create_group(user_id, %{"title" => "Cool Group"})

    # List public/private groups (hidden excluded)
    groups = Groups.list_groups(%{}, page: 1, page_size: 25)

    # Join a public group
    {:ok, member} = Groups.join_group(user_id, group.id)

    # Request to join a private group
    {:ok, request} = Groups.request_join(user_id, group.id)

    # Admin approves a join request
    {:ok, member} = Groups.approve_join_request(admin_id, request.id)

## Roles

A member is an `admin` (everything), a `member` (nothing), or has a role the
host or a plugin declares between them, a name for a set of permissions
(`Gamend.Groups.Roles`, `Gamend.Groups.GroupPermission`). What a user may do
is asked with `can?/3`, never by comparing a role to `admin`. Anyone but an
admin acts only on members ranked below them, and gives only roles ranked
below their own. A group always has an admin.

## PubSub Events

- `"groups"` topic, every group whatever its type, so each event says whether
  the group is hidden and a public list can leave it out:
  - `{:group_created, group}` (`group.type`)
  - `{:group_updated, group, was_hidden?}`: `group` is the row after the
    write and `was_hidden?` its visibility before it, so a group going hidden
    or visible is told apart from an ordinary update
  - `{:group_deleted, group_id, hidden?}`

- `"group:<group_id>"` topic:
  - `{:member_joined, group_id, user_id}`
  - `{:member_left, group_id, user_id}`
  - `{:member_kicked, group_id, user_id}`
  - `{:member_role_changed, group_id, user_id, role}`, every change of role
  - `{:member_promoted, group_id, user_id}`, with it when they became an admin
  - `{:member_demoted, group_id, user_id}`, with it when they were one
  - `{:group_updated, group}`
  - `{:group_deleted, group_id}`
  - `{:join_request_created, group_id, user_id}`
  - `{:join_request_cancelled, group_id, user_id}`
  - `{:join_request_approved, group_id, user_id}`
  - `{:join_request_rejected, group_id, user_id}`
  - `{:group_notification, group_id, sender_id}`

# `accept_invite`

```elixir
@spec accept_invite(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Accept a pending group invite by invite id (recipient only).

# `admin_delete_group`

```elixir
@spec admin_delete_group(Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.Group.t()}
  | {:error, :not_found | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Admin-level delete (no membership check, for server admins).

# `admin_set_member_role`

```elixir
@spec admin_set_member_role(Ecto.UUID.t(), Ecto.UUID.t(), String.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error,
     :not_member
     | :unknown_role
     | :already_has_role
     | :last_admin
     | {:hook_rejected, term()}
     | Ecto.Changeset.t()}
```

Give a member a role as the server's operator: no membership or rank is
asked. The last admin stays one.

# `admin_update_group`

```elixir
@spec admin_update_group(Gamend.Groups.Group.t(), map()) ::
  {:ok, Gamend.Groups.Group.t()}
  | {:error, :not_found | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Admin-level update, bypasses membership checks.

# `approve_join_request`

```elixir
@spec approve_join_request(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Approve a pending join request. Admin only.

# `batch_member_counts`

```elixir
@spec batch_member_counts([Ecto.UUID.t()]) :: %{
  required(Ecto.UUID.t()) =&gt; non_neg_integer()
}
```

Batch count members for a list of group IDs. Returns a map of group_id => count.

# `broadcast_member_presence`

```elixir
@spec broadcast_member_presence(Ecto.UUID.t(), tuple()) :: :ok | {:error, term()}
```

Broadcast a presence event (e.g. member_online, member_updated) to a group topic.

# `can?`

```elixir
@spec can?(
  Gamend.Accounts.User.t() | Ecto.UUID.t() | nil,
  Gamend.Groups.Group.t() | Ecto.UUID.t() | nil,
  Gamend.Groups.GroupPermission.t()
) :: boolean()
```

Whether `user` may do one thing in `group`: their role there has the
permission (`Gamend.Groups.GroupPermission`). False for anyone not in it.

Acting on a member takes the rank too: `check_can_act_on/4`.

# `can_manage_group?`

```elixir
@spec can_manage_group?(
  Gamend.Accounts.User.t() | Ecto.UUID.t() | nil,
  Gamend.Groups.Group.t() | Ecto.UUID.t() | nil
) :: boolean()
```

Whether `user` holds full authority over `group` — its admin members, nobody
else. For one action ask `can?/3`, which a role between admin and member
may allow.

Subject first, resource second, like every other `can_*?` predicate (see
`Gamend.Policy`). Both arguments take a struct or a bare id.

# `cancel_invite`

```elixir
@spec cancel_invite(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
```

Cancel a pending group invitation: one the user sent, or any of a group they admin.

# `cancel_join_request`

```elixir
@spec cancel_join_request(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupJoinRequest.t()} | {:error, atom()}
```

Cancel (delete) a pending join request. Only the requesting user can cancel.

# `change_group`

```elixir
@spec change_group(Gamend.Groups.Group.t(), map()) :: Ecto.Changeset.t()
```

Return a changeset for tracking group changes (admin edit forms).

# `change_new_group`

```elixir
@spec change_new_group() :: Ecto.Changeset.t()
```

A new group's form to start from: a random title (`random_title/0`), the
slug made from it, and a random icon of the site's (`Gamend.Icons.random/0`).

# `check_can_act_on`

```elixir
@spec check_can_act_on(
  Ecto.UUID.t(),
  Ecto.UUID.t(),
  Ecto.UUID.t(),
  Gamend.Groups.GroupPermission.t()
) ::
  :ok | {:error, :not_admin | :not_member | :outranked}
```

Checks that a user may do one thing to a member of a group: the permission,
and a rank above theirs. `:ok`, or the reason not: `:not_admin` without the
permission, `:not_member` for a target who is not in the group, `:outranked`
for one ranked as high. Themselves included: an admin is told `:ok`.

# `count_all_groups`

```elixir
@spec count_all_groups(map()) :: non_neg_integer()
```

Count ALL groups matching filters (admin).

# `count_all_members`

```elixir
@spec count_all_members() :: non_neg_integer()
```

Total member count across all groups.

# `count_group_invites`

```elixir
@spec count_group_invites(Ecto.UUID.t()) :: non_neg_integer()
```

Count a group's pending invitations.

# `count_group_members`

```elixir
@spec count_group_members(Ecto.UUID.t(), keyword()) :: non_neg_integer()
```

Count members in a group. Accepts the same `:search` option as the listing.

# `count_groups_by_type`

```elixir
@spec count_groups_by_type(String.t()) :: non_neg_integer()
```

Count groups by type.

# `count_groups_created_by`

```elixir
@spec count_groups_created_by(Ecto.UUID.t()) :: non_neg_integer()
```

Count how many groups a user has created (is admin of).

# `count_invitations`

```elixir
@spec count_invitations(Ecto.UUID.t()) :: non_neg_integer()
```

Count pending invitations for a user.

# `count_join_requests`

```elixir
@spec count_join_requests(Ecto.UUID.t()) :: non_neg_integer()
```

Count pending join requests for a group.

# `count_list_groups`

```elixir
@spec count_list_groups(map()) :: non_neg_integer()
```

Count groups matching public filters (excludes hidden).

# `count_sent_invitations`

```elixir
@spec count_sent_invitations(Ecto.UUID.t()) :: non_neg_integer()
```

Count group invitations sent by a user.

# `count_user_group_memberships`

```elixir
@spec count_user_group_memberships(Ecto.UUID.t()) :: non_neg_integer()
```

Count how many groups a user is a member of (any role).

# `count_user_groups`

```elixir
@spec count_user_groups(Ecto.UUID.t()) :: non_neg_integer()
```

Count groups the user belongs to.

# `count_user_pending_requests`

```elixir
@spec count_user_pending_requests(Ecto.UUID.t()) :: non_neg_integer()
```

Count the pending join requests a user has sent.

# `create_group`

```elixir
@spec create_group(Ecto.UUID.t(), map()) ::
  {:ok, Gamend.Groups.Group.t()}
  | {:error,
     :user_not_found
     | :too_many_groups_created
     | {:hook_rejected, term()}
     | Ecto.Changeset.t()}
```

Create a new group. The creating user becomes an admin member automatically.

# `create_invite_link`

```elixir
@spec create_invite_link(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupInviteLink.t()} | {:error, term()}
```

Make a group's invite link, replacing its old one. Admins only.

# `decline_invite`

```elixir
@spec decline_invite(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
```

Decline a pending group invite by invite id (recipient only).

# `delete_group`

```elixir
@spec delete_group(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.Group.t()}
  | {:error,
     :not_found | :not_admin | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Delete a group. Takes the `delete` permission, and the group may have
members: everyone in it is removed with it and told, as a kick tells one
member.

# `delete_invite_link`

```elixir
@spec delete_invite_link(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
```

Turn a group's invite link off. Admins only.

# `demote_member`

```elixir
@spec demote_member(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, atom() | {:hook_rejected, term()}}
```

Make an admin, or a member with a declared role, a plain member:
`set_member_role/4` with `member`.

# `fixed_max_members`

```elixir
@spec fixed_max_members() :: pos_integer() | nil
```

Every group's member cap when the host fixes it (`max_members`), else nil.

# `free_slug`

```elixir
@spec free_slug(Ecto.UUID.t(), String.t() | nil) :: String.t()
```

The slug a new group of `user_id`'s titled `title` gets: its nearest free one.

# `full_slug`

```elixir
@spec full_slug(Gamend.Groups.Group.t()) :: String.t()
```

A group's name in a URL: `<owner>/<slug>`, the owner its creator's
username. A group whose creator is gone, or has no username, is its id.
A username changed moves it, as on GitHub.

# `get_group`

```elixir
@spec get_group(Ecto.UUID.t()) :: Gamend.Groups.Group.t() | nil
```

Get a group by ID (cached).

# `get_group!`

```elixir
@spec get_group!(Ecto.UUID.t()) :: Gamend.Groups.Group.t()
```

Get a group by ID (raises if not found, cached).

# `get_group_by_full_slug`

```elixir
@spec get_group_by_full_slug(String.t()) :: Gamend.Groups.Group.t() | nil
```

The group a URL names: `<owner>/<slug>` (`full_slug/1`), or its id. Nil
for neither.

# `get_group_by_title`

```elixir
@spec get_group_by_title(String.t()) :: Gamend.Groups.Group.t() | nil
```

Get a group by its title: the oldest of that title, since titles may repeat.

# `get_group_members`

```elixir
@spec get_group_members(Ecto.UUID.t()) :: [Gamend.Groups.GroupMember.t()]
```

Get all members of a group.

# `get_group_members_paginated`

```elixir
@spec get_group_members_paginated(Ecto.UUID.t(), keyword()) :: [
  Gamend.Groups.GroupMember.t()
]
```

Get paginated members of a group with user info.

Pass `:search` to filter by member name (display name or username).

# `get_invite_link`

```elixir
@spec get_invite_link(Ecto.UUID.t()) :: Gamend.Groups.GroupInviteLink.t() | nil
```

A group's working invite link, or nil (see `Gamend.Groups.InviteLinks`).

# `get_invite_link_by_token`

```elixir
@spec get_invite_link_by_token(String.t()) :: Gamend.Groups.GroupInviteLink.t() | nil
```

The working invite link a token opens, its group preloaded, or nil.

# `get_membership`

```elixir
@spec get_membership(Ecto.UUID.t(), Ecto.UUID.t()) ::
  Gamend.Groups.GroupMember.t() | nil
```

Get a specific membership.

# `group_member_ids`

```elixir
@spec group_member_ids(Ecto.UUID.t()) :: [Ecto.UUID.t()]
```

Just the user ids of a group's members, oldest first.

For callers that only need to address members — chat notification fanout is
the hot one — where `get_group_members/1` would preload every member's full
user row only to read `user_id` from it.

# `handle_user_deletion`

```elixir
@spec handle_user_deletion(Ecto.UUID.t()) :: :ok
```

Clean up group memberships before a user is deleted.

For each group the user belongs to:
- If the user is the sole admin and other members exist, promotes the oldest
  member to admin before removing the user's membership row.
- Removes the membership row.
- If the group has no members left after removal, deletes the group.

This must be called *before* `Repo.delete(user)` so that the membership
rows still exist (the DB cascade would silently delete them otherwise
without running the admin-transfer / empty-group logic).

# `invite_anyone?`

```elixir
@spec invite_anyone?() :: boolean()
```

Whether an admin may invite any account, not only a friend (`invites`).

# `invite_link_days`

```elixir
@spec invite_link_days() :: non_neg_integer()
```

How many days a new invite link lasts (`link_days`).

# `invite_links?`

```elixir
@spec invite_links?() :: boolean()
```

Whether groups may have invite links (`link_days` above 0).

# `invite_to_group`

```elixir
@spec invite_to_group(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupInvite.t()}
  | {:ok, :request_approved}
  | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Invite a user to a group (see `Gamend.Groups.Invites.invite_to_group/3`).

# `join_by_invite_link`

```elixir
@spec join_by_invite_link(Ecto.UUID.t(), String.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Join the group an invite link opens, as a member.

# `join_group`

```elixir
@spec join_group(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Join a public group directly. Returns error for private/hidden groups.

# `kick_member`

```elixir
@spec kick_member(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error,
     :not_admin
     | :cannot_kick_self
     | :outranked
     | :last_admin
     | :not_member
     | {:hook_rejected, term()}
     | Ecto.Changeset.t()}
```

Kick a member from the group. Takes the `kick` permission, and a rank above
the member's.

# `leave_group`

```elixir
@spec leave_group(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, :not_member | Ecto.Changeset.t()}
```

Leave a group.

# `list_all_groups`

```elixir
@spec list_all_groups(map(), keyword()) :: [Gamend.Groups.Group.t()]
```

List ALL groups including hidden (admin only).

# `list_group_invites`

```elixir
@spec list_group_invites(Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
  {:ok, [map()]} | {:error, :not_admin}
```

A group's pending invitations, whoever sent them. Admins only.

# `list_groups`

```elixir
@spec list_groups(map(), keyword()) :: [Gamend.Groups.Group.t()]
```

List groups visible to the public (excludes hidden).

## Filters

  * `:title` – prefix search on title (case-insensitive)
  * `:type` – exact match on type (`"public"` or `"private"`)
  * `:min_members` – groups with max_members >= value
  * `:max_members` – groups with max_members <= value
  * `:metadata_key` / `:metadata_value` – filter by metadata entry

## Options

  * `:page` – page number (default 1)
  * `:page_size` – results per page (default 25)

# `list_invitations`

```elixir
@spec list_invitations(Ecto.UUID.t(), keyword()) :: [map()]
```

List pending group invitations for a user.

# `list_join_requests`

```elixir
@spec list_join_requests(Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
  {:ok, [Gamend.Groups.GroupJoinRequest.t()]} | {:error, atom()}
```

List pending join requests for a group (admin only).

# `list_sent_invitations`

```elixir
@spec list_sent_invitations(Ecto.UUID.t(), keyword()) :: [map()]
```

List group invitations sent by a user.

# `list_user_groups`

```elixir
@spec list_user_groups(Ecto.UUID.t(), keyword()) :: [Gamend.Groups.Group.t()]
```

List groups the user belongs to.

# `list_user_groups_with_role`

```elixir
@spec list_user_groups_with_role(Ecto.UUID.t()) :: [
  {Gamend.Groups.Group.t(), String.t()}
]
```

List groups the user belongs to, together with the membership role, creators loaded (`full_slug/1`).

# `list_user_pending_requests`

```elixir
@spec list_user_pending_requests(Ecto.UUID.t(), keyword()) :: [
  Gamend.Groups.GroupJoinRequest.t()
]
```

List pending join requests sent by a user.

# `member?`

```elixir
@spec member?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
```

Check if user is a member (any role) of the group.

# `member_ids_among`

```elixir
@spec member_ids_among(Ecto.UUID.t(), [Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
```

Which of `user_ids` are members of the group, without reading its whole member list.

# `notify_group`

```elixir
@spec notify_group(Ecto.UUID.t(), Ecto.UUID.t(), String.t(), map()) ::
  {:ok, non_neg_integer()} | {:error, atom()}
```

Send a notification to all members of a group (except the sender).

**Server-side only.** There is deliberately no player-facing endpoint for
this: one call writes a row, a cache invalidation and a PubSub push *per
member*, so with `max_group_members` at 10,000 an ordinary member could turn
one request into ~10,000 of each. Members talk to a group through group chat,
which costs one row and one topic broadcast and is throttled per group. This
function is the announcement primitive for plugins and hooks - callers are
trusted, so it skips both the friends-only check and the per-recipient
notification cap that `Notifications.send_notification/2` enforces.

The `group_id` / `group_title` are stored in metadata so the client can
recognise and route it.

## Options

  * `title` – notification title string (default: `"Group Notification"`).
    The title is part of the unique constraint `(sender_id, recipient_id, title)`,
    so different titles create separate notification slots.

Because of the unique constraint on `(sender_id, recipient_id, title)`, a
new notification from the same sender to the same recipient with the same title
replaces the previous one (upsert). This prevents spam while keeping the latest
message.

Returns `{:ok, count}` with the number of notifications sent.

# `permissions`

```elixir
@spec permissions(
  Gamend.Accounts.User.t() | Ecto.UUID.t() | nil,
  Gamend.Groups.Group.t() | Ecto.UUID.t() | nil
) :: [Gamend.Groups.GroupPermission.t()]
```

What `user` may do in `group`; `[]` for anyone not in it.

# `promote_member`

```elixir
@spec promote_member(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error, atom() | {:hook_rejected, term()}}
```

Make a member an admin: `set_member_role/4` with `admin`, which only an
admin may give.

# `random_title`

```elixir
@spec random_title() :: String.t()
```

A title for a new group to start from, `Swift Otter` (`Gamend.Slug.random/0`).

# `reject_join_request`

```elixir
@spec reject_join_request(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupJoinRequest.t()} | {:error, atom()}
```

Reject a pending join request. Admin only.

# `request_join`

```elixir
@spec request_join(Ecto.UUID.t(), Ecto.UUID.t()) ::
  {:ok, Gamend.Groups.GroupJoinRequest.t()}
  | {:error, atom() | Ecto.Changeset.t()}
```

Request to join a private group. Creates a pending join request.

# `roles`

```elixir
@spec roles() :: [Gamend.Groups.Roles.role()]
```

The roles a member of any group can have, highest first: `admin`, the
declared ones, `member` (`Gamend.Groups.Roles`).

# `roles_in`

```elixir
@spec roles_in([Ecto.UUID.t()], Ecto.UUID.t()) :: %{
  required(Ecto.UUID.t()) =&gt; String.t()
}
```

A user's role in each of these groups they are in: `%{group_id => role}`.

# `search_invitable_users`

```elixir
@spec search_invitable_users(
  Ecto.UUID.t(),
  String.t(),
  Gamend.Types.pagination_opts()
) :: [
  Gamend.Accounts.User.t()
]
```

The players a group's invite search offers: `Gamend.Accounts.search_users/2`'s
match and order (a display name or username prefix, or an exact id) with the
group's members left out by the query. Filtered after the page, a page of members
came back empty, and the filter read every member with their user first.

See `t:Gamend.Types.pagination_opts/0` for the options.

# `set_icon_url`

```elixir
@spec set_icon_url(String.t(), String.t(), String.t()) ::
  {:ok, Gamend.Groups.Group.t()}
  | {:error,
     :not_admin | :not_found | {:hook_rejected, term()} | Ecto.Changeset.t()}
```

Set a group's icon to an object we have just accepted an upload for.

Separate from `update_group/3` because that one deliberately drops an
`icon_url` from caller-supplied attributes unless it is one of the site's own
icons. The URL here does not come from the caller: it is produced by
`GamendWeb.Uploads.confirm/5` after the stored object has been re-read,
size-checked and content-sniffed, so this path is the only way an uploaded
icon is ever set. The `edit` permission is still required.

# `set_member_role`

```elixir
@spec set_member_role(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), String.t()) ::
  {:ok, Gamend.Groups.GroupMember.t()}
  | {:error,
     :not_admin
     | :not_member
     | :outranked
     | :unknown_role
     | :cannot_change_own_role
     | :already_has_role
     | :last_admin
     | {:hook_rejected, term()}
     | Ecto.Changeset.t()}
```

Give a member a role: `admin`, `member`, or one the host or a plugin
declares (`roles/0`).

Takes the `manage_roles` permission. An admin may give anyone else any role;
anybody else only a member ranked below them, and only a role ranked below
their own. Nobody changes their own, and the last admin stays one.

# `shared_group_member?`

```elixir
@spec shared_group_member?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
```

Return true if both users share at least one common group membership.

# `subscribe_group`

```elixir
@spec subscribe_group(Ecto.UUID.t()) :: :ok | {:error, term()}
```

Subscribe to a specific group's events.

# `subscribe_groups`

```elixir
@spec subscribe_groups() :: :ok | {:error, term()}
```

Subscribe to global group events.

# `types`

```elixir
@spec types() :: [String.t()]
```

The types a group may be created as or changed to, the default first: the
`types` setting, less any name that is not a type. All three when that
leaves none, so a typo cannot close group creation.

# `unsubscribe_group`

```elixir
@spec unsubscribe_group(Ecto.UUID.t()) :: :ok
```

Unsubscribe from a specific group's events.

# `update_group`

```elixir
@spec update_group(Ecto.UUID.t(), Ecto.UUID.t(), map()) ::
  {:ok, Gamend.Groups.Group.t()}
  | {:error,
     :not_admin
     | :not_found
     | :max_members_too_low
     | {:hook_rejected, term()}
     | Ecto.Changeset.t()}
```

Update group settings. Takes the `edit` permission.
Cannot lower max_members below current member count.

# `user_group_ids`

```elixir
@spec user_group_ids(Ecto.UUID.t()) :: [Ecto.UUID.t()]
```

Return the list of group IDs the user belongs to (lightweight, no preloads).

---

*Consult [api-reference.md](api-reference.md) for complete listing*
