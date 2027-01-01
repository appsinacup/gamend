---
icon: hero-building-library-solid
---

# Groups

A group is a persistent community - a clan, a guild, a class - that outlives any session, unlike a lobby or a party. Membership is a row carrying a role - `member`, `admin`, or one your game declares between them - and the group's visibility type decides how new members get in: walk in, ask, or be invited.

## Visibility

| Type | Publicly listed | How you get in |
|---|---|---|
| `public` | yes | Join directly. Idempotent: joining a group you are in returns your membership. |
| `private` | yes | Request to join; an admin, or a role that may, approves or rejects. |
| `hidden` | no - never in GET /groups or the `groups` feed | Invite only. A direct join answers 403 `not_joinable`. |

Every path in runs through the same guarded insert: the group's `max_members` cap, the per-user membership cap, and the game's before_group_join hook are all checked under the group's lock regardless of how the member arrived.

## Roles

The creator becomes an `admin`; everyone else starts as `member`. An admin - any of them, not just the creator - may do everything, a member nothing below. A game that wants roles in between, a vice leader who answers join requests but kicks nobody, declares them once for the whole server, highest first, from its hooks module or a plugin:

```elixir
def group_roles do
  [
    %{name: "officer", permissions: ~w(edit invite approve_requests kick mute manage_roles)},
    %{name: "vice_leader", label: "Vice leader", permissions: ~w(approve_requests invite)}
  ]
end
```

`name` is what is stored and sent (small letters, digits and `_`), `label` what players read, as you write it. Each permission is one of these:

| Permission | Allows |
|---|---|
| `edit` | Change the group: title, type, description, icon |
| `invite` | Invite players, see and cancel the group's invites, and share its invite link |
| `approve_requests` | See, approve and reject join requests, and hear of new ones |
| `kick` | Kick a member |
| `mute` | Mute and unmute in the group's chat |
| `manage_roles` | Give a member another role |
| `delete` | Delete the group |

Roles are ranked by their order. An admin acts on anyone but themselves. Everyone else kicks, mutes and changes only members ranked below them, and gives only roles ranked below their own (`outranked` otherwise). Nobody changes their own role or kicks themselves, and the last admin stays one. A role you stop declaring counts as `member` until you declare it again, so renaming one takes its powers from those who had it. An invalid entry is logged and left out.

`POST /api/v1/groups/:id/role` with `target_user_id` and `role` gives a role, and `GET /api/v1/groups/roles` lists them, each with its `role`, its label as `title`, its `rank` and `permissions`. `promote` and `demote` still make an admin and a plain member. A client shows what its player may do from `my_role` and `my_permissions` on the group, and a member's `role` and `permissions`. `before_group_role_change/4` can refuse a change, promotions and demotions included; `after_group_role_changed/4` hears of it.

Leaving keeps the group governed: the last admin walking out promotes the highest-ranked member, the longest-standing of them, before going, and the creator walking out passes `creator_id` to another admin. When the last member leaves, the group deletes itself. An admin (`delete`) can delete it sooner, members and all, with `DELETE /api/v1/groups/:id` (`Gamend.Groups.delete_group/2` in server code); every other member gets a `group_deleted` notification. The admin console and `DELETE /api/v1/admin/groups/:id` delete it the same way.

## Join requests and invites

A request to join a private group is idempotent (asking twice returns the same pending request) and notifies everyone who may answer it (`approve_requests`); the requester can cancel; the outcome lands on the requester's user channel as `group_join_request_approved` or `group_join_request_rejected`.

A request or an invite is answered once. Of an approve, a reject and a cancel landing together, the first to move the request out of pending stands, and only it tells anyone; the others answer 403 `not_pending` (404 for a request cancelled first). An approve is a join: it takes the same room checks, including GAMEND_LIMITS_MAX_GROUPS_PER_USER (403 `too_many_groups`), and answers 409 `already_member` for a player who got in another way first. Accepting an invite claims it as part of the join, so an invite cancelled or declined while the join was on its way keeps the player out (404 `not_found`), and declining or cancelling an invite that was already accepted answers 404 rather than telling the sender anything.

