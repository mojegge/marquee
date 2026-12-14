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
