---
icon: hero-square-3-stack-3d-solid
---

# Elixir App Starter

Instead of assembling a host app by hand, start from the maintained example repository: [github.com/appsinacup/gamend_starter](https://github.com/appsinacup/gamend_starter). Clone it, run it locally with `mix dev.start`, then customize. To deploy it, follow the [Deployment](/docs/deployment) guide.

## Recommended project shape

If you want to customize Gamend in Elixir, the clean model is to own a small runnable host app and pull the shared code in as dependencies. Do not depend on the umbrella root itself. The host is the extension point; core and web are the reusable packages.

```text
my_game/
  mix.exs
  config/
  assets/
  lib/
    my_game/
      application.ex
      router.ex
    gamend_web/
      controllers/
      live/

# Your app owns the router, supervision tree, config and host pages.
# The endpoint (GamendWeb.Endpoint) and shared functionality
# come from the gamend_core and gamend_web deps.
```

## Dependency boundary

A new starter app should depend on gamend_core and gamend_web, while keeping its own host code, router, assets, config, and branding files in the new repository. The endpoint is not yours: `GamendWeb.Endpoint` ships with gamend_web and serves your router.

| Keep in your app | Pull from dependencies |
|---|---|
| Host router and application (supervision tree) | Domain logic from gamend_core |
| Host-owned layouts, pages, branding, and runtime config | The endpoint, reusable controllers, LiveViews, channels, and plugs from gamend_web |
| Host app assets/config plus release and deploy files | Schema/context updates from upstream releases |

## Minimal mix.exs shape

The starter app should be a normal Mix project, not another umbrella root. Use versioned Hex deps, or path deps to a sibling gamend checkout, and keep heroicons as a direct dependency because the published web package cannot declare it.

```elixir
defp deps do
  [
    # Use Hex versions once published, or path/git deps while bootstrapping
    {:gamend_core, "~> 1.0"},
    {:gamend_web, "~> 1.0"},
    {:heroicons,
     github: "tailwindlabs/heroicons",
     tag: "v2.2.0",
     sparse: "optimized",
     app: false,
     compile: false,
     depth: 1}
  ]
end
```

## What to copy into a starter repo

If you create a starter repository, keep the runtime shell small. Copy the host app as your seed, then prune infrastructure that your starter does not want to promise by default.

- Copy the current host app as the starting runtime shell
- Copy the root config/, assets/, and the static files your host actually serves
- Keep start/build scripts that make local development work out of the box
- Drop optional infra like nginx, grafana, stress tooling, or extra docs unless your starter wants to maintain them

## How to remove or add product surface

Do not think of gamend_web as something you trim file-by-file inside the dependency. If you want less product surface, remove routes, links, and host-owned pages from your starter app. If you want more, add host routes and new app code alongside the shared modules.

Your router mounts core's routes with the macros of `GamendWeb.Router.Shared`; leave a macro out and that whole surface is gone. To drop one page, give its macro `except:`, a literal list checked at compile time, and core's links to that page go with it:

```elixir
gamend_api_routes(except: [:payments_catalog, :stripe_checkout, :report])
gamend_signed_in_routes(except: [:chat, :store, :groups, :friends])
gamend_current_user_routes(on_mount, except: [:groups, :tournaments, :redeem, :report, :play])
```

A page that lives in two macros (`:groups`, `:report`) is left out of both. To serve your own page instead, leave core's out and route yours at the same path in the macro's `do` block. There are no settings that switch a page off: the old `GAMEND_FEATURES_WEB_*` and `GAMEND_REPORTS_ENABLED` variables are no longer read, and a build whose config still sets one of the old `GamendWeb.Features` keys to `false` (`web_chat`, `play`, `stripe_checkout_api`, …) fails to compile and says what to write.

## Stylesheet

Your `assets/css/app.css` starts with `@import "../vendor/gamend/gamend.css";`, which brings Tailwind, core's sources, heroicons and core's classes. The `:gamend_assets` compiler (`compilers: Mix.compilers() ++ [:gamend_assets]` in `mix.exs`) writes `assets/vendor/gamend/` on every compile; add that folder to `.gitignore`. Details are in [Theme](/docs/theme#cores-stylesheet).

### Recommended long-term setup

A dedicated starter repository is better than asking users to clone the whole upstream repo and delete pieces. The starter repo should own the runnable host and developer workflow, while upstream releases provide reusable core and web packages.