Inviting takes the `invite` permission, and reaches only **friends** ([/docs/friends](/docs/friends)) - a shared group is not enough, since anyone can join a public group and grant themselves that connection. Blocked pairs are refused. Inviting someone who already has a pending join request approves the request instead of creating an invite, if the inviter may approve; otherwise it is an invite, and accepting it settles the request. Whoever may invite sees the group's pending invites, whoever sent them, and may cancel any of them (`GET /api/v1/groups/:id/invites`, `DELETE /api/v1/groups/sent_invitations/:invite_id`). Like party invites, the invite record is independent of its notification, and each player holds at most GAMEND_LIMITS_MAX_GROUP_PENDING_INVITES pending invites.

They may also share an **invite link** from the group's page on the website: anyone signed in who opens it joins as a member, whatever the group's type, hidden included. It is a pull, like a class code - nobody is added to anything. A group has one link at a time: making a new one stops the old at once, anyone who may invite can turn it off, and it stops working when it expires (GAMEND_GROUPS_LINK_DAYS, 7 days by default; 0 turns links off) or when the one who made it may no longer invite. Joining through it takes the same room checks and `before_group_join` hook as any join (source `"invite_link"`), and the one who made it hears who joined. The link opens `<groups page>/join/<token>` - `/users/groups/join/...` on a host that routes its groups page at `/users/groups`, as Forge and Gamend Cloud do. Over HTTP, they read, make and turn off the link at `/api/v1/groups/:id/invite_link` (GET, POST, DELETE), and anyone signed in looks at the group a token opens (`GET /api/v1/groups/invite_links/:token`) and joins through it (`POST /api/v1/groups/invite_links/:token/join`).

## Icons and chat

A group's icon is an uploaded image: POST /groups/:id/icon/upload_url returns a presigned upload ticket, and POST /groups/:id/icon confirms the uploaded key - the same two-step flow every upload uses, see [/docs/object-storage](/docs/object-storage). Members talk in group chat, with per-group slowdown and mutes - see [/docs/chat](/docs/chat).

Groups also feed the social graph: sharing a group with someone makes them invitable to your party ([/docs/parties](/docs/parties)).

## HTTP API

A player reads the requests they have pending with `GET /api/v1/groups/join_requests/me`, and a group by the address of its page with `GET /api/v1/groups/by_slug/:owner/:slug`.

Endpoints live under `/api/v1/groups` - see [/api/docs](/api/docs). What the spec cannot tell you: **POST /groups/:id/join is three endpoints wearing one path.** On a public group it seats you and returns the membership; on a private group it *creates a join request* and returns that (201); on a hidden group it answers 403. Group invites, unlike party invites, are answered by *invite id* (`/groups/invitations/:invite_id/accept`).

## Realtime events

