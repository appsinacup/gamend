defmodule GamendWeb.Api.V1.GroupController do
  use GamendWeb, :controller
  use OpenApiSpex.ControllerSpecs

  import GamendWeb.Helpers.ParamParser

  alias Gamend.Accounts.Scope
  alias Gamend.Accounts.User
  alias Gamend.Groups
  alias GamendWeb.Schemas

  alias GamendWeb.Schemas.{
    FreeForm,
    GroupInviteLinkPreviewResponse,
    GroupInviteLinkResponse,
    GroupInviteOutcomeResponse,
    GroupInvitePage,
    GroupJoinRequestPage,
    GroupJoinRequestResponse,
    GroupMemberPage,
    GroupMemberResponse,
    GroupPage,
    GroupResponse,
    GroupRolePage,
    OkResponse,
    UploadTicketResponse
  }

  alias GamendWeb.GroupLinks
  alias GamendWeb.Serializers
  alias GamendWeb.Uploads
  alias OpenApiSpex.Schema

  require Gamend.Groups.GroupPermission, as: GroupPermission
  require Gamend.Groups.GroupType, as: GroupType
  require GamendWeb.UploadName, as: UploadName
  require GamendWeb.UrlParam, as: UrlParam
  require Gamend.Groups.JoinOutcome, as: JoinOutcome

  tags(["Groups"])

  # ---------------------------------------------------------------------------
  # Operations
  # ---------------------------------------------------------------------------

  operation(:index,
    operation_id: "list_groups",
    summary: "List groups",
    description:
      "Return all non-hidden groups. Supports filtering by title, type, max_members, and metadata.",
    parameters: [
      title: [
        in: :query,
        schema: %Schema{type: :string},
        description: "Search by title (prefix)"
      ],
      type: [
        in: :query,
        schema: %Schema{type: :string, enum: [GroupType.public(), GroupType.private()]},
        description: "Filter by group type"
      ],
      min_members: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Minimum max_members to include"
      ],
      max_members: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Maximum max_members to include"
      ],
      metadata_key: [
        in: :query,
        schema: %Schema{type: :string},
        description: "Metadata key to filter by"
      ],
      metadata_value: [
        in: :query,
        schema: %Schema{type: :string},
        description: "Metadata value to match (with metadata_key)"
      ],
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number"],
      page_size: [in: :query, schema: %Schema{type: :integer}, description: "Page size"]
    ],
    responses: [
      ok: {"List of groups", "application/json", GroupPage}
    ]
  )

  operation(:show,
    operation_id: "get_group",
    security: [%{}, %{"authorization" => []}],
    summary: "Get group details",
    description: "Get a single group by ID including member count.",
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Group details", "application/json", GroupResponse},
      not_found: Schemas.error("Group not found")
    ]
  )

  operation(:show_by_slug,
    operation_id: "get_group_by_slug",
    security: [%{}, %{"authorization" => []}],
    summary: "Get a group by its slug",
    description:
      "The group a link names, `<owner's username>/<slug>`. Answers as `GET /groups/:id` " <>
        "does: a hidden group is not found for anyone outside it.",
    parameters: [
      owner: [
        in: :path,
        schema: %Schema{type: :string},
        description: "The username of the group's creator",
        required: true
      ],
      slug: [
        in: :path,
        schema: %Schema{type: :string},
        description: "The group's slug, unique among its creator's groups",
        required: true
      ]
    ],
    responses: [
      ok: {"Group details", "application/json", GroupResponse},
      not_found: Schemas.error("Group not found")
    ]
  )

  operation(:create,
    operation_id: "create_group",
    summary: "Create a group",
    description:
      "Create a new group. The authenticated user becomes an admin member automatically.",
    security: [%{"authorization" => []}],
    request_body: {
      "Group creation parameters",
      "application/json",
      %Schema{
        type: :object,
        required: [:title],
        properties: %{
          title: %Schema{
            type: :string,
            description: "Display title; two groups may share one"
          },
          slug: %Schema{
            type: :string,
            description:
              "Its name in a URL, unique among the creator's groups; made from the title when omitted"
          },
          description: %Schema{type: :string, description: "Optional description"},
          icon_url: %Schema{
            type: :string,
            description:
              "Optional icon URL; one of the server's own icons is `/icons/<name>.svg` (a heroicon name). Omitted, one of them at random"
          },
          type: %Schema{
            type: :string,
            enum: GroupType.all(),
            default: GroupType.public()
          },
          max_members: %Schema{
            type: :integer,
            description: "Max members (default: 100; ignored when the host fixes it)"
          },
          metadata: FreeForm.metadata(description: "Server metadata"),
          slowdown: %Schema{
            type: :integer,
            description: "Chat slowdown in seconds (0 = disabled, max 3600)"
          }
        },
        example: %{title: "My Guild", type: GroupType.public(), max_members: 50}
      }
    },
    responses: [
      created: {"Group created", "application/json", GroupResponse},
      forbidden:
        Schemas.error(
          "At the cap on groups created (too_many_groups_created), or a hook refused (rejected)"
        ),
      conflict: Schemas.error("Slug already taken among the creator's groups"),
      unprocessable_entity: Schemas.error("Validation failed (validation_failed)"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:update,
    operation_id: "update_group",
    summary: "Update a group",
    description:
      "Update group settings. Takes the `edit` permission. Cannot reduce max_members below current member count.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Group update parameters",
      "application/json",
      %Schema{
        type: :object,
        properties: %{
          title: %Schema{type: :string},
          slug: %Schema{
            type: :string,
            description: "Its name in a URL, unique among the creator's groups"
          },
          description: %Schema{type: :string},
          icon_url: %Schema{
            type: :string,
            description:
              "One of the server's own icons, `/icons/<name>.svg` (a heroicon name); anything else is ignored. An image is uploaded through `/groups/{id}/icon`"
          },
          type: %Schema{
            type: :string,
            enum: GroupType.all()
          },
          max_members: %Schema{
            type: :integer,
            description: "Ignored when the host fixes every group's"
          },
          metadata: FreeForm.metadata(),
          slowdown: %Schema{
            type: :integer,
            description: "Chat slowdown in seconds (0 = disabled, max 3600)"
          }
        }
      }
    },
    responses: [
      ok: {"Group updated", "application/json", GroupResponse},
      forbidden: Schemas.error("No `edit` permission (not_admin), or a hook refused (rejected)"),
      not_found: Schemas.error("Group not found"),
      conflict: Schemas.error("Slug already taken among the creator's groups"),
      unprocessable_entity:
        Schemas.error(
          "Validation error, or max_members below the members there are (max_members_too_low)"
        ),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:delete,
    operation_id: "delete_group",
    summary: "Delete a group",
    description:
      "Delete a group with everyone in it. Takes the `delete` permission. Each other member " <>
        "gets a `group_deleted` notification, and the groups channel a `group_deleted` event.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Group deleted", "application/json", OkResponse},
      forbidden: Schemas.error("No `delete` permission (not_admin), or a hook refused"),
      not_found: Schemas.error("Group not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:join,
    operation_id: "join_group",
    summary: "Join a group",
    description:
      "Join a group. For public groups the user is added immediately. " <>
        "For private groups a join request is created (it waits for an answer). " <>
        "Hidden groups require an invite and cannot be joined directly.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Joined successfully (public group)", "application/json", GroupMemberResponse},
      created:
        {"Join request created (private group)", "application/json", GroupJoinRequestResponse},
      forbidden:
        Schemas.error(
          "Cannot join: full, at the cap on groups (too_many_groups), hidden (not_joinable), " <>
            "or a hook refused (rejected)"
        ),
      conflict: Schemas.error("Already a member of the private group (already_member)"),
      not_found: Schemas.error("Group not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:leave,
    operation_id: "leave_group",
    summary: "Leave a group",
    description: "Leave a group you are a member of.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Left successfully", "application/json", OkResponse},
      not_found: Schemas.error("Not a member (not_member), or no such group"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:kick,
    operation_id: "kick_group_member",
    summary: "Kick a member",
    description:
      "Remove a member from the group. Takes the `kick` permission and a rank above theirs.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Kick parameters",
      "application/json",
      %Schema{
        type: :object,
        required: [:target_user_id],
        properties: %{
          target_user_id: %Schema{type: :string, format: :uuid, description: "User ID to kick"}
        },
        example: %{target_user_id: "0198c0de-0002-7000-8000-000000000002"}
      }
    },
    responses: [
      ok: {"User kicked", "application/json", OkResponse},
      forbidden:
        Schemas.error(
          "No `kick` permission (not_admin), cannot kick (cannot_kick_self, outranked, last_admin), or a hook refused (rejected)"
        ),
      not_found: Schemas.error("The target is not a member (not_member)"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:members,
    operation_id: "list_group_members",
    security: [%{}, %{"authorization" => []}],
    summary: "List group members",
    description:
      "Get paginated members of a group with their roles. Presence is blank for a caller who is not in the group, and `profile_url` empty without a token.",
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ],
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"Members list", "application/json", GroupMemberPage},
      not_found: Schemas.error("Group not found")
    ]
  )

  operation(:promote,
    operation_id: "promote_group_member",
    summary: "Promote member to admin",
    description:
      "Make a member an admin, which only an admin may. For another role see `POST /groups/{id}/role`.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Promote parameters",
      "application/json",
      %Schema{
        type: :object,
        required: [:target_user_id],
        properties: %{
          target_user_id: %Schema{type: :string, format: :uuid, description: "User ID to promote"}
        }
      }
    },
    responses: [
      ok: {"Member promoted", "application/json", GroupMemberResponse},
      forbidden:
        Schemas.error("Not an admin (not_admin, outranked), or a hook refused (rejected)"),
      conflict: Schemas.error("Already an admin"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:demote,
    operation_id: "demote_group_member",
    summary: "Demote admin to member",
    description:
      "Make an admin, or anyone with a role, a plain member. Takes the `manage_roles` permission and a rank above theirs.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Demote parameters",
      "application/json",
      %Schema{
        type: :object,
        required: [:target_user_id],
        properties: %{
          target_user_id: %Schema{type: :string, format: :uuid, description: "User ID to demote"}
        }
      }
    },
    responses: [
      ok: {"Member demoted", "application/json", GroupMemberResponse},
      forbidden: Schemas.error("No `manage_roles` permission (not_admin)"),
      conflict: Schemas.error("Already a plain member"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:set_role,
    operation_id: "set_group_member_role",
    summary: "Give a member a role",
    description:
      "Gives a member `admin`, `member` or a role this server declares (`GET /groups/roles`). Takes the " <>
        "`manage_roles` permission. An admin may give anyone else any role; anybody else only a member " <>
        "ranked below them, and only a role ranked below their own.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Role parameters",
      "application/json",
      %Schema{
        type: :object,
        required: [:target_user_id, :role],
        properties: %{
          target_user_id: %Schema{type: :string, format: :uuid, description: "The member"},
          role: %Schema{type: :string, description: "A `role` of `GET /groups/roles`"}
        }
      }
    },
    responses: [
      ok: {"The member with their role", "application/json", GroupMemberResponse},
      forbidden:
        Schemas.error(
          "No `manage_roles` permission (not_admin), the member or the role ranks too high (outranked), " <>
            "the caller's own role (cannot_change_own_role), the last admin (last_admin), or a hook refused (rejected)"
        ),
      not_found: Schemas.error("No such group, or not a member of it"),
      conflict: Schemas.error("They have that role (already_has_role)"),
      unprocessable_entity:
        Schemas.error("No such role (unknown_role), or a field missing (validation_failed)"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:roles,
    operation_id: "list_group_roles",
    summary: "List the roles groups have",
    description:
      "The roles a group's members can have on this server, highest first: `admin`, the ones the game " <>
        "declares, `member`. The same for every group.",
    security: [%{"authorization" => []}],
    parameters: [
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"Roles", "application/json", GroupRolePage},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:join_requests,
    operation_id: "list_join_requests",
    summary: "List pending join requests",
    description:
      "List pending join requests for a group. Takes the `approve_requests` permission.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ],
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number"],
      page_size: [in: :query, schema: %Schema{type: :integer}, description: "Page size"]
    ],
    responses: [
      ok: {"Join requests", "application/json", GroupJoinRequestPage},
      forbidden: Schemas.error("No `approve_requests` permission (not_admin)"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:approve_request,
    operation_id: "approve_join_request",
    summary: "Approve a join request",
    description: "Approve a pending join request. The user becomes a member.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ],
      request_id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Join request ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Request approved", "application/json", GroupMemberResponse},
      forbidden:
        Schemas.error(
          "No `approve_requests` permission (not_admin), group full, the player at their cap on groups (too_many_groups), " <>
            "the request answered first (not_pending), or a hook refused (rejected)"
        ),
      not_found: Schemas.error("Request not found"),
      conflict: Schemas.error("Already a member"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:reject_request,
    operation_id: "reject_join_request",
    summary: "Reject a join request",
    description: "Reject a pending join request.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ],
      request_id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Join request ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Request rejected", "application/json", GroupJoinRequestResponse},
      forbidden:
        Schemas.error(
          "No `approve_requests` permission (not_admin), or the request answered first (not_pending)"
        ),
      not_found: Schemas.error("Request not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:cancel_request,
    operation_id: "cancel_join_request",
    summary: "Cancel your own pending join request",
    description: "Cancel a join request that the current user previously sent.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ],
      request_id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Join request ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Request cancelled", "application/json", GroupJoinRequestResponse},
      forbidden: Schemas.error("Not owner or not pending"),
      not_found: Schemas.error("Request not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:invite,
    operation_id: "invite_to_group",
    summary: "Invite a user to a group",
    description:
      "Send an invitation to a user for a group. Creates a GroupInvite record " <>
        "and sends an informational notification. The invite is independent of notifications. " <>
        "If the target user already has a pending join request for this group, " <>
        "the request is automatically approved instead of creating an invite " <>
        "(status: \"request_approved\").",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Invite parameters",
      "application/json",
      %Schema{
        type: :object,
        required: [:target_user_id],
        properties: %{
          target_user_id: %Schema{type: :string, format: :uuid, description: "User ID to invite"}
        }
      }
    },
    responses: [
      ok:
        {"`invited` when an invite was created, `request_approved` when a pending join request was approved instead",
         "application/json", GroupInviteOutcomeResponse},
      forbidden:
        Schemas.error(
          "No `invite` permission (not_admin), blocked, not connected (not_connected), the target at their cap on " <>
            "pending invites (too_many_pending_invites), or, approving the target's pending " <>
            "request instead, a join refusal (full, too_many_groups, rejected)"
        ),
      conflict: Schemas.error("Target is already a member"),
      not_found: Schemas.error("Group not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:accept_invite,
    operation_id: "accept_group_invite",
    summary: "Accept a group invitation",
    description:
      "Accept a pending group invitation by invite ID. The authenticated user must be the recipient of the invite.",
    security: [%{"authorization" => []}],
    parameters: [
      invite_id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Invite ID (from the invitations list)",
        required: true
      ]
    ],
    responses: [
      ok: {"Joined successfully", "application/json", GroupMemberResponse},
      forbidden:
        Schemas.error(
          "Cannot join: full, at the cap on groups (too_many_groups), or a hook refused (rejected)"
        ),
      conflict: Schemas.error("Already a member"),
      not_found: Schemas.error("Invite not found, or no longer pending"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:decline_invite,
    operation_id: "decline_group_invite",
    summary: "Decline a group invitation",
    description:
      "Decline a pending group invitation by invite ID. Only the recipient can decline. The invite is marked as declined (not deleted).",
    security: [%{"authorization" => []}],
    parameters: [
      invite_id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Invite ID (from the invitations list)",
        required: true
      ]
    ],
    responses: [
      ok: {"Invite declined", "application/json", OkResponse},
      not_found: Schemas.error("Invite not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:invitations,
    operation_id: "list_group_invitations",
    summary: "List my group invitations",
    description:
      "List pending group invitations (GroupInvite records) for the authenticated user, with pagination.",
    security: [%{"authorization" => []}],
    parameters: [
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"Invitations list", "application/json", GroupInvitePage},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:my_groups,
    operation_id: "list_my_groups",
    summary: "List groups I belong to",
    description: "List groups the authenticated user is a member of, with pagination.",
    security: [%{"authorization" => []}],
    parameters: [
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"My groups", "application/json", GroupPage},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:my_join_requests,
    operation_id: "list_my_join_requests",
    summary: "List my pending join requests",
    description:
      "The caller's own requests to join private groups not answered yet, " <>
        "newest first. `group_id` and `id` are what cancelling one takes.",
    security: [%{"authorization" => []}],
    parameters: [
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"My pending join requests", "application/json", GroupJoinRequestPage},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:sent_invitations,
    operation_id: "list_sent_invitations",
    summary: "List group invitations I have sent",
    description:
      "List group invitations (GroupInvite records) sent by the authenticated user, with pagination.",
    security: [%{"authorization" => []}],
    parameters: [
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"Sent invitations list", "application/json", GroupInvitePage},
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:cancel_invite,
    operation_id: "cancel_group_invite",
    summary: "Cancel a pending group invitation",
    description:
      "Cancel (delete) a pending group invitation the authenticated user sent, or any pending " <>
        "invitation of a group they may invite to (`GET /api/v1/groups/{id}/invites`).",
    security: [%{"authorization" => []}],
    parameters: [
      invite_id: [
        in: :path,
        type: :string,
        description: "ID of the GroupInvite to cancel",
        required: true
      ]
    ],
    responses: [
      ok: {"Invitation cancelled", "application/json", OkResponse},
      forbidden: Schemas.error("Neither its sender nor allowed to invite to its group"),
      not_found: Schemas.error("Invitation not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:invite_link,
    operation_id: "get_group_invite_link",
    summary: "Get a group's invite link",
    description:
      "The group's working invite link: anyone signed in who opens its `url`, or joins with its " <>
        "`token` (`POST /api/v1/groups/invite_links/{token}/join`), becomes a member. " <>
        "404 when the group has none, or it expired or was replaced.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"The link", "application/json", GroupInviteLinkResponse},
      forbidden: Schemas.error("No `invite` permission (not_admin)"),
      not_found: Schemas.error("Group not found, or no working link"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:create_invite_link,
    operation_id: "create_group_invite_link",
    summary: "Make a group's invite link",
    description:
      "Make a new invite link for the group, lasting `GAMEND_GROUPS_LINK_DAYS` days; the old one " <>
        "stops working at once. 403 `links_off` when the server has invite links off.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"The new link", "application/json", GroupInviteLinkResponse},
      forbidden: Schemas.error("No `invite` permission (not_admin), or invite links off"),
      not_found: Schemas.error("Group not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:delete_invite_link,
    operation_id: "delete_group_invite_link",
    summary: "Turn a group's invite link off",
    description: "Turn the group's invite link off: it opens nothing from now on.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    responses: [
      ok: {"Link turned off", "application/json", OkResponse},
      forbidden: Schemas.error("No `invite` permission (not_admin), or invite links off"),
      not_found: Schemas.error("Group not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:group_invites,
    operation_id: "list_group_invites",
    summary: "List a group's pending invitations",
    description:
      "The group's pending invitations, whoever sent them, newest first. Takes the `invite` permission, which cancels any " <>
        "of them (`DELETE /api/v1/groups/sent_invitations/{invite_id}`).",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ],
      page: [in: :query, schema: %Schema{type: :integer}, description: "Page number (default: 1)"],
      page_size: [
        in: :query,
        schema: %Schema{type: :integer},
        description: "Items per page (default: 25)"
      ]
    ],
    responses: [
      ok: {"Pending invitations", "application/json", GroupInvitePage},
      forbidden: Schemas.error("No `invite` permission (not_admin)"),
      not_found: Schemas.error("Group not found"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:invite_link_preview,
    operation_id: "preview_group_invite_link",
    summary: "See the group an invite link opens",
    description:
      "The group an invite link opens, who made the link, and whether the caller is already in it: " <>
        "what to show before joining. 404 for a token that opens nothing (unknown, expired, replaced " <>
        "or turned off), which never says which group it was for.",
    security: [%{"authorization" => []}],
    parameters: [
      token: [
        in: :path,
        schema: %Schema{type: :string},
        description: "The invite link's token",
        required: true
      ]
    ],
    responses: [
      ok: {"The link's group", "application/json", GroupInviteLinkPreviewResponse},
      not_found: Schemas.error("No working link with this token"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  operation(:join_by_invite_link,
    operation_id: "join_group_by_invite_link",
    summary: "Join a group through its invite link",
    description:
      "Join the group an invite link opens, as a member, whatever its type. Whoever made the " <>
        "link is told.",
    security: [%{"authorization" => []}],
    parameters: [
      token: [
        in: :path,
        schema: %Schema{type: :string},
        description: "The invite link's token",
        required: true
      ]
    ],
    responses: [
      ok: {"Joined", "application/json", GroupMemberResponse},
      conflict: Schemas.error("Already a member"),
      forbidden:
        Schemas.error(
          "Cannot join: full, at the cap on groups (too_many_groups), blocked, " <>
            "or a hook refused (rejected)"
        ),
      not_found: Schemas.error("No working link with this token"),
      unauthorized: Schemas.error("Not authenticated")
    ]
  )

  # ---------------------------------------------------------------------------
  # Actions
  # ---------------------------------------------------------------------------

  def index(conn, params) do
    filters =
      %{}
      |> maybe_put_string_filter(:title, param_value(params, UrlParam.title(), :title))
      |> maybe_put_string_filter(:type, param_value(params, UrlParam.type(), :type))
      |> maybe_put_int_filter(
        :min_members,
        param_value(params, UrlParam.min_members(), :min_members)
      )
      |> maybe_put_int_filter(
        :max_members,
        param_value(params, UrlParam.max_members(), :max_members)
      )
      |> maybe_put_string_filter(
        :metadata_key,
        param_value(params, UrlParam.metadata_key(), :metadata_key)
      )
      |> maybe_put_string_filter(
        :metadata_value,
        param_value(params, UrlParam.metadata_value(), :metadata_value)
      )

    {page, page_size} = GamendWeb.Pagination.params(params)
    sort_by = Map.get(params, "sort_by")

    groups =
      Groups.list_groups(filters,
        page: page,
        page_size: page_size,
        sort_by: sort_by
      )

    member_counts = Groups.batch_member_counts(Enum.map(groups, & &1.id))
    serialized = Enum.map(groups, &serialize_group(&1, member_counts: member_counts))
    total_count = Groups.count_list_groups(filters)

    reply_page(conn, serialized, page, page_size, total_count)
  end

  def show(conn, %{"id" => id}) do
    case parse_id(id) do
      nil ->
        reply_error(conn, :not_found, "not_found")

      group_id ->
        reply_visible_group(conn, Groups.get_group(group_id))
    end
  end

  def show_by_slug(conn, %{"owner" => owner, "slug" => slug}),
    do: reply_visible_group(conn, Groups.get_group_by_full_slug("#{owner}/#{slug}"))

  defp reply_visible_group(conn, group) do
    case visible_group(conn, group) do
      nil ->
        reply_error(conn, :not_found, "not_found")

      group ->
        reply_data(conn, serialize_group_for(group, Scope.user(conn.assigns[:current_scope])))
    end
  end

  # A group the caller is allowed to know exists.
  #
  # `list_groups/2` has always excluded hidden groups, but fetching one by id
  # did not check the type at all — so anyone holding an id (they appear in
  # invite notifications and as a chat's `chat_ref_id`) could read a hidden
  # group and its full roster without a token. Hidden groups are invite-only by
  # definition, so non-members get the same 404 as a group that does not exist.
  defp visible_group(conn, %{type: GroupType.hidden()} = group) do
    case Scope.user(conn.assigns[:current_scope]) do
      %User{id: user_id} -> if Groups.member?(group.id, user_id), do: group
      _ -> nil
    end
  end

  defp visible_group(_conn, group), do: group

  def create(conn, params) do
    with_auth(conn, fn user ->
      case Groups.create_group(user.id, params) do
        {:ok, group} -> reply_data(conn, :created, serialize_group_for(group, user))
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  def update(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      case parse_id(id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        group_id ->
          case Groups.update_group(user.id, group_id, params) do
            {:ok, group} -> reply_data(conn, serialize_group_for(group, user))
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def delete(conn, %{"id" => id}) do
    with_auth(conn, fn user ->
      case parse_id(id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        group_id ->
          case Groups.delete_group(user.id, group_id) do
            {:ok, _} -> reply_ok(conn)
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  operation(:icon_upload_url,
    operation_id: "create_group_icon_upload_url",
    summary: "Request a group icon upload ticket",
    description:
      "Returns a presigned ticket for uploading the group's icon to storage. " <>
        "Upload the file to `upload_url`, then confirm with `POST /groups/{id}/icon` " <>
        "using the returned `key`.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Upload intent",
      "application/json",
      %Schema{
        type: :object,
        properties: %{content_type: %Schema{type: :string, example: "image/png"}},
        required: [:content_type]
      }
    },
    responses: [
      ok: {"Upload ticket", "application/json", UploadTicketResponse},
      unsupported_media_type:
        Schemas.error("Not an image type the server takes (unsupported_content_type)"),
      forbidden: Schemas.error("No `edit` permission (not_admin)"),
      unauthorized: Schemas.error("Not authenticated"),
      not_found: Schemas.error("Group not found")
    ]
  )

  def icon_upload_url(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      with_group_editor(conn, user, id, fn group_id ->
        Uploads.ticket(
          conn,
          "icons/groups",
          group_id,
          UploadName.icon(),
          Uploads.content_type(params)
        )
      end)
    end)
  end

  operation(:set_icon,
    operation_id: "set_group_icon",
    summary: "Confirm an uploaded group icon",
    description: "Records a previously uploaded object (`key`) as the group's icon.",
    security: [%{"authorization" => []}],
    parameters: [
      id: [
        in: :path,
        schema: %Schema{type: :string, format: :uuid},
        description: "Group ID",
        required: true
      ]
    ],
    request_body: {
      "Uploaded object key",
      "application/json",
      %Schema{type: :object, properties: %{key: %Schema{type: :string}}, required: [:key]}
    },
    responses:
      [
        ok: {"Group with the new icon", "application/json", GroupResponse},
        forbidden:
          Schemas.error(
            "No `edit` permission (not_admin), the key is not this group's (key_not_owned), or a hook refused (rejected)"
          ),
        unprocessable_entity: Schemas.error("Validation failed (validation_failed)"),
        unauthorized: Schemas.error("Not authenticated"),
        not_found: Schemas.error("Group not found")
      ] ++ Uploads.confirm_errors()
  )

  def set_icon(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      with_group_editor(conn, user, id, fn group_id ->
        Uploads.confirm(conn, "icons/groups", group_id, params["key"], fn url ->
          save_icon(conn, user, group_id, url)
        end)
      end)
    end)
  end

  defp save_icon(conn, user, group_id, url) do
    case Groups.set_icon_url(user.id, group_id, url) do
      {:ok, group} ->
        reply_data(conn, serialize_group_for(group, user))

      # `:not_found` and `:not_admin` when the group went, or the caller's
      # rights did, since `with_group_editor/4` read them.
      {:error, reason} ->
        reply_reason(conn, reason)
    end
  end

  defp with_group_editor(conn, user, raw_id, fun) do
    case parse_id(raw_id) do
      nil ->
        reply_error(conn, :not_found, "not_found")

      group_id ->
        cond do
          Groups.get_group(group_id) == nil ->
            reply_error(conn, :not_found, "not_found")

          not Groups.can?(user.id, group_id, GroupPermission.edit()) ->
            reply_error(conn, :forbidden, "not_admin")

          true ->
            fun.(group_id)
        end
    end
  end

  def join(conn, %{"id" => id}) do
    with_auth(conn, fn user ->
      case parse_id(id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        group_id ->
          group = Groups.get_group(group_id)
          do_join(conn, user, group, group_id)
      end
    end)
  end

  defp do_join(conn, _user, nil, _group_id) do
    reply_error(conn, :not_found, "not_found")
  end

  defp do_join(conn, user, %{type: GroupType.public()} = _group, group_id) do
    case Groups.join_group(user.id, group_id) do
      {:ok, member} -> reply_data(conn, serialize_member(member))
      {:error, reason} -> reply_reason(conn, reason)
    end
  end

  defp do_join(conn, user, %{type: GroupType.private()} = _group, group_id) do
    case Groups.request_join(user.id, group_id) do
      {:ok, request} -> reply_data(conn, :created, serialize_join_request(request))
      {:error, reason} -> reply_reason(conn, reason)
    end
  end

  defp do_join(conn, _user, _group, _group_id) do
    # hidden groups require an invite
    reply_error(conn, :forbidden, "not_joinable")
  end

  def leave(conn, %{"id" => id}) do
    with_auth(conn, fn user ->
      case parse_id(id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        group_id ->
          case Groups.leave_group(user.id, group_id) do
            {:ok, _} -> reply_ok(conn)
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def kick(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      target_user_id = Map.get(params, "target_user_id") || Map.get(params, :target_user_id)

      case {parse_id(id), parse_id(target_user_id)} do
        {nil, _} ->
          reply_error(conn, :not_found, "not_found")

        {_, nil} ->
          reply_error(conn, :bad_request, "missing_target_user_id")

        {group_id, tid} ->
          case Groups.kick_member(user.id, group_id, tid) do
            {:ok, _} -> reply_ok(conn)
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def members(conn, %{"id" => id} = params) do
    case parse_id(id) do
      nil ->
        reply_error(conn, :not_found, "not_found")

      group_id ->
        case visible_group(conn, Groups.get_group(group_id)) do
          nil ->
            reply_error(conn, :not_found, "not_found")

          _group ->
            {page, page_size} = GamendWeb.Pagination.params(params)
            reader = member_reader(group_id, Scope.user(conn.assigns[:current_scope]))

            members =
              Groups.get_group_members_paginated(group_id, page: page, page_size: page_size)

            serialized = Enum.map(members, &serialize_member(&1, reader))
            total_count = Groups.count_group_members(group_id)

            reply_page(conn, serialized, page, page_size, total_count)
        end
    end
  end

  def promote(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      target_user_id = Map.get(params, "target_user_id") || Map.get(params, :target_user_id)

      case {parse_id(id), parse_id(target_user_id)} do
        {nil, _} ->
          reply_error(conn, :not_found, "not_found")

        {_, nil} ->
          reply_error(conn, :bad_request, "missing_target_user_id")

        {group_id, tid} ->
          case Groups.promote_member(user.id, group_id, tid) do
            {:ok, member} -> reply_data(conn, serialize_member(member))
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def demote(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      target_user_id = Map.get(params, "target_user_id") || Map.get(params, :target_user_id)

      case {parse_id(id), parse_id(target_user_id)} do
        {nil, _} ->
          reply_error(conn, :not_found, "not_found")

        {_, nil} ->
          reply_error(conn, :bad_request, "missing_target_user_id")

        {group_id, tid} ->
          case Groups.demote_member(user.id, group_id, tid) do
            {:ok, member} -> reply_data(conn, serialize_member(member))
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def set_role(conn, %{"id" => id, "target_user_id" => target_id, "role" => role}) do
    with_auth(conn, fn user ->
      case Groups.set_member_role(user.id, parse_id(id), parse_id(target_id), role) do
        {:ok, member} -> reply_data(conn, serialize_member(member))
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  def roles(conn, params) do
    {page, page_size} = GamendWeb.Pagination.params(params)
    roles = Groups.roles()

    reply_page(
      conn,
      roles
      |> Enum.slice((page - 1) * page_size, page_size)
      |> Enum.map(&Serializers.serialize_group_role/1),
      page,
      page_size,
      length(roles)
    )
  end

  def my_join_requests(conn, params) do
    with_auth(conn, fn user ->
      {page, page_size} = GamendWeb.Pagination.params(params)

      requests = Groups.list_user_pending_requests(user.id, page: page, page_size: page_size)
      total_count = Groups.count_user_pending_requests(user.id)
      serialized = Enum.map(requests, &serialize_join_request/1)

      reply_page(conn, serialized, page, page_size, total_count)
    end)
  end

  def join_requests(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      case parse_id(id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        group_id ->
          {page, page_size} = GamendWeb.Pagination.params(params)

          case Groups.list_join_requests(user.id, group_id, page: page, page_size: page_size) do
            {:ok, requests} ->
              serialized = Enum.map(requests, &serialize_join_request/1)
              total_count = Groups.count_join_requests(group_id)

              reply_page(conn, serialized, page, page_size, total_count)

            {:error, reason} ->
              reply_reason(conn, reason)
          end
      end
    end)
  end

  def approve_request(conn, %{"id" => _id, "request_id" => request_id}) do
    with_auth(conn, fn user ->
      case parse_id(request_id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        rid ->
          case Groups.approve_join_request(user.id, rid) do
            {:ok, member} -> reply_data(conn, serialize_member(member))
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def reject_request(conn, %{"id" => _id, "request_id" => request_id}) do
    with_auth(conn, fn user ->
      case parse_id(request_id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        rid ->
          case Groups.reject_join_request(user.id, rid) do
            {:ok, request} -> reply_data(conn, serialize_join_request(request))
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def cancel_request(conn, %{"id" => _id, "request_id" => request_id}) do
    with_auth(conn, fn user ->
      case parse_id(request_id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        rid ->
          case Groups.cancel_join_request(user.id, rid) do
            {:ok, request} -> reply_data(conn, serialize_join_request(request))
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def invite(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      target_user_id = Map.get(params, "target_user_id") || Map.get(params, :target_user_id)

      case {parse_id(id), parse_id(target_user_id)} do
        {nil, _} ->
          reply_error(conn, :not_found, "not_found")

        {_, nil} ->
          reply_error(conn, :bad_request, "missing_target_user_id")

        {group_id, tid} ->
          case Groups.invite_to_group(user.id, group_id, tid) do
            {:ok, :request_approved} ->
              reply_data(conn, %{status: JoinOutcome.request_approved()})

            {:ok, _invite} ->
              reply_data(conn, %{status: JoinOutcome.invited()})

            {:error, reason} ->
              reply_reason(conn, reason)
          end
      end
    end)
  end

  def accept_invite(conn, %{"invite_id" => invite_id_raw}) do
    with_auth(conn, fn user ->
      case parse_id(invite_id_raw) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        invite_id ->
          case Groups.accept_invite(user.id, invite_id) do
            {:ok, member} ->
              reply_data(conn, serialize_member(member))

            # Answered, cancelled or claimed by another accept: to its
            # recipient, as gone as one that never was.
            {:error, :no_invite} ->
              reply_error(conn, :not_found, "not_found")

            {:error, reason} ->
              reply_reason(conn, reason)
          end
      end
    end)
  end

  def decline_invite(conn, %{"invite_id" => invite_id_raw}) do
    with_auth(conn, fn user ->
      case parse_id(invite_id_raw) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        invite_id ->
          case Groups.decline_invite(user.id, invite_id) do
            :ok ->
              reply_ok(conn)

            {:error, :not_found} ->
              reply_error(conn, :not_found, "not_found")
          end
      end
    end)
  end

  def invitations(conn, params) do
    with_auth(conn, fn user ->
      {page, page_size} = GamendWeb.Pagination.params(params)
      invites = Groups.list_invitations(user.id, page: page, page_size: page_size)
      total_count = Groups.count_invitations(user.id)

      reply_page(conn, invites, page, page_size, total_count)
    end)
  end

  def my_groups(conn, params) do
    with_auth(conn, fn user ->
      {page, page_size} = GamendWeb.Pagination.params(params)
      groups = Groups.list_user_groups(user.id, page: page, page_size: page_size)
      member_counts = Groups.batch_member_counts(Enum.map(groups, & &1.id))
      roles = Groups.roles_in(Enum.map(groups, & &1.id), user.id)

      serialized =
        Enum.map(groups, &serialize_group(&1, member_counts: member_counts, role: roles[&1.id]))

      total_count = Groups.count_user_groups(user.id)

      reply_page(conn, serialized, page, page_size, total_count)
    end)
  end

  def sent_invitations(conn, params) do
    with_auth(conn, fn user ->
      {page, page_size} = GamendWeb.Pagination.params(params)
      invites = Groups.list_sent_invitations(user.id, page: page, page_size: page_size)
      total_count = Groups.count_sent_invitations(user.id)

      reply_page(conn, invites, page, page_size, total_count)
    end)
  end

  def cancel_invite(conn, %{"invite_id" => invite_id}) do
    with_auth(conn, fn user ->
      case parse_id(invite_id) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        iid ->
          case Groups.cancel_invite(user.id, iid) do
            :ok -> reply_ok(conn)
            {:error, reason} -> reply_reason(conn, reason)
          end
      end
    end)
  end

  def invite_link(conn, %{"id" => id}) do
    with_auth(conn, fn user ->
      with group_id when is_binary(group_id) <- parse_id(id),
           %{} <- Groups.get_group(group_id),
           true <- Groups.can?(user.id, group_id, GroupPermission.invite()) || :not_admin,
           %{} = link <- Groups.get_invite_link(group_id) do
        reply_data(conn, serialize_invite_link(conn, link))
      else
        # A malformed id, no such group, or no working link.
        nil -> reply_error(conn, :not_found, "not_found")
        :not_admin -> reply_error(conn, :forbidden, "not_admin")
      end
    end)
  end

  def create_invite_link(conn, %{"id" => id}) do
    with_auth(conn, fn user ->
      with group_id when is_binary(group_id) <- parse_id(id),
           {:ok, link} <- Groups.create_invite_link(user.id, group_id) do
        reply_data(conn, serialize_invite_link(conn, link))
      else
        nil -> reply_error(conn, :not_found, "not_found")
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  def delete_invite_link(conn, %{"id" => id}) do
    with_auth(conn, fn user ->
      with group_id when is_binary(group_id) <- parse_id(id),
           :ok <- Groups.delete_invite_link(user.id, group_id) do
        reply_ok(conn)
      else
        nil -> reply_error(conn, :not_found, "not_found")
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  def group_invites(conn, %{"id" => id} = params) do
    with_auth(conn, fn user ->
      {page, page_size} = GamendWeb.Pagination.params(params)

      with group_id when is_binary(group_id) <- parse_id(id),
           %{} <- Groups.get_group(group_id),
           {:ok, invites} <-
             Groups.list_group_invites(user.id, group_id, page: page, page_size: page_size) do
        reply_page(conn, invites, page, page_size, Groups.count_group_invites(group_id))
      else
        # A malformed id, or no such group.
        nil -> reply_error(conn, :not_found, "not_found")
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  def invite_link_preview(conn, %{"token" => token}) do
    with_auth(conn, fn user ->
      case Groups.get_invite_link_by_token(token) do
        nil ->
          reply_error(conn, :not_found, "not_found")

        link ->
          reply_data(conn, %{
            group_id: link.group_id,
            group_title: link.group.title,
            group_type: link.group.type,
            member_count: Groups.count_group_members(link.group_id),
            creator_name: Gamend.Accounts.display_name(link.created_by),
            expires_at: link.expires_at,
            member: Groups.member?(link.group_id, user.id)
          })
      end
    end)
  end

  def join_by_invite_link(conn, %{"token" => token}) do
    with_auth(conn, fn user ->
      case Groups.join_by_invite_link(user.id, token) do
        {:ok, member} -> reply_data(conn, serialize_member(member))
        {:error, reason} -> reply_reason(conn, reason)
      end
    end)
  end

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp with_auth(conn, fun) do
    case Scope.user(conn.assigns[:current_scope]) do
      %User{} = user -> fun.(user)
      _ -> reply_error(conn, :unauthorized, "not_authenticated")
    end
  end

  # A group's invite link, its full URL on this host beside the token.
  defp serialize_invite_link(conn, link) do
    %{
      group_id: link.group_id,
      token: link.token,
      url: GroupLinks.join_url(conn, link.token),
      expires_at: link.expires_at,
      uses: link.uses
    }
  end

  defp serialize_group(group, opts) do
    Serializers.serialize_group(
      group,
      Keyword.merge(
        [member_counts: %{}, include_slowdown: true, include_timestamps: true],
        opts
      )
    )
  end

  # With what the caller is and may do in it.
  defp serialize_group_for(group, user) do
    membership = user && Groups.get_membership(group.id, user.id)
    serialize_group(group, role: membership && membership.role)
  end

  # Who reads a member list, for what a row tells them: a member of the group,
  # someone signed in (a stranger to the members), or no one.
  defp member_reader(_group_id, nil), do: :anonymous

  defp member_reader(group_id, %User{id: user_id}),
    do: if(Groups.member?(group_id, user_id), do: :member, else: :stranger)

  # The avatar takes a signed-in reader and presence one in the group, the
  # split `UserController.serialize_user/2` makes: a public group's list is
  # otherwise the easier way to collect what that endpoint leaves out.
  defp serialize_member(member, reader \\ :member),
    do: Serializers.serialize_group_member(member, reader)

  defp serialize_join_request(request) do
    user_loaded? = Ecto.assoc_loaded?(request.user) and request.user != nil
    username = if user_loaded?, do: request.user.username, else: nil
    display_name = if user_loaded?, do: request.user.display_name, else: nil
    group_loaded? = Ecto.assoc_loaded?(request.group) and request.group != nil

    %{
      id: request.id,
      user_id: request.user_id,
      group_id: request.group_id,
      group_title: if(group_loaded?, do: request.group.title, else: ""),
      status: request.status,
      username: username || "",
      display_name: display_name || "",
      inserted_at: request.inserted_at
    }
  end
end
