# Mm Freefall docs site

Static EN + MM site, no build step:

- `index.html` — the whole page (English + မြန်မာ, language toggle)
- `assets/style.css` — responsive phone + desktop; dark follows the system
  (`prefers-color-scheme`), no manual dark toggle
- `assets/app.js` — language toggle + nav anchors only; no tracking
- `.nojekyll` — serve files as-is

The Markdown docs in this folder (`PLAN.md`, `PRIVACY.md`, `SAFETY.md`,
`PLATFORMS.md`, …) stay alongside the site and are not overwritten.

## Deploy (GitHub Pages)

GitHub Pages can only serve the repo root or `/docs` from a branch, so the
site lives here in `docs/` (not a separate `docs-site/` folder):

1. Push to `main`.
2. Repo → **Settings → Pages → Build and deployment**:
   Source = **Deploy from a branch**, Branch = **main**, Folder = **/docs**.
3. The site publishes at <https://hidecard.github.io/mm-freefall/>.
   `index.html` is the landing page; the `.md` files are served raw
   (`.nojekyll`), and the page links to their readable GitHub versions.

Preview locally: open `docs/index.html` in a browser, or
`python3 -m http.server -d docs 8000` and visit `http://localhost:8000`.
Add `?lang=mm` to force Burmese, `?lang=en` for English.

Content mirrors README v1.2.0 (features, platforms, limits, install, packs,
MCP, privacy) — update this page in the same pass as a version bump.
