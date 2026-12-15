# Notes for AI coding agents (Codex, Claude, etc.)

## Deploying
**Pushing to `main` is the deploy.** The live site polls this repo and picks up
the newest `main` within about 2 minutes. No workflow, token or server access is
needed, and none should be added to this public repo.

- After pushing, wait ~2 minutes, then check the live page's `version.txt`
  (it holds the deployed commit SHA) or hard-refresh the app.
- Only files in the repo root are served. Keep the app static (no build step).
- `config.js` is NOT in the repo on purpose: it holds the owner's server
  addresses and lives only on the server. Never commit it, never add real
  hostnames/IPs, tokens or passwords to this repo (it is public).
- Do not add GitHub Actions that need secrets.

## Code
- Everything is in `index.html` (HTML + CSS + vanilla JS). Keep it working in
  iPhone Safari (home-screen web app), desktop Safari, Chrome and Edge.
- Talks to the Jellyfin REST API with the user's token; test against a real
  server where possible.

## Music service (`server/`)
- `server/app.py` is a small Python service on the NAS (instant YouTube Music
  search, streaming proxy, "Add to NAS"). The site reaches it same-origin at
  `/api/` (nginx proxies it). Endpoints: `GET /api/health`, `GET /api/search?q=`,
  `GET /api/stream/<videoId>?api_key=<jellyfin token>`, `POST /api/add`,
  `GET /api/jobs`. Every call except health needs a valid Jellyfin token.
- The updater syncs `server/` to the NAS too; `app.py` restarts itself when it
  changes. All settings are environment variables set on the NAS, never in git.

## Commit credit
The owner likes seeing which AI made each change. End every commit message
with a blank line and a co-author trailer naming yourself, for example:

    Co-authored-by: Codex <noreply@openai.com>

(Claude uses `Co-Authored-By: Claude <noreply@anthropic.com>`.) Keep the trailer
on squash merges too.
