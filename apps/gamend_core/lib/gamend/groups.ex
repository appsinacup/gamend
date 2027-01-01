defmodule Gamend.Groups do
  @moduledoc """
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
  """

  import Ecto.Query, warn: false
  use Nebulex.Caching, cache: Gamend.Cache

  use Gamend.Settings.Provider,
    app: :gamend_core,
    group: :groups,
    label: "Groups"

  alias Gamend.Accounts.Search
  alias Gamend.Accounts.User
  alias Gamend.Groups.Group
  alias Gamend.Groups.GroupInviteLink
  alias Gamend.Groups.GroupJoinRequest
  alias Gamend.Groups.GroupMember
  alias Gamend.Groups.InviteLinks
  alias Gamend.Groups.Invites
  alias Gamend.Groups.JoinRequests
  alias Gamend.Groups.Roles
  alias Gamend.Groups.Shared
  alias Gamend.Lock
  alias Gamend.Repo

  require Gamend.Chat.ChatType, as: ChatType
  require Gamend.Groups.GroupPermission, as: GroupPermission
  require Gamend.Groups.GroupRole, as: GroupRole
  require Gamend.Groups.GroupType, as: GroupType
  require Gamend.Notifications.NotificationType, as: NotificationType
  require Gamend.SortKey, as: SortKey

  @icon_url "icon_url"

  @group_player "group_player"

  @all_types ["public", "private", "hidden"]

  setting(:types, :list,
    default: @all_types,
    doc:
      "The types a group may be created as or changed to, the first one the default: public, private, hidden. `hidden` alone makes every group invite-only and unlisted."
  )

  setting(:invites, :atom,
    default: :friends,
    values: [:friends, :anyone],
    doc:
      "Whom a group's admin may invite: `friends` (someone who accepted their friend request) or `anyone` (any account, found by name). For a host whose groups are teams of colleagues; the invite is still the recipient's to accept."
  )

  setting(:link_days, :integer,
    default: 7,
    doc:
      "How many days a group's invite link lasts: anyone signed in who opens it joins the group as a member. 0 turns invite links off."
  )

  setting(:max_members, :integer,
    default: 0,
    doc:
      "Every new group's member cap, the same for all: a group's admins are not asked it and the API ignores it (an operator still may change one group's on the admin page). 0 lets each group's admin pick, up to the `max_group_members` limit."
  )

  # ---------------------------------------------------------------------------
  # Settings
  # ---------------------------------------------------------------------------

  @doc """
  The types a group may be created as or changed to, the default first: the
  `types` setting, less any name that is not a type. All three when that
  leaves none, so a typo cannot close group creation.
  """
  @spec types() :: [String.t()]
  def types do
    case Enum.filter(List.wrap(Gamend.Settings.get(__MODULE__, :types)), &(&1 in @all_types)) do
      [] -> @all_types
      types -> types
    end
  end

  @doc "Whether an admin may invite any account, not only a friend (`invites`)."
  @spec invite_anyone?() :: boolean()
  def invite_anyone?, do: Gamend.Settings.get(__MODULE__, :invites) == :anyone

  @doc "Every group's member cap when the host fixes it (`max_members`), else nil."
  @spec fixed_max_members() :: pos_integer() | nil
  def fixed_max_members do
    case Gamend.Settings.get(__MODULE__, :max_members) do
      max when is_integer(max) and max > 0 -> max
      _off -> nil
    end
  end

  @doc "A title for a new group to start from, `Swift Otter` (`Gamend.Slug.random/0`)."
  @spec random_title() :: String.t()
  def random_title do
    Gamend.Slug.random() |> String.split("-") |> Enum.map_join(" ", &String.capitalize/1)
  end

  # ---------------------------------------------------------------------------
  # PubSub
  # ---------------------------------------------------------------------------

  @groups_topic "groups"

  @doc "Subscribe to global group events."
  @spec subscribe_groups() :: :ok | {:error, term()}
  def subscribe_groups do
    Phoenix.PubSub.subscribe(Gamend.PubSub, @groups_topic)
  end

  @doc "Subscribe to a specific group's events."
  @spec subscribe_group(Ecto.UUID.t()) :: :ok | {:error, term()}
  def subscribe_group(group_id) do
    Phoenix.PubSub.subscribe(Gamend.PubSub, "group:#{group_id}")
  end

  @doc "Unsubscribe from a specific group's events."
  @spec unsubscribe_group(Ecto.UUID.t()) :: :ok
  def unsubscribe_group(group_id) do
    Phoenix.PubSub.unsubscribe(Gamend.PubSub, "group:#{group_id}")
  end

  defp broadcast_groups(event) do
    Gamend.Broadcast.publish(@groups_topic, event)
  end

  defp broadcast_group(group_id, event) do
    Gamend.Broadcast.publish("group:#{group_id}", event)
  end

  @doc "Broadcast a presence event (e.g. member_online, member_updated) to a group topic."
  @spec broadcast_member_presence(Ecto.UUID.t(), tuple()) :: :ok | {:error, term()}
  def broadcast_member_presence(group_id, event) do
    broadcast_group(group_id, event)
  end

  @doc "Return the list of group IDs the user belongs to (lightweight, no preloads)."
  @spec user_group_ids(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def user_group_ids(user_id) when is_binary(user_id) do
    from(m in GroupMember, where: m.user_id == ^user_id, select: m.group_id)
    |> Repo.all()
  end

  @doc """
  The players a group's invite search offers: `Gamend.Accounts.search_users/2`'s
  match and order (a display name or username prefix, or an exact id) with the
  group's members left out by the query. Filtered after the page, a page of members
  came back empty, and the filter read every member with their user first.

  See `t:Gamend.Types.pagination_opts/0` for the options.
  """
  @spec search_invitable_users(Ecto.UUID.t(), String.t(), Gamend.Types.pagination_opts()) ::
          [User.t()]
  def search_invitable_users(group_id, query, opts \\ [])
      when is_binary(group_id) and is_binary(query) do
    case String.trim(query) do
      "" ->
        []

      q ->
        group_id
        |> invitable_users()
        |> Search.match_text(q)
        |> Search.order_by_match(q)
        |> Gamend.Query.page(opts)
        |> Repo.all()
        |> prepend_invitable_id_match(group_id, q)
    end
  end

  @doc "Which of `user_ids` are members of the group, without reading its whole member list."
  @spec member_ids_among(Ecto.UUID.t(), [Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def member_ids_among(_group_id, []), do: MapSet.new()

  def member_ids_among(group_id, user_ids) when is_binary(group_id) and is_list(user_ids) do
    from(m in GroupMember,
      where: m.group_id == ^group_id and m.user_id in ^user_ids,
      select: m.user_id
    )
    |> Repo.all()
    |> MapSet.new()
  end

  defp invitable_users(group_id) do
    members = from(m in GroupMember, where: m.group_id == ^group_id, select: m.user_id)
    from(u in User, where: u.id not in subquery(members))
  end

  # A full id, as `search_users/2` takes one: that player first, unless a member.
  defp prepend_invitable_id_match(results, group_id, q) do
    with id when is_binary(id) <- Gamend.Parse.uuid(q),
         %User{} = user <- Repo.one(from(u in invitable_users(group_id), where: u.id == ^id)) do
      [user | Enum.reject(results, &(&1.id == id))]
    else
      _ -> results
    end
  end

  # ---------------------------------------------------------------------------
  # Cache helpers
  # ---------------------------------------------------------------------------

  defp group_cache_version(group_id), do: Shared.group_cache_version(group_id)
  defp invalidate_group_cache(group_id), do: Shared.invalidate_group_cache(group_id)

  defp cache_match(nil), do: false
  defp cache_match(_), do: true

  # ---------------------------------------------------------------------------
  # Queries – single group
  # ---------------------------------------------------------------------------

  @doc "Get a group by ID (cached)."
  @spec get_group(Ecto.UUID.t()) :: Group.t() | nil
  @decorate cacheable(
              key: {:groups, :get, group_cache_version(id), id},
              match: &cache_match/1,
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_group(id), do: Repo.get_uuid(Group, id)

  @doc "Get a group by ID (raises if not found, cached)."
  @spec get_group!(Ecto.UUID.t()) :: Group.t()
  @decorate cacheable(
              key: {:groups, :get, group_cache_version(id), id},
              opts: [ttl: Gamend.Cache.ttl()]
            )
  def get_group!(id), do: Repo.get_uuid!(Group, id)

  @doc "Get a group by its title: the oldest of that title, since titles may repeat."
  @spec get_group_by_title(String.t()) :: Group.t() | nil
  def get_group_by_title(title) when is_binary(title) do
    Repo.one(
      from(g in Group,
        where: g.title == ^title,
        order_by: [asc: g.inserted_at, asc: g.id],
        limit: 1
      )
    )
  end

  @doc """
  A group's name in a URL: `<owner>/<slug>`, the owner its creator's
  username. A group whose creator is gone, or has no username, is its id.
  A username changed moves it, as on GitHub.
  """
  @spec full_slug(Group.t()) :: String.t()
  def full_slug(%Group{creator: %User{username: username}, slug: slug})
      when is_binary(username) and username != "" and is_binary(slug),
      do: username <> "/" <> slug

  def full_slug(%Group{creator: %User{}} = group), do: group.id

  def full_slug(%Group{creator_id: creator_id} = group) when is_binary(creator_id),
    do: full_slug(%{group | creator: Gamend.Accounts.get_user(creator_id) || %User{}})

  def full_slug(%Group{} = group), do: group.id

  @doc """
  The group a URL names: `<owner>/<slug>` (`full_slug/1`), or its id. Nil
  for neither.
  """
  @spec get_group_by_full_slug(String.t()) :: Group.t() | nil
  def get_group_by_full_slug(ref) when is_binary(ref) do
    case String.split(ref, "/") do
      [owner, slug] ->
        with %User{id: creator_id} <- Gamend.Accounts.get_user_by_username(owner) do
          Repo.get_by(Group, creator_id: creator_id, slug: Gamend.Slug.normalize(slug))
        end

      [id] ->
        get_group(id)

      _other ->
        nil
    end
  end

  @doc "The slug a new group of `user_id`'s titled `title` gets: its nearest free one."
  @spec free_slug(Ecto.UUID.t(), String.t() | nil) :: String.t()
  def free_slug(user_id, title) when is_binary(user_id) do
    title
    |> Gamend.Slug.slugify(ChatType.group())
    |> Gamend.Slug.free(fn slug ->
      Repo.exists?(from(g in Group, where: g.creator_id == ^user_id and g.slug == ^slug))
    end)
  end

  # ---------------------------------------------------------------------------
  # Queries – list / count
  # ---------------------------------------------------------------------------

  @doc """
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
  """
  @spec list_groups(map(), keyword()) :: [Group.t()]
  def list_groups(filters \\ %{}, opts \\ []) do
    q =
      from(g in Group)
      |> filter_hidden_false()
      |> apply_filters(filters)
      |> apply_sort(opts)

    results = q |> preload(:creator) |> paginate(opts)
    filter_by_metadata_in_memory(results, filters)
  end

  @doc "Count groups matching public filters (excludes hidden)."
  @spec count_list_groups(map()) :: non_neg_integer()
  def count_list_groups(filters \\ %{}) do
    q =
      from(g in Group)
      |> filter_hidden_false()
      |> apply_filters(filters)

    metadata_key = Map.get(filters, :metadata_key) || Map.get(filters, "metadata_key")

    if is_nil(metadata_key) do
      Repo.one(from g in q, select: count(g.id)) || 0
    else
      # Only fetch metadata column to reduce data transfer
      q
      |> select([g], g.metadata)
      |> Repo.all()
      |> count_matching_metadata(filters)
    end
  end

  defp count_matching_metadata(metadata_list, filters) do
    key = Map.get(filters, :metadata_key) || Map.get(filters, "metadata_key")
    value = Map.get(filters, :metadata_value) || Map.get(filters, "metadata_value")

    Enum.count(metadata_list, fn metadata ->
      case Map.get(metadata || %{}, key) do
        nil -> false
        _ when is_nil(value) -> true
        v -> String.contains?(to_string(v), to_string(value))
      end
    end)
  end

  @doc """
  List ALL groups including hidden (admin only).
  """
  @spec list_all_groups(map(), keyword()) :: [Group.t()]
  def list_all_groups(filters \\ %{}, opts \\ []) do
    q = from(g in Group) |> apply_filters(filters) |> apply_sort(opts)
    paginate(q, opts)
  end

  @doc "Count ALL groups matching filters (admin)."
  @spec count_all_groups(map()) :: non_neg_integer()
  def count_all_groups(filters \\ %{}) do
    q = from(g in Group) |> apply_filters(filters)
    Repo.aggregate(q, :count, :id)
  end

  @doc "Count groups by type."
  @spec count_groups_by_type(String.t()) :: non_neg_integer()
  def count_groups_by_type(type)
      when type in [GroupType.public(), GroupType.private(), GroupType.hidden()] do
    Repo.one(from(g in Group, where: g.type == ^type, select: count(g.id))) || 0
  end

  @doc "Total member count across all groups."
  @spec count_all_members() :: non_neg_integer()
  def count_all_members do
    Repo.one(from(m in GroupMember, select: count(m.id))) || 0
  end

  # ---------------------------------------------------------------------------
  # Members
  # ---------------------------------------------------------------------------

  @doc """
  Just the user ids of a group's members, oldest first.

  For callers that only need to address members — chat notification fanout is
  the hot one — where `get_group_members/1` would preload every member's full
  user row only to read `user_id` from it.
  """
  @spec group_member_ids(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def group_member_ids(group_id) when is_binary(group_id) do
    from(m in GroupMember,
      where: m.group_id == ^group_id,
      order_by: [asc: m.inserted_at],
      select: m.user_id
    )
    |> Repo.all()
  end

  @doc "Get all members of a group."
  @spec get_group_members(Ecto.UUID.t()) :: [GroupMember.t()]
  def get_group_members(group_id) when is_binary(group_id) do
    from(m in GroupMember,
      where: m.group_id == ^group_id,
      order_by: [asc: m.inserted_at],
      preload: [:user]
    )
    |> Repo.all()
  end

  @doc """
  Get paginated members of a group with user info.

  Pass `:search` to filter by member name (display name or username).
  """
  @spec get_group_members_paginated(Ecto.UUID.t(), keyword()) :: [GroupMember.t()]
  def get_group_members_paginated(group_id, opts \\ []) when is_binary(group_id) do
    group_id
    |> members_query(opts)
    |> order_by([m], asc: m.inserted_at)
    |> paginate(opts)
  end

  @doc "Count members in a group. Accepts the same `:search` option as the listing."
  @spec count_group_members(Ecto.UUID.t()) :: non_neg_integer()
  @spec count_group_members(Ecto.UUID.t(), keyword()) :: non_neg_integer()
  def count_group_members(group_id, opts \\ []) when is_binary(group_id) do
    case Repo.search_pattern(Keyword.get(opts, :search)) do
      # The roster alone, on its index: the listing's join to the members'
      # accounts made every count read every member's account.
      nil ->
        Repo.aggregate(from(m in GroupMember, where: m.group_id == ^group_id), :count, :id)

      _pattern ->
        group_id
        |> members_query(opts)
        |> exclude(:preload)
        |> Repo.aggregate(:count, :id)
    end
  end

  defp members_query(group_id, opts) do
    query =
      from(m in GroupMember,
        join: u in assoc(m, :user),
        as: :user,
        where: m.group_id == ^group_id,
        preload: [user: u]
      )

    case Repo.search_pattern(Keyword.get(opts, :search)) do
      nil -> query
      pattern -> Gamend.Query.filter_user_named(query, :user_id, pattern)
    end
  end

  @doc "Batch count members for a list of group IDs. Returns a map of group_id => count."
  @spec batch_member_counts([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => non_neg_integer()}
  def batch_member_counts([]), do: %{}

  def batch_member_counts(group_ids) when is_list(group_ids) do
    from(m in GroupMember,
      where: m.group_id in ^group_ids,
      group_by: m.group_id,
      select: {m.group_id, count(m.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Count how many groups a user has created (is admin of)."
  @spec count_groups_created_by(Ecto.UUID.t()) :: non_neg_integer()
  def count_groups_created_by(user_id) when is_binary(user_id) do
    Repo.one(
      from(m in GroupMember,
        where: m.user_id == ^user_id and m.role == ^GroupRole.admin(),
        select: count(m.id)
      )
    ) || 0
  end

  @doc "Count how many groups a user is a member of (any role)."
  @spec count_user_group_memberships(Ecto.UUID.t()) :: non_neg_integer()
  def count_user_group_memberships(user_id) when is_binary(user_id) do
    Repo.one(
      from(m in GroupMember,
        where: m.user_id == ^user_id,
        select: count(m.id)
      )
    ) || 0
  end

  @doc "A user's role in each of these groups they are in: `%{group_id => role}`."
  @spec roles_in([Ecto.UUID.t()], Ecto.UUID.t()) :: %{Ecto.UUID.t() => String.t()}
  def roles_in(group_ids, user_id) when is_list(group_ids) and is_binary(user_id) do
    from(m in GroupMember,
      where: m.user_id == ^user_id and m.group_id in ^group_ids,
      select: {m.group_id, m.role}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Get a specific membership."
  @spec get_membership(Ecto.UUID.t(), Ecto.UUID.t()) :: GroupMember.t() | nil
  def get_membership(group_id, user_id) do
    Repo.get_by(GroupMember, group_id: group_id, user_id: user_id)
  end

  @doc """
  Whether `user` holds full authority over `group` — its admin members, nobody
  else. For one action ask `can?/3`, which a role between admin and member
  may allow.

  Subject first, resource second, like every other `can_*?` predicate (see
  `Gamend.Policy`). Both arguments take a struct or a bare id.
  """
  @spec can_manage_group?(User.t() | Ecto.UUID.t() | nil, Group.t() | Ecto.UUID.t() | nil) ::
          boolean()
  def can_manage_group?(%User{id: user_id}, group), do: can_manage_group?(user_id, group)
  def can_manage_group?(user_id, %Group{id: group_id}), do: can_manage_group?(user_id, group_id)

  def can_manage_group?(user_id, group_id) when is_binary(user_id) and is_binary(group_id) do
    case get_membership(group_id, user_id) do
      %GroupMember{role: GroupRole.admin()} -> true
      _ -> false
    end
  end

  def can_manage_group?(_user, _group), do: false

  @doc """
  Whether `user` may do one thing in `group`: their role there has the
  permission (`Gamend.Groups.GroupPermission`). False for anyone not in it.

  Acting on a member takes the rank too: `check_can_act_on/4`.
  """
  @spec can?(
          User.t() | Ecto.UUID.t() | nil,
          Group.t() | Ecto.UUID.t() | nil,
          GroupPermission.t()
        ) :: boolean()
  def can?(user, group, permission), do: permission in permissions(user, group)

  @doc "What `user` may do in `group`; `[]` for anyone not in it."
  @spec permissions(User.t() | Ecto.UUID.t() | nil, Group.t() | Ecto.UUID.t() | nil) ::
          [GroupPermission.t()]
  def permissions(%User{id: user_id}, group), do: permissions(user_id, group)
  def permissions(user_id, %Group{id: group_id}), do: permissions(user_id, group_id)

  def permissions(user_id, group_id) when is_binary(user_id) and is_binary(group_id) do
    case get_membership(group_id, user_id) do
      %GroupMember{role: role} -> Roles.get(role).permissions
      nil -> []
    end
  end

  def permissions(_user, _group), do: []

  @doc """
  Checks that a user may do one thing to a member of a group: the permission,
  and a rank above theirs. `:ok`, or the reason not: `:not_admin` without the
  permission, `:not_member` for a target who is not in the group, `:outranked`
  for one ranked as high. Themselves included: an admin is told `:ok`.
  """
  @spec check_can_act_on(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), GroupPermission.t()) ::
          :ok | {:error, :not_admin | :not_member | :outranked}
  def check_can_act_on(user_id, group_id, target_id, permission) do
    check_act_on(
      get_membership(group_id, user_id),
      get_membership(group_id, target_id),
      permission
    )
  end

  defp check_act_on(actor, target, permission) do
    cond do
      is_nil(actor) or not Roles.can?(actor.role, permission) -> {:error, :not_admin}
      is_nil(target) -> {:error, :not_member}
      not Roles.outranks?(actor.role, target.role) -> {:error, :outranked}
      true -> :ok
    end
  end

  @doc """
  The roles a member of any group can have, highest first: `admin`, the
  declared ones, `member` (`Gamend.Groups.Roles`).
  """
  @spec roles() :: [Roles.role()]
  def roles, do: Roles.all()

  @doc "Check if user is a member (any role) of the group."
  @spec member?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def member?(group_id, user_id) do
    get_membership(group_id, user_id) != nil
  end

  @doc "Return true if both users share at least one common group membership."
  @spec shared_group_member?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def shared_group_member?(user_a_id, user_b_id)
      when is_binary(user_a_id) and is_binary(user_b_id) do
    Repo.exists?(
      from m1 in GroupMember,
        join: m2 in GroupMember,
        on: m1.group_id == m2.group_id,
        where: m1.user_id == ^user_a_id and m2.user_id == ^user_b_id
    )
  end

  @doc "List groups the user belongs to."
  @spec list_user_groups(Ecto.UUID.t(), keyword()) :: [Group.t()]
  def list_user_groups(user_id, opts \\ []) when is_binary(user_id) do
    from(g in Group,
      join: m in GroupMember,
      on: m.group_id == g.id,
      where: m.user_id == ^user_id,
      order_by: [asc: g.title],
      preload: [:creator]
    )
    |> paginate(opts)
  end

  @doc "List groups the user belongs to, together with the membership role, creators loaded (`full_slug/1`)."
  @spec list_user_groups_with_role(Ecto.UUID.t()) :: [{Group.t(), String.t()}]
  def list_user_groups_with_role(user_id) when is_binary(user_id) do
    from(g in Group,
      join: m in GroupMember,
      on: m.group_id == g.id,
      where: m.user_id == ^user_id,
      order_by: [asc: g.title],
      preload: [:creator],
      select: {g, m.role}
    )
    |> Repo.all()
  end

  @doc "Count groups the user belongs to."
  @spec count_user_groups(Ecto.UUID.t()) :: non_neg_integer()
  def count_user_groups(user_id) when is_binary(user_id) do
    from(m in GroupMember, where: m.user_id == ^user_id, select: count(m.id))
    |> Repo.one()
    |> Kernel.||(0)
  end

  # ---------------------------------------------------------------------------
  # Commands – create
  # ---------------------------------------------------------------------------

  @doc """
  Create a new group. The creating user becomes an admin member automatically.
  """
  @spec create_group(Ecto.UUID.t(), map()) ::
          {:ok, Group.t()}
          | {:error,
             :user_not_found
             | :too_many_groups_created
             | {:hook_rejected, term()}
             | Ecto.Changeset.t()}
  def create_group(user_id, attrs) when is_binary(user_id) and is_map(attrs) do
    attrs = attrs |> normalize_params() |> Gamend.Icons.put_color(@icon_url)

    case Gamend.Accounts.get_user(user_id) do
      nil ->
        {:error, :user_not_found}

      user ->
        # An early refusal, before the hook: `do_create_group/2` counts again.
        if count_groups_created_by(user_id) >= Gamend.Limits.get(:max_groups_created_per_user) do
          {:error, :too_many_groups_created}
        else
          case Gamend.Hooks.internal_call(:before_group_create, [user, attrs]) do
            {:ok, attrs} ->
              do_create_group(
                user_id,
                attrs |> put_fixed_max() |> put_random_icon() |> put_free_slug(user_id)
              )

            {:error, reason} ->
              {:error, {:hook_rejected, reason}}
          end
        end
    end
  end

  # The cap on groups created is the creator's, so it is counted and the group
  # inserted under the creator's lock (the one a join takes on the player):
  # two creates at once each counted the other's group as not there yet.
  defp do_create_group(user_id, attrs) do
    Lock.serialize(@group_player, user_id, fn ->
      if count_groups_created_by(user_id) >= Gamend.Limits.get(:max_groups_created_per_user) do
        Repo.rollback(:too_many_groups_created)
      end

      with {:ok, group} <-
             %Group{}
             |> Group.changeset(attrs)
             |> Ecto.Changeset.put_change(:creator_id, user_id)
             |> Repo.insert(),
           {:ok, _membership} <-
             %GroupMember{}
             |> GroupMember.changeset(%{
               group_id: group.id,
               user_id: user_id,
               role: GroupRole.admin()
             })
             |> Repo.insert() do
        group
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, group} ->
        _ = invalidate_group_cache(group.id)

        Gamend.Async.run(fn ->
          Gamend.Hooks.internal_call(:after_group_create, [group])
        end)

        broadcast_groups({:group_created, group})
        {:ok, group}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # Commands – update
  # ---------------------------------------------------------------------------

  @doc """
  Update group settings. Takes the `edit` permission.
  Cannot lower max_members below current member count.
  """
  @spec update_group(Ecto.UUID.t(), Ecto.UUID.t(), map()) ::
          {:ok, Group.t()}
          | {:error,
             :not_admin
             | :not_found
             | :max_members_too_low
             | {:hook_rejected, term()}
             | Ecto.Changeset.t()}
  def update_group(user_id, group_id, attrs)
      when is_binary(user_id) and is_binary(group_id) and is_map(attrs) do
    with true <- can?(user_id, group_id, GroupPermission.edit()) || {:error, :not_admin},
         %Group{} = group <- get_group(group_id) || {:error, :not_found} do
      # `icon_url` is dropped: it is set only by `save_icon/3`, after an upload
      # ticket has been confirmed. Leaving it castable here let a group admin
      # point the icon at any external URL, and did so even when the
      # `user_image_uploads` feature gate — whose whole purpose is to close that
      # surface — was switched off. One of the site's own icons
      # (`/icons/<name>.svg`, `Gamend.Icons`) stays: it points nowhere else.
      attrs =
        attrs
        |> normalize_params()
        |> Gamend.Icons.put_color(@icon_url)
        |> drop_foreign_icon()
        |> drop_fixed_max()

      new_max = Map.get(attrs, "max_members") || Map.get(attrs, :max_members)

      if is_nil(new_max) do
        do_update_group(group, attrs)
      else
        new_max_int = to_int_or_nil(new_max) || 0
        current_count = count_group_members(group_id)

        # An early refusal only: the count that decides is taken again under
        # the group's lock, after the hook (`update_locked/3`).
        if new_max_int < current_count do
          {:error, :max_members_too_low}
        else
          do_update_group(group, attrs)
        end
      end
    end
  end

  @doc """
  Set a group's icon to an object we have just accepted an upload for.

  Separate from `update_group/3` because that one deliberately drops an
  `icon_url` from caller-supplied attributes unless it is one of the site's own
  icons. The URL here does not come from the caller: it is produced by
  `GamendWeb.Uploads.confirm/5` after the stored object has been re-read,
  size-checked and content-sniffed, so this path is the only way an uploaded
  icon is ever set. The `edit` permission is still required.
  """
  @spec set_icon_url(String.t(), String.t(), String.t()) ::
          {:ok, Group.t()}
          | {:error, :not_admin | :not_found | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def set_icon_url(user_id, group_id, url)
      when is_binary(user_id) and is_binary(group_id) and is_binary(url) do
    with true <- can?(user_id, group_id, GroupPermission.edit()) || {:error, :not_admin},
         %Group{} = group <- get_group(group_id) || {:error, :not_found} do
      do_update_group(group, %{"icon_url" => url})
    end
  end

  defp do_update_group(%Group{} = group, attrs, floor_at_members? \\ true) do
    case Gamend.Hooks.internal_call(:before_group_update, [group, attrs]) do
      {:ok, returned} ->
        attrs_to_use =
          if is_map(returned) and not is_struct(returned) do
            returned
          else
            attrs
          end

        group.id
        |> update_locked(attrs_to_use, floor_at_members?)
        |> case do
          {:ok, {updated, was_hidden?}} ->
            Gamend.Async.run(fn ->
              Gamend.Hooks.internal_call(:after_group_updated, [updated])
            end)

            _ = invalidate_group_cache(updated.id)
            broadcast_group(updated.id, {:group_updated, updated})
            broadcast_groups({:group_updated, updated, was_hidden?})
            {:ok, updated}

          error ->
            error
        end

      {:error, reason} ->
        {:error, {:hook_rejected, reason}}
    end
  end

  # Under the group's lock, which a join takes for its room check, and on the
  # group as it is now, not the copy read before the hook (which may also be
  # gone since). The member count read outside the lock let a join land
  # between the count and the write, leaving more members than `max_members`.
  defp update_locked(group_id, attrs, floor_at_members?) do
    Lock.serialize(:group, group_id, fn ->
      with %Group{} = current <- Repo.get(Group, group_id) || {:error, :not_found},
           changeset = Group.changeset(current, attrs),
           :ok <- check_max_members(changeset, floor_at_members?),
           {:ok, updated} <- Repo.update(changeset) do
        {updated, current.type == GroupType.hidden()}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  # `max_members` may not go below the members there are; an admin's edit may.
  defp check_max_members(_changeset, false = _floor_at_members?), do: :ok

  defp check_max_members(changeset, true = _floor_at_members?) do
    case Ecto.Changeset.get_change(changeset, :max_members) do
      nil ->
        :ok

      new_max ->
        if new_max < count_group_members(changeset.data.id),
          do: {:error, :max_members_too_low},
          else: :ok
    end
  end

  # ---------------------------------------------------------------------------
  # Commands – delete
  # ---------------------------------------------------------------------------

  @doc "Return a changeset for tracking group changes (admin edit forms)."
  @spec change_group(Group.t(), map()) :: Ecto.Changeset.t()
  def change_group(%Group{} = group, attrs \\ %{}) do
    Group.changeset(group, Gamend.Icons.put_color(attrs, @icon_url))
  end

  @doc """
  A new group's form to start from: a random title (`random_title/0`), the
  slug made from it, and a random icon of the site's (`Gamend.Icons.random/0`).
  """
  @spec change_new_group() :: Ecto.Changeset.t()
  def change_new_group,
    do: change_group(%Group{}, %{"title" => random_title(), "icon_url" => random_icon_url()})

  @doc "Admin-level update, bypasses membership checks."
  @spec admin_update_group(Group.t(), map()) ::
          {:ok, Group.t()} | {:error, :not_found | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def admin_update_group(%Group{} = group, attrs) do
    do_update_group(group, attrs, false)
  end

  @doc """
  Delete a group. Takes the `delete` permission, and the group may have
  members: everyone in it is removed with it and told, as a kick tells one
  member.
  """
  @spec delete_group(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Group.t()}
          | {:error, :not_found | :not_admin | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def delete_group(user_id, group_id)
      when is_binary(user_id) and is_binary(group_id) do
    with %Group{} = group <- get_group(group_id) || {:error, :not_found},
         true <- can?(user_id, group_id, GroupPermission.delete()) || {:error, :not_admin},
         :ok <- run_before_group_delete(group) do
      do_delete_group(group, user_id)
    end
  end

  defp run_before_group_delete(group) do
    case Gamend.Hooks.internal_call(:before_group_delete, [group]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  # Under the group's lock, as a join and a leave take: the members read here
  # are exactly the ones the delete removes.
  defp do_delete_group(%Group{} = group, deleted_by) do
    # Gather pending invite user IDs before cascade-delete removes them
    pending_invite_user_ids = Shared.gather_pending_invite_user_ids(group.id)

    Lock.serialize(:group, group.id, [give_way: true], fn ->
      member_ids = group_member_ids(group.id)

      # Two deletes racing: the second finds no row, which is the outcome it asked for.
      case Repo.rescue_stale(:not_found, fn -> Repo.delete(group) end) do
        {:ok, deleted} -> {deleted, member_ids}
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, {deleted, member_ids}} ->
        _ = invalidate_group_cache(deleted.id)
        Shared.invalidate_invite_caches_for_users(pending_invite_user_ids)
        Shared.notify_invite_users_group_deleted(pending_invite_user_ids, deleted)
        notify_members_group_deleted(deleted, member_ids -- [deleted_by], deleted_by)
        Gamend.Chat.cleanup_chat(ChatType.group(), deleted.id)
        broadcast_deleted(deleted)

        Gamend.Async.run(fn ->
          Gamend.Hooks.internal_call(:after_group_deleted, [deleted])
        end)

        {:ok, deleted}

      error ->
        error
    end
  end

  # A server admin's delete has no member to send it: the row is the member's
  # own then, as `Gamend.Notifications.notify/3` writes the server's.
  defp notify_members_group_deleted(%Group{} = group, member_ids, deleted_by) do
    for member_id <- member_ids do
      Gamend.Notifications.admin_create_notification(deleted_by || member_id, member_id, %{
        "title" => "#{group.title} was deleted",
        "content" => "",
        "metadata" => %{
          "type" => NotificationType.group_deleted(),
          "group_id" => group.id,
          "group_title" => group.title
        }
      })
    end

    :ok
  end

  @doc "Admin-level delete (no membership check, for server admins)."
  @spec admin_delete_group(Ecto.UUID.t()) ::
          {:ok, Group.t()} | {:error, :not_found | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def admin_delete_group(group_id) when is_binary(group_id) do
    with %Group{} = group <- get_group(group_id) || {:error, :not_found},
         :ok <- run_before_group_delete(group) do
      do_delete_group(group, nil)
    end
  end

  @doc """
  Clean up group memberships before a user is deleted.

  For each group the user belongs to:
  - If the user is the sole admin and other members exist, promotes the oldest
    member to admin before removing the user's membership row.
  - Removes the membership row.
  - If the group has no members left after removal, deletes the group.

  This must be called *before* `Repo.delete(user)` so that the membership
  rows still exist (the DB cascade would silently delete them otherwise
  without running the admin-transfer / empty-group logic).
  """
  @spec handle_user_deletion(Ecto.UUID.t()) :: :ok
  def handle_user_deletion(user_id) when is_binary(user_id) do
    memberships =
      from(m in GroupMember, where: m.user_id == ^user_id)
      |> Repo.all()

    Enum.each(memberships, &run_before_leave(user_id, &1.group_id))

    # One group at a time, each under its own lock, as a leave takes. One
    # transaction over all of them held the first group's rows while it waited
    # for the second's, and two members of both deleted at once deadlocked;
    # with no group lock, two admins going together could also each hand the
    # group to the other.
    Enum.each(memberships, &leave_locked(user_id, &1.group_id))
  end

  # ---------------------------------------------------------------------------
  # Commands – join / leave / kick
  # ---------------------------------------------------------------------------

  @doc """
  Join a public group directly. Returns error for private/hidden groups.
  """
  @spec join_group(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  def join_group(user_id, group_id)
      when is_binary(user_id) and is_binary(group_id) do
    group = get_group(group_id)

    cond do
      is_nil(group) ->
        {:error, :not_found}

      group.type != GroupType.public() ->
        {:error, :not_public}

      member?(group_id, user_id) ->
        # Idempotent: return existing membership instead of erroring
        {:ok, get_membership(group_id, user_id)}

      true ->
        case Shared.do_add_group_member(user_id, group_id, group, %{"source" => "public_join"}) do
          {:ok, member} ->
            # Clean up any pending invites for this user + group
            Shared.mark_pending_invites_accepted(user_id, group_id)

            Gamend.Async.run(fn ->
              Gamend.Hooks.internal_call(:after_group_join, [user_id, group])
            end)

            {:ok, member}

          error ->
            error
        end
    end
  end

  @doc "Leave a group."
  @spec leave_group(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()} | {:error, :not_member | Ecto.Changeset.t()}
  def leave_group(user_id, group_id)
      when is_binary(user_id) and is_binary(group_id) do
    # `do_leave/3`'s `member_left`, `maybe_delete_empty_group/1`'s
    # `group_deleted` and the cache-version bump wait for the commit: a
    # subscriber that re-read on the event could otherwise see the pre-commit
    # state, or cache rows about to be rolled back under the new version.
    _ = if get_membership(group_id, user_id), do: run_before_leave(user_id, group_id)
    leave_locked(user_id, group_id)
  end

  defp leave_locked(user_id, group_id) do
    Lock.serialize(:group, group_id, [give_way: true], fn ->
      case get_membership(group_id, user_id) do
        nil ->
          Repo.rollback(:not_member)

        member ->
          # If leaving user is admin, check if they're the last admin
          outcome =
            if member.role == GroupRole.admin() do
              maybe_transfer_admin_before_leave(member, group_id, user_id)
            else
              do_leave(member, group_id, user_id)
            end

          case outcome do
            {:ok, deleted} -> deleted
            {:error, reason} -> Repo.rollback(reason)
          end
      end
    end)
  end

  # Runs first, before the group's lock, and cannot refuse: a player may always
  # leave.
  defp run_before_leave(user_id, group_id) do
    _ = Gamend.Hooks.internal_call(:before_group_leave, [user_id, group_id])
    :ok
  end

  # Once the enclosing transaction commits (`Gamend.AfterCommit`): leaving a
  # group, and account deletion's sweep of every group, both run in one.
  defp after_leave_commit(fun) when is_function(fun, 0) do
    Gamend.AfterCommit.defer(fun)
  end

  # Whether removing `target_id`'s admin rights would leave the group with none.
  #
  # Only the *leave* path had an admin-count check (and promotes a successor).
  # Demote and kick had none, so two admins demoting or kicking each other at
  # the same time both read the other as an admin and both writes landed — after
  # which nobody could update, invite, kick, promote or approve join requests,
  # because only an admin could. The group could not be recovered; it could only
  # be emptied until it auto-deleted.
  #
  # Asked inside the group's lock, which is what closes the concurrent case
  # (see AUDIT.md, "Group can be left with zero admins").
  defp would_orphan_group?(group_id, target_id) do
    case get_membership(group_id, target_id) do
      %GroupMember{role: GroupRole.admin()} -> last_admin?(group_id)
      _not_an_admin -> false
    end
  end

  defp last_admin?(group_id) do
    admin_count =
      from(m in GroupMember,
        where: m.group_id == ^group_id and m.role == ^GroupRole.admin(),
        select: count(m.id)
      )
      |> Repo.one()

    admin_count <= 1
  end

  defp maybe_transfer_admin_before_leave(member, group_id, user_id) do
    admin_count =
      from(m in GroupMember,
        where: m.group_id == ^group_id and m.role == ^GroupRole.admin(),
        select: count(m.id)
      )
      |> Repo.one()

    if admin_count <= 1 do
      # Last admin — the highest-ranked member left takes over
      next_member = successor(group_id, user_id)

      if next_member do
        _ = set_role(next_member, GroupRole.admin())

        # Transfer creator_id if the leaving user is the group creator
        case Repo.get(Group, group_id) do
          %Group{creator_id: ^user_id} = group ->
            _ =
              group |> Ecto.Changeset.change(%{creator_id: next_member.user_id}) |> Repo.update()

          _ ->
            :ok
        end

        broadcast_role_change(group_id, next_member.user_id, next_member.role, GroupRole.admin())
      else
        # No other members — transfer creator_id to nil won't help,
        # the group will be deleted by maybe_delete_empty_group below.
        :ok
      end

      # Leave even if no other member remains (group becomes empty)
      do_leave(member, group_id, user_id)
    else
      # Multiple admins — still check if leaving user is the creator
      case Repo.get(Group, group_id) do
        %Group{creator_id: ^user_id} = group ->
          # Pick another admin to become the new creator
          next_admin =
            from(m in GroupMember,
              where:
                m.group_id == ^group_id and m.user_id != ^user_id and m.role == ^GroupRole.admin(),
              order_by: [asc: m.inserted_at],
              limit: 1
            )
            |> Repo.one()

          if next_admin do
            _ = group |> Ecto.Changeset.change(%{creator_id: next_admin.user_id}) |> Repo.update()
          end

        _ ->
          :ok
      end

      do_leave(member, group_id, user_id)
    end
  end

  # Who becomes admin when the last one leaves: the highest role present, and
  # the longest-standing of its members. A role nobody declares any more counts
  # as `member`, so the last look takes anyone left.
  defp successor(group_id, leaving_id) do
    others =
      from(m in GroupMember,
        where: m.group_id == ^group_id and m.user_id != ^leaving_id,
        order_by: [asc: m.inserted_at, asc: m.id],
        limit: 1
      )

    declared = Roles.names() -- GroupRole.all()

    Enum.find_value(declared, fn role -> Repo.one(from(m in others, where: m.role == ^role)) end) ||
      Repo.one(others)
  end

  defp do_leave(member, group_id, user_id) do
    case Repo.delete(member) do
      {:ok, deleted} ->
        after_leave_commit(fn ->
          _ = invalidate_group_cache(group_id)
          broadcast_group(group_id, {:member_left, group_id, user_id})

          Gamend.Async.run(fn ->
            Gamend.Hooks.internal_call(:after_group_leave, [user_id, group_id])
          end)
        end)

        maybe_delete_empty_group(group_id)
        {:ok, deleted}

      error ->
        error
    end
  end

  defp maybe_delete_empty_group(group_id) do
    if count_group_members(group_id) == 0 do
      case Repo.get(Group, group_id) do
        nil ->
          :ok

        group ->
          _ = Repo.rescue_stale(:not_found, fn -> Repo.delete(group) end)
          after_leave_commit(fn -> announce_group_deleted(group) end)
      end
    end
  end

  # To its own channel, which closes on it, and to the list.
  defp broadcast_deleted(%Group{id: group_id} = group) do
    broadcast_group(group_id, {:group_deleted, group_id})
    broadcast_groups({:group_deleted, group_id, group.type == GroupType.hidden()})
  end

  defp announce_group_deleted(%Group{id: group_id} = group) do
    _ = invalidate_group_cache(group_id)
    broadcast_deleted(group)

    Gamend.Async.run(fn ->
      Gamend.Chat.cleanup_chat(ChatType.group(), group_id)
      Gamend.Hooks.internal_call(:after_group_deleted, [group])
    end)
  end

  @doc """
  Kick a member from the group. Takes the `kick` permission, and a rank above
  the member's.
  """
  @spec kick_member(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()}
          | {:error,
             :not_admin
             | :cannot_kick_self
             | :outranked
             | :last_admin
             | :not_member
             | {:hook_rejected, term()}
             | Ecto.Changeset.t()}
  def kick_member(admin_id, group_id, target_id)
      when is_binary(admin_id) and is_binary(group_id) and is_binary(target_id) do
    permission = GroupPermission.kick()

    cond do
      not can?(admin_id, group_id, permission) ->
        {:error, :not_admin}

      admin_id == target_id ->
        {:error, :cannot_kick_self}

      true ->
        with :ok <- check_can_act_on(admin_id, group_id, target_id, permission),
             :ok <- run_before_group_kick(admin_id, target_id, group_id),
             {:ok, deleted} <-
               change_member(admin_id, group_id, target_id, permission, &remove_member/2) do
          after_kick(deleted, admin_id, target_id, group_id)
        end
    end
  end

  defp run_before_group_kick(admin_id, target_id, group_id) do
    case Gamend.Hooks.internal_call(:before_group_kick, [admin_id, target_id, group_id]) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, {:hook_rejected, reason}}
    end
  end

  defp remove_member(_actor, %GroupMember{group_id: group_id, user_id: target_id} = member) do
    if would_orphan_group?(group_id, target_id),
      do: {:error, :last_admin},
      else: Repo.rescue_stale(:not_member, fn -> Repo.delete(member) end)
  end

  defp after_kick(deleted, admin_id, target_id, group_id) do
    _ = invalidate_group_cache(group_id)
    broadcast_group(group_id, {:member_kicked, group_id, target_id})

    # Notify the kicked user
    group = get_group(group_id)
    group_title = (group && group.title) || ""

    Gamend.Notifications.admin_create_notification(
      admin_id,
      target_id,
      %{
        "title" => "Removed from #{group_title}",
        "content" => "",
        "metadata" => %{
          "type" => "group_kicked",
          "group_id" => group_id,
          "group_title" => group_title
        }
      }
    )

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_group_kick, [admin_id, target_id, group_id])
    end)

    {:ok, deleted}
  end

  # The checks above read without a lock, so a fast refusal costs nothing.
  # The write happens here, under the group's lock, against rows read again:
  # an actor kicked or given another role since, a target who left or was
  # removed, and the last admin are decided as things are now, and two admins
  # demoting or kicking each other cannot both land and leave the group with
  # none. `change` gets the target's membership and answers the write.
  defp change_member(actor_id, group_id, target_id, permission, change) do
    Lock.serialize(:group, group_id, fn ->
      actor = get_membership(group_id, actor_id)
      member = get_membership(group_id, target_id)

      with :ok <- check_act_on(actor, member, permission),
           {:ok, result} <- change.(actor, member) do
        result
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Commands – roles
  # ---------------------------------------------------------------------------

  @doc """
  Give a member a role: `admin`, `member`, or one the host or a plugin
  declares (`roles/0`).

  Takes the `manage_roles` permission. An admin may give anyone else any role;
  anybody else only a member ranked below them, and only a role ranked below
  their own. Nobody changes their own, and the last admin stays one.
  """
  @spec set_member_role(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t(), String.t()) ::
          {:ok, GroupMember.t()}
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
  def set_member_role(actor_id, group_id, target_id, role)
      when is_binary(actor_id) and is_binary(group_id) and is_binary(target_id) and
             is_binary(role) do
    permission = GroupPermission.manage_roles()

    change = fn actor, member -> change_role(actor, member, role) end

    with true <- can?(actor_id, group_id, permission) || {:error, :not_admin},
         true <- actor_id != target_id || {:error, :cannot_change_own_role},
         true <- Roles.known?(role) || {:error, :unknown_role},
         :ok <- check_can_act_on(actor_id, group_id, target_id, permission),
         :ok <- check_assignable(get_membership(group_id, actor_id), role),
         :ok <- check_role_free(get_membership(group_id, target_id), role),
         :ok <- run_before_role_change(actor_id, target_id, group_id, role),
         {:ok, {updated, old_role}} <-
           change_member(actor_id, group_id, target_id, permission, change) do
      after_role_change(updated, old_role, actor_id)
    end
  end

  @doc """
  Give a member a role as the server's operator: no membership or rank is
  asked. The last admin stays one.
  """
  @spec admin_set_member_role(Ecto.UUID.t(), Ecto.UUID.t(), String.t()) ::
          {:ok, GroupMember.t()}
          | {:error,
             :not_member
             | :unknown_role
             | :already_has_role
             | :last_admin
             | {:hook_rejected, term()}
             | Ecto.Changeset.t()}
  def admin_set_member_role(group_id, target_id, role)
      when is_binary(group_id) and is_binary(target_id) and is_binary(role) do
    with true <- Roles.known?(role) || {:error, :unknown_role},
         :ok <- check_role_free(get_membership(group_id, target_id), role),
         :ok <- run_before_role_change(nil, target_id, group_id, role),
         {:ok, {updated, old_role}} <- admin_change_role(group_id, target_id, role) do
      after_role_change(updated, old_role, nil)
    end
  end

  defp admin_change_role(group_id, target_id, role) do
    Lock.serialize(:group, group_id, fn ->
      case write_role(get_membership(group_id, target_id), role) do
        {:ok, result} -> result
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Make a member an admin: `set_member_role/4` with `admin`, which only an
  admin may give.
  """
  @spec promote_member(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()} | {:error, atom() | {:hook_rejected, term()}}
  def promote_member(admin_id, group_id, target_id)
      when is_binary(admin_id) and is_binary(group_id) and is_binary(target_id) do
    case set_member_role(admin_id, group_id, target_id, GroupRole.admin()) do
      {:error, :already_has_role} -> {:error, :already_admin}
      {:error, :cannot_change_own_role} -> {:error, :cannot_promote_self}
      answer -> answer
    end
  end

  @doc """
  Make an admin, or a member with a declared role, a plain member:
  `set_member_role/4` with `member`.
  """
  @spec demote_member(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()} | {:error, atom() | {:hook_rejected, term()}}
  def demote_member(admin_id, group_id, target_id)
      when is_binary(admin_id) and is_binary(group_id) and is_binary(target_id) do
    case set_member_role(admin_id, group_id, target_id, GroupRole.member()) do
      {:error, :already_has_role} -> {:error, :already_member}
      {:error, :cannot_change_own_role} -> {:error, :cannot_demote_self}
      answer -> answer
    end
  end

  # race-safe: runs inside `change_member/5`'s lock, on rows read in it.
  defp change_role(actor, member, role) do
    with :ok <- check_assignable(actor, role), do: write_role(member, role)
  end

  # race-safe: called under the group's lock, with the row read in it.
  defp write_role(member, role) do
    with :ok <- check_role_free(member, role),
         false <- would_orphan_group?(member.group_id, member.user_id) && {:error, :last_admin},
         {:ok, updated} <- set_role(member, role) do
      {:ok, {updated, member.role}}
    end
  end

  defp check_assignable(nil, _role), do: {:error, :not_admin}

  defp check_assignable(%GroupMember{role: actor_role}, role) do
    if Enum.any?(Roles.assignable(actor_role), &(&1.name == role)),
      do: :ok,
      else: {:error, :outranked}
  end

  # On the stored name: a role nobody declares any more counts as `member`, and
  # making its holder one clears it.
  defp check_role_free(nil, _role), do: {:error, :not_member}
  defp check_role_free(%GroupMember{role: role}, role), do: {:error, :already_has_role}
  defp check_role_free(_member, _role), do: :ok

  defp set_role(member, role) do
    Repo.rescue_stale(:not_member, fn ->
      member |> Ecto.Changeset.change(%{role: role}) |> Repo.update()
    end)
  end

  defp run_before_role_change(actor_id, target_id, group_id, role) do
    case Gamend.Hooks.gate(:before_group_role_change, [actor_id, target_id, group_id, role]) do
      {:ok, _} -> :ok
      refused -> refused
    end
  end

  # `:member_promoted` and `:member_demoted` go with it for who becomes an
  # admin and who was one: what they have always said.
  defp broadcast_role_change(group_id, user_id, old_role, role) do
    broadcast_group(group_id, {:member_role_changed, group_id, user_id, role})

    cond do
      role == GroupRole.admin() ->
        broadcast_group(group_id, {:member_promoted, group_id, user_id})

      old_role == GroupRole.admin() ->
        broadcast_group(group_id, {:member_demoted, group_id, user_id})

      true ->
        :ok
    end
  end

  # The operator has no member to send it: the row is the member's own then, as
  # for a group the operator deletes.
  defp after_role_change(%GroupMember{role: role} = updated, old_role, actor_id) do
    %GroupMember{group_id: group_id, user_id: target_id} = updated
    _ = invalidate_group_cache(group_id)
    broadcast_role_change(group_id, target_id, old_role, role)

    group = get_group(group_id)
    group_title = (group && group.title) || ""
    label = Roles.get(role).label

    {type, title} =
      cond do
        role == GroupRole.admin() ->
          {NotificationType.group_promoted(), "Promoted to admin in #{group_title}"}

        role == GroupRole.member() ->
          {NotificationType.group_demoted(), "Demoted to member in #{group_title}"}

        true ->
          {NotificationType.group_role_changed(), "#{label} in #{group_title}"}
      end

    Gamend.Notifications.admin_create_notification(actor_id || target_id, target_id, %{
      "title" => title,
      "content" => "",
      "metadata" => %{
        "type" => type,
        "group_id" => group_id,
        "group_title" => group_title,
        "role" => role,
        "role_label" => label
      }
    })

    Gamend.Async.run(fn ->
      Gamend.Hooks.internal_call(:after_group_role_changed, [actor_id, target_id, group_id, role])
    end)

    {:ok, updated}
  end

  # ---------------------------------------------------------------------------
  # Group notifications
  # ---------------------------------------------------------------------------

  @doc """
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
  """
  @spec notify_group(Ecto.UUID.t(), Ecto.UUID.t(), String.t(), map()) ::
          {:ok, non_neg_integer()} | {:error, atom()}
  def notify_group(sender_id, group_id, content, metadata \\ %{})
      when is_binary(sender_id) and is_binary(group_id) and is_binary(content) do
    group = get_group(group_id)
    title = Map.get(metadata, "title") || Map.get(metadata, :title) || "Group Notification"
    # Remove the title key from metadata so it doesn't duplicate in the payload
    clean_metadata =
      metadata |> Map.delete("title") |> Map.delete(:title)

    cond do
      is_nil(group) ->
        {:error, :not_found}

      not member?(group_id, sender_id) ->
        {:error, :not_member}

      true ->
        member_ids =
          from(m in GroupMember,
            where: m.group_id == ^group_id and m.user_id != ^sender_id,
            select: m.user_id
          )
          |> Repo.all()

        notification_attrs = %{
          "title" => title,
          "content" => content,
          "metadata" =>
            Map.merge(clean_metadata, %{
              "group_id" => group_id,
              "group_title" => group.title
            })
        }

        sent =
          Enum.reduce(member_ids, 0, fn recipient_id, acc ->
            case upsert_group_notification(sender_id, recipient_id, notification_attrs) do
              {:ok, _} -> acc + 1
              _ -> acc
            end
          end)

        broadcast_group(group_id, {:group_notification, group_id, sender_id})
        {:ok, sent}
    end
  end

  defp upsert_group_notification(sender_id, recipient_id, attrs) do
    alias Gamend.Notifications.Notification

    content = Map.get(attrs, "content") || Map.get(attrs, :content, "")
    metadata = Map.get(attrs, "metadata") || Map.get(attrs, :metadata, %{})

    changeset =
      %Notification{}
      |> Notification.changeset(attrs)
      |> Ecto.Changeset.put_change(:sender_id, sender_id)
      |> Ecto.Changeset.put_change(:recipient_id, recipient_id)

    case Repo.insert(changeset,
           on_conflict: [
             set: [
               content: content,
               metadata: metadata,
               read: false,
               updated_at: DateTime.utc_now(:second)
             ]
           ],
           conflict_target: {:unsafe_fragment, "(sender_id, recipient_id, title)"}
         ) do
      {:ok, notification} ->
        Gamend.Notifications.invalidate_notifications_cache(recipient_id)

        Gamend.Broadcast.publish(
          "notifications:user:#{recipient_id}",
          {:notification_created, notification}
        )

        {:ok, notification}

      error ->
        error
    end
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp filter_hidden_false(q) do
    from g in q, where: g.type != ^GroupType.hidden()
  end

  defp apply_filters(q, filters) do
    q
    |> filter_by_title(filters)
    |> filter_by_type(filters)
    |> filter_by_min_members(filters)
    |> filter_by_max_members(filters)
  end

  defp filter_by_title(q, filters) do
    case Map.get(filters, :title) || Map.get(filters, "title") do
      nil ->
        q

      "" ->
        q

      term ->
        prefix = Repo.escape_like(String.downcase(String.trim(term))) <> "%"
        from g in q, where: fragment("lower(?) LIKE ? ESCAPE '\\'", g.title, ^prefix)
    end
  end

  defp filter_by_type(q, filters) do
    case Map.get(filters, :type) || Map.get(filters, "type") do
      nil ->
        q

      "" ->
        q

      t when t in [GroupType.public(), GroupType.private(), GroupType.hidden()] ->
        from g in q, where: g.type == ^t

      _ ->
        q
    end
  end

  defp filter_by_min_members(q, filters) do
    case Map.get(filters, :min_members) || Map.get(filters, "min_members") do
      nil ->
        q

      "" ->
        q

      v when is_binary(v) ->
        case to_int_or_nil(v) do
          nil -> q
          int -> from g in q, where: g.max_members >= ^int
        end

      v when is_integer(v) ->
        from g in q, where: g.max_members >= ^v

      _ ->
        q
    end
  end

  defp filter_by_max_members(q, filters) do
    case Map.get(filters, :max_members) || Map.get(filters, "max_members") do
      nil ->
        q

      "" ->
        q

      v when is_binary(v) ->
        case to_int_or_nil(v) do
          nil -> q
          int -> from g in q, where: g.max_members <= ^int
        end

      v when is_integer(v) ->
        from g in q, where: g.max_members <= ^v

      _ ->
        q
    end
  end

  defp filter_by_metadata_in_memory(results, filters) do
    case Map.get(filters, :metadata_key) || Map.get(filters, "metadata_key") do
      nil ->
        results

      key ->
        value = Map.get(filters, :metadata_value) || Map.get(filters, "metadata_value")

        Enum.filter(results, fn g ->
          case Map.get(g.metadata || %{}, key) do
            nil -> false
            _ when is_nil(value) -> true
            v -> String.contains?(to_string(v), to_string(value))
          end
        end)
    end
  end

  # Unlike the other contexts this one runs the query. The window itself comes
  # from `Gamend.Query`, which clamps to the *configured* `max_page_size` — the
  # hard-coded 1000 here ignored it.
  defp paginate(q, opts), do: q |> Gamend.Query.maybe_page(opts) |> Repo.all()

  defp apply_sort(q, opts) do
    case Keyword.get(opts, :sort_by) do
      SortKey.updated_at() -> from g in q, order_by: [desc: g.updated_at]
      SortKey.updated_at_asc() -> from g in q, order_by: [asc: g.updated_at]
      SortKey.inserted_at() -> from g in q, order_by: [desc: g.inserted_at]
      SortKey.inserted_at_asc() -> from g in q, order_by: [asc: g.inserted_at]
      SortKey.title() -> from g in q, order_by: [asc: g.title]
      SortKey.title_desc() -> from g in q, order_by: [desc: g.title]
      SortKey.max_members() -> from g in q, order_by: [desc: g.max_members]
      SortKey.max_members_asc() -> from g in q, order_by: [asc: g.max_members]
      _ -> from g in q, order_by: [desc: g.inserted_at]
    end
  end

  # With the host's `max_members` every group holds that many, whatever it
  # was asked.
  defp put_fixed_max(attrs) do
    case fixed_max_members() do
      nil -> attrs
      max -> attrs |> Map.drop(["max_members", :max_members]) |> put_param(:max_members, max)
    end
  end

  defp drop_fixed_max(attrs) do
    if fixed_max_members(), do: Map.drop(attrs, ["max_members", :max_members]), else: attrs
  end

  # A new group given no icon gets one of the site's at random.
  defp put_random_icon(attrs) do
    case param(attrs, :icon_url) do
      blank when blank in [nil, ""] ->
        attrs |> Map.drop(["icon_url", :icon_url]) |> put_param(:icon_url, random_icon_url())

      _given ->
        attrs
    end
  end

  defp random_icon_url, do: Gamend.Icons.random_path()

  defp drop_foreign_icon(attrs) do
    if Gamend.Icons.name(param(attrs, :icon_url)),
      do: attrs,
      else: Map.drop(attrs, ["icon_url", :icon_url])
  end

  # A new group asked no slug gets its title's nearest free one; one asked a
  # slug that is taken is told so by the changeset.
  defp put_free_slug(attrs, user_id) do
    case param(attrs, :slug) do
      blank when blank in [nil, ""] ->
        attrs
        |> Map.drop(["slug", :slug])
        |> put_param(:slug, free_slug(user_id, param(attrs, :title)))

      _slug ->
        attrs
    end
  end

  defp param(attrs, key), do: Map.get(attrs, Atom.to_string(key)) || Map.get(attrs, key)

  # Keyed as the rest of `attrs`, which `cast` wants all strings or all atoms.
  defp put_param(attrs, key, value) do
    if Enum.any?(Map.keys(attrs), &is_atom/1),
      do: Map.put(attrs, key, value),
      else: Map.put(attrs, Atom.to_string(key), value)
  end

  defp normalize_params(attrs) when is_map(attrs) do
    keys = Map.keys(attrs)
    has_string = Enum.any?(keys, &is_binary/1)
    has_atom = Enum.any?(keys, &is_atom/1)

    if has_string and has_atom do
      Map.new(attrs, fn {k, v} ->
        if is_atom(k), do: {Atom.to_string(k), v}, else: {k, v}
      end)
    else
      attrs
    end
  end

  # ---------------------------------------------------------------------------
  # Join requests — implemented in Gamend.Groups.JoinRequests
  # ---------------------------------------------------------------------------

  @doc "Request to join a private group. Creates a pending join request."
  @spec request_join(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupJoinRequest.t()} | {:error, atom() | Ecto.Changeset.t()}
  defdelegate request_join(user_id, group_id), to: JoinRequests

  @doc "List pending join requests for a group (admin only)."
  @spec list_join_requests(Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, [GroupJoinRequest.t()]} | {:error, atom()}
  defdelegate list_join_requests(admin_id, group_id, opts \\ []), to: JoinRequests

  @doc "Count pending join requests for a group."
  @spec count_join_requests(Ecto.UUID.t()) :: non_neg_integer()
  defdelegate count_join_requests(group_id), to: JoinRequests

  @doc "Approve a pending join request. Admin only."
  @spec approve_join_request(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  defdelegate approve_join_request(admin_id, request_id), to: JoinRequests

  @doc "Reject a pending join request. Admin only."
  @spec reject_join_request(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupJoinRequest.t()} | {:error, atom()}
  defdelegate reject_join_request(admin_id, request_id), to: JoinRequests

  @doc "Cancel (delete) a pending join request. Only the requesting user can cancel."
  @spec cancel_join_request(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupJoinRequest.t()} | {:error, atom()}
  defdelegate cancel_join_request(user_id, request_id), to: JoinRequests

  @doc "List pending join requests sent by a user."
  @spec list_user_pending_requests(Ecto.UUID.t(), keyword()) :: [GroupJoinRequest.t()]
  defdelegate list_user_pending_requests(user_id, opts \\ []), to: JoinRequests

  @doc "Count the pending join requests a user has sent."
  @spec count_user_pending_requests(Ecto.UUID.t()) :: non_neg_integer()
  defdelegate count_user_pending_requests(user_id), to: JoinRequests

  # ---------------------------------------------------------------------------
  # Invites — implemented in Gamend.Groups.Invites
  # ---------------------------------------------------------------------------

  @doc "Invite a user to a group (see `Gamend.Groups.Invites.invite_to_group/3`)."
  @spec invite_to_group(Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, Gamend.Groups.GroupInvite.t()}
          | {:ok, :request_approved}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  defdelegate invite_to_group(admin_id, group_id, target_user_id), to: Invites

  @doc "Accept a pending group invite by invite id (recipient only)."
  @spec accept_invite(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupMember.t()}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  defdelegate accept_invite(user_id, invite_id), to: Invites

  @doc "Decline a pending group invite by invite id (recipient only)."
  @spec decline_invite(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
  defdelegate decline_invite(user_id, invite_id), to: Invites

  @doc "Cancel a pending group invitation: one the user sent, or any of a group they admin."
  @spec cancel_invite(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
  defdelegate cancel_invite(user_id, invite_id), to: Invites

  @doc "List pending group invitations for a user."
  @spec list_invitations(Ecto.UUID.t(), keyword()) :: [map()]
  defdelegate list_invitations(user_id, opts \\ []), to: Invites

  @doc "List group invitations sent by a user."
  @spec list_sent_invitations(Ecto.UUID.t(), keyword()) :: [map()]
  defdelegate list_sent_invitations(user_id, opts \\ []), to: Invites

  @doc "Count pending invitations for a user."
  @spec count_invitations(Ecto.UUID.t()) :: non_neg_integer()
  defdelegate count_invitations(user_id), to: Invites

  @doc "Count group invitations sent by a user."
  @spec count_sent_invitations(Ecto.UUID.t()) :: non_neg_integer()
  defdelegate count_sent_invitations(user_id), to: Invites

  @doc "A group's pending invitations, whoever sent them. Admins only."
  @spec list_group_invites(Ecto.UUID.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, [map()]} | {:error, :not_admin}
  defdelegate list_group_invites(admin_id, group_id, opts \\ []), to: Invites

  @doc "Count a group's pending invitations."
  @spec count_group_invites(Ecto.UUID.t()) :: non_neg_integer()
  defdelegate count_group_invites(group_id), to: Invites

  # ---------------------------------------------------------------------------
  # Invite links (delegated to Gamend.Groups.InviteLinks)
  # ---------------------------------------------------------------------------

  @doc "Whether groups may have invite links (`link_days` above 0)."
  @spec invite_links?() :: boolean()
  defdelegate invite_links?, to: InviteLinks, as: :links?

  @doc "How many days a new invite link lasts (`link_days`)."
  @spec invite_link_days() :: non_neg_integer()
  defdelegate invite_link_days, to: InviteLinks, as: :link_days

  @doc "A group's working invite link, or nil (see `Gamend.Groups.InviteLinks`)."
  @spec get_invite_link(Ecto.UUID.t()) :: GroupInviteLink.t() | nil
  defdelegate get_invite_link(group_id), to: InviteLinks

  @doc "The working invite link a token opens, its group preloaded, or nil."
  @spec get_invite_link_by_token(String.t()) :: GroupInviteLink.t() | nil
  defdelegate get_invite_link_by_token(token), to: InviteLinks

  @doc "Make a group's invite link, replacing its old one. Admins only."
  @spec create_invite_link(Ecto.UUID.t(), Ecto.UUID.t()) ::
          {:ok, GroupInviteLink.t()} | {:error, term()}
  defdelegate create_invite_link(admin_id, group_id), to: InviteLinks

  @doc "Turn a group's invite link off. Admins only."
  @spec delete_invite_link(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok | {:error, atom()}
  defdelegate delete_invite_link(admin_id, group_id), to: InviteLinks

  @doc "Join the group an invite link opens, as a member."
  @spec join_by_invite_link(Ecto.UUID.t(), String.t()) ::
          {:ok, GroupMember.t()}
          | {:error, atom() | {:hook_rejected, term()} | Ecto.Changeset.t()}
  defdelegate join_by_invite_link(user_id, token), to: InviteLinks

  # `String.to_integer/1` raises on anything non-numeric, and these values come
  # straight from query strings and request bodies — so `?min_users=abc` was a
  # 500 rather than a validation error. Returns nil for unparseable input, which
  # every caller reads as "no filter" / "not supplied".
  defp to_int_or_nil(value) when is_integer(value), do: value

  defp to_int_or_nil(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp to_int_or_nil(_value), do: nil
end
