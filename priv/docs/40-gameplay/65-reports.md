---
icon: hero-flag-solid
---

# Reports

Players tell you what is wrong with the game: a page that broke, a word with
the wrong translation, an image that does not match, a player who cheats.
`/report` is the form, `POST /api/v1/reports` the same thing for a game
client, and `/admin/reports` the queue. No account is needed on the website.

These are not chat reports (see [Chat](/docs/chat)): those are about one
message, and can delete it or mute its sender. For anything a player did
outside chat, use the `player` kind below.

## What a report holds

| Field | |
|---|---|
| `kind` | What it is about. Core has `page` and `player`; a host adds its own |
| `topic` | One of the kind's topics (`translation`, `audio`…), or none |
| `subject` | The kind's snapshot of what was reported, taken when it was filed |
| `subject_ref` | The kind's short key for it; the queue groups duplicates on it |
| `data` | The kind's extra fields, such as a suggested correction |
| `description` | What the reporter wrote (2,000 characters) |
| `email` | Where to send a reply, if they gave one. Prefilled with the account's |
| `client` | Browser, screen size: what a bug report needs and nobody types |
| `attachments` | Up to the kind's number of images |
| `user_id` | The reporter, or nil for a visitor |

Nothing else about the sender is stored: no IP, no visitor id. The hourly
cap per IP is counted in memory.

## Reporting a player

The `player` kind is about another account, with no message needed:

```http
POST /api/v1/reports
```

```json
{
  "kind": "player",
  "topic": "cheating",
  "subject": {"id": "<the player's user id>"},
  "description": "Flew through the wall in match 1234"
}
```

Topics: `cheating`, `exploiting`, `griefing`, `offensive_name`, `other`. Only
`other` needs a description. Up to 3 images. It is refused with
`400 invalid_report` for an account that does not exist (`player_not_found`)
and for the reporter's own (`own_account`), and with `409 already_reported`
while the same player has this topic open from the same reporter.

It is not on `/report`: a player is reported from where they are met, a match
or a board, so put the button there. `/leaderboards` has it on a player's row,
in their window (`GamendWeb.PlayerWindow`, which a host's own page opens too:
[Friends](/docs/friends#the-player-window)). A page with a form of its own
files it with
`Reports.create(params, %{user_id: id, source: ReportSource.host()})`, and
says a refusal in `GamendWeb.Reports.KindUI.refusal/2`'s words.

The report keeps the names the account had when it was filed. In the queue it
links to the account and to every report about it, and an admin can:

- **Warn player**: sends "Warning from the moderators", in the admin's words
  or the default ones. It never says who reported them.
- **Mute player**: the chat ban of the chat queue, everywhere or in one room.
- **Ban player**: the account ban of `/admin/bans`, for a time or for good. An
  admin's account is refused.
- **Action taken** or **Dismissed**: closes the report and does nothing else.

Warning, muting and banning close the report as `actioned`. The chat queue has
the same three buttons and the same form. A player report is never
`fixed`, so a reward for fixed reports is not paid for reporting players. The
same list opens from the player's row in `/admin/users` (**Reports**, beside
**Chat reports**).

Act on them from a plugin with `after_report_created/1`:

```elixir
def after_report_created(%{kind: "player", subject_ref: player_id}) do
  open = Gamend.Reports.count(%{"kind" => "player", "subject_ref" => player_id, "status" => "open"})
  if open >= 5, do: MyGame.Moderators.ping(player_id, open)
  :ok
end

def after_report_created(_report), do: :ok
```

## Adding a kind

A kind is a module implementing `Gamend.Reports.Kind`, listed in config:

```elixir
config :gamend_core, :report_kinds, [MyGame.Reports.Word]
```

```elixir
defmodule MyGame.Reports.Word do
  @behaviour Gamend.Reports.Kind
  @behaviour GamendWeb.Reports.KindUI
  use GamendWeb, :html

  @impl Gamend.Reports.Kind
  def key, do: "word"
  def topics, do: ~w(translation audio image other)
  def max_attachments, do: 1
  def ui, do: __MODULE__

  # Check what was sent, and snapshot it: the word may be renamed before
  # anyone reads the report.
  def cast(%{"subject" => %{"id" => id}, "data" => data}, _context) do
    case MyGame.Words.get(id) do
      nil -> {:error, :no_word}
      word -> {:ok, %{subject_ref: "word/#{id}", subject: %{"text" => word.text}, data: Map.take(data, ["suggestion"])}}
    end
  end

  @impl GamendWeb.Reports.KindUI
  def label, do: gettext("A word")
  def description, do: gettext("Translation, audio or image")
  def icon, do: "hero-language"
  def subject_component, do: MyGame.Reports.WordPicker
  def fields("translation"), do: [%{name: "suggestion", label: gettext("Better translation")}]
  def fields(_topic), do: []
end
```

A kind with the key `page` or `player` replaces core's; one for `player` keeps
the account's id as its `subject_ref`. A kind whose `ui/0` is nil (or
missing) is API-only: a game client can file it, the website does not offer
it. `description_required?/1` (optional, gets the topic) answers whether a
report must say something in its description; without it, none must.

