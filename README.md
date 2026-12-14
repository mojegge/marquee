# Marquee

A fast, good-looking web app for a Jellyfin server: movies, TV shows and music in one place. Works in any modern browser and can be added to an iPhone home screen like a normal app.

## Features
- Home: rotating featured hero, Continue watching, Next up, Recently added per library
- Movies and Shows: grid with sort (recently added, A–Z, release date, rating, shuffle), unwatched / favourites / genre filters, infinite scroll
- Detail pages: backdrop, logo, cast, seasons and episodes, mark watched, favourite, trailer, "More like this"
- Video player: direct play when the device can, server conversion (HLS) when it can't, resume, subtitles and audio track picker, quality picker, AirPlay, picture-in-picture, up-next card and auto-play next episode, keyboard shortcuts
- Music: Listen now (on repeat, recently played, new, favourite albums), albums, artists, songs, playlists, favourites, instant mix / artist radio, shuffle, repeat, queue, full-screen now playing, lock-screen controls
- Search across everything
- Home and away addresses: tries the home server first and falls back to the away one

## Files
- `index.html`: the whole app (HTML, CSS, JS, no build step)
- `config.js` (not committed): optional defaults for the sign-in screen, see `config.example.js`
- `manifest.webmanifest`, icons: home-screen install

## Run
Serve the folder with any static web server (e.g. nginx). The Jellyfin server must allow cross-origin requests (it does by default). If the app is served over https, the Jellyfin address must be https too.

## Deploy
Pushing to `main` deploys automatically: the server pulls the latest `main` every 2 minutes (see `AGENTS.md`). `version.txt` on the live site shows the deployed commit.
