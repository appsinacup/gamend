---
icon: hero-swatch-solid
---

# Configure Theme

The host ships a default theme JSON for copy, navigation, footer sections, and reusable presentation pages. You can optionally override it at runtime with a different JSON file. Image fields may point at host-owned static assets, including GIFs.

## Configure theming JSON

Edit the packaged host default theme at theme/config.json, or place an override JSON file somewhere in your project. For example:

```text
theme/my_config.json
```

Add presentation pages under `pages`. Each page needs a `path`; existing code-owned routes keep priority, and unmatched configured paths render through the shared presentation layout. A full example:

```json
{
  "title": "My Game",
  "tagline": "Play together",
  "theme_color": {
    "light": "#ffffff",
    "dark": "#1a1a2e"
  },
  "pages": {
    "home": {
      "path": "/",
      "hero": {
        "title": "My Game",
        "text": "**Fast** multiplayer backend for [your game](/play).",
        "image": {
          "light": "/images/banner.gif",
          "alt": "My Game"
        },
        "image_position_desktop": "left",
        "image_position_mobile": "top",
        "media_width": "half",
        "media_size": "section",
        "buttons": [
          {
            "label": "Play",
            "href": "/play",
            "icon": "hero-play-solid",
            "style": "primary"
          }
        ]
      },
      "sections_height": "half",
      "sections": [
        {
          "title": "Matchmaking",
          "text": "Real-time lobbies, parties, and custom rules.",
          "image": {
            "light": "/images/matchmaking.gif",
            "dark": "/images/matchmaking_dark.gif",
            "alt": "Matchmaking"
          },
          "media_width": "third",
          "image_position_desktop": "right",
          "image_position_mobile": "top",
          "buttons": [
            {
              "label": "Docs",
              "href": "/docs/deployment",
              "icon": "hero-book-open-solid"
            }
          ]
        },
        {
          "title": "Social",
          "text": "Friends, groups, chat, **leaderboards**, and quests.",
          "icon": "hero-user-group-solid",
          "height": "compact",
          "media_width": "third",
          "image_position_desktop": "left"
        }
      ]
    },
    "brand": {
      "path": "/brand",
      "hero": {
        "title": "Brand",
        "text": "Another page using the same hero and sections renderer.",
        "image": {
          "light": "/images/banner.gif",
          "alt": "Brand"
        }
      },
      "sections": []
    }
  },
  "navigation": {
    "primary_links": [
      { "label": "Play", "href": "/play", "icon": "hero-play-solid" },
      {
        "label": "Social",
        "icon": "hero-user-group-solid",
        "items": [
          { "label": "Leaderboards", "href": "/leaderboards", "icon": "hero-chart-bar-solid" },
          { "label": "Quests", "href": "/quests", "icon": "hero-trophy-solid" },
          { "label": "Groups", "href": "/groups", "icon": "hero-user-group-solid" }
        ]
      }
    ],
    "guest_links": [
      { "label": "Guides", "href": "/docs" }
    ],
    "authenticated_links": [
      { "label": "Dashboard", "href": "/dashboard" }
    ],
    "account_links": [
      { "label": "Billing", "href": "/billing" },
      { "label": "Admin", "href": "/admin", "auth": "admin" },
      { "label": "Support", "href": "https://discord.gg/example", "external": true }
    ]
  },
  "footer": {
    "sections": [
      {
        "title": "Social",
        "links": [
          { "label": "Discord", "href": "https://discord.gg/example", "external": true },
          { "label": "Blog", "href": "/blog" }
        ]
      },
      {
        "title": "Privacy & Terms",
        "links": [
          { "label": "Privacy Policy", "href": "/privacy" },
          { "label": "Terms and Conditions", "href": "/terms" }
        ]
      }
    ]
  }
}
```

## Browser theme color

The theme_color field tints the browser chrome (address bar, tab bar) in Safari and Chrome. You can set a single color string or an object with light and dark variants:

```text
// Single color for all modes:
"theme_color": "#1a1a2e"

// Separate light and dark:
"theme_color": { "light": "#ffffff", "dark": "#1a1a2e" }
```