### On `/report`

The page draws each kind as a card. Once one is picked it draws the kind's
subject component, the topics as chips, the kind's fields for the picked
topic, then core's own: description, email, images, send.

The **subject component** is a `Phoenix.LiveComponent` that owns how the
subject is chosen: a search, a picker, a plain field. It renders its own
`<form>`, gets `query` (the page's URL params, so a deep link like
`/report?kind=word&id=42` can preselect), `topic`, `locale` and
`current_scope`, and tells the page what is chosen:

```elixir
send(self(), {:report_subject, %{"id" => "42"}})  # or nil when cleared
```

That map is what `cast/2` receives under `"subject"`. A component whose own
control implies a topic (a "this word is missing" button) can pick it with
`send(self(), {:report_topic, "missing"})`.

### In the queue

`admin_subject/1` draws what a report is about (it gets `report`);
`subject_label/1` says it in a few words, for the reply a reporter receives.
`export/1` answers `{filename, content_type, body}` for the reports the admin
has filtered, for a kind whose fixes happen somewhere else (a spreadsheet, a
translation tool). `error_message/1` turns your `cast/2` errors into words for
the reporter.

### Taken elsewhere

A kind whose reports have a better home than the queue (a word's
translators, a support desk) implements `take/1`. It gets the attrs as they
would be inserted, after `before_report_create`, and answers `:taken` once
it has put the report there itself, `:file` to file it as usual, or
`{:error, reason}` to refuse it. A report taken stores no row, raises no
admin alert and keeps no image; the reporter sees it received, and
`Reports.create/2` answers `{:ok, :taken}`.

```elixir
@impl true
def take(%{"topic" => "translation", "user_id" => user_id} = attrs) when is_binary(user_id) do
  case MyGame.Translators.flag(attrs) do
    :ok -> :taken
    :not_here -> :file
  end
end

def take(_attrs), do: :file
```

### Filed by the host only

A kind no form of core's files (a survey on a page of the host's own, asked
of regular players) answers `sources/0` with `[ReportSource.host()]`: it is
not on `/report`, the API neither lists nor takes it, and the host files it
itself with `Reports.create(params, %{user_id: id, source: ReportSource.host()})`.
Without `sources/0` a kind is filed from the page and the API (`web`, `api`).

To ask only regular players, read the activity days:
`Gamend.Analytics.users_seen_on(7)` answers the accounts seen on 7 different
days or more, and `Analytics.days_seen(user_id)` one account's count.

### Its own statuses

`closing/0` names the statuses a report of the kind is closed with, in button
order. Without it: `fixed`, `duplicate` and `wontfix`. A kind about somebody
answers `[ReportStatus.actioned(), ReportStatus.dismissed()]`.
`Reports.resolve/3` refuses a status that is not one of them.

