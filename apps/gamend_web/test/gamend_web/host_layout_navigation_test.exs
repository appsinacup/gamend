defmodule GamendWeb.NavTestProvider do
  @moduledoc false
  # Dynamic nav-label value provider used by the token-resolution test.
  def coins(_scope), do: "1234"
  def boom(_scope), do: raise("nope")
end

defmodule GamendWeb.HostLayoutNavigationTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias GamendWeb.HostLayoutNavigation

  defp base_assigns(primary_links) do
    %{
      current_scope: nil,
      current_path: "/",
      current_query: "",
      navigation: %{"primary_links" => primary_links},
      notif_unread_count: 0,
      locale: "en",
      known_locales: []
    }
  end

  test "per-item color class is applied to the icon" do
    html =
      render_component(
        &HostLayoutNavigation.desktop_nav/1,
        base_assigns([
          %{
            "label" => "Shop",
            "href" => "/shop",
            "icon" => "hero-star",
            "color" => "text-warning"
          }
        ])
      )

    assert html =~ "text-warning"
    assert html =~ "hero-star"
  end

  test "a link of several pages names them wherever it is drawn, for the one open last" do
    links = [
      %{
        "label" => "Rewards",
        "href" => "/quests",
        "pages" => [
          %{"label" => "Quests", "href" => "/quests"},
          %{"label" => "Leaderboards", "href" => "/leaderboards"}
        ]
      },
      %{"label" => "News", "href" => "/news"}
    ]

    for nav <- [&HostLayoutNavigation.desktop_nav/1, &HostLayoutNavigation.tab_nav/1] do
      html = render_component(nav, base_assigns(links))

      assert html =~
               ~r/<a[^>]*href="\/quests"[^>]*data-pages="\/quests \/leaderboards"[^>]*data-pages-of="Rewards"/

      refute html =~ ~r/<a[^>]*href="\/news"[^>]*data-pages/
    end
  end

  test "an icon link's label goes when the bar is too narrow, and is its tooltip then" do
    links = [
      %{"label" => "Games", "href" => "/games", "icon" => "hero-puzzle-piece"},
      %{"label" => "News", "href" => "/news"}
    ]

    html = render_component(&HostLayoutNavigation.desktop_nav/1, base_assigns(links))
    fit_label = ~s{<span class="[html:not([data-nav~=labels])_&amp;]:sr-only">}

    assert html =~ ~r/<a[^>]*href="\/games"[^>]*title="Games"/
    assert html =~ fit_label <> "Games</span>"
    refute html =~ ~s(title="News")
    refute html =~ fit_label <> "News</span>"
  end

  test "the desktop bar shows only at a stage that holds it, the menu otherwise" do
    assigns = base_assigns([%{"label" => "Games", "href" => "/games"}])

    assert render_component(&HostLayoutNavigation.desktop_nav/1, assigns) =~
             ~s(<ul class="hidden [[data-nav~=bar]_&]:flex)

    assert render_component(&HostLayoutNavigation.mobile_nav/1, assigns) =~
             ~s(<div class="contents [[data-nav~=bar]_&]:hidden">)
  end

  test "{Module.func} label tokens resolve via the named function" do
    html =
      render_component(
        &HostLayoutNavigation.desktop_nav/1,
        base_assigns([
          %{"label" => "{GamendWeb.NavTestProvider.coins}", "href" => "/shop"}
        ])
      )

    assert html =~ "1234"
    refute html =~ "{GamendWeb.NavTestProvider"
  end

  test "unknown or failing tokens render empty, never crash" do
    html =
      render_component(
        &HostLayoutNavigation.desktop_nav/1,
        base_assigns([
          %{"label" => "{Does.Not.Exist}", "href" => "/a"},
          %{"label" => "{GamendWeb.NavTestProvider.boom}", "href" => "/b"}
        ])
      )

    refute html =~ "Does.Not.Exist"
    refute html =~ "boom"
  end

  test "readonly items render as a non-link badge (no href, not clickable)" do
    html =
      render_component(
        &HostLayoutNavigation.desktop_nav/1,
        base_assigns([
          %{
            "label" => "{GamendWeb.NavTestProvider.coins}",
            "icon" => "hero-star",
            "color" => "text-warning",
            "readonly" => true
          }
        ])
      )

    assert html =~ "1234"
    assert html =~ "text-warning"
    # non-interactive markers only the readonly item emits
    assert html =~ "pointer-events-none"
    assert html =~ ~s(aria-disabled="true")
  end

  test "a disabled link keeps its button look, has no href and shows its badge" do
    link = %{
      "label" => "Play",
      "href" => "/play",
      "icon" => "hero-play-solid",
      "badge" => "Coming soon",
      "disabled" => true
    }

    for render <- [&HostLayoutNavigation.desktop_nav/1, &HostLayoutNavigation.mobile_nav/1] do
      html = render_component(render, base_assigns([link]))

      refute html =~ ~s(href="/play")
      assert html =~ ~s(aria-disabled="true")
      assert html =~ "btn"
      assert html =~ ~r/Play.*badge.*Coming soon/s
    end
  end

  test "a disabled link inside a dropdown has no href and shows its badge" do
    nav = [
      %{
        "label" => "Learn",
        "items" => [
          %{"label" => "Tests", "href" => "/tests"},
          %{"label" => "Play", "href" => "/play", "badge" => "Coming soon", "disabled" => true}
        ]
      }
    ]

    html = render_component(&HostLayoutNavigation.desktop_nav/1, base_assigns(nav))

    assert html =~ ~s(href="/tests")
    refute html =~ ~s(href="/play")
    assert html =~ "Coming soon"
  end

  test "a badge on a working link keeps the link" do
    html =
      render_component(
        &HostLayoutNavigation.desktop_nav/1,
        base_assigns([%{"label" => "Classes", "href" => "/classes", "badge" => "Pro"}])
      )

    assert html =~ ~s(href="/classes")
    assert html =~ ~r/Classes.*badge.*Pro/s
    refute html =~ "aria-disabled"
  end

  test "desktop dropdown highlights the active sub-item with daisyUI menu-active" do
    nav = [
      %{
        "label" => "Social",
        "items" => [
          %{"label" => "Leaderboards", "href" => "/leaderboards", "match" => "prefix"}
        ]
      }
    ]

    assigns = %{base_assigns(nav) | current_path: "/leaderboards"}
    html = render_component(&HostLayoutNavigation.desktop_nav/1, assigns)

    # daisyUI 5 styles the active menu item via .menu-active (not .active)
    assert html =~ "menu-active"
  end

  # `/docs` and `/docs/reference` both start the page's path; only the more
  # specific one is where the reader is.
  test "only the most specific sibling is active, on desktop and mobile" do
    nav = [
      %{
        "label" => "Docs",
        "items" => [
          %{"label" => "Documentation", "href" => "/docs"},
          %{"label" => "Reference", "href" => "/docs/reference"}
        ]
      }
    ]

    assigns = %{base_assigns(nav) | current_path: "/docs/reference/components/body2d"}

    desktop = render_component(&HostLayoutNavigation.desktop_nav/1, assigns)
    assert [_one] = Regex.scan(~r/menu-active/, desktop)
    assert desktop =~ ~r{href="/docs/reference"\s+class="menu-active"}

    mobile = render_component(&HostLayoutNavigation.mobile_nav/1, assigns)
    refute mobile =~ ~r{href="/docs"\s+class="btn w-full justify-start btn-primary"}
    assert mobile =~ ~r{href="/docs/reference"\s+class="btn w-full justify-start btn-primary"}

    # A page only the broad link matches still lights it.
    guide = %{assigns | current_path: "/docs/manual/scenes"}

    assert render_component(&HostLayoutNavigation.desktop_nav/1, guide) =~
             ~r{href="/docs"\s+class="menu-active"}
  end

  # `/games` starts with the letters of `/game`; they are different pages, in
  # different groups, so the sibling rule above cannot settle it.
  test "a prefix match stops at a path segment" do
    nav = [
      %{"label" => "Learn", "items" => [%{"label" => "Word games", "href" => "/games"}]},
      %{"label" => "News", "items" => [%{"label" => "The Game", "href" => "/game"}]}
    ]

    games = %{base_assigns(nav) | current_path: "/games"}
    html = render_component(&HostLayoutNavigation.desktop_nav/1, games)
    assert html =~ ~r{href="/games"\s+class="menu-active"}
    refute html =~ ~r{href="/game"\s+class="menu-active"}

    nested = %{games | current_path: "/game/web"}
    html = render_component(&HostLayoutNavigation.desktop_nav/1, nested)
    assert html =~ ~r{href="/game"\s+class="menu-active"}
    refute html =~ ~r{href="/games"\s+class="menu-active"}
  end

  test "mobile hamburger is a <details> toggle (native open/close, focus-independent)" do
    html =
      render_component(
        &HostLayoutNavigation.mobile_nav/1,
        base_assigns([
          %{"label" => "Play", "href" => "/play"}
        ])
      )

    # A <details data-navbar-dropdown> with a <summary> trigger — not a
    # tabindex/focus dropdown (which gets stuck when focus is lost on alt-tab).
    assert html =~ ~r/<details[^>]*data-navbar-dropdown/
    assert html =~ ~r/<summary[^>]*aria-label/
    refute html =~ ~s(<button\n)
    refute html =~ ~s(tabindex="0")
    # Its X, as every popup's (`pop_close/1`).
    assert html =~ ~r/<button[^>]*data-navbar-close/
  end

  test "mobile: one top-level group open at a time, nested groups left alone" do
    html =
      render_component(
        &HostLayoutNavigation.mobile_nav/1,
        base_assigns([
          %{
            "label" => "Learn",
            "items" => [
              %{"label" => "Words", "href" => "/words"},
              %{"label" => "More", "items" => [%{"label" => "Tests", "href" => "/tests"}]}
            ]
          },
          %{"label" => "Social", "items" => [%{"label" => "Friends", "href" => "/friends"}]}
        ])
      )

    # A shared `<details name>` is the browser's own accordion. The nested
    # "More" must not share it, or opening it would close "Learn" around it.
    assert length(Regex.scan(~r/<details[^>]*name="mobile-nav"/, html)) == 2
    assert length(Regex.scan(~r/<details(?![^>]*data-navbar-dropdown)[^>]*>/, html)) == 3
  end

  test "a visitor's bar has Log in and Register as two buttons, not a dropdown" do
    html =
      render_component(
        &HostLayoutNavigation.desktop_account/1,
        base_assigns([%{"label" => "Play", "href" => "/play"}])
      )

    assert html =~ ~s(href="/users/log_in")
    assert html =~ ~s(href="/users/register")
    refute html =~ "<details"
  end

  test "one of the two is primary: Register, or Log in on its own page" do
    at = fn path ->
      render_component(&HostLayoutNavigation.desktop_account/1, %{
        base_assigns([])
        | current_path: path
      })
    end

    for path <- ["/", "/users/register"] do
      assert at.(path) =~ ~r{href="/users/register"\s+class="btn gap-1 btn-primary"}, path
      assert at.(path) =~ ~r{href="/users/log_in"\s+class="btn gap-1 btn-surface"}, path
    end

    assert at.("/users/log_in") =~ ~r{href="/users/log_in"\s+class="btn gap-1 btn-primary"}
    assert at.("/users/log_in") =~ ~r{href="/users/register"\s+class="btn gap-1 btn-surface"}
  end

  test "mobile: a visitor's menu still holds Log in and Register" do
    html = render_component(&HostLayoutNavigation.mobile_nav/1, base_assigns([]))
    [_before_menu, menu] = String.split(html, "dropdown-content", parts: 2)

    assert menu =~ ~s(href="/users/log_in")
    assert menu =~ ~s(href="/users/register")
  end

  test "mobile: pinned items render inline (outside the dropdown menu)" do
    html =
      render_component(
        &HostLayoutNavigation.mobile_nav/1,
        base_assigns([
          %{"label" => "Coins", "href" => "/shop", "icon" => "hero-star", "mobile" => "pinned"},
          %{"label" => "Play", "href" => "/play"}
        ])
      )

    # Pinned link is present, and it sits before the dropdown menu markup.
    assert html =~ ~s(href="/shop")
    [before_menu, _menu] = String.split(html, "dropdown-content", parts: 2)
    assert before_menu =~ ~s(href="/shop")
    refute before_menu =~ ~s(href="/play")
  end

  test "the account's rows stand in the desktop menu's order, the theme switch before Log out" do
    html =
      render_component(&HostLayoutNavigation.account_rows/1,
        account_links: [%{"label" => "Classes", "href" => "/classes"}]
      )

    places =
      for mark <- [
            "/users/settings",
            "/classes",
            "/notifications",
            "phx:set-theme",
            "/users/log_out"
          ] do
        {at, _} = :binary.match(html, mark)
        at
      end

    assert places == Enum.sort(places)
  end
end
