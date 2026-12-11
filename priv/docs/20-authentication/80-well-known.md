---
icon: hero-link-solid
---

# Mobile app links / .well-known

## Where to put the files

Place them under the host app's static folder (repo root `priv/static`) so they are served at the web root:

```text
priv/static/.well-known/assetlinks.json
priv/static/.well-known/apple-app-site-association
```

Example files are included in that folder with a .example suffix.

## Serving rules & notes

- Served at: https://your-domain/.well-known/assetlinks.json and https://your-domain/.well-known/apple-app-site-association
- Both are served as `application/json` (`GamendWeb.Plugs.WellKnown`), the extensionless Apple file included
- The file is read on every request. A project's own copy in its static overlay (`GAMEND_CONTENT_STATIC_DIRS`, `static/` then `priv/static/` in the working directory) wins over the built-in one and is served as soon as it is saved; one built into a release needs a rebuild and redeploy