### Its own words

A kind that is no problem to fix (feedback) names how it is closed and what
the reporter is told:

- `reply_title/1` (on the kind) gets the report and answers the title of the
  reply notification, in the reporter's language (`report.locale`), or nil
  for "Your report was reviewed";
- `status_label/1` (on the UI) answers the queue's button for a status, in
  English, or nil for core's ("Read" for Fixed);
- `default_reply/2` (on the UI) answers the reply the close form starts
  from, or nil for core's.

## Limits

| Setting | Default | |
|---|---|---|
| `GAMEND_REPORTS_IP_HOURLY_LIMIT` | 10 | per IP, in memory |
| `GAMEND_REPORTS_USER_DAILY_LIMIT` | 20 | per account, counted on rows |
| `GAMEND_REPORTS_DAILY_LIMIT` | 500 | across everyone |
| `GAMEND_REPORTS_MAX_ATTACHMENT_BYTES` | 2,000,000 | per image |
| `GAMEND_REPORTS_RETENTION_DAYS` | 180 | closed reports, from when they were closed |

A signed-in player cannot file the same open report twice (same kind, topic
and subject). A hidden field catches form-filling bots: they are thanked and
nothing is stored.

## Images

PNG, JPEG or WebP, checked by their bytes. The browser shrinks a screenshot
before sending it (at most 1600 px wide, WebP where it can), which also drops
a photo's location data. Images are stored under `reports/<id>/`, which is
never a public storage prefix: only an admin reads them, at
`/admin/reports/:id/attachments/:n`.

## Hooks

| Hook | |
|---|---|
| `before_report_create(attrs)` | Pipeline. `{:ok, attrs}` files it, changed or not; `{:error, reason}` refuses it |
| `after_report_created(report)` | Fire-and-forget |
| `after_report_resolved(report)` | Fire-and-forget, each time an open report is closed |

Two moderators closing the same open report at once close it once: the
second finds it closed and writes nothing (`Reports.resolve/3` answers
`{:error, :status_changed}`), so the hook runs and the reporter is told once.

A report reopened and closed again calls `after_report_resolved` again, so a
reward paid from it needs an idempotency key on the report id:

```elixir
def after_report_resolved(%{status: "fixed", user_id: user_id, id: id}) when is_binary(user_id) do
  Gamend.Economy.grant(user_id, "coins", 20, idempotency_key: "report:#{id}")
end

def after_report_resolved(_report), do: :ok
```

Say so where the reporter looks. `config :gamend_core, :report_reward,
{MyGame.Reports, :reward_text}` is called with `:promise` (a line the report
page shows a signed-in reader, in their locale: "When we fix it, you get 20
coins.") and `:paid` (the sentence the default reply to a fixed report ends
on: "You got 20 coins."). Unset, or a blank answer, says nothing. Core pays
nothing itself.

## Closing a report

From the queue: **Fixed**, **Duplicate** or **Won't fix** (or the kind's own
statuses, `closing/0`, and words, `status_label/1`). Each takes a note
for admins and, when the reporter had an account, a reply sent as a
notification (`report_resolved`). Admins get one standing "N reports are
waiting" notification (`report`) whose count moves.

Deleting an account deletes the reports it filed and the ones about it, images
included: a report can carry an email address, a screenshot and a player's
names. A guest's reports move to the account they merge into.

## API

```http
GET  /api/v1/reports/kinds
POST /api/v1/reports
```

Both need a token (a device token is enough). `kinds` answers
`{data: {kinds: [{key, topics, max_attachments, max_attachment_bytes}]}}`.
The body of `POST` is the report's
fields, with images as base64 strings in `attachments`. Answers `201` with
`{id, kind, status}` (`id` `""` and `status` `taken` when the kind took it
elsewhere); `400 invalid_report`, `409 already_reported`,
`429 report_limit`.

A host with no reports leaves them out of its router: `except: [:report]` on
`gamend_api_routes` and on `gamend_current_user_routes`.
