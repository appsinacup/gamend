defmodule Gamend.Reports.Kind do
  @moduledoc """
  What a report can be about.

  Core ships two kinds: `"page"` (`Gamend.Reports.Kinds.Page`), something on a
  page is broken or wrong, and `"player"` (`Gamend.Reports.Kinds.Player`),
  another player's account. A host adds its own by implementing this behaviour
  and listing the module:

      config :gamend_core, :report_kinds, [MyGame.Reports.Word]

  A kind owns two things: which **topics** a report on it may pick ("the
  translation is wrong", "the audio is wrong"), and how a submitted subject is
  **checked and snapshotted** (`c:cast/2`). Everything else — storage, limits,
  the admin queue, attachments, the API — is core's and the same for every
  kind.

  ## `cast/2`

  Gets the kind-specific params as sent (`"subject"` and `"data"` maps, plus
  `"topic"`) and the context (`:user_id`, `:locale`, `:source`). Answers:

      {:ok, %{subject_ref: "ro/1234", subject: %{...}, data: %{...}}}

  `subject_ref` is the short key duplicates group on, nil when nothing groups
  them. `subject` is the snapshot shown in the queue — take it now, because
  what was reported may be renamed or removed by the time anyone reads it.
  `data` is the kind's extra fields, already trimmed and capped. An
  `{:error, reason}` is shown to the reporter as "check what you entered".

  ## `take/1`, optional

  Some reports are not for the queue: the host already has a place where
  that kind of thing is worked (a word's translators, a support desk). A
  kind that knows answers `:taken` from `c:take/1` and puts the report there
  itself; core then stores no row, raises no admin alert, keeps no image and
  answers `{:ok, :taken}` from `Gamend.Reports.create/2`, which the reporter
  is told as a report received. `:file` files it as usual, `{:error, reason}`
  refuses it. It gets the attrs as they would be inserted (string keys:
  `kind`, `topic`, `subject_ref`, `subject`, `data`, `description`,
  `user_id`, …), after `before_report_create/1`. A kind without it files
  everything.

  ## `sources/0`, optional

  Where a report of the kind may come from (`Gamend.Reports.ReportSource`):
  core's report page (`web`), the API (`api`), the host's own code (`host`).
  A kind left out of a source is not listed there and is refused from it as
  an unknown kind. Without it, `web` and `api`. A kind only the host files
  (an in-game survey on a page of its own) answers `[ReportSource.host()]`
  and calls `Gamend.Reports.create/2` with `source: ReportSource.host()`.

  ## `closing/0`, optional

  The statuses a report of the kind is closed with, in the queue's button
  order (`Gamend.Reports.ReportStatus`, without `open`). Without it `fixed`,
  `duplicate` and `wontfix`. A kind that is about somebody rather than
  something answers `actioned` and `dismissed`: nothing was fixed, and a host
  that pays for a fixed report pays nothing for it.
  `Gamend.Reports.resolve/3` refuses any other status.

  ## `reply_title/1`, optional

  The title of the notification a reporter gets when a report of the kind
  is closed with a reply (gets the report; its `locale` is the reporter's).
  nil, or no callback, for core's "Your report was reviewed".

  ## The web side

  `c:ui/0` names the module that draws the kind on `/report` and in the admin
  queue (`GamendWeb.Reports.KindUI`). A kind with no UI is API-only: a game
  client can file it, and nobody can from the website.
  """

  @typedoc "What `cast/2` answers on success."
  @type cast_result :: %{
          required(:subject_ref) => String.t() | nil,
          required(:subject) => map(),
          required(:data) => map()
        }

  @doc "The kind's key, stored on every report (`\"word\"`). Lowercase, no spaces."
  @callback key() :: String.t()

  @doc "The topics a report may pick, in display order. `[]` for none."
  @callback topics() :: [String.t()]

  @doc "How many images a report may carry (0 = none)."
  @callback max_attachments() :: non_neg_integer()

  @doc "Whether a report must say something in its description."
  @callback description_required?(topic :: String.t() | nil) :: boolean()

  @doc "Check and snapshot a submitted subject. See the module doc."
  @callback cast(params :: map(), context :: map()) :: {:ok, cast_result()} | {:error, term()}

  @doc "The module that draws this kind (`GamendWeb.Reports.KindUI`), nil for API-only."
  @callback ui() :: module() | nil

  @doc "Whether the host takes this report elsewhere instead of the queue. See the module doc."
  @callback take(attrs :: map()) :: :file | :taken | {:error, term()}

  @doc "Where a report of the kind may be filed from. See the module doc."
  @callback sources() :: [String.t()]

  @doc "The reply notification's title for `report`, or nil for core's. See the module doc."
  @callback reply_title(report :: Gamend.Reports.Report.t()) :: String.t() | nil

  @doc "The statuses a report of the kind is closed with. See the module doc."
  @callback closing() :: [String.t()]

  @optional_callbacks description_required?: 1,
                      ui: 0,
                      take: 1,
                      sources: 0,
                      reply_title: 1,
                      closing: 0
end