Anyone may list the members of a `public` or `private` group (`GET /api/v1/groups/:id/members`), but only a member of it is sent who is online ([who sees what](/docs/friends#who-sees-an-avatar-and-online-state)).

Members listen on `group:{group_id}`: `updated`, `member_joined`, `member_left`, `member_kicked`, `member_role_changed` (with the new `role`), `member_promoted` and `member_demoted` (beside it, when someone becomes or stops being an admin), `member_online`, `member_offline`, `member_updated`, `join_request_approved`, `join_request_rejected`, `deleted` (after which the channel closes) and the three `chat_message_*` events. Those who may answer requests also get `join_request_created` and `join_request_cancelled`. A group browser listens on the `groups` topic: `group_created`, `group_updated`, `group_deleted` - hidden groups never appear there, and one made hidden leaves as `group_deleted`. Invite and request outcomes for a specific user arrive on their `user:{user_id}` channel (`group_invite_accepted`, `group_invite_declined`, `group_invite_cancelled`, `group_join_request_approved`, `group_join_request_rejected`).

## Server scripting

```elixir
{:ok, group} = Gamend.Groups.create_group(user_id, %{"title" => "Crimson Order"})
{:ok, member} = Gamend.Groups.join_group(user_id, group.id)
{:ok, request} = Gamend.Groups.request_join(user_id, private_group_id)
{:ok, member} = Gamend.Groups.approve_join_request(admin_id, request.id)

{:ok, _} = Gamend.Groups.promote_member(admin_id, group.id, target_id)
{:ok, _} = Gamend.Groups.set_member_role(admin_id, group.id, target_id, "vice_leader")
true = Gamend.Groups.can?(target_id, group.id, "approve_requests")
{:ok, _} = Gamend.Groups.kick_member(admin_id, group.id, target_id)

# One membership check the rest of the system leans on
Gamend.Groups.shared_group_member?(user_a_id, user_b_id)

# Announce to every member - server-side only, deliberately not an endpoint:
# one call fans out a notification per member, so it is a plugin primitive,
# not something a player can trigger.
{:ok, sent} = Gamend.Groups.notify_group(sender_id, group.id, "Raid at 8pm")
```

Hooks fire around create, update, join, leave, kick and delete (`before_group_create`, `after_group_join`, `after_group_deleted`, ...).

## Operations

- The Admin → Groups page (/admin/groups) lists and edits every group, hidden ones included, shows the roles declared, and gives a member any of them. Admin HTTP mirrors: GET/PATCH/DELETE under /api/v1/admin/groups, and POST /api/v1/admin/groups/:id/role.
- The public site serves group pages at /groups (browse - hidden groups excluded, like the API listing) and /groups/:id (detail). These pages, the listing API and the feed all sit behind the `list_groups` feature flag.
- Private groups only, or teams: GAMEND_GROUPS_TYPES lists the types a group may be made or changed to, the first the default (`hidden` alone makes every group invite-only and unlisted) and GAMEND_GROUPS_INVITES=anyone lets whoever may invite reach any account, found by name, rather than friends only. GAMEND_GROUPS_MAX_MEMBERS fixes every new group's cap (the forms stop asking it). `gamend_authenticated_live_routes(on_mount, groups: "/teams")` serves a player's groups on a page of their own.
- Slugs: every group has one, its name in a URL, made from the title unless given (`"Crimson Order"` is `crimson-order`, a creator's second of it `crimson-order-2`, `"红色军团"` is `红色军团`) and unique among its creator's groups. The page's URL names a group as `<owner>/<slug>` with the creator's username (`Gamend.Groups.full_slug/1`, `get_group_by_full_slug/1`); `edit` changes it.
- Icons: a group's `icon_url` is an uploaded image or one of the site's icons, `/icons/<name>.svg`, any heroicon by name (`Gamend.Icons`). The groups page offers 30 to pick (`Gamend.Icons.picks/0`), which an account may pick as its avatar too (unless the host offers its own pictures, `Gamend.Avatars`), and over HTTP create and update take any of them as `icon_url` (update takes no other URL; an image goes through the upload). A group given none gets one of the 30 at random; the website's forms start a new group from a random title (`Swift Otter`) and icon.
- Limits: GAMEND_LIMITS_MAX_GROUP_MEMBERS caps a group's `max_members`, GAMEND_LIMITS_MAX_GROUPS_CREATED_PER_USER caps how many groups one user can found, GAMEND_LIMITS_MAX_GROUPS_PER_USER caps memberships per user, and GAMEND_LIMITS_MAX_GROUP_TITLE / GAMEND_LIMITS_MAX_GROUP_DESCRIPTION cap the strings.
- Names: a title or description with a `block` or `mask` word of the chat word filter is refused (`is not allowed` on the field), as a player's name is ([Chat](/docs/chat#names)).

## Reference

- **HTTP API:** [/api/docs](/api/docs) - every endpoint, parameter and response, generated from the spec.
- **Elixir API:** [`Gamend.Groups`](https://docs.gamend.org/Gamend.Groups.html) - the functions a plugin calls, with their
  signatures and docs.