## Stripe Checkout's look

Stripe's checkout page takes the site's look from the theme: `title` is the name at its top, `logo` its logo, and `brand_color` (`#rrggbb`, your light theme's primary) the colour of its buttons. The logo goes only as an https png, jpg or gif, a path made absolute on the site's host, since Stripe shows nothing for one it cannot fetch or draw; an svg logo leaves the account's. What the theme lacks keeps the account's Branding settings in the Stripe Dashboard, which also brand the customer portal, receipts and invoices for every site on the account. Under Stripe Managed Payments the page is Link's: the logo shows, the colours do not.

```json
"brand_color": "#B84A00"
```

## Email logo

Every email the site sends carries its logo, `title` and `brand_color` (`GamendWeb.MailLayout`). Mail clients drop SVG and WebP, so a theme whose `logo` is one names a PNG, JPEG or GIF as `email_logo`; with neither, the email's header is the name alone.

```json
"email_logo": "/images/logo-mail.png"
```

## Contact email

The contact_email field is the address the Privacy Policy, Data Deletion and Terms pages give for privacy and deletion requests, as a mailto link. App stores and data-protection rules expect a real address there. Without it, those pages only say to use "support channels".

```text
"contact_email": "support@example.com"
```

## Configure the app to use it

Optional: point the runtime override at a different JSON file:

```bash
GAMEND_CONTENT_THEME_CONFIG=theme/my_config.json
```

That exact file is the only one loaded; there is no per-locale variant. When GAMEND_CONTENT_THEME_CONFIG is not set, the host falls back to its packaged default theme under theme/.

## Translating the theme

Write the theme once, in English, and translate it through gettext like the rest of the UI. Text keys (title, tagline, description, label, text, alt, cta, subtitle, question, answer) are translatable; everything else (colours, hrefs, icons, image paths, layout) is configuration and can never vary by locale.

```bash
mix gamend.theme.extract
mix gettext.merge priv/gettext
```

Then translate priv/gettext/LOCALE/LC_MESSAGES/theme.po. A missing translation falls back to the English source, so a partly translated locale still renders.

## Host-owned branding and content

Branding behavior is host-owned. The host layout decides which logo, banner, favicon, and CSS are used at runtime. A top-level `logo_dark` names the mark the navbar shows on the dark theme, for a logo drawn in colours that vanish on a dark page; without it the one `logo` serves both. Presentation media can use an image object for PNG/JPG/GIF assets, or omit image and set icon to render a plain icon.

Set image.light for the default presentation image, image.dark for a dark-mode variant, and image.alt for alt text.

Set media_width for the image/text column ratio. Set media_size to hero or section when a hero should use hero-sized or section-sized media.

Set a hero's mobile_fit to screen when its media column holds a host component that scrolls inside itself (a picker). On a phone the hero is then one screen tall, the text on top and the component given the height left, so the claim, the component and the scroll-down chevron are the first screen. From the md breakpoint up the hero is unchanged.

Presentation media is visual only. Use buttons for links and calls to action.

Edit assets/css/app.css when you want to change the full base stylesheet. The compiled bundle is written to priv/static/assets/css/app.css. Use priv/static/theme.css for a small layer of token or color overrides without forking the whole base CSS.

The changelog, roadmap and blog pages come with gamend_web (`GamendWeb.ContentPages`); their Markdown content lives at the repository root as CHANGELOG.md, ROADMAP.md, and blog/. They are not configured through GAMEND_CONTENT_THEME_CONFIG.

### Your own static files

Put images, a `game/` web export, a favicon or a `theme.css` in a static folder of your project and the server serves them ahead of its own. A file at the same path as a built-in one replaces it: `static/images/banner.webp` is what `/images/banner.webp` returns, and the page links and hashes your file, not the engine's.

The folders are `GAMEND_CONTENT_STATIC_DIRS`, comma-separated, relative to the working directory and searched in order: `static,priv/static` by default. Each is used if it exists when the server starts or `gamend reload` runs.

Only the top-level entries of `:host_static_paths` are served from it (`images/`, `game/`, `favicon.ico`, `robots.txt`, `llms.txt`, `.well-known/`, `theme.css`), with the same cache headers as the built-in ones; `assets/` is always the engine's. A folder that is the app's own `priv/static`, as `priv/static` is when you run `mix phx.server` from this repository, is not served twice. After creating the folder, or adding or replacing a file that pages link (`theme.css`, the logo, theme images), run `gamend reload` (from a [download](/docs/standalone)) or restart the server so the pages link the new file.

Theme images may list `"widths": [480, 960]`: the page then offers `banner-480.webp` and `banner-960.webp` beside `banner.webp` in a `srcset`, but only the ones that exist in the same folder as the original, so a missing variant is never a broken image. `mix host.responsive_images` cuts them into `priv/static` at build time. For your own static folder the server cuts the missing ones itself, at start and after `gamend reload`, next to the original, when ImageMagick is installed (`magick`, or `convert` outside Windows). Without it the server logs once that it skipped them and pages serve the full-size image. A variant is never wider or heavier than its original.

### Markdown content

Every collection — the guides, the blog, the changelog — renders through one pipeline. A file may open with a `---` frontmatter block of `key: value` lines, `[a, b]` flow lists and `- a` block lists; nothing nested. Headings get ids, so `#section` links and a table of contents work. Footnotes render. An admonition is written either way and looks the same:

```
:::tip[For animators]
The clip plays on its own.
:::

> [!WARNING]
> This deletes the project.
```

A ```` ```mermaid ```` fence becomes a diagram, drawn by the `MermaidDiagram` hook when the page loads. A fixed set of raw HTML passes the sanitiser — `<figure>`, `<video>`, `<details>`, a `<div class>`, an inline `<svg>` — so a guide can hold a clip or a gallery; anything that runs is stripped.

#### Guides

A collection registered with `nesting: :tree` (`Gamend.Content.register_path/2`) reads folders at any depth. A folder is a category; its `_category.md` frontmatter gives it a `title`, `icon`, `color`, `position`, `description` and `collapsed`. An `index.md` in a folder is the category's own page. A file's slug is its path with each segment's numeric prefix stripped: `10-manual/20-scenes.md` is `manual/scenes`. Frontmatter on a guide: `title`, `description`, `sidebar_label` (or `label`), `position` (or `sidebar_position`), `slug` (`/reference` for the whole thing), `image`, `keywords`, `icon`. A name beginning with `_` is not a page.

With `base_path: "/docs"`, a link to a neighbouring file — `[Scenes](./scenes.md#nodes)`, `[Reference](../reference/index.md)` — is rewritten to that guide's route. With `assets: :static`, an image at a root-absolute path such as `/img/x.png` is left for `priv/static` to serve; relative paths still go through `/content/<collection>/`.

`use GamendWeb.DocsLive, layout: :sidebar` renders such a collection with the tree beside every page, a table of contents, breadcrumbs, a landing page per category and an "Edit this page" link (`edit_url:`); route it as `live "/docs/*path"`. The default `:cards` layout is the one-level index gamend's own guides use.

A category's `_category.md` names its `icon` and a `color` from `GamendWeb.DocsLive.category_colors/0`, which every host's stylesheet has. A subcategory without one keeps its parent's, and a page's icon wears its category's color.

Either layout can offer the whole collection as one HTML file for reading offline: give `use GamendWeb.DocsLive` a `download_path:` for the button on its index, and route it beside the pages, in the same pipeline, as `get "/guide/download", GuideLive, :download`, before any `/guide/:slug`. `/docs/download` is already routed for the host's `docs:` module.

#### Blog

A post's frontmatter may give `title`, `slug`, `date`, `description`, `authors`, `image`, `keywords` and `tags`; without it, the first `# ` heading and the `YYYY-MM-DD-slug.md` filename still work. `authors: [dragos]` is resolved from `blog/_authors/dragos.md` (`name`, `title`, `url`, `image`). `<!-- truncate -->` marks where the excerpt ends. Feeds are at `/blog/rss.xml` and `/blog/atom.xml`.

The index is a grid of cards, grouped by year and month: one to a row on a phone, two on a tablet, three on a desktop. Each card shows the post's picture above its date, reading time, title, excerpt and authors. The picture is the frontmatter `image`, else the first picture in the post; a relative path is served from `/content/blog/` like the body's. The post page opens with the description, else the first paragraph, and shows the frontmatter `image` above the body only when the body does not already show it.

A host with smaller copies of its pictures registers the blog with `image_url: {MyHost.BlogImages, :url}` (`Gamend.Content.register_path/2`). It is called as `url(url, use)` for each picture the blog serves itself, and answers the URL to serve instead: `use` is `:card` on the index and `:page` on the post. `post_render:` runs on a post's HTML as it does on a guide's.

#### Pages

Register a `:pages` collection (`nesting: :tree`, `base_path: "/"`) and a markdown file answers its path with nothing routed: `content/pages/faq.md` is `/faq`, `content/pages/help/install.md` is `/help/install`. `layout: wide` in its frontmatter widens the frame.

## Configure navigation

Use the navigation object to move nav structure into config. Each section accepts normal links, or dropdown groups with an items array. primary_links render in the main nav for everyone, guest_links render only for signed-out visitors, authenticated_links render only for signed-in users, and account_links render inside the account dropdown. Notifications, locale switching, theme toggling, and logout stay code-owned.

The bar measures what it has room for. Where the links do not fit spelled out they show as icons, the label as the tooltip (give each link an `icon`); then the account button drops the reader's name; then the whole nav becomes the menu. No breakpoint to set: it follows your links, the reader's language and what the bar shows.

Settings on the navigation object itself change its shape:

| Setting | Value | Effect |
|---|---|---|
| `layout` | `"sidebar"` | The plain `primary_links` go down the page's start edge from `md` up, each its icon and its label: open (14rem) from `xl` (1280px), a rail (6rem, the label under the icon) below it and on a full-screen page, with no Collapse button there, so a page keeps its width. From `xl` up Collapse at its foot folds it to the rail, and the browser remembers it, as it does the theme. Below `md` the same links are a tab bar along the bottom of the screen, and the top bar keeps the logo, what is pinned that is not one of them, the language and the menu. Groups, `render` entries and `readonly` badges stay in the bar. |
| `layout` | `"auto"` | The bar with every link wherever one of its stages fits the window, and the sidebar (the tab bar on a phone) only where none does: the bar then keeps the rest, as with `"sidebar"`. `<html data-nav>` holds `side` while the sidebar shows. |
| `sizes` | `{"0": "rail", "1536": "sidebar"}` | With `"layout": "auto"`: a fixed table instead of the fit, what the navigation is from each window width (px) on; a row may ask for a height too (`"1536x820"`: from that width on, in a window that tall). `"bar"`: the links in the top bar (spelled out where they fit, else its menu). `"rail"`: the sidebar collapsed, with no Expand. `"sidebar"`: open or collapsed as the reader leaves it, open by default. Below `md` a sidebar mode is the phone's tab bar, and `"bar"` the top bar with its menu. |
| `menu_button` | `"account"` | The menu opens from the reader's avatar (a person for a visitor) instead of the three lines. |
| `tabs` | `"{MyHost.Nav.tabs}"` | With the sidebar: a page's own tabs in the phone's tab bar, in the links' place. The function gets the scope and the current path and answers that page's links (entries as `primary_links` writes them, each `href` as the page would link it), or nil for the primary links. |
| `locale_flags` | `false` | The language switcher shows a language icon and lists languages by name, with no national flags. Your own pages that draw `<.flag>` are untouched. |

| Section | Description |
|---|---|
| `primary_links` | Always-visible main nav links |
| `guest_links` | Additional links shown only to signed-out visitors |
| `authenticated_links` | Additional links shown only to signed-in users |
| `account_links` | Custom links inserted into the account dropdown |

| Property | Type | Description |
|---|---|---|
| `label` | string | Text displayed in the nav bar |
| `items` | array | Optional child links. When present, entry renders as a dropdown group instead of a direct link. |
| `href` | string | URL — can be an absolute path (internal) or a full URL (external) |
| `external` | boolean | When true, opens in a new tab with rel="noopener noreferrer" |
| `auth` | string | Visibility level: `"any"` — visible to everyone (default) `"unauthenticated"` — visible only to signed-out visitors `"authenticated"` — visible only to logged-in users `"admin"` — visible only to admin users |
| `admin_only` | boolean | Shortcut for auth="admin" on links or dropdown groups. |
| `count` | string | A `{Module.fun}` token: `fun/1` gets the reader's scope and returns how many things wait for them there (quests to claim). Drawn as a red number after the label, like unread notifications; nothing at 0. A dropdown group shows its items' total. |
| `tone` | string | A name your stylesheet colours: give `[data-tone="<name>"]` a `--nav-tone` (one per theme). The link's icon takes it, and the page's own link a tint of it instead of the primary fill. A page's button with no `style` takes the same `tone` for its icon. Core sets no colours. |
| `status` | string | A `{Module.fun}` token: `fun/1` gets the reader's scope and returns a heroicon name or `"spinner"` (a game's search running), or `{icon, label}` with a msgid a screen reader says and a hover shows, or `{icon, label, deadline}` with a clock beside the icon running down to `deadline` (Unix ms). Drawn where the `count` would be, while there is none; with nothing to say its place is kept, hidden. |
| `pages` | array | The pages a link stands for, where it is one link over several (Rewards: quests, a pass, leaderboards): entries as the link's own (`label`, `href`, `icon`, `tone`, `count`, `active`, `match`). Each of those pages draws them as one row of tabs under its heading, its own lit, each with its count: `<GamendWeb.HostLayoutNavigation.page_tabs current_scope={...} current_path={...} />`. The quests and leaderboards pages draw it already; a host's own page adds the line. Nothing is drawn on a page under no such link. Give the link every page's path in `active`. With no `count` of its own, the link shows its pages' counts added and leads to the first page with something waiting, else to its own `href`. |
| `show` | string | A `{Module.fun}` token: `fun/1` gets the reader's scope and returns `false` to leave the link out for that reader (a link a player opens as they get to it). Anything else, or no token, shows it. |
| `mobile` | string | `"pinned"`: in a phone's bar beside the menu, not inside it. `"hidden"`: left out of the phone's tab bar (`"layout": "sidebar"`); a link that also claims its pages (`"active"`) lights there instead, and on a tie the link with fewer `"active"` prefixes wins. |

Example: grouped public links plus admin-only account entry:

```text
"navigation": {
  "primary_links": [
    { "label": "Status", "href": "/status" },
    {
      "label": "Social",
      "items": [
        { "label": "Leaderboards", "href": "/leaderboards" },
        { "label": "Groups", "href": "/groups" }
      ]
    }
  ],
  "authenticated_links": [
    { "label": "Dashboard", "href": "/dashboard" }
  ],
  "account_links": [
    { "label": "Billing", "href": "/billing" },
    { "label": "Admin", "href": "/admin", "admin_only": true }
  ]
}
```

### Live status, and the host's view on every page

A view changes a link's `status` without redrawing the nav: `push_event(socket, "nav_status", %{key: "Play", icon: "hero-magnifying-glass-solid", label: "Searching"})`. `key` is the entry's `label` as configured (its `data-nav-status`), `icon` `""` clears it, and an optional `deadline` (with `now`, the server's time) runs the clock, and `href` changes where the link leads. Every copy of that link (bar, sidebar, tab bar, menu) changes, and no other (`app.js`). The chip takes `--nav-status-bg`, `--nav-status-fg`, `--nav-status-ring` and `--nav-status-ring-width` from your `:root`, else the link's `tone`. The open page's own link is a tint of its `tone`; `--nav-active-bg` and `--nav-active-edge` on `:root` give it another fill and edge.

`config :gamend_web, :online_view, MyHostLive` mounts that LiveView in the root layout for a signed-in reader (`HostLayouts.online_view/0`), outside the page's own: a LiveView page shares its socket, a controller page opens one for it, and a move between LiveViews keeps it. It is rendered without the page's `live_session` and gets the page's `locale` in its session. It is where a host marks the player online (`Gamend.Accounts.Online.watch/2`) or pushes `nav_status` from any page. A visitor gets it too on a LiveView's page (`HostLayouts.online_view?/2`), since that page can make them a guest account (`UserAuth.ensure_user/1`): the socket reconnects once the account's session is written, and the view mounts again as the account's. For a visitor it should hold nothing.

Two more knobs on the bar:

- `config :gamend_web, :breadcrumbs, false` draws no breadcrumb trail in the navbar; the trail still sets each page's Back link.
- `--nav-reserve` on `#main-navbar` (px) keeps room in the header's row for a page's own (a heading the bar lies over): the auto layout falls to its icons, its avatar or its menu first (`navbar_fit.js`). Change it, then dispatch `gamend:side`.

## Core's stylesheet

Everything core's pages need comes from one stylesheet in the package, `assets/css/gamend.css`, so your `app.css` holds only your own look. It brings Tailwind, core's sources (so the classes in its templates are generated), Phoenix's loading variants and `dark`, heroicons (`hero-*`), core's classes, and the base styles of core's pages: the Inter font, the background icons' drift, Markdown pages, changelog pills, 44px touch targets, iOS zoom and docs code.

Every dialog, popover, daisyUI modal and open `<details class="dropdown">` dims the page under it with one colour, `--backdrop`; set it on `:root` to restyle them all. A tap on the dim only closes the menu.

Core's classes: `btn-surface` (the second button), `card-hover` (a card under the pointer), `text-muted` (the second text tone, and daisyUI's grey labels in it), `max-w-narrow` (the one narrow width) and `nudge` (below).

Add the compiler to your `mix.exs`. On every compile it writes `assets/vendor/gamend/`, small pointers to core's files wherever core is (a sibling `gamend` checkout, or `deps/gamend_web`), so dev, tests and a Docker build all have them. The folder goes in `.gitignore`.

```elixir
compilers: Mix.compilers() ++ [:gamend_assets]
```

Then your stylesheet starts with the import, your own sources, daisyUI's options and your colours:

```text
@import "../vendor/gamend/gamend.css";
@source "../css";
@source "../../lib";

@plugin "../vendor/gamend/daisyui" {
  themes: false;
}

@plugin "../vendor/gamend/daisyui-theme" {
  name: "light";
  default: true;
  --color-primary: #b84a00;
  /* … */
}
```

Never copy core's styles into your own CSS: the next release brings what it adds or fixes. To change one, write your own rule after the import (a font of your own: `:root { --font-sans: … }`). `mix gamend.assets --check` fails when the pointers are missing or stale.

## The next step (`nudge`)

One button or card a page can move, to show the reader what to press next: Servers on the home page, New server with none yet, the first quest waiting for its Claim. A chevron, the hero's scroll cue, bounces before it and points at it, and on every second landing a ring grows out of its edge. It never pauses. Under reduced motion the ring stands still around it and the chevron stops moving.

Choose the move in the theme JSON. Without `nudge` the site gets `pointer ring` and `always`:

```json
"nudge": {
  "move": "pointer ring",
  "rhythm": "always"
}
```

| Setting | Value | Effect |
|---|---|---|
| `move` | `"pointer"` | The chevron alone. |
| `move` | `"ring"` | A ring out of the edge, on the beat the chevron would land. |
| `move` | `"hop"` | The button does the chevron's bounce itself. With `pointer` it is knocked away from the chevron on its second landing. |
| `move` | `"shine"` | A soft light crosses the button. |
| `move` | `"pointer …"` | The chevron with one of the other three: `"pointer ring"`, `"pointer hop"`, `"pointer shine"`. |
| `rhythm` | `"always"` | A 2 s beat that never stops: two landings, the effect on the second. |
| `rhythm` | `"rest"` | Two landings, the effect, then still, every 3.2 s. |

An unknown value falls back to the default. Core writes the choice on `<html data-nudge data-nudge-rhythm>` (`GamendWeb.HostLayouts.nudge/0`), and the stylesheet does the rest.

Mark the step with a class: one per page, on the button or card that is already the primary one.

```text
<.link navigate={~p"/servers/new"} class="btn btn-primary nudge">New server</.link>
<.link navigate={@next.href} class="card nudge nudge-top">…</.link>
```

| Class | Effect |
|---|---|
| `nudge` | The chevron before the button, pointing at it in the reading direction (mirrored right to left). |
| `nudge-top` | The chevron above it, pointing down. For a card in a grid, or a button that is full width on a phone. |
| `[--nudge-color:var(--color-success)]` | The chevron and the ring in another colour, for a step that is not primary (a green Claim). |

The chevron sits outside the button, about 1.75rem wide or tall, so leave that room: `ms-7` before a button at the edge of its box, `pt-4` over a grid whose first card is the step. A presentation page's button takes `"nudge": true` and gets the chevron above it, so make it the first button of its row:

```json
{ "label": "Servers", "href": "/servers", "style": "primary", "nudge": true }
```

Core's own pages already nudge: the first quest waiting for its Claim, on `/quests`.

The classes come with core's stylesheet (above). `/ui` shows both placements.

### A long form's action

`form_heading/1` keeps a form's action in sight on a page that is one form longer than a screen (New server, New project, a settings page). It draws Back, the title and the action in a heading that sticks under the navbar. The submit button sits outside the form and names it with `form`, which LiveView's `phx-submit` takes as its own. Keep it as the form's only submit; a short form (log in, a code) keeps its button under its fields.

```text
<.form_heading back={~p"/servers"} icon="hero-plus-solid">
  New server
  <:actions>
    <button type="submit" form="new-server-form" class="btn btn-primary btn-sm nudge">
      Create server
    </button>
  </:actions>
  <:note :if={is_nil(@user)}>Needs an account.</:note>
</.form_heading>

<.form for={@form} id="new-server-form" phx-submit="create">…</.form>
```

`note` is a line under the row, at its end: why the action is off. On a phone the buttons wrap under the title.

## Site search

Every page carries a magnifier in the header and answers Ctrl/Cmd+K with a search palette. Out of the box it searches your navigation: the links you configured above, flattened so a page two taps deep in a phone's hamburger menu is one query away.

Search is on by default. Turn it off with:

```elixir
config :gamend_web, :search_provider, false
```

That removes the button, the dialog and the index endpoint together.

### Putting your own content in it

Point the setting at a module implementing `GamendWeb.SearchIndex.Provider`:

```elixir
config :gamend_web, :search_provider, MyApp.Search
```

```elixir
defmodule MyApp.Search do
  @behaviour GamendWeb.SearchIndex.Provider

  @impl true
  def entries(context) do
    GamendWeb.SearchIndex.navigation_entries(context) ++
      Enum.map(MyApp.guides(), fn guide ->
        %{title: guide.title, href: "/guides/#{guide.slug}", group: "Guides"}
      end)
  end
end
```

`entries/1` is called once per palette open, with `%{scope: current_scope, locale: locale}`. Use `scope` to leave out what the reader cannot open; `locale` is the language to translate titles into, and gettext is already set to it.

| Key | Required | What it is |
|---|---|---|
| `title` | yes | What the row says |
| `href` | yes | A clean path (`/guides/intro`) or a full URL. Core adds the locale prefix |
| `group` | no | The heading the row sits under. Rows keep the order you return them in |
| `subtitle` | no | Shown greyed at the end of the row. Its words are matched too, below titles and keywords |
| `keywords` | no | Also matched, never shown — alternate names, codes, spellings |
| `scope` | no | See below |

Titles, subtitles and group labels are the reader's words: translate them in the provider.

A match on the title ranks first, then a keyword, then a whole word (or the start of one) in the subtitle. A query with a separator in it, `utf-8`, is matched as a phrase.

This site's own provider (`GamendHost.Search`) offers every guide, every blog post, and every `##` and `###` section of every guide, linked to its heading. A section's subtitle is its guide's title and the first sentence of the section, which is how a word that appears only in a guide's body can still be found: put it in the section's opening sentence. A guide or post can also list `keywords:` in its frontmatter, and they are matched like any keyword:

```markdown
---
keywords: [utf8, unicode]
---
```

### Cost

The palette fetches the index once and filters it in the browser, so typing sends no request (unless the provider answers live queries, below). On the server, the index is built from memory: `GamendHost.Search` keeps its content rows until the content reloads (`Gamend.Content.memoize/2`), so opening the palette costs a cache read and the navigation for whoever is reading. The browser keeps the index for `GAMEND_SEARCH_INDEX_MAX_AGE_SECONDS` (default 600) and then asks again with its ETag; an index that has not changed answers `304` with no body. The cache is private because the navigation and the scopes depend on who is reading.

An entry whose `href` contains `{q}` is a search rather than a destination: the palette substitutes what was typed and offers it under the page hits. That is how a query the palette cannot answer itself reaches a page that can.

```elixir
%{title: "Spanish", subtitle: "Search: {q}", href: "/vocabulary/spanish?q={q}",
  scope: "es_es", keywords: ["Spanish", "Español"]}
```

Which of these are offered is decided by scope, most relevant first:

1. one whose `keywords` the reader typed — `casa spanish` searches Spanish for `casa`, with the language name taken out of the query;
2. the ones matching a current scope, in scope order;
3. entries with no `scope` at all, but only when neither of the above matched.

Scopes come from two places, page first. A page says what it is about by setting `data-gamend-search-scopes` on `<html>` (a comma-separated list, most relevant first) — outside every LiveView, so a patch cannot clear it. The optional `scopes/1` callback adds the server's own suggestions after, which is where a signed-in reader's saved preference belongs.

### Things too numerous to put in the index

The index is everything worth offering before anyone types, and it is sent whole. Some content is too large for that — a dictionary, a product catalogue, a message archive. Add an optional `search/2` and the palette will ask per query instead:

```elixir
@impl true
def search(query, context) do
  Enum.map(MyApp.find(query, context[:scopes]), fn hit ->
    %{title: hit.name, subtitle: hit.summary, href: "/things/#{hit.id}", group: "Things"}
  end)
end
```

Rows come back in the same shape as an index entry and are shown below the ones the browser matched locally, in their own groups. The call is debounced, so it arrives once a reader stops typing rather than once per key, and `context[:scopes]` carries what they most likely mean, most likely first.

Order matters and is deliberate: local matches stay on top. They were instant and these were not, so anything that jumped the queue would move under the reader's cursor a moment after they could already act on it.

Leave the callback out and the palette searches its index and nothing else, which is the whole feature for most hosts.

### How it is served

The palette fetches `/search/index.json?locale=<locale>` once per page load, on first open, and filters it in the browser. A host with `search/2` also gets `/search/query.json?q=…&scopes=…&locale=…`, cached for a minute rather than ten. The locale is a parameter rather than a path prefix on purpose: a prefixed URL would store that locale in the session, and a background fetch must not decide what language the reader's next page arrives in.

### Spelling, and what the reader actually typed

The palette does three things before deciding a query matches nothing:

- **Names are matched on their first five letters.** A language, a country or a product is rarely typed in the form an index holds it in — "spaniolă" is written "în spaniolă", Polish "hiszpański" becomes "po hiszpańsku". Whole-word comparison caught nine of the fifteen locales tested; five letters caught all fifteen.
- **The connector between a word and a name is dropped**, so "casa in spanish" searches for "casa" and not "casa in". A closed list, because there is no shape that tells "in" from "go".
- **A typo is worth one edit on a short word and two on a long one**, tried only when nothing matched honestly, and never below four letters. Two letters swapped count as one edit, not two: that is the difference between reading "hosue" as "house" and offering "hose".
