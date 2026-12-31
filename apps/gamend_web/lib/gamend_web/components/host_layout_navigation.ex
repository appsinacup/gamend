defmodule GamendWeb.HostLayoutNavigation do
  @moduledoc false

  use GamendWeb, :html

  alias Gamend.Accounts.Scope
  alias GamendWeb.ChangeTracking
  alias GamendWeb.Plugs.LocalePath

  require GamendWeb.NavAuth, as: NavAuth
  require GamendWeb.NavLinkGroup, as: NavLinkGroup
  require Gamend.LocaleCode, as: LocaleCode
  require GamendWeb.NavLayout, as: NavLayout
  alias GamendWeb.NavSize

  @ro "ro"
  @id "id"

  @no "no"
  @it "it"

  # What the bar has room for is measured, not guessed from a breakpoint
  # (`navbar_fit.js`): `<html data-nav>` names what shows, "bar labels name"
  # down to "bar", else the menu. Each word is a class's condition.
  defp fit_label, do: "[html:not([data-nav~=labels])_&]:sr-only"
  defp fit_name, do: "[html:not([data-nav~=name])_&]:[&>*+*]:sr-only"

  attr :current_scope, :map, default: nil
  attr :current_path, :string, default: nil
  attr :current_query, :string, default: ""
  attr :navigation, :map, default: %{}
  attr :notif_unread_count, :integer, default: 0
  attr :locale, :string, required: true
  attr :known_locales, :list, default: []

  attr :nav_key, :any,
    default: nil,
    doc:
      "what the page changes that an entry shows (`Layouts.app`'s): a change re-renders the bar, since no other attr of it moves"

  attr :prepared, :map,
    default: nil,
    doc: "the links already resolved for this render (`prepare/1`), as the shell passes them"

  def desktop_nav(assigns) do
    assigns = navigation_assigns(assigns)

    # With the sidebar (`side_nav/1`) the bar keeps only what the sidebar
    # does not draw: an entry the host draws (a wallet), a readonly badge, a
    # group. Below `md` there is no sidebar, and `navbar_fit.js` keeps the
    # phone's menu there whatever fits. With `"layout": "auto"` the bar has
    # every link, and the sidebar's go where the sidebar shows
    # (`[data-nav~=side]`).
    bar_links =
      if assigns.side?,
        do: Enum.reject(assigns.primary_links, &(side_link?(&1) or side_only?(&1))),
        else: Enum.reject(assigns.primary_links, &side_only?/1)

    # The bar has no theme switch (2026-12-15, user): a signed-in reader finds
    # it in their menu (`user_menu/1`), a visitor or a guest in the footer
    # (`HostLayoutShell`). No dividers between the link groups (2026-10-30,
    # user): the bar's spacing sets them apart.
    assigns = ChangeTracking.derive(assigns, :bar_links, [:primary_links, :side?], bar_links)

    ~H"""
    <ul class="hidden [[data-nav~=bar]_&]:flex flex-row px-1 space-x-4 items-center">
      <.main_nav_links
        links={@bar_links}
        current_path={@current_path}
        inactive_class="btn-surface"
        side={@auto?}
      />

      <.main_nav_links
        links={if(@current_scope, do: @authenticated_links, else: @guest_links)}
        current_path={@current_path}
        inactive_class="btn-surface"
      />

      <%!-- The language picker is NOT here: the shell renders it once, outside
            both layouts. A copy per layout puts the ~30 locale entries into the
            page twice — 26 KB of a 77 KB document — and a test asserts each
            locale link appears exactly once. --%>
    </ul>
    """
  end

  attr :current_scope, :map, default: nil
  attr :current_path, :string, default: nil
  attr :navigation, :map, default: %{}
  attr :notif_unread_count, :integer, default: 0
  attr :locale, :string, required: true

  attr :nav_key, :any,
    default: nil,
    doc: "as `desktop_nav/1`'s: what the page changes that an entry shows (a count)"

  @doc """
  The bar's account end, drawn by the shell after the language picker
  (2026-10-23, user: the account rightmost, as the phone's menu is): the
  reader's menu, or Log in and Register. Shown where the bar is
  (`[data-nav~=bar]`); elsewhere they are the menu's (`mobile_nav/1`).
  """
  attr :prepared, :map,
    default: nil,
    doc: "the links already resolved for this render (`prepare/1`), as the shell passes them"

  def desktop_account(assigns) do
    assigns = navigation_assigns(assigns)

    assigns =
      assigns
      |> ChangeTracking.derive(:guest?, [:current_scope], Scope.anonymous?(assigns.current_scope))
      |> reader({__MODULE__, :desktop_account})

    ~H"""
    <%!-- `order-2`: the language picker before it is ordered `1` (the shell). --%>
    <ul class="hidden [[data-nav~=bar]_&]:flex order-2 flex-row space-x-4 items-center">
      <%!-- Log in and Register, each its own button wherever the bar shows
            (2026-10-23, user): a dropdown hid the two things a visitor came
            to press. A guest account gets the same two and no avatar: an
            avatar beside Log in said both "you are in" and "sign in", and
            Register keeps what is on the account. No "Guest" word beside
            them (2026-12-09, user: Log in and Register say it already). --%>
      <.auth_buttons :if={is_nil(@current_scope) or @guest?} current_path={@current_path} />
      <li :if={@current_scope && !@guest?}>
        <.user_menu
          current_scope={@current_scope}
          reader={@reader}
          current_path={@current_path}
          notif_unread_count={@notif_unread_count}
          account_links={@account_links}
        />
      </li>
    </ul>
    """
  end

  attr :current_scope, :map, required: true

  attr :reader, :any,
    default: nil,
    doc: "the signed-in user as `reader/2` reads them; nil reads them from the scope"

  attr :current_path, :string, default: nil
  attr :notif_unread_count, :integer, default: 0
  attr :account_links, :list, default: []

  def user_menu(assigns) do
    assigns = if assigns.reader, do: assigns, else: reader(assigns, {__MODULE__, :user_menu})
    path = assigns.current_path

    assigns =
      ChangeTracking.derive_all(assigns, [:account_links, :current_path, :current_scope],
        active?:
          any_entry_active?(assigns.account_links, path) or here?(path, "/users/settings") or
            here?(path, "/notifications") or here?(path, "/chat"),
        anonymous?: Scope.anonymous?(assigns.current_scope)
      )

    ~H"""
    <details class="dropdown dropdown-end" data-navbar-dropdown data-account-menu>
      <summary
        title={display_name(@reader)}
        class={["btn gap-1 list-none", if(@active?, do: "btn-primary", else: "btn-surface")]}
      >
        <%!-- The player card (`player_card/1`), as every list draws the
              player: on a filled button its line takes the button's colour. --%>
        <.player_card
          user={@reader}
          name={display_name(@reader)}
          size="sm"
          subtitle_class={if(@active?, do: nil, else: "text-muted")}
          class={["max-w-[10rem]", fit_name()]}
        />
        <.count_pill count={@notif_unread_count} />
        <.icon name="hero-chevron-down-solid" class="w-3 h-3" />
      </summary>
      <ul class="menu menu-sm dropdown-content mt-2 z-[1] p-2 shadow-lg bg-base-100 rounded-box w-56">
        <%!-- The nearest thing the site has to a profile card: who you are,
              and the game's own line under it (a rank, when the host stamps
              one) — the same title that shows under this player everywhere
              else, so it is not a surprise to see it here. --%>
        <li class="menu-title px-2 py-1">
          <span class="flex flex-col leading-tight text-base-content">
            <span class="flex min-w-0 items-center gap-1">
              <.player_name
                name={display_name(@reader)}
                class="max-w-full font-semibold"
              />
              <.user_badge user={@reader} />
            </span>
            <.user_title user={@reader} />
            <span :if={@anonymous?} class="text-xs font-normal text-muted">
              {GamendWeb.HostLayouts.translate("Guest")}
            </span>
          </span>
        </li>
        <li>
          <.link
            href={lp(~p"/users/settings")}
            class={[
              if(here?(@current_path, "/users/settings"), do: "menu-active", else: "")
            ]}
          >
            <.icon name="hero-user-circle-solid" class="w-4 h-4" />
            {GamendWeb.HostLayouts.translate("Account")}
          </.link>
        </li>
        <.dropdown_menu_entries entries={@account_links} current_path={@current_path} />

        <li>
          <.link
            href={lp(~p"/notifications")}
            class={[
              if(here?(@current_path, "/notifications"), do: "menu-active", else: "")
            ]}
          >
            <.icon name="hero-bell-solid" class="w-4 h-4" />
            {GamendWeb.HostLayouts.translate("Notifications")}
            <.count_pill count={@notif_unread_count} />
          </.link>
        </li>
        <li :if={GamendWeb.MountedRoutes.mounted?(~p"/chat")}>
          <.link
            href={lp(~p"/chat")}
            class={[if(here?(@current_path, "/chat"), do: "menu-active", else: "")]}
          >
            <.icon name="hero-chat-bubble-left-right-solid" class="w-4 h-4" />
            {GamendWeb.HostLayouts.translate("Chat")}
          </.link>
        </li>
        <.language_item />
        <%!-- The theme switch, the footer's for a visitor
              (`HostLayoutShell`), as the phone's menu has it. --%>
        <li class="mt-1">
          <div class="flex justify-start">
            <GamendWeb.HostLayouts.theme_toggle />
          </div>
        </li>
        <%!-- A guest account has no way back in once its session is gone, so
              it is never offered Log out. `desktop_nav/1` draws a guest no
              menu at all: Log in and Register are its buttons
              (`auth_buttons/1`). --%>
        <li :if={!@anonymous?} class="border-t border-base-300 mt-1 pt-1">
          <.link href={~p"/users/log_out"} method="delete">
            <.icon name="hero-arrow-left-on-rectangle-solid" class="w-4 h-4" />
            {GamendWeb.HostLayouts.translate("Log out")}
          </.link>
        </li>
      </ul>
    </details>
    """
  end

  attr :current_scope, :map, default: nil
  attr :current_path, :string, default: nil
  attr :current_query, :string, default: ""
  attr :navigation, :map, default: %{}
  attr :notif_unread_count, :integer, default: 0
  attr :locale, :string, required: true
  attr :known_locales, :list, default: []

  attr :nav_key, :any,
    default: nil,
    doc:
      "what the page changes that an entry shows (`Layouts.app`'s): a change re-renders the bar, since no other attr of it moves"

  attr :prepared, :map,
    default: nil,
    doc: "the links already resolved for this render (`prepare/1`), as the shell passes them"

  def mobile_nav(assigns) do
    assigns = navigation_assigns(assigns)

    # With the sidebar its links are the sidebar's, and on a phone the tab
    # bar's (`tab_nav/1`): neither pinned nor in the menu. With `"layout":
    # "auto"` the menu shows only with the sidebar (`navbar_fit.js`), so the
    # same.
    primary_links =
      if assigns.side? or assigns.auto?,
        do: Enum.reject(assigns.primary_links, &(side_link?(&1) or side_only?(&1))),
        else: Enum.reject(assigns.primary_links, &side_only?/1)

    # Items flagged "mobile": "pinned" render inline (left of the hamburger)
    # instead of inside the dropdown, so they stay visible on mobile.
    pinned = Enum.filter(primary_links ++ assigns.authenticated_links, &pinned_link?/1)

    menu_primary = Enum.reject(primary_links, &pinned_link?/1)
    menu_authenticated = Enum.reject(assigns.authenticated_links, &pinned_link?/1)

    # On a phone every count is behind the hamburger, so it shows their total.
    menu_count =
      if(assigns.current_scope, do: assigns.notif_unread_count, else: 0) +
        Enum.sum(
          Enum.map(
            menu_primary ++ menu_authenticated ++ assigns.account_links,
            &Map.get(&1, "count", 0)
          )
        )

    links = [:primary_links, :authenticated_links, :side?, :auto?]

    assigns =
      assigns
      |> ChangeTracking.derive_all(links,
        pinned_links: pinned,
        menu_primary: menu_primary,
        menu_links: menu_primary ++ menu_authenticated
      )
      |> ChangeTracking.derive(
        :menu_count,
        links ++ [:account_links, :current_scope, :notif_unread_count],
        menu_count
      )
      |> reader({__MODULE__, :mobile_nav})

    ~H"""
    <%!-- `contents` where the bar does not fit: its icons and its menu are
          items of the bar's row, so the site language's picker (ordered `1`)
          sits between them and the menu (ordered `2`). --%>
    <%!-- With the sidebar, the menu button stays where the bar does not fit
          from `md` up, and is always the phone's (`navbar_fit.js`); what is
          pinned there is the host's own entries (a wallet). --%>
    <div class="contents [[data-nav~=bar]_&]:hidden">
      <.mobile_pinned_links links={@pinned_links} current_path={@current_path} />
      <details class="dropdown dropdown-end order-2" data-navbar-dropdown>
        <summary
          aria-label={GamendWeb.HostLayouts.translate("Open navigation menu")}
          class={[
            "btn btn-ghost list-none relative",
            if(@menu_button == "account", do: "btn-circle", else: "px-1")
          ]}
        >
          <%!-- Over the avatar: a player's avatar is positioned (its face, a
                host's mark on it), and drawn after, so it hid the count. --%>
          <.count_pill count={@menu_count} class="absolute -top-1 -end-1 z-10" />
          <%!-- `"menu_button": "account"`: the menu opens from the reader
                (their avatar, a person for a visitor), the account being
                the menu's first section. --%>
          <%= if @menu_button == "account" do %>
            <.player_avatar
              :if={@current_scope}
              user={@reader}
              class="size-8"
            />
            <.icon :if={!@current_scope} name="hero-user-circle-solid" class="size-8" />
          <% else %>
            <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M4 6h16M4 12h16M4 18h16"
              >
              </path>
            </svg>
          <% end %>
        </summary>
        <%!-- The menu is taller than a phone once the Learn/Social/News groups
              and the account section are expanded, and a dropdown does not
              scroll on its own: the overflowing items were simply unreachable.
              Cap it to the viewport (dvh, so the mobile URL bar collapsing does
              not cut it off) and scroll inside. `overscroll-contain` keeps the
              scroll from continuing into the page behind it.

              `grid` is also what makes the cap scroll instead of reflow:
              daisyUI's `.menu` is `flex-flow: column wrap`, so a max-height on
              its own wrapped the items into a SECOND COLUMN off to the side —
              vertically unscrollable and horizontally clipped, which is worse
              than the overflow it was meant to fix.

              The rows are left-aligned in ONE centred column: the track is as
              wide as the widest row (`fit-content`, never past the panel), and
              at least 12.5rem (the widest row in any locale: Russian, 197px), so
              opening a group with a longer label does not shift the column
              sideways. --%>
        <div class="dropdown-content mt-3 z-[1] flex max-h-[calc(100dvh-5rem)] w-72 flex-col gap-2 rounded-box bg-base-100 px-5 py-4 shadow">
          <.pop_head
            :if={@menu_button == "account"}
            title={GamendWeb.HostLayouts.translate("Account")}
            data-navbar-close
          />
          <.pop_close :if={@menu_button != "account"} class="self-end" data-navbar-close />
          <ul class="menu menu-sm grid min-h-0 w-full grid-cols-[fit-content(100%)] justify-center content-start *:min-w-50 overflow-y-auto overflow-x-hidden overscroll-contain p-0 text-lg">
            <%= if @current_scope do %>
              <.mobile_account_menu
                current_scope={@current_scope}
                reader={@reader}
                current_path={@current_path}
                notif_unread_count={@notif_unread_count}
                account_links={@account_links}
              />

              <.mobile_nav_links
                links={@menu_links}
                current_path={@current_path}
                inactive_class="btn-ghost"
                group="mobile-nav"
              />
            <% else %>
              <.mobile_nav_links
                links={@guest_links}
                current_path={@current_path}
                inactive_class="btn-ghost"
                group="mobile-nav"
              />

              <li>
                <a
                  href={lp(~p"/users/log_in")}
                  class={[
                    "btn w-full justify-start",
                    if(here?(@current_path, "/users/log_in"),
                      do: "btn-primary",
                      else: "btn-ghost"
                    )
                  ]}
                >
                  <.icon name="hero-arrow-right-on-rectangle-solid" class="w-4 h-4" />
                  {GamendWeb.HostLayouts.translate("Log in")}
                </a>
              </li>
              <li>
                <a
                  href={lp(~p"/users/register")}
                  class={[
                    "btn w-full justify-start",
                    if(here?(@current_path, "/users/register"),
                      do: "btn-primary",
                      else: "btn-ghost"
                    )
                  ]}
                >
                  <.icon name="hero-user-plus-solid" class="w-4 h-4" />
                  {GamendWeb.HostLayouts.translate("Register")}
                </a>
              </li>

              <.mobile_nav_links
                links={@menu_primary}
                current_path={@current_path}
                inactive_class="btn-ghost"
                group="mobile-nav"
              />
            <% end %>

            <%!-- The language picker lives in the header bar beside this menu,
                  rendered once for both layouts — see `desktop_nav/1`; a host
                  that hides it there shows `language_item/1` here. --%>
            <.language_item class="w-full" />
            <%!-- The theme switch, for a visitor; a player's is among their
                  account's rows (`account_rows/1`). --%>
            <li :if={!@current_scope} class="mt-2">
              <div class="flex justify-start">
                <GamendWeb.HostLayouts.theme_toggle />
              </div>
            </li>
          </ul>
        </div>
      </details>
    </div>
    """
  end

  attr :current_scope, :map, default: nil
  attr :current_path, :string, default: nil
  attr :navigation, :map, default: %{}
  attr :locale, :string, required: true

  attr :nav_key, :any,
    default: nil,
    doc: "as `desktop_nav/1`'s: what the page changes that an entry shows (a count)"

  attr :flush, :boolean, default: false, doc: "a full-screen page: the rail, never open"

  attr :auto, :boolean,
    default: false,
    doc: "`\"layout\": \"auto\"`: shown only where the bar does not fit (`[data-nav~=side]`)"

  slot :logo, required: true, doc: "the site's mark and name, linking home (the shell's)"

  @doc """
  The sidebar (`"layout": "sidebar"`, 2026-10-22): the host's plain primary
  links down the page's start edge from `md` up, each its icon and its label.
  Open (14rem, the label beside the icon) at every width it shows (user,
  2026-10-23: spelled out, never icons alone); the rail (6rem, the label
  under the icon) on a full-screen page and where the reader collapsed it. The button at its foot sets `<html data-side="rail">`, which
  this browser keeps and sets again before the next page paints
  (`side_nav.js`, from `theme-init.js`), as it does the theme. The button is
  its chevron alone, turning with the state; the width moves over the host's
  `--motion-fold`, as the page's margin does (`HostLayoutShell`). An item lays
  itself out by the sidebar's width (a container query), so both states are
  one markup. A link's `"tone"` colours its icon and the page's own tint
  (`tone/1`). Groups, drawn entries and readonly badges stay in the bar
  (`desktop_nav/1`). With `"layout": "auto"` (`auto`) it shows only where
  the bar holds no stage (`auto_layout?/1`).

  Three keys are the sidebar's own (2026-12-21):

    * `"group"`, on a link: the heading over it and the links after it with
      the same one, translated as a label is. The open sidebar's only: the
      rail has no room for one, and draws nothing in its place (2026-12-27:
      a hairline there made the links' gaps uneven).
    * `"place": "side"`, on an entry the host draws (`"render"`): drawn
      here, in its place among the links, and nowhere else; `variant` is
      `:side`. It lays itself out by the sidebar's width
      (`@min-[8rem]/side:`), the rail included.
    * `"mark"`, on a link: a `{Module.fun}` token naming a host function
      component drawn inside the link's box (a bar along its edge), given
      what a `"render"` is, `variant` `:side` here and `:tab` in the tab
      bar (`tab_nav/1`).
  """
  attr :prepared, :map,
    default: nil,
    doc: "the links already resolved for this render (`prepare/1`), as the shell passes them"

  def side_nav(assigns) do
    assigns = navigation_assigns(assigns)
    links = Enum.filter(assigns.primary_links, &(side_link?(&1) or side_only?(&1)))

    assigns =
      assign(assigns, :links, links |> marked_links(assigns.current_path) |> with_headings())

    ~H"""
    <nav
      id="side-nav"
      class={[
        "@container/side fixed inset-y-0 start-0 z-40 hidden flex-col gap-1 w-24",
        if(@auto, do: "md:[[data-nav~=side]_&]:flex", else: "md:flex"),
        "overflow-y-auto overflow-x-hidden overscroll-contain border-e border-base-300 bg-base-200 px-1.5 py-3",
        "transition-[width] duration-(--motion-fold) ease-(--motion-out) motion-reduce:transition-none",
        !@flush && "md:w-56 md:[[data-side=rail]_&]:w-24"
      ]}
    >
      {render_slot(@logo)}
      <%= for {link, active?, heading} <- @links do %>
        <.eyebrow :if={heading} class="side-heading">{translate_label(heading)}</.eyebrow>
        <%= if rendered?(link) do %>
          {link["render_fun"].(:side)}
        <% else %>
          <.side_nav_item link={link} active?={active?} />
        <% end %>
      <% end %>
      <button
        :if={!@flush}
        type="button"
        data-side-toggle
        class={
          [
            "mt-auto flex items-center justify-center rounded-field px-1 py-2",
            # Not drawn where the sidebar cannot open: under `xl`, or with a
            # fixed table (`nav_sizes/1`) where the width's mode is `rail`
            # (`side_nav.js` sets `data-side-fixed`).
            if(@sizes?, do: "[[data-side-fixed]_&]:hidden", else: "max-xl:hidden"),
            "text-muted hover:bg-base-100 @min-[8rem]/side:justify-start @min-[8rem]/side:px-3"
          ]
        }
      >
        <.icon
          name="hero-chevron-left-solid"
          class="size-5 shrink-0 rtl:-scale-x-100 motion-ease [[data-side=rail]_&]:rotate-180"
        />
        <span class="sr-only [[data-side=rail]_&]:hidden">
          {GamendWeb.HostLayouts.translate("Collapse")}
        </span>
        <span class="hidden [[data-side=rail]_&]:inline sr-only">
          {GamendWeb.HostLayouts.translate("Expand")}
        </span>
      </button>
    </nav>
    """
  end

  attr :current_scope, :map, default: nil
  attr :current_path, :string, default: nil
  attr :navigation, :map, default: %{}
  attr :locale, :string, required: true

  attr :nav_key, :any,
    default: nil,
    doc: "as `desktop_nav/1`'s: what the page changes that an entry shows (a count)"

  attr :auto, :boolean, default: false, doc: "as `side_nav/1`'s"

  @doc """
  The sidebar's phone form (`"layout": "sidebar"`, 2026-10-22): the same
  links in a bar along the bottom of the screen below `md`, one tab each, the
  icon over its label. The shell pads the page by its height, so nothing ends
  under it. A link marked `"mobile": "hidden"` is the sidebar's only: a
  phone's bar has room for so many tabs, and its section's pages light the
  link that also claims them (its `"active"` prefixes). With `"layout":
  "auto"` (`auto`), only where the bar does not fit the phone.

  A page with tabs of its own has them here in the links' place: the
  navigation's `"tabs"`, a `{Module.fun}` token whose function, given the
  scope and the current path, answers that page's links (entries as the
  config's) or nil. The sidebar from `md` up keeps the primary links.
  """
  attr :prepared, :map,
    default: nil,
    doc: "the links already resolved for this render (`prepare/1`), as the shell passes them"

  def tab_nav(assigns) do
    assigns = navigation_assigns(assigns)

    links =
      case assigns.tab_links do
        [_ | _] = tabs -> tabs
        _ -> Enum.filter(assigns.primary_links, &(side_link?(&1) and not phone_hidden?(&1)))
      end

    assigns = assign(assigns, :links, marked_links(links, assigns.current_path))

    ~H"""
    <nav
      id="tab-nav"
      class={
        [
          "fixed inset-x-0 bottom-0 z-40",
          if(@auto, do: "hidden max-md:[[data-nav~=side]_&]:flex", else: "flex md:hidden"),
          # Each tab its label on one line, so the bar is one row (user,
          # 2026-10-26: "Word games" on two lines made the bar a line
          # taller); the room left is shared out evenly, and a label is cut
          # short only where the tabs cannot all fit (`side_nav_item/1`).
          "border-t border-base-300 bg-base-200 pt-1 pb-[calc(0.25rem+env(safe-area-inset-bottom))]"
        ]
      }
    >
      <.side_nav_item :for={{link, active?} <- @links} link={link} compact active?={active?} />
    </nav>
    """
  end

  # The links as `{link, active?, heading}`: `heading`, the group's name
  # (`.side-heading`, the open sidebar's only), on the first link of each run
  # with the same `"group"`, nil on the rest.
  defp with_headings(marked) do
    {links, _group} =
      Enum.map_reduce(marked, nil, fn {link, active?}, group ->
        own = link["group"]
        heading = if is_binary(own) and own != group, do: own
        {{link, active?, heading}, own}
      end)

    links
  end

  attr :link, :map, required: true
  attr :active?, :boolean, default: false
  attr :compact, :boolean, default: false, doc: "the tab bar's cell: smaller words, less room"

  # One sidebar link, and one tab of the tab bar: in the rail the label under
  # the icon, small, wrapping; in the tab bar under it on one line, the tab
  # as wide as its label and the room left shared out; open, beside it, cut
  # where it does not fit. The count sits on the icon's corner under it, at
  # the row's end beside it. The layout follows the sidebar's width
  # (`@container/side`); the tab bar is no such container, so its tabs are
  # the rail's.
  defp side_nav_item(assigns) do
    ~H"""
    <a
      href={if(disabled?(@link), do: nil, else: @link["href"])}
      target={if(@link["external"], do: "_blank", else: nil)}
      rel={if(@link["external"], do: "noopener noreferrer", else: nil)}
      aria-current={if(@active?, do: "page")}
      aria-disabled={if(disabled?(@link), do: "true")}
      data-tone={tone(@link)}
      class={
        [
          # A tab's edge is drawn inside it: a border's 2 px a tab cut every
          # Spanish label short on a 360 px phone (2026-10-26). Classes in
          # `gamend.css` (`.side-link`).
          if(@compact, do: "side-link-tab", else: "side-link-rail"),
          "side-link",
          cond do
            disabled?(@link) -> "side-link-off"
            @active? and tone(@link) != nil and @compact -> "nav-tone-active nav-tone-ring"
            @active? and tone(@link) != nil -> "nav-tone-active"
            @active? -> "side-link-primary"
            true -> "side-link-idle"
          end
        ]
      }
    >
      {marked(@link, if(@compact, do: :tab, else: :side))}
      <.icon :if={@link["icon"]} name={@link["icon"]} class={icon_class(@link, "size-6 shrink-0")} />
      <span class={[
        if(@compact, do: "side-link-label-tab", else: "side-link-label-rail"),
        "side-link-label"
      ]}>
        <%= if @compact do %>
          {translate_label(@link["label"])}
        <% else %>
          <%!-- Each word its own box (`.side-link-label-rail`), so the rail
                moves a word down whole before it splits one. --%>
          <%= for word <- label_words(@link["label"]) do %>
            <span>{word}</span>
          <% end %>
        <% end %>
      </span>
      <span class="hidden @min-[8rem]/side:contents"><.nav_badge entry={@link} /></span>
      <.count_pill
        count={@link["count"]}
        status={@link["status"]}
        class="side-link-count"
      />
    </a>
    """
  end

  attr :locale, :string, required: true
  attr :current_path, :string, default: nil
  attr :current_query, :string, default: ""
  attr :known_locales, :list, default: []

  @doc """
  The language picker's button(s).

  Two controls, one visible at a time, mirroring the in-page language selector
  (the host's in-page selector) so the site opens a language list
  the same way everywhere:

    * from `sm` up, a `<details>` dropdown like every other navbar menu;
    * below it, a button opening the bottom sheet `language_modal/1` renders.

  A phone gets a sheet rather than a panel because a dropdown is positioned
  against its *button*, and the globe is not the last thing in the bar — the
  hamburger is. Any panel wide enough to be useful therefore starts off the left
  edge of the screen.

  This does mean the ~30 locale entries are in the document twice, about 13 KB.
  The sheet is why: it is `position: fixed`, and the header's `backdrop-blur`
  makes the header a containing block for fixed descendants, so the sheet has to
  live outside the header while the dropdown lives inside it.
  """
  def language_dropdown(assigns) do
    assigns =
      assign(assigns,
        label: locale_label(assigns.locale),
        flag_code: locale_flag(assigns.locale, locale_flags?()),
        locale_links:
          locale_links(assigns.current_path, assigns.current_query, assigns.known_locales)
      )

    ~H"""
    <div class="contents" data-nav-language>
      <%!-- `priority`: this flag is in the header of every page, so a lazy one
            pops in after the label on each refresh, and a merely eager one
            queues behind whatever that page is full of. --%>
      <%!-- The flag alone at every width (user, 2026-10-23: the language's
            name cost the bar its links' words), one icon, so `btn-ghost`,
            and as narrow as the bar's icons. Less after the chevron, which
            the menu button follows. The name is screen-reader text and the
            hover's `title`. --%>
      <label
        for="lang-modal"
        title={@label}
        class="btn gap-1 ps-2 pe-1 list-none btn-ghost cursor-pointer sm:hidden"
      >
        <.locale_mark flag_code={@flag_code} label={@label} />
        <.icon name="hero-chevron-down-solid" class="w-3 h-3" />
      </label>

      <%!-- The menu hangs from the bar's end, not from the flag (`static`:
            the bar is then what it is placed against): the flag is not the
            last thing in the bar, and a menu 78% of the screen wide hung
            from it started off the screen's edge, its first column cut
            (84px at 768 wide, and under the rail to 1100, 2026-12-23). --%>
      <details class="dropdown dropdown-end static hidden sm:block" data-navbar-dropdown>
        <summary title={@label} class="btn btn-ghost gap-1 ps-2 pe-1 list-none">
          <.locale_mark flag_code={@flag_code} label={@label} />
          <.icon name="hero-chevron-down-solid" class="w-3 h-3" />
        </summary>

        <%!-- Four columns at most: "Espa\u00f1ol" and "Espa\u00f1ol (Espa\u00f1a)" truncate to
              the same string in five, which makes them impossible to tell apart.

              Deliberately not daisyUI's `menu menu-sm` like the sibling panels:
              `.menu li` is `display:flex` and its `> a` will not shrink below
              its content, so long labels ("Portugu\u00eas do Brasil") burst out of
              their grid track and over the next column. `menu` is built for a
              vertical list; this is a grid, and it only needs the surface. --%>
        <ul class="dropdown-content z-[100] mt-2 grid max-h-[70vh] w-[min(78vw,44rem)] grid-cols-3 gap-1 overflow-y-auto rounded-box bg-base-100 p-2 shadow-lg end-2 lg:grid-cols-4">
          <.locale_option :for={link <- @locale_links} link={link} locale={@locale} />
        </ul>
      </details>
    </div>
    """
  end

  attr :locale, :string, required: true
  attr :current_path, :string, default: nil
  attr :current_query, :string, default: ""
  attr :known_locales, :list, default: []

  @doc """
  The language sheet: along the bottom on a phone, like the in-page
  selector's, centred from `sm`. The phone's bar opens it, and from `sm` the
  menus' `language_item/1` where a host hides the bar's picker.

  Rendered by the shell **outside** `<header>`. It is `position: fixed`, and the
  header's `backdrop-blur` would make the header its containing block — the
  sheet would then pin to the header's box and open above the fold instead of
  along the bottom of the screen.
  """
  def language_modal(assigns) do
    assigns =
      assign(assigns,
        locale_links:
          locale_links(assigns.current_path, assigns.current_query, assigns.known_locales)
      )

    ~H"""
    <%!-- The checkbox is only a state holder — the visible labels toggle it.
          Without tabindex="-1" it is a Tab stop (daisyUI hides it with
          `opacity: 0`, not `display: none`), and on desktop it was the page's
          *first* one: an invisible control receiving focus. --%>
    <input
      type="checkbox"
      id="lang-modal"
      class="peer modal-toggle"
      tabindex="-1"
      aria-label={GamendWeb.HostLayouts.translate("Choose language")}
    />
    <%!-- `peer` + `content-visibility`: a closed daisyUI modal is only
          `visibility: hidden`, so its subtree is still laid out and every flag
          in it is fetched on page load for a sheet nobody opened. Skipping the
          subtree outright is what stops that; it renders normally the moment
          the toggle is checked. --%>
    <div
      class="modal modal-bottom sm:modal-middle z-[100] peer-[:not(:checked)]:[content-visibility:hidden]"
      role="dialog"
    >
      <div class="modal-box max-w-2xl p-3">
        <.pop_head
          title={GamendWeb.HostLayouts.translate("Language")}
          icon="hero-globe-alt-solid"
          for="lang-modal"
        />

        <%!-- Same rule as the in-page selector: fit as many tiles as there is
              room for, rather than a fixed column count that squeezes them:
              two on a phone, where three cut "Português (Brasil)" short. --%>
        <ul class="mt-3 grid max-h-[60vh] grid-cols-[repeat(auto-fit,minmax(8.5rem,1fr))] gap-1 overflow-y-auto">
          <.locale_option :for={link <- @locale_links} link={link} locale={@locale} />
        </ul>
      </div>
      <label class="modal-backdrop" for="lang-modal">
        {GamendWeb.HostLayouts.translate("Close")}
      </label>
    </div>
    """
  end

  attr :class, :any, default: nil

  @doc """
  The site language as a menu item (the reader's menu, the phone's menu),
  opening the language sheet (`language_modal/1`). Not drawn unless a host
  shows it (`[data-nav-language-item]`): one that hides the bar's picker
  (`[data-nav-language]`) where the bar is short of room.
  """
  def language_item(assigns) do
    ~H"""
    <li class={["hidden", @class]} data-nav-language-item>
      <label for="lang-modal" class="btn btn-ghost w-full justify-start cursor-pointer">
        <.icon name="hero-language-solid" class="w-4 h-4" />
        {GamendWeb.HostLayouts.translate("Choose language")}
      </label>
    </li>
    """
  end

  attr :link, :map, required: true
  attr :locale, :string, required: true

  # One row, shared by the dropdown and the sheet so they cannot drift apart.
  # `min-w-0` on both the item and the anchor: a grid track and a flex item each
  # default to min-content width, so without it the longest label ("Portugu\u00eas do
  # Brasil") pushes its column over the next one instead of letting `truncate` do
  # its job.
  #
  # One class a row (`gamend.css`, *Locale rows*): the row is ~30 locales
  # twice on every page, sent whole with each join; the retyped utilities
  # were ~4 KB of it.
  #
  # The current locale is a solid `bg-primary` with its paired content color:
  # the previous primary-tinted text on a primary-tinted fill fell below AA
  # contrast on themed hosts.
  defp locale_option(assigns) do
    ~H"""
    <li class="min-w-0 list-none">
      <%!-- `data-no-live-nav`: a language switch is the HTTP request that
            `LocalePath` reads (`?setlang=`, a new prefix). Moved over the
            socket, `/x?setlang=en` from an unprefixed page in another
            language would mount in the language being left. --%>
      <a
        href={@link.href}
        rel={@link[:rel]}
        data-no-live-nav
        aria-current={if(@link.locale == @locale, do: "true")}
        class={
          if(@link.locale == @locale,
            do: "locale-option locale-option-current",
            else: "locale-option"
          )
        }
      >
        <%!-- `deferred`: this row is in the document ~30 times over, in a
              dropdown and a sheet that are both closed. --%>
        <.flag
          :if={@link.flag_code}
          code={@link.flag_code}
          deferred
          class="locale-option-flag"
        />
        <span class="truncate">{@link.label}</span>
      </a>
    </li>
    """
  end

  attr :links, :list, default: []
  attr :current_path, :string, default: nil
  attr :inactive_class, :string, required: true

  attr :side, :boolean,
    default: false,
    doc: "`\"layout\": \"auto\"`: a sidebar link leaves the bar while the sidebar shows"

  defp main_nav_links(assigns) do
    assigns = assign(assigns, :marked, marked_links(assigns.links, assigns.current_path))

    ~H"""
    <%= for {entry, active?} <- @marked do %>
      <li class={@side && side_link?(entry) && "[[data-nav~=side]_&]:hidden"}>
        <.main_nav_link_item
          link={entry}
          active?={active?}
          current_path={@current_path}
          inactive_class={@inactive_class}
        />
      </li>
    <% end %>
    """
  end

  attr :links, :list, default: []
  attr :current_path, :string, default: nil
  attr :inactive_class, :string, required: true
  attr :group, :string, default: nil

  defp mobile_nav_links(assigns) do
    assigns = assign(assigns, :marked, marked_links(assigns.links, assigns.current_path))

    ~H"""
    <%= for {entry, active?} <- @marked do %>
      <li class="w-full">
        <.mobile_nav_link_item
          link={entry}
          active?={active?}
          current_path={@current_path}
          inactive_class={@inactive_class}
          group={@group}
        />
      </li>
    <% end %>
    """
  end

  attr :links, :list, default: []
  attr :current_path, :string, default: nil

  # Compact inline buttons for "mobile": "pinned" leaf links, shown left of the
  # hamburger. Icon + (possibly dynamic) label, no dropdown wrapping. A link
  # with an icon shows the icon alone, its label for a screen reader and on
  # hover: five pinned sections fit a phone's bar as icons, not as words. A
  # readonly entry (a coin balance) keeps its label: the number is the point.
  # An entry the host draws (`"render"`) is drawn as it draws it, `:pinned`.
  defp mobile_pinned_links(assigns) do
    ~H"""
    <%= for link <- @links do %>
      <%= if rendered?(link) do %>
        {link["render_fun"].(:pinned)}
      <% else %>
        <a
          href={if(inert?(link), do: nil, else: link["href"])}
          title={if(icon_only?(link), do: translate_label(link["label"]))}
          aria-disabled={if(inert?(link), do: "true")}
          data-motion-text={if(readonly?(link), do: "pop")}
          data-tone={tone(link)}
          class={
            cond do
              readonly?(link) ->
                "inline-flex items-center gap-1 px-2 pointer-events-none cursor-default"

              disabled?(link) ->
                "btn btn-ghost btn-sm gap-1 px-2 pointer-events-none cursor-default opacity-70"

              # The page's own link is `btn-primary` (or its tone's tint), as
              # on the desktop bar.
              true ->
                [
                  "btn btn-sm gap-1 px-2",
                  state_class(link, entry_active?(link, @current_path), "btn-ghost")
                ]
            end
          }
        >
          <.icon :if={link["icon"]} name={link["icon"]} class={icon_class(link)} />
          <span class={["text-sm font-semibold", icon_only?(link) && "sr-only"]}>
            {translate_label(link["label"])}
          </span>
          <.nav_badge entry={link} />
          <.count_pill count={link["count"]} status={link["status"]} />
        </a>
      <% end %>
    <% end %>
    """
  end

  # A leaf link (not a dropdown group) explicitly pinned outside the mobile menu.
  defp pinned_link?(entry) do
    Map.get(entry, "mobile") == "pinned" and not dropdown_entry?(entry)
  end

  # A link left out of the phone's tab bar (`tab_nav/1`).
  defp phone_hidden?(entry), do: Map.get(entry, "mobile") == "hidden"

  # A link that can be drawn as its icon (a phone's bar, or the desktop bar
  # without its labels): one with an icon that is not a readonly badge.
  defp icon_only?(entry), do: is_binary(entry["icon"]) and not readonly?(entry)

  attr :current_scope, :map, required: true
  attr :reader, :any, required: true, doc: "the signed-in user, `reader/2`'s"
  attr :current_path, :string, default: nil
  attr :notif_unread_count, :integer, default: 0
  attr :account_links, :list, default: []

  # Mobile account section: collapsible group headed by the user's name (like
  # the desktop user menu), over the account's rows (`account_rows/1`).
  defp mobile_account_menu(assigns) do
    active? =
      account_path_active?(assigns.current_path, "/users/settings") or
        account_path_active?(assigns.current_path, "/notifications") or
        account_path_active?(assigns.current_path, "/chat") or
        any_entry_active?(assigns.account_links, assigns.current_path)

    assigns =
      ChangeTracking.derive_all(assigns, [:account_links, :current_path, :current_scope],
        active?: active?,
        anonymous?: Scope.anonymous?(assigns.current_scope)
      )

    ~H"""
    <li class="w-full">
      <details open={@active?} name="mobile-nav" class="group w-full">
        <summary class={[
          "btn w-full justify-start pe-10 relative cursor-pointer list-none summary-no-marker",
          if(@active?, do: "btn-primary", else: "btn-ghost")
        ]}>
          <span class="flex min-w-0 items-center gap-2">
            <.player_card
              user={@reader}
              name={display_name(@reader)}
              size="sm"
              subtitle_class={if(@active?, do: nil, else: "text-muted")}
            />
            <.count_pill count={@notif_unread_count} class="ms-0.5" />
          </span>
          <.icon
            name="hero-chevron-down-solid"
            class="w-3 h-3 absolute end-4 group-open:rotate-180"
          />
        </summary>
        <ul class="mt-1">
          <.account_rows
            current_path={@current_path}
            notif_unread_count={@notif_unread_count}
            account_links={@account_links}
            anonymous?={@anonymous?}
          />
        </ul>
      </details>
    </li>
    """
  end

  attr :current_path, :string, default: nil
  attr :notif_unread_count, :integer, default: 0
  attr :account_links, :list, default: []
  attr :anonymous?, :boolean, default: false, doc: "a guest: Register and Log in for Log out"

  @doc """
  The account's rows, as `<li>`s for a menu, in the desktop account menu's
  order: Account, the config's `account_links`, Notifications, Chat (where
  the host routes it), the theme switch, then Log out, or Register and Log
  in for a guest. The phone's menu holds them under the
  reader's name; a host's own menu (a page heading's on a phone) may hold
  them too, so the account is one tap away where the navbar is not drawn.
  """
  def account_rows(assigns) do
    ~H"""
    <li class="w-full">
      <a
        href={lp(~p"/users/settings")}
        class={[
          "btn w-full justify-start",
          account_item_class(@current_path, "/users/settings")
        ]}
      >
        <.icon name="hero-user-circle-solid" class="w-4 h-4" />
        {GamendWeb.HostLayouts.translate("Account")}
      </a>
    </li>
    <.mobile_nav_links
      links={@account_links}
      current_path={@current_path}
      inactive_class="btn-ghost"
    />
    <li class="w-full">
      <a
        href={lp(~p"/notifications")}
        class={["btn w-full justify-start", account_item_class(@current_path, "/notifications")]}
      >
        <.icon name="hero-bell-solid" class="w-4 h-4" />
        {GamendWeb.HostLayouts.translate("Notifications")}
        <.count_pill count={@notif_unread_count} class="ms-0.5" />
      </a>
    </li>
    <li :if={GamendWeb.MountedRoutes.mounted?(~p"/chat")} class="w-full">
      <a
        href={lp(~p"/chat")}
        class={["btn w-full justify-start", account_item_class(@current_path, "/chat")]}
      >
        <.icon name="hero-chat-bubble-left-right-solid" class="w-4 h-4" />
        {GamendWeb.HostLayouts.translate("Chat")}
      </a>
    </li>
    <li class="mt-1 w-full">
      <div class="flex justify-start">
        <GamendWeb.HostLayouts.theme_toggle />
      </div>
    </li>
    <%= if @anonymous? do %>
      <li class="border-t border-base-300 mt-1 pt-1 w-full">
        <a href={lp(~p"/users/register")} class="btn btn-ghost w-full justify-start">
          <.icon name="hero-user-plus-solid" class="w-4 h-4" />
          {GamendWeb.HostLayouts.translate("Register")}
        </a>
      </li>
      <li class="w-full">
        <a href={lp(~p"/users/log_in")} class="btn btn-ghost w-full justify-start">
          <.icon name="hero-arrow-right-on-rectangle-solid" class="w-4 h-4" />
          {GamendWeb.HostLayouts.translate("Log in")}
        </a>
      </li>
    <% else %>
      <li class="border-t border-base-300 mt-1 pt-1 w-full">
        <.link
          href={~p"/users/log_out"}
          method="delete"
          class="btn btn-ghost w-full justify-start"
        >
          <.icon name="hero-arrow-left-on-rectangle-solid" class="w-4 h-4" />
          {GamendWeb.HostLayouts.translate("Log out")}
        </.link>
      </li>
    <% end %>
    """
  end

  defp account_path_active?(current_path, prefix), do: here?(current_path || "", prefix)

  defp account_item_class(current_path, prefix) do
    if account_path_active?(current_path, prefix), do: "btn-primary", else: "btn-ghost"
  end

  attr :link, :map, required: true
  attr :active?, :boolean, required: true, doc: "the page's own link (`marked_links/2`)"
  attr :current_path, :string, default: nil
  attr :inactive_class, :string, required: true

  defp main_nav_link_item(assigns) do
    icon_only? = icon_only?(assigns.link)

    # A label beside an icon goes where the bar is too narrow for it, and is
    # the tooltip then.
    assigns =
      ChangeTracking.derive_all(assigns, [:link],
        label_class: if(icon_only?, do: fit_label()),
        title: if(icon_only?, do: translate_label(assigns.link["label"]))
      )

    ~H"""
    <%= if dropdown_entry?(@link) do %>
      <details class="dropdown" data-navbar-dropdown>
        <summary
          title={@title}
          data-tone={tone(@link)}
          class={["btn list-none", state_class(@link, @active?, @inactive_class)]}
        >
          <.icon :if={@link["icon"]} name={@link["icon"]} class={icon_class(@link)} />
          <span class={@label_class}>{translate_label(@link["label"])}</span>
          <.count_pill count={@link["count"]} status={@link["status"]} />
          <.icon name="hero-chevron-down-solid" class="w-3 h-3" />
        </summary>
        <ul class="menu menu-sm dropdown-content mt-2 z-[1] p-2 shadow-lg bg-base-100 rounded-box w-64">
          <.dropdown_menu_entries entries={@link["items"]} current_path={@current_path} />
        </ul>
      </details>
    <% else %>
      <%= if rendered?(@link) do %>
        {@link["render_fun"].(:desktop)}
      <% else %>
        <a
          href={if(inert?(@link), do: nil, else: @link["href"])}
          target={if(@link["external"], do: "_blank", else: nil)}
          rel={if(@link["external"], do: "noopener noreferrer", else: nil)}
          aria-disabled={if(inert?(@link), do: "true")}
          data-motion-text={if(readonly?(@link), do: "pop")}
          data-tone={tone(@link)}
          title={@title}
          class={
            cond do
              readonly?(@link) ->
                "inline-flex items-center gap-2 px-2 pointer-events-none cursor-default"

              disabled?(@link) ->
                ["btn pointer-events-none cursor-default opacity-70", @inactive_class]

              true ->
                ["btn", state_class(@link, @active?, @inactive_class)]
            end
          }
        >
          <.icon :if={@link["icon"]} name={@link["icon"]} class={icon_class(@link)} />
          <span class={@label_class}>{translate_label(@link["label"])}</span>
          <.nav_badge entry={@link} />
          <.count_pill count={@link["count"]} status={@link["status"]} />
        </a>
      <% end %>
    <% end %>
    """
  end

  attr :link, :map, required: true
  attr :active?, :boolean, required: true, doc: "the page's own link (`marked_links/2`)"
  attr :current_path, :string, default: nil
  attr :inactive_class, :string, required: true

  # `group` is the top-level groups' shared `<details name>`: the browser keeps
  # one of them open, so opening Social closes Learn and the rest stay on a
  # phone's screen. Nested groups get none — one sharing its parent's name
  # would close the parent it sits in.
  attr :group, :string, default: nil

  defp mobile_nav_link_item(assigns) do
    ~H"""
    <%= if dropdown_entry?(@link) do %>
      <details open={@active?} name={@group} class="group w-full">
        <summary
          data-tone={tone(@link)}
          class={[
            "btn w-full justify-start pe-10 relative cursor-pointer list-none summary-no-marker",
            state_class(@link, @active?, @inactive_class)
          ]}
        >
          <span class="flex items-center gap-2">
            <.icon :if={@link["icon"]} name={@link["icon"]} class={icon_class(@link)} />
            <span>{translate_label(@link["label"])}</span>
            <.count_pill count={@link["count"]} status={@link["status"]} />
          </span>
          <.icon
            name="hero-chevron-down-solid"
            class="w-3 h-3 absolute end-4 group-open:rotate-180"
          />
        </summary>
        <ul class="mt-1">
          <.mobile_nav_links
            links={@link["items"]}
            current_path={@current_path}
            inactive_class={@inactive_class}
          />
        </ul>
      </details>
    <% else %>
      <%= if rendered?(@link) do %>
        {@link["render_fun"].(:menu)}
      <% else %>
        <a
          href={if(inert?(@link), do: nil, else: @link["href"])}
          target={if(@link["external"], do: "_blank", else: nil)}
          rel={if(@link["external"], do: "noopener noreferrer", else: nil)}
          aria-disabled={if(inert?(@link), do: "true")}
          data-motion-text={if(readonly?(@link), do: "pop")}
          data-tone={tone(@link)}
          class={
            cond do
              readonly?(@link) ->
                "inline-flex items-center gap-2 px-2 w-full pointer-events-none cursor-default"

              disabled?(@link) ->
                [
                  "btn w-full justify-start pointer-events-none cursor-default opacity-70",
                  @inactive_class
                ]

              true ->
                ["btn w-full justify-start", state_class(@link, @active?, @inactive_class)]
            end
          }
        >
          <.icon :if={@link["icon"]} name={@link["icon"]} class={icon_class(@link)} />
          {translate_label(@link["label"])}
          <.nav_badge entry={@link} />
          <.count_pill count={@link["count"]} status={@link["status"]} />
        </a>
      <% end %>
    <% end %>
    """
  end

  attr :entries, :list, default: []
  attr :current_path, :string, default: nil

  defp dropdown_menu_entries(assigns) do
    assigns = assign(assigns, :marked, marked_links(assigns.entries, assigns.current_path))

    ~H"""
    <%= for {entry, active?} <- @marked do %>
      <.dropdown_menu_entry entry={entry} active?={active?} current_path={@current_path} />
    <% end %>
    """
  end

  attr :entry, :map, required: true
  attr :active?, :boolean, required: true, doc: "the page's own entry (`marked_links/2`)"
  attr :current_path, :string, default: nil

  defp dropdown_menu_entry(assigns) do
    ~H"""
    <%= if dropdown_entry?(@entry) do %>
      <li>
        <details open={@active?}>
          <summary data-tone={tone(@entry)} class={[if(@active?, do: "menu-active", else: "")]}>
            <.icon :if={@entry["icon"]} name={@entry["icon"]} class={icon_class(@entry)} />
            {translate_label(@entry["label"])}
            <.count_pill count={@entry["count"]} status={@entry["status"]} />
          </summary>
          <ul>
            <.dropdown_menu_entries entries={@entry["items"]} current_path={@current_path} />
          </ul>
        </details>
      </li>
    <% else %>
      <li>
        <a
          href={if(inert?(@entry), do: nil, else: @entry["href"])}
          target={if(@entry["external"], do: "_blank", else: nil)}
          rel={if(@entry["external"], do: "noopener noreferrer", else: nil)}
          aria-disabled={if(inert?(@entry), do: "true")}
          data-tone={tone(@entry)}
          class={[
            if(@active?, do: "menu-active", else: ""),
            if(inert?(@entry), do: "pointer-events-none cursor-default"),
            if(disabled?(@entry), do: "opacity-70")
          ]}
        >
          <.icon :if={@entry["icon"]} name={@entry["icon"]} class={icon_class(@entry)} />
          {translate_label(@entry["label"])}
          <.nav_badge entry={@entry} />
          <.count_pill count={@entry["count"]} status={@entry["status"]} />
        </a>
      </li>
    <% end %>
    """
  end

  @prepared_keys [
    :primary_links,
    :guest_links,
    :authenticated_links,
    :account_links,
    :tab_links,
    :side?,
    :auto?,
    :sizes?,
    :menu_button
  ]

  @doc """
  The navigation's links resolved for one render: their counts, hrefs and
  the entries a host draws. The shell resolves them once and hands them to
  its five navs (`prepared`); resolved by each, a page counted its quests,
  read the wallet and looked up the reader's languages five times a render.
  """
  @spec prepare(map()) :: map()
  def prepare(assigns), do: assigns |> prepare_navigation_assigns() |> Map.take(@prepared_keys)

  # Each of the shell's lists, marked changed only when it is another list
  # than at the last render (the shell hands the links it had then with the
  # new ones, `HostLayoutShell.assign_nav/1`): a coin spent changes the list
  # with the wallet in it and no other.
  defp navigation_assigns(%{prepared: prepared} = assigns) when is_map(prepared) do
    Enum.reduce(@prepared_keys, assigns, fn key, acc ->
      ChangeTracking.derive(acc, key, [prepared: [key]], Map.fetch!(prepared, key))
    end)
  end

  defp navigation_assigns(assigns), do: prepare_navigation_assigns(assigns)

  defp prepare_navigation_assigns(assigns) do
    scope = assigns.current_scope
    auth_level = auth_level(Scope.user(scope))

    entries = fn key, default_auth ->
      assigns.navigation
      |> section_entries(key, auth_level, default_auth, scope)
      |> Enum.map(&resolve_entry_count(&1, scope))
      |> Enum.map(&resolve_entry_status(&1, scope))
      |> Enum.map(&resolve_entry_href(&1, scope, assigns[:current_path], assigns[:locale]))
      |> Enum.map(&resolve_entry_render(&1, scope, assigns[:current_path], assigns[:nav_key]))
      |> Enum.map(&resolve_entry_mark(&1, scope, assigns[:current_path], assigns[:nav_key]))
    end

    assign(assigns,
      primary_links: entries.(NavLinkGroup.primary_links(), NavAuth.any()),
      guest_links: entries.(NavLinkGroup.guest_links(), NavAuth.unauthenticated()),
      authenticated_links: entries.(NavLinkGroup.authenticated_links(), NavAuth.authenticated()),
      account_links: entries.(NavLinkGroup.account_links(), NavAuth.authenticated()),
      tab_links: tab_links(assigns.navigation, scope, assigns[:current_path]),
      side?: side_layout?(assigns.navigation),
      auto?: auto_layout?(assigns.navigation),
      sizes?: nav_sizes(assigns.navigation) != nil,
      menu_button: Map.get(assigns.navigation, "menu_button", "menu")
    )
  end

  attr :current_scope, :any, default: nil
  attr :current_path, :string, default: nil

  attr :nav_key, :any,
    default: nil,
    doc: "what a page passes its layout: a change in it draws the counts again"

  @doc """
  The pages of the page's own navbar link, as a row of tabs (a link's
  `"pages"`: entries as the navbar's, each a `"label"` and an `"href"`, with
  an `"icon"`, a `"count"`, `"active"` prefixes and `"match"` where it has
  them). A link that stands for several pages (a host's Rewards: quests, a
  season's pass, the leaderboards) names them there, and each of those
  pages draws this under its heading: the same row on all of them, the
  page's own tab lit, each with what waits on it. Nothing on a page under
  no such link, so a page of core's draws it whatever the host.
  """
  def page_tabs(assigns) do
    assigns =
      GamendWeb.ChangeTracking.derive_all(assigns, [:current_scope, :current_path, :nav_key],
        tabs: page_links(assigns.current_scope, assigns.current_path)
      )

    ~H"""
    <nav :if={@tabs != []} class="page-tabs" data-page-tabs>
      <a
        :for={{tab, active?} <- @tabs}
        href={tab["href"]}
        data-tone={tone(tab)}
        aria-current={if active?, do: "page"}
        class={["page-tab", active? && "page-tab-on"]}
      >
        <.icon :if={tab["icon"]} name={tab["icon"]} class="size-4 shrink-0" />
        <span class="truncate">{translate_label(tab["label"])}</span>
        <.count_pill count={tab["count"]} />
      </a>
    </nav>
    """
  end

  # The `"pages"` of the link the page is under, each with whether it is the
  # page's own (`marked_links/2`), its count read and its href resolved for
  # the reader; none where no link's pages hold the page.
  defp page_links(scope, current_path) do
    locale = GamendWeb.HostLayouts.current_locale()

    locale
    |> GamendWeb.HostLayouts.navigation()
    |> Map.values()
    |> Enum.filter(&is_list/1)
    |> Enum.concat()
    |> Enum.flat_map(&[&1 | List.wrap(&1["items"])])
    |> Enum.find_value([], fn
      %{"pages" => [_ | _] = pages} ->
        pages = pages |> GamendWeb.HostLayouts.localize_hrefs(locale) |> visible_pages(scope)

        if Enum.any?(pages, &link_active?(&1, current_path)), do: pages

      _link ->
        nil
    end)
    |> Enum.map(&resolve_entry_count(&1, scope))
    |> Enum.map(&resolve_entry_href(&1, scope, current_path, locale))
    |> marked_links(current_path)
  end

  # A link's `"pages"` this reader has.
  defp visible_pages(pages, scope) do
    auth_level = auth_level(Scope.user(scope))

    pages
    |> Enum.map(&normalize_navigation_entry(&1, auth_level, NavAuth.any(), scope))
    |> Enum.reject(&is_nil/1)
  end

  # The navigation's `"tabs"`: a `{Module.fun}` token whose function, given
  # the scope and the current path, answers the links a phone's tab bar
  # draws on this page in place of the primary ones (`tab_nav/1`): a page
  # with tabs of its own, which a phone has no second row for. Each is an
  # entry as the config writes one (`"label"`, `"href"` as the page would
  # link it, `"icon"`, `"tone"`, `"active"`, `"match"`). Anything but a list
  # of them (nil, on every other page) keeps the primary links.
  defp tab_links(%{"tabs" => "{" <> _ = token}, scope, current_path) do
    case call_token(token, [scope, current_path]) do
      [_ | _] = entries -> Enum.filter(entries, &valid_link?/1)
      _ -> nil
    end
  end

  defp tab_links(_navigation, _scope, _current_path), do: nil

  @doc """
  Whether the host's navigation is the sidebar (`"layout": "sidebar"`):
  `side_nav/1` from `md` up, the bar below it.
  """
  def side_layout?(navigation) when is_map(navigation),
    do: Map.get(navigation, "layout") == NavLayout.sidebar()

  def side_layout?(_navigation), do: false

  @doc """
  Whether the host's navigation is the bar while it fits, else the sidebar
  (`"layout": "auto"`, 2026-10-23): every link in the bar where one of its
  stages fits the window, and where none does, the sidebar from `md` up and
  the tab bar below it, the bar keeping the rest. `navbar_fit.js` decides,
  and says so with `side` in `<html data-nav>`; every part that shows with
  the sidebar shows under `[data-nav~=side]`, not a breakpoint alone.
  """
  def auto_layout?(navigation) when is_map(navigation),
    do: Map.get(navigation, "layout") == NavLayout.auto()

  def auto_layout?(_navigation), do: false

  @doc """
  The auto layout's fixed table (`"sizes"`, 2026-11-25): what the
  navigation is from each window width on, as `<html data-nav-sizes>`
  carries it to the scripts that run before the first paint
  (`"0:rail 1536:sidebar"`), widths ascending. The window's width then
  decides between the bar and the sidebar, and whether the sidebar opens
  (`GamendWeb.NavSize`), instead of a measure of whether the bar fits;
  the bar still fits its own stages. nil without a table, or in another
  layout. In the config JSON:

      "layout": "auto",
      "sizes": {"0": "rail", "1536x820": "sidebar"}

  A row may ask for a height too (`"1536x820"`, 2026-12-23): the mode from
  that width on only in a window that tall, the row before it in a shorter
  one. The open sidebar's links need the host's own height (its groups, a
  card over them), and a short window cut the last of them.

  A size that is not whole numbers, or a mode that is not one of
  `NavSize`'s, is left out.
  """
  def nav_sizes(%{"sizes" => sizes} = navigation) when is_map(sizes) do
    rows =
      for {from, mode} <- sizes,
          mode in NavSize.all(),
          {width, height} <- [nav_size(to_string(from))] do
        {width, height, mode}
      end

    if auto_layout?(navigation) and rows != [] do
      rows
      |> Enum.sort()
      |> Enum.map_join(" ", fn
        {width, 0, mode} -> "#{width}:#{mode}"
        {width, height, mode} -> "#{width}x#{height}:#{mode}"
      end)
    end
  end

  def nav_sizes(_navigation), do: nil

  # A row's size: `"1536"`, or `"1536x820"` with the height it asks for.
  defp nav_size(from) do
    case Enum.map(String.split(from, "x"), &Integer.parse/1) do
      [{width, ""}] when width >= 0 -> {width, 0}
      [{width, ""}, {height, ""}] when width >= 0 and height >= 0 -> {width, height}
      _other -> nil
    end
  end

  @doc """
  The icons of the sidebar's links (and the tab bar's, its phone form), as
  the files their `hero-*` classes mask (`GamendWeb.Icons.class_path/1`),
  for the root layout's `<link rel="preload">`s. A mask's file is asked for
  only once the stylesheet is in and the page laid out, so a first visit
  painted the sidebar with no icons and they came a round trip later (host,
  2026-11-21). A link the tab bar leaves out (`"mobile": "hidden"`) is
  preloaded from `md` up only (`media`), as only the sidebar draws it.
  None for a bar layout: its links are in a closed menu on a phone.
  """
  @spec shell_icons(map() | nil, Scope.t() | nil) :: [
          %{href: String.t(), media: String.t() | nil}
        ]
  def shell_icons(navigation, scope) when is_map(navigation) do
    if side_layout?(navigation) or auto_layout?(navigation) do
      links =
        navigation
        |> section_entries(
          NavLinkGroup.primary_links(),
          auth_level(Scope.user(scope)),
          NavAuth.any(),
          scope
        )
        |> Enum.filter(&(side_link?(&1) and is_binary(&1["icon"])))

      on_phone = for link <- links, not phone_hidden?(link), into: MapSet.new(), do: link["icon"]

      for icon <- links |> Enum.map(& &1["icon"]) |> Enum.uniq(),
          href = GamendWeb.Icons.class_path(icon),
          do: %{href: href, media: if(!MapSet.member?(on_phone, icon), do: "(min-width: 48rem)")}
    else
      []
    end
  end

  def shell_icons(_navigation, _scope), do: []

  # What the sidebar draws: a plain link. A group, an entry the host draws
  # and a readonly badge stay in the bar.
  defp side_link?(entry),
    do: not dropdown_entry?(entry) and not rendered?(entry) and not readonly?(entry)

  # An entry the host draws in the sidebar alone (`"place": "side"`).
  defp side_only?(entry), do: rendered?(entry) and Map.get(entry, "place") == "side"

  # An entry's `"count"`: a `{Module.fun}` token that resolves to a number of
  # things waiting for the viewer there (quests to claim), drawn as the same
  # pill as the unread notifications. A group shows its items' total, so a
  # count inside a closed dropdown still shows on the dropdown. Resolved here
  # and not in `section_entries/5`, which `flat_links/2` shares: a search
  # index has no use for the numbers and should not pay for them.
  defp resolve_entry_count(%{"items" => items} = entry, scope) when is_list(items) do
    items = Enum.map(items, &resolve_entry_count(&1, scope))

    entry
    |> Map.put("items", items)
    |> Map.put("count", Enum.sum(Enum.map(items, &Map.get(&1, "count", 0))))
  end

  # A link's `"pages"` (`page_tabs/1`): its count is theirs added, each read
  # once here, and its href leads to the first with something waiting, its
  # own where none has. A `"count"` of the link's own is read as any other's.
  defp resolve_entry_count(%{"pages" => [_ | _] = pages} = entry, scope)
       when not is_map_key(entry, "count") do
    pages = pages |> visible_pages(scope) |> Enum.map(&resolve_entry_count(&1, scope))
    waiting = Enum.find(pages, %{}, &(Map.get(&1, "count", 0) > 0))

    Map.merge(entry, %{
      "count" => pages |> Enum.map(&Map.get(&1, "count", 0)) |> Enum.sum(),
      "href" => waiting["href"] || entry["href"]
    })
  end

  defp resolve_entry_count(%{"count" => token} = entry, scope) when is_binary(token) do
    count =
      case token |> resolve_dynamic_tokens(scope) |> String.trim() |> Integer.parse() do
        {n, ""} when n > 0 -> n
        _ -> 0
      end

    Map.put(entry, "count", count)
  end

  defp resolve_entry_count(entry, _scope), do: Map.delete(entry, "count")

  # A status that is not an icon: daisyUI's spinner (`app.js` draws it too).
  # literal-ok: the one value a status may hold besides a heroicon name
  @status_spinner "spinner"

  # An entry's `"status"`: a `{Module.fun}` token whose function, given the
  # scope, says what goes on there for the viewer (a game's search running):
  # a heroicon name (`"hero-..."`) or `"spinner"` (daisyUI's, for something
  # running), or `{icon, label}` with the words a
  # screen reader says and a hover shows (a msgid, translated here), or
  # `{icon, label, deadline}` with a clock beside the icon running down to
  # `deadline` (Unix ms: a test's time left, `nav_clock.js`). Drawn
  # where a count would be, while there is none; with nothing to say the
  # place is kept, hidden. Resolved to `%{"key", "icon", "label",
  # "deadline"}`, `key` the entry's own label as configured: a page's
  # `nav_status` event names it (`app.js`, pushed by a host's view), and
  # only that link's copies change, with no redraw.
  defp resolve_entry_status(%{"items" => items} = entry, scope) when is_list(items),
    do: Map.put(entry, "items", Enum.map(items, &resolve_entry_status(&1, scope)))

  defp resolve_entry_status(%{"status" => "{" <> _ = token} = entry, scope) do
    {icon, label, deadline} =
      case call_token(token, [scope]) do
        {icon, label, deadline}
        when is_binary(icon) and is_binary(label) and is_integer(deadline) ->
          {status_icon(icon), translate_label(label), deadline}

        {icon, label} when is_binary(icon) and is_binary(label) ->
          {status_icon(icon), translate_label(label), nil}

        icon when is_binary(icon) ->
          {status_icon(icon), nil, nil}

        _ ->
          {"", nil, nil}
      end

    Map.put(entry, "status", %{
      "key" => entry["label"],
      "icon" => icon,
      "label" => label,
      "deadline" => if(icon != "", do: deadline)
    })
  end

  defp resolve_entry_status(entry, _scope), do: Map.delete(entry, "status")

  # A status's icon as drawn: a heroicon, the spinner, or none.
  defp status_icon("hero-" <> _ = icon), do: icon
  defp status_icon(@status_spinner), do: @status_spinner
  defp status_icon(_icon), do: ""

  # The glyph inside a status chip: the spinner's classes, or the icon's.
  defp status_glyph_class(@status_spinner), do: "loading loading-spinner loading-xs"
  defp status_glyph_class(icon), do: [icon, "size-3.5 shrink-0"]

  # An entry's `"href"` as a `{Module.fun}` token: the function is given the
  # scope and the current path (arity 2) and answers the path to link, which
  # then takes the reader's locale prefix the way a configured path does. For
  # a link whose target depends on the reader: a host's "Word games" that
  # opens the language the reader is on, or the one they opened last. A
  # group's items resolve too. Resolved here, beside the counts, for the
  # same reason: a search index has no reader to resolve them for.
  defp resolve_entry_href(%{"items" => items} = entry, scope, current_path, locale)
       when is_list(items) do
    Map.put(entry, "items", Enum.map(items, &resolve_entry_href(&1, scope, current_path, locale)))
  end

  defp resolve_entry_href(%{"href" => "{" <> _ = token} = entry, scope, current_path, locale) do
    href =
      case resolve_token(token, [scope, current_path]) do
        "" -> "/"
        path -> GamendWeb.HostLayouts.localized_href(path, locale)
      end

    Map.put(entry, "href", href)
  end

  defp resolve_entry_href(entry, _scope, _current_path, _locale), do: entry

  # An entry's `"render"`: a `{Module.fun}` token naming a host function
  # component that draws the whole entry (a wallet of two balances, each a
  # link), given `%{scope, current_path, variant}`: `:desktop` on the wide
  # bar, `:pinned` in a phone's bar (`"mobile": "pinned"`), `:menu` in its
  # menu. The host owns the markup, the bar where it goes. Resolved here
  # into a function of the variant, since the three places draw one entry;
  # a token that names nothing draws nothing. A `"label"` is still required
  # (`valid_link?/1`), and `"readonly": true` keeps it out of the search
  # index (`flat_links/2`), since it is not a place to go.
  # `nav_key` rides in the closure on purpose: two closures over the same
  # values are equal, so an entry whose function captured only the scope and
  # the path never read as changed, and the bar kept the first render (a
  # wallet's km stood still after the round that earned them). With the
  # page's `nav_key` captured, the entry changes when it does.
  defp resolve_entry_render(%{"render" => "{" <> _ = token} = entry, scope, current_path, nav_key) do
    Map.put(entry, "render_fun", draws(token, scope, current_path, nav_key))
  end

  defp resolve_entry_render(entry, _scope, _current_path, _nav_key), do: entry

  # An entry's `"mark"`, resolved as its `"render"` is.
  defp resolve_entry_mark(%{"mark" => "{" <> _ = token} = entry, scope, current_path, nav_key),
    do: Map.put(entry, "mark_fun", draws(token, scope, current_path, nav_key))

  defp resolve_entry_mark(entry, _scope, _current_path, _nav_key), do: entry

  # A token's component as a function of the variant.
  defp draws(token, scope, current_path, nav_key) do
    fn variant ->
      render_token(token, %{
        scope: scope,
        current_path: current_path,
        variant: variant,
        nav_key: nav_key
      })
    end
  end

  defp marked(%{"mark_fun" => mark}, variant) when is_function(mark, 1), do: mark.(variant)
  defp marked(_link, _variant), do: nil

  # What a token's component draws; nil with none to call.
  defp render_token(token, assigns) do
    case call_token(token, [assigns]) do
      "" -> nil
      drawn -> drawn
    end
  end

  defp rendered?(entry), do: is_function(Map.get(entry, "render_fun"), 1)

  defp section_entries(navigation, key, auth_level, default_auth, scope) do
    navigation
    |> Map.get(key, [])
    |> Enum.map(&normalize_navigation_entry(&1, auth_level, default_auth, scope))
    |> Enum.reject(&is_nil/1)
  end

  defp normalize_navigation_entry(%{"items" => items} = entry, auth_level, default_auth, scope)
       when is_list(items) do
    visible_items =
      items
      |> Enum.map(&normalize_navigation_entry(&1, auth_level, default_auth, scope))
      |> Enum.reject(&is_nil/1)

    if valid_group?(entry) and visible_items != [] and
         link_visible?(entry, auth_level, default_auth) do
      entry
      |> Map.put("items", visible_items)
      |> resolve_entry_label(scope)
    end
  end

  defp normalize_navigation_entry(entry, auth_level, default_auth, scope) do
    if valid_link?(entry) and link_visible?(entry, auth_level, default_auth) and
         shown?(entry, scope) do
      resolve_entry_label(entry, scope)
    end
  end

  # An entry's `"show"`: a `{Module.fun}` token whose function, given the
  # scope, says whether the link is drawn for this reader (a host that opens
  # its links one by one as a player gets to them). Only `false` hides it;
  # no token, or an answer that is not a boolean, shows it.
  defp shown?(%{"show" => "{" <> _ = token}, scope) do
    call_token(token, [scope]) != false
  end

  defp shown?(_entry, _scope), do: true

  # Resolves {Module.Func} tokens in a nav entry's label. Each token calls the
  # named function (arity 1, given the current scope) and substitutes its
  # stringified result; the config is host-authored, and resolution is guarded
  # (only already-loaded module/atoms, failures render as empty). Labels
  # without a token are untouched (translation happens later at render).
  defp resolve_entry_label(%{"label" => label} = entry, scope) when is_binary(label) do
    if String.contains?(label, "{") do
      Map.put(entry, "label", resolve_dynamic_tokens(label, scope))
    else
      entry
    end
  end

  defp resolve_entry_label(entry, _scope), do: entry

  defp resolve_dynamic_tokens(label, scope) do
    Regex.replace(~r/\{([^{}]+)\}/, label, fn _match, token ->
      resolve_token(token, [scope])
    end)
  end

  # `args` is what the provider is called with: the scope for a label or a
  # count, the scope and the current path for an href.
  defp resolve_token(token, args) do
    case call_token(token, args) do
      value when is_binary(value) or is_number(value) or is_atom(value) -> to_string(value)
      _ -> ""
    end
  end

  # The provider's answer as it is (`""` when there is none to call), from
  # a token with its braces or without.
  defp call_token(token, args) do
    {fun_str, mod_parts} =
      token
      |> String.trim()
      |> String.trim("{")
      |> String.trim("}")
      |> String.trim()
      |> String.split(".")
      |> List.pop_at(-1)

    # Build + load the module rather than String.to_existing_atom: the provider
    # module is named only in trusted config (never referenced as a literal in
    # code), so its atom/beam may not be loaded yet in this process.
    with false <- mod_parts == [],
         module = Module.concat(mod_parts),
         true <- Code.ensure_loaded?(module),
         fun = String.to_atom(fun_str),
         true <- function_exported?(module, fun, length(args)) do
      apply(module, fun, args)
    else
      _ -> ""
    end
  rescue
    _ -> ""
  catch
    _, _ -> ""
  end

  defp valid_group?(%{"label" => label, "items" => items}) do
    is_binary(label) and label != "" and is_list(items)
  end

  defp valid_group?(_entry), do: false

  defp valid_link?(%{"label" => label} = entry) do
    is_binary(label) and label != "" and
      (inert?(entry) or (is_binary(entry["href"]) and entry["href"] != ""))
  end

  defp valid_link?(_link), do: false

  # A display-only item ("readonly": true) renders as a non-interactive badge
  # (icon + label, no href/click) — e.g. a live status/value indicator. It
  # carries `data-motion-text="pop"`: a host's motion script plays a pop when
  # its value changes on the page (a coin balance a claim or a purchase
  # moved); without one the attribute does nothing.
  defp readonly?(entry), do: Map.get(entry, "readonly") == true

  # A link to something announced and not there yet ("disabled": true): drawn
  # as the link, never followed, usually with a `"badge"` ("Coming soon").
  @doc false
  def disabled?(entry), do: Map.get(entry, "disabled") == true

  defp inert?(entry), do: readonly?(entry) or disabled?(entry)

  attr :entry, :map, required: true

  @doc """
  An entry's `"badge"`: a short tag after its label ("Pro", "Coming soon").
  Shared by the nav and the footer.
  """
  def nav_badge(assigns) do
    ~H"""
    <span
      :if={is_binary(@entry["badge"]) and @entry["badge"] != ""}
      class="badge badge-xs badge-primary whitespace-nowrap"
    >
      {translate_label(@entry["badge"])}
    </span>
    """
  end

  attr :count, :any, default: 0

  attr :status, :map,
    default: nil,
    doc: "`%{\"key\", \"icon\", \"label\", \"deadline\"}` (`resolve_entry_status/2`)"

  attr :class, :string, default: nil

  # The red number on the nav: unread notifications, an entry's `"count"`
  # (quests to claim). Nothing at zero. With no number, an entry's
  # `"status"` icon in the same place, in the link's own tone (its
  # `data-nav-status` the entry's key, hidden while empty, named by its
  # label when it has one). Its colours are a host's to set (`gamend.css`
  # `.nav-status`). A status with a `deadline` is a pill with the time left
  # beside its icon, drawn as it stands now so the first paint is its size,
  # and run down by the browser's frames (`nav_clock.js`; `data-nav-now`,
  # the server's time when drawn, so a clock off by minutes reads the same).
  defp count_pill(assigns) do
    deadline = is_map(assigns.status) && assigns.status["deadline"]

    # The server's time only with a clock to run: a pill with none keeps
    # `now` nil, so its redraws send nothing new.
    assigns =
      if is_integer(deadline) do
        now = System.system_time(:millisecond)
        assign(assigns, deadline: deadline, now: now, clock: clock_text(deadline - now))
      else
        assign(assigns, deadline: nil, now: nil, clock: nil)
      end

    ~H"""
    <span
      :if={is_integer(@count) and @count > 0}
      class={[
        "inline-flex items-center justify-center min-w-[1.25rem] h-5 px-1 text-xs font-bold rounded-full bg-error text-error-content",
        @class
      ]}
    >
      {@count}
    </span>
    <span
      :if={!(is_integer(@count) and @count > 0) and is_map(@status)}
      data-nav-status={@status["key"]}
      data-nav-deadline={@deadline}
      data-nav-now={@deadline && @now}
      hidden={@status["icon"] == ""}
      role="img"
      aria-label={@status["label"]}
      title={@status["label"]}
      class={[
        "nav-status inline-flex items-center justify-center h-5 rounded-full",
        if(@deadline, do: "nav-status-clock gap-0.5 ps-1 pe-1.5", else: "w-5"),
        @class
      ]}
    >
      <span class={status_glyph_class(@status["icon"])} aria-hidden="true"></span>
      <span
        :if={@deadline}
        data-nav-clock
        class="text-[0.6875rem] font-bold leading-none tabular-nums"
        aria-hidden="true"
      >
        {@clock}
      </span>
    </span>
    """
  end

  # `m:ss` of `ms` left, never below 0:00 (`nav_clock.js` draws the same).
  defp clock_text(ms) do
    seconds = max(0, div(ms + 999, 1000))

    "#{div(seconds, 60)}:#{seconds |> rem(60) |> Integer.to_string() |> String.pad_leading(2, "0")}"
  end

  @doc """
  Whether `entry` should be shown to a viewer with this `current_scope`.

  Same `"auth"` convention the nav uses (`"any"`, `"unauthenticated"`,
  `"authenticated"`, `"admin"`, or `"admin_only": true`), exposed so the footer
  filters identically — a link to a page the viewer cannot open is a link to an
  error page.
  """
  @spec entry_visible?(map(), map() | nil) :: boolean()
  def entry_visible?(entry, current_scope) do
    link_visible?(entry, auth_level(Scope.user(current_scope)), NavAuth.any())
  end

  @doc """
  Every navigation destination this viewer can reach, as a flat list.

  What the nav renders as four sections of groups and leaves, the search
  palette needs as rows: `%{title, href, group}`, where `group` is the
  dropdown the link lives in, or nil for a top-level link.

  It goes through `section_entries/5` rather than `entry_visible?/2` because
  each section has its own default for an entry that does not declare `auth` —
  an account link with no `auth` is for signed-in readers, and filtering it
  with the public "any" default would offer admin pages to a stranger.

  Dynamic `{Module.fn}` labels resolve the way the nav resolves them; one that
  resolves to nothing is dropped, as is a `readonly` badge or a `disabled`
  ("coming soon") link. None of them is a place you can go.
  """
  @spec flat_links(map(), map() | nil) :: [
          %{title: String.t(), href: String.t(), group: String.t() | nil}
        ]
  def flat_links(navigation, current_scope) when is_map(navigation) do
    auth_level = auth_level(Scope.user(current_scope))

    [
      {NavLinkGroup.primary_links(), NavAuth.any()},
      {NavLinkGroup.guest_links(), NavAuth.unauthenticated()},
      {NavLinkGroup.authenticated_links(), NavAuth.authenticated()},
      {NavLinkGroup.account_links(), NavAuth.authenticated()}
    ]
    |> Enum.flat_map(fn {key, default_auth} ->
      navigation
      |> section_entries(key, auth_level, default_auth, current_scope)
      |> Enum.flat_map(&flatten_entry(&1, nil))
    end)
  end

  def flat_links(_navigation, _current_scope), do: []

  defp flatten_entry(%{"items" => items} = entry, _group) when is_list(items) do
    group = label_presence(entry)

    Enum.flat_map(items, &flatten_entry(&1, group))
  end

  defp flatten_entry(entry, group) do
    href = Map.get(entry, "href")
    title = label_presence(entry)

    if inert?(entry) or is_nil(title) or not (is_binary(href) and href != "") do
      []
    else
      [%{title: title, href: href, group: group}]
    end
  end

  defp label_presence(entry) do
    case entry |> Map.get("label") |> translate_label() do
      label when is_binary(label) ->
        case String.trim(label) do
          "" -> nil
          trimmed -> trimmed
        end

      _ ->
        nil
    end
  end

  defp link_visible?(link, auth_level, default_auth) do
    required = required_auth(link, default_auth)

    case {required, auth_level} do
      {NavAuth.any(), _} -> true
      {NavAuth.unauthenticated(), :unauthenticated} -> true
      {NavAuth.authenticated(), :authenticated} -> true
      {NavAuth.authenticated(), :admin} -> true
      {NavAuth.admin(), :admin} -> true
      _ -> false
    end
  end

  defp required_auth(entry, default_auth) do
    auth = Map.get(entry, "auth") || Map.get(entry, :auth)

    cond do
      Map.get(entry, "admin_only") == true or Map.get(entry, :admin_only) == true ->
        NavAuth.admin()

      is_binary(auth) ->
        auth

      is_atom(auth) and not is_nil(auth) ->
        Atom.to_string(auth)

      true ->
        default_auth
    end
  end

  defp auth_level(%{is_admin: true}), do: :admin
  defp auth_level(%{}), do: :authenticated
  defp auth_level(_), do: :unauthenticated

  defp any_entry_active?(entries, current_path) do
    Enum.any?(entries, &entry_active?(&1, current_path))
  end

  defp entry_active?(%{"items" => items}, current_path) when is_list(items) do
    Enum.any?(items, &entry_active?(&1, current_path))
  end

  defp entry_active?(entry, current_path), do: link_active?(entry, current_path)

  # Siblings in one menu can both match: `/docs` and `/docs/reference` each
  # start `/docs/reference/body2d`. Lighting both says the reader is in two
  # places, so among one list's links only the longest match is active. A
  # group is active when anything under it is, as before.
  # Each link with whether it is the page's, among its siblings: what a
  # loop over them draws from, so a link that is as it was is not sent again
  # when another of the list changes (`GamendWeb.ChangeTracking`).
  defp marked_links(entries, current_path) do
    best_href = best_href(entries, current_path)
    Enum.map(entries, &{&1, sibling_active?(&1, current_path, best_href)})
  end

  defp sibling_active?(entry, current_path, best_href) do
    cond do
      dropdown_entry?(entry) -> entry_active?(entry, current_path)
      is_nil(best_href) -> link_active?(entry, current_path)
      true -> entry["href"] == best_href
    end
  end

  # The longest claim wins. On a tie the link with fewer `"active"` prefixes
  # wins: one that owns a section alone (Flashcards, `["/flashcards"]`) is its
  # own link, one that shares it among others (Dictionary, `["/vocabulary",
  # "/flashcards"]`) only stands in for it where the other is not drawn.
  defp best_href(entries, current_path) do
    entries
    |> Enum.reject(&dropdown_entry?/1)
    |> Enum.map(&{&1, match_length(&1, current_path)})
    |> Enum.reject(fn {_entry, length} -> is_nil(length) end)
    |> Enum.max_by(
      fn {entry, claim} -> {claim, -length(List.wrap(entry["active"]))} end,
      fn -> nil end
    )
    |> case do
      nil -> nil
      {entry, _length} -> entry["href"]
    end
  end

  defp dropdown_entry?(%{"items" => items}) when is_list(items), do: true
  defp dropdown_entry?(_entry), do: false

  defp link_active?(link, current_path), do: match_length(link, current_path) != nil

  # How much of the page's path the link claims: the longest of its href and
  # its `"active"` prefixes that the path starts with, or nil. `"active"` is
  # a list of clean paths a section owns besides its href (`["/vocabulary",
  # "/flashcards"]`): a link whose href names one page of the section
  # (`/vocabulary/spanish`) is still lit on the hub and the section's other
  # pages. `"match": "exact"` applies to the href alone.
  defp match_length(%{"href" => href} = link, current_path)
       when is_binary(href) and is_binary(current_path) do
    if external_href?(href) do
      nil
    else
      # Both sides get stripped: the href carries the reader's locale prefix,
      # while `current_path` may be the clean path the PageMeta plug stashed.
      # Compared raw, the whole nav would be unhighlighted under /fr.
      known = GamendWeb.GettextSync.known_locales()
      href = GamendWeb.HostLayouts.strip_locale_prefix(href, known)
      current_path = GamendWeb.HostLayouts.strip_locale_prefix(current_path, known)

      href_match? =
        case Map.get(link, "match", "prefix") do
          "exact" -> current_path == href
          _ -> path_prefix?(current_path, href)
        end

      owned =
        link["active"]
        |> List.wrap()
        |> Enum.filter(&(is_binary(&1) and path_prefix?(current_path, &1)))

      if(href_match?, do: [href | owned], else: owned)
      |> Enum.map(&String.length/1)
      |> Enum.max(fn -> nil end)
    end
  end

  defp match_length(_link, _current_path), do: nil

  # Keeps the reader's locale prefix on the hand-written account links, the
  # same way `localize_hrefs/2` does for every configured nav entry.
  defp lp(href) do
    GamendWeb.HostLayouts.localized_href(href, GamendWeb.HostLayouts.current_locale())
  end

  # `current_path` carries the locale prefix on a prefixed page; these
  # hand-written active checks compare against clean paths.
  defp here?(current_path, prefix) when is_binary(current_path) do
    current_path
    |> GamendWeb.HostLayouts.strip_locale_prefix(GamendWeb.GettextSync.known_locales())
    |> path_prefix?(prefix)
  end

  defp here?(_current_path, _prefix), do: false

  # A prefix match stops at a path segment: `/game` covers `/game/web`, not
  # `/games`, a different page that shares the letters. A prefix ending in
  # `/` (`/`, `/docs/`) already marks the boundary.
  defp path_prefix?(path, prefix) do
    path == prefix or
      (String.ends_with?(prefix, "/") and String.starts_with?(path, prefix)) or
      String.starts_with?(path, prefix <> "/")
  end

  defp external_href?(href) do
    String.starts_with?(href, "http://") or String.starts_with?(href, "https://")
  end

  defp locale_links(current_path, current_query, known_locales) do
    locale_labels = GamendWeb.HostLayouts.locale_labels()
    base_path = GamendWeb.HostLayouts.strip_locale_prefix(current_path || "/", known_locales)

    query_suffix =
      if is_binary(current_query) and current_query != "", do: "?" <> current_query, else: ""

    # A locale prefix is only served as a real page for the paths in
    # `:localized_paths`; everywhere else it redirects to the clean URL. The
    # switcher still needs those links — following one is how a reader changes
    # language — but a crawler following 30 of them per page just generates
    # redirects. On this site that was 278 URLs reported as "Page with
    # redirect", i.e. most of the crawl budget spent on nothing.
    crawlable? = LocalePath.localized_path?(base_path)
    default_locale = LocalePath.default_locale()
    flags? = locale_flags?()

    Enum.map(known_locales, fn locale ->
      # BCP-47 in the URL (`/pt-BR`), not the gettext form (`/pt_BR`): that is
      # what `hreflang` advertises and what the router declares, so emitting
      # the underscore here pointed at routes that do not exist.
      prefix = "/" <> LocalePath.url_locale(locale)

      # The default locale is never served under a prefix — `/en/about`
      # redirects to `/about` — so linking it prefixed publishes a followable
      # link that can only ever redirect. On a localized path `nofollow` does
      # not apply, so every page shipped one of these: 229 URLs reported as
      # "Page with redirect". Point at the clean URL the sitemap and the
      # `hreflang` alternates already use.
      #
      # The clean URL alone is not enough to *switch* to it: the reader's
      # session still holds the language they are leaving, and `LocalePath`
      # redirects them back to it. `?setlang=` is what says otherwise. It is the
      # one switcher link a crawler must not follow — it can only redirect —
      # but nothing is lost by that: `hreflang="en"` and `x-default` in the head
      # already point at the same clean URL.
      href =
        cond do
          locale == default_locale ->
            if(base_path == "/", do: "/", else: base_path) <> switch_suffix(query_suffix, locale)

          base_path == "/" ->
            prefix <> query_suffix

          true ->
            prefix <> base_path <> query_suffix
        end

      %{
        locale: locale,
        label: Map.get(locale_labels, locale, locale),
        href: href,
        rel: unless(crawlable? and locale != default_locale, do: "nofollow"),
        flag_code: locale_flag(locale, flags?)
      }
    end)
  end

  defp switch_suffix("", locale), do: "?" <> LocalePath.switch_param() <> "=" <> locale

  defp switch_suffix(query, locale),
    do: query <> "&" <> LocalePath.switch_param() <> "=" <> locale

  defp locale_label(locale) do
    locale
    |> then(&Map.get(GamendWeb.HostLayouts.locale_labels(), &1, &1))
  end

  attr :flag_code, :string, default: nil
  attr :label, :string, default: nil, doc: "for a screen reader, where the mark stands alone"

  # The switcher's button mark: the current language's flag, or a language
  # icon when the theme says `"locale_flags": false`.
  defp locale_mark(%{flag_code: nil} = assigns) do
    ~H"""
    <.icon name="hero-language-solid" class="size-5" />
    <span :if={@label} class="sr-only">{@label}</span>
    """
  end

  defp locale_mark(assigns) do
    ~H"""
    <.flag code={@flag_code} priority class="rounded-[2px] ring-1 ring-base-content/10" />
    <span :if={@label} class="sr-only">{@label}</span>
    """
  end

  # A setting, not a word: from the English theme, as `"layout"` is.
  defp locale_flags? do
    GamendWeb.HostLayouts.resolve_theme(LocaleCode.en())
    |> get_in(["navigation", "locale_flags"])
    |> Kernel.!=(false)
  end

  # The flag drawn for `locale`, or nil when the theme turned flags off.
  defp locale_flag(_locale, false), do: nil
  defp locale_flag(locale, true), do: locale_flag_code(locale)

  defp locale_flag_code("ar"), do: "sa"
  defp locale_flag_code("bg"), do: "bg"
  defp locale_flag_code("cs"), do: "cz"
  defp locale_flag_code("da"), do: "dk"
  defp locale_flag_code("de"), do: "de"
  defp locale_flag_code("el"), do: "gr"
  defp locale_flag_code(LocaleCode.en()), do: "gb"
  defp locale_flag_code("es"), do: "es"
  defp locale_flag_code("fi"), do: "fi"
  defp locale_flag_code("fr"), do: "fr"
  defp locale_flag_code("hu"), do: "hu"
  defp locale_flag_code(@id), do: @id
  defp locale_flag_code(@it), do: @it
  defp locale_flag_code("ja"), do: "jp"
  defp locale_flag_code("ko"), do: "kr"
  defp locale_flag_code("nl"), do: "nl"
  defp locale_flag_code(@no), do: @no
  defp locale_flag_code("pl"), do: "pl"
  defp locale_flag_code("pt"), do: "pt"
  defp locale_flag_code("pt_BR"), do: "br"
  defp locale_flag_code(@ro), do: @ro
  defp locale_flag_code("ru"), do: "ru"
  defp locale_flag_code("sv"), do: "se"
  defp locale_flag_code("th"), do: "th"
  defp locale_flag_code("tr"), do: "tr"
  defp locale_flag_code("uk"), do: "ua"
  defp locale_flag_code("vi"), do: "vn"
  defp locale_flag_code("zh_CN"), do: "cn"
  defp locale_flag_code("zh_TW"), do: "tw"
  defp locale_flag_code(_locale), do: "xx"

  # The signed-in user as the account menus draw them (`:reader`), marked
  # changed only when they are another than the last render's: a picture
  # worn, a name changed. The scope holds only their id, so it stays equal
  # when they change; a page that changes them moves `nav_key`, this
  # component is drawn again, and the user is read again with it.
  defp reader(assigns, key),
    do: ChangeTracking.derive_in_render(assigns, :reader, Scope.user(assigns.current_scope), key)

  defp display_name(user) do
    cond do
      is_binary(user.display_name) and user.display_name != "" -> user.display_name
      is_binary(user.email) and user.email != "" -> user.email
      true -> Gamend.Accounts.display_name(user)
    end
  end

  defp translate_label(label) when is_binary(label) do
    GamendWeb.HostLayouts.translate(label)
  end

  defp translate_label(label), do: label

  defp label_words(label), do: label |> translate_label() |> to_string() |> String.split()

  # Base icon size plus an optional per-item color class from config.
  # An entry's `"color"` is a class on its icon; its `"tone"` colours the
  # icon from the host's `--nav-tone` (`tone/1`).
  defp icon_class(entry, size \\ "w-4 h-4") do
    [size, entry["color"], tone(entry) && "text-(--nav-tone)"]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.join(" ")
  end

  # An entry's `"tone"`: a name the host colours. Every nav link carries it as
  # `data-tone`, and the host's stylesheet gives `[data-tone=<name>]` its
  # `--nav-tone` (one per theme); core knows no colours. The icon takes the
  # tone, and the page's own link a tint of it (`state_class/3`) where an
  # untoned one is filled with the primary.
  defp tone(entry) do
    case entry["tone"] do
      tone when is_binary(tone) and tone != "" -> tone
      _ -> nil
    end
  end

  # A link's own page in its tone: `gamend.css`'s `nav-tone-active`.
  @tone_active "nav-tone-active"

  # A link button's colour: the page's own (`active?`) filled with the
  # primary, or tinted with its tone; any other `inactive`.
  defp state_class(entry, true, _inactive) do
    if tone(entry), do: ["btn-ghost", @tone_active], else: "btn-primary"
  end

  defp state_class(_entry, false, inactive), do: inactive

  attr :current_path, :string, default: nil

  # The bar's Log in and Register (`desktop_nav/1`). Their words stay at every
  # stage `navbar_fit.js` steps through: an icon alone reads as neither, and
  # the bar gives way to the menu before it would drop them. One is
  # `btn-primary` (2026-10-23, user): the page the reader is on, else
  # Register, the one a new reader should press. Under `lg` Register alone
  # (2026-12-23, user): a tablet's bar has no room for both, and Register's
  # page links to Log in.
  defp auth_buttons(assigns) do
    primary =
      if here?(assigns.current_path, ~p"/users/log_in"),
        do: ~p"/users/log_in",
        else: ~p"/users/register"

    assigns = assign(assigns, :primary, primary)

    ~H"""
    <li
      :for={{path, icon, label} <- auth_entries()}
      class={path != ~p"/users/register" && "max-lg:hidden"}
    >
      <.link
        href={lp(path)}
        class={["btn gap-1", if(path == @primary, do: "btn-primary", else: "btn-surface")]}
      >
        <.icon name={icon} class="w-4 h-4" />
        <span>{GamendWeb.HostLayouts.translate(label)}</span>
      </.link>
    </li>
    """
  end

  defp auth_entries do
    [
      {~p"/users/log_in", "hero-arrow-right-on-rectangle-solid", "Log in"},
      {~p"/users/register", "hero-user-plus-solid", "Register"}
    ]
  end
end
