# Notes for AI coding agents (Codex, Claude, etc.)

## Deploying
**Pushing to `main` is the deploy.** The live site polls this repo and picks up
the newest `main` within about 2 minutes. Deploying needs no workflow, token or
server access, and none should be added to this public repo.

- After pushing, wait ~30 seconds, then check the live page's `version.txt`
  (it holds the deployed commit SHA) or hard-refresh the app.
- Only files in the repo root are served. Keep the app static (no build step).
- `config.js` is NOT in the repo on purpose: it holds the owner's server
  addresses and lives only on the server. Never commit it, never add real
  hostnames/IPs, tokens or passwords to this repo (it is public).
- Do not add GitHub Actions that need secrets.

## Tests
- `.github/workflows/tests.yml` runs every file in `tests/` on each pull request. Run the same thing yourself with `bash tests/run.sh`,
  most of all before pushing straight to `main`, which skips that check.
- A new `tests/<name>.js` or `tests/test_<name>.py` is picked up by itself. It must exit with an error when it fails, and not need the internet.

## Code
- Everything is in `index.html` (HTML + CSS + vanilla JS). Keep it working in
  iPhone Safari (home-screen web app), desktop Safari, Chrome and Edge.
- Talks to the Jellyfin REST API with the user's token; test against a real
  server where possible.
- Music: the playing song and the next one are downloaded in full in the
  background (`fullCache`, memory only, ~3 songs). Playback starts from the
  stream; if it stalls or errors, it switches to the full copy at the same
  position, and a song that's already cached starts from the copy.
- Search: Enter only closes the keyboard. It must not auto-play anything.

## App feel (no zoom, swipe back or selecting)
- The owner wants no zooming, no swiping back and no selectable text. It is the "app feel" script block at the top of the JS in `index.html`,
  plus the CSS next to `input,select`. Text boxes keep selecting and pasting, and text boxes on phones must be at least 16px or iPhones zoom in.
- Only sideways wheel events with nothing left to scroll are cancelled. Never cancel an up/down wheel or touch: that froze the page once.

## Swiping the player
- Left is the next song, right the previous one, up on the mini player opens Now Playing and down puts it away. By touch (it follows
  the finger) or two fingers on a trackpad; one swipe is one song. It is the "swipe the player" block in `index.html`.
- Now Playing and the remote screen share `#np`: get it with `npEl()`, close it with `npLeave()`, and call `npDress(el)` after
  redrawing it. It grows out of the small player: `npLook()` says how each part looks at any point between the two. It stays in the
  page for a moment while it leaves, so check `npOpen`, not whether `#np` exists. Test: `node tests/swipe.js` (needs Playwright).

## Animations
- The owner wants lots of them, smooth, and slower on phones (`PHONE`, `SLOW`, `--mo`). Script ones are in the "animations" block of
  `index.html`, simple ones in the CSS under the same heading. Only move translate, scale, rotate and opacity.
- The player is redrawn all the time: put its moves in `redrawn()` with a start time, so a redraw picks them up instead of restarting them.
- Never hide something first and rely on an animation to show it. Everything is off with reduced motion (`still()`).
  Test: `node tests/motion.js`.

- On wide screens (`npWide`, `.wide`) the cover is as big as the height allows (`--cov`; the owner wants it big, so new controls must not eat into it) and lyrics or the queue sit beside the cover (`.duo`); on phones they take its place. Test: `node tests/side_lyrics.js`.

## Music service (`server/`)
- `server/app.py` is a small Python service on the NAS (instant YouTube Music
  search, streaming proxy, "Add to NAS"). The site reaches it same-origin at
  `/api/` (nginx proxies it). Endpoints: `GET /api/health`, `GET /api/search?q=`,
  `GET /api/stream/<videoId>?api_key=<jellyfin token>`, `POST /api/add`,
  `GET /api/jobs`. Every call except health needs a valid Jellyfin token.
- The updater syncs `server/` to the NAS too; `app.py` restarts itself when it
  changes. All settings are environment variables set on the NAS, never in git.

## Add album (own files)
- Music › "Add album" (`#/add-album`, `addAlbumPage`) takes a folder, songs or a zip the person already has, and `server/albums.py`
  saves it to `Artist/Album` in the music library. Endpoints are listed at the top of that file. Test: `python -m unittest tests.test_albums`.
- The proxy allows 1 MB per request and the NAS is short on memory: files go up in 960 KB pieces written straight to disk. Never
  read a whole upload into memory. Upload state is on disk, so a service restart doesn't lose it.
- File names from the browser or a zip are hints only. Never build a path from them; use `safe_name()` on the checked artist, album and titles.

## Album covers
- yt-dlp attaches the video's still picture. `server/covers.py` replaces it with the square cover from YouTube Music, only when artist
  and album match exactly, and writes `cover.jpg` for the album. `python covers.py` reports old songs with a still, `--apply` repairs them.
- Stem files are named after a song's size and date: anything that edits a song must rename its stem too (see `swap`).
  Test: `python -m unittest tests.test_covers`.

## Moving covers
- `loopOn()` plays the artist's own animated cover on Now Playing and album pages when the album has one. `server/animated.py` finds it
  (iTunes Search API for the artist's list of albums, then the public album page, same artist and album, this edition first and then another) and keeps the loop in `/app/data/animated`, never in this
  repo. No key, sign-in or borrowed token, nothing protected, and no video conversion. Many albums have none: remembered for 14 days.
  Keep the gap between searches, Apple turns away more. Tests: `python -m unittest tests.test_animated`, `node tests/loop.js`.
- `coverMove()` makes every other cover drift with CSS alone, also on the remote screen.
- Animate only `scale`, `translate`, `rotate` and `opacity`. Now Playing is redrawn on every play and pause, so the motion is placed by the
  clock (`animation-delay`) or it would jump. Off in Settings, or with reduced motion, means the plain cover.
  Test: `node tests/cover_motion.js` (needs Playwright).

## Spotify import
- `#/import` page (also opens when a Spotify link is pasted into Search).
  `POST /api/import/spotify {url}` (`server/spotify.py`) reads the public embed
  page (no Spotify keys, up to ~100 songs), matches each song to the Jellyfin
  library, else YouTube Music. The app plays the mix, saves library matches as a
  Jellyfin playlist (and updates it on re-import), and "Add N to NAS" queues the
  rest (server runs one add at a time; at most two YouTube lookups run at once, warm-ups one at a time). "Save as playlist" always works: the
  import is kept per user on the NAS (`GET/PUT/DELETE /api/imports/<id>`,
  shown under Music › Playlists › From Spotify, YouTube songs included) and the
  library songs go into a Jellyfin playlist, which catches up with newly added
  songs every time the saved import is opened.

## Commit credit
The owner likes seeing which AI made each change. End every commit message
with a blank line and a co-author trailer naming yourself, for example:

    Co-authored-by: Codex <noreply@openai.com>

(Claude uses `Co-Authored-By: Claude <noreply@anthropic.com>`.) Keep the trailer
on squash merges too.

## Auto Mix (DJ transitions)
- `server/mixer.py` analyses each song once with librosa (tempo, beats, bars,
  phrases, energy, rough vocal presence, key) into `/app/data/analysis/`, and
  `plan(A, B)` picks the handover: `blend` (beat-matched, bass swap, high-pass),
  `loop` (repeat A's last bar while B comes in), `echo` (echo-out when tempos are
  too far apart) or `fade`, plus `slowA` (ease A's tempo toward B) and a glide of
  B back to normal speed. When tempos match, `_long_blend` is used first: B's intro
  beat starts early under A's last lines, B's lyrics land where A's end (bass
  swap there), both beats ride together, then A fades; `loop.at` stretches A by
  looping its last instrumental bar when its outro is short (`plan.mix` holds
  the timings, in A-seconds after `aStart`). When B starts rapping straight away, `_extend` is used
  instead (`plan.ext`): A finishes every word, its beat carries on 2-4 bars
  (B always at normal speed from its entry, A does all the easing; looping a clean beat-only phrase, picked by `_pick_loop` on real bar times, seams crossfaded) while its speed glides to B's tempo, then B
  drops in from its first beat (client: `djExtend`, preview: `render_extend`).
  The app sends synced-lyrics timings as `av`/`bv` on `/api/mixplan`. Bump `PLAN_VERSION` when plans change. Endpoints: `GET /api/mixplan?from=<id>&to=<id>`,
  `GET /api/analyze/<id>`, `GET /api/clip?src=&start=&dur=` (WAV, for loops).
  `GET /api/mixdemo?from=&to=` renders the planned transition to an mp3
  (`server/render.py`, mirrors djStart); the queue's "Hear next mix" button uses it.
  Ids are Jellyfin item ids or `yt:<videoId>`.
- The player side is the "DJ-style Auto Mix" block in `index.html` (djFetchPlan,
  djCheck, djStart). Every deck runs through a Web Audio chain
  (mute → low-shelf → high-pass → gain, plus an echo send) when Auto Mix is on.
  The older simple crossfade remains the fallback when no plan is available.

## Remote control + queue memory
- Every signed-in Marquee window reports what it's playing (`POST /api/remote/state`)
  and long-polls `GET /api/remote/poll?dev=&ver=` for commands (`server/remote.py`,
  in memory, per Jellyfin user). Other windows show it: a bar in place of the mini
  player when idle, a devices button in the mini/full player, and a remote screen
  (play/pause, skip, seek, Up next, "Play here" to move the queue to this device).
  Commands: `POST /api/remote/cmd {dev, cmd:{do:toggle|play|pause|next|prev|seek|skip|jump}}`.
- The queue, current song and position are kept in localStorage (`lastQ:<userId>`)
  and come back paused when the app is opened again; Play resumes at that spot.

## Auto Mix rules (from the owner) and the pre-built clip
- Full write-up, rules and the next step (stem separation): `docs/automix.md`.
- Rules: two vocal lines never overlap; tempo changes start early and move slowly
  (glides of ~20-30 s, at most ~15% per song, meeting in the middle); merging the
  beats is the main goal; it must be continuous, never a break or a stop; loops
  or early cuts of lyrics must be seamless.
- Live playback uses `GET /api/mixlive?from=&to=&av=&bv=` (`mix_live` in app.py):
  a gapless FLAC of the whole transition plus an `X-Mix` header
  `{aFrom, bAt, bEnd, dur}`. It starts on untouched A at `aFrom` and ends on
  untouched B at `bEnd`. The app (`djLive*` in index.html) starts it on the
  AudioContext clock, then pulls B's player onto it and crossfades over in the
  last ~1.5 s. The old live mix (`djStart`/`djExtend`) is only the fallback.

## Space bar
- One handler (`spaceAction` in `index.html`): open video, then the song, then the title on the page. A film or show page beats a song
  that was paused somewhere else. Text boxes, dialogs and a button reached with Tab keep their normal Space. New screens with one main
  Play button: add it to the selector there, don't add another key handler.

## Look, home rows and search
- Looks: plain Marquee is the default and the sign-in page. `GET /api/theme` returns `{theme, home}` for the signed-in user from
  `/app/data/looks.json` on the NAS (usernames stay out of the repo); `setLook()` puts `data-look` on `<html>`. Themes: `kuromi`
  (dark), `baby` (light pastels). Colours are CSS variables: use `--ink`, `--on`, `--pop`... and never hard-code dark ones.
- `home: "kids"` swaps Home, Surprise me and empty-search picks for little kids' titles (`kidLevel`). It is a default view, not a lock.
- A look can have a cast: pictures in `/app/data/theme/pals-<theme>/`, served one by one by `/api/theme/pal/<name>` to users of that look only.
- The repo only holds our own drawn motifs (`MARKS`, lace edge).
  Never commit character artwork: it belongs to its owner and this repo is public.
- The owner's own pictures (`ART`: logo, hero, loader) are files on the NAS (`/app/data/theme`), set in Settings and served by
  `GET /api/theme/<slot>` with a token, so they never show on the sign-in page. `PUT` is admin only.
- Fonts `font-*.woff2`: UnifrakturCook for all text, picked by the owner, with M PLUS Rounded 1c for letters it lacks (kuromi), Cherry Bomb One and Fredoka (baby), all SIL Open Font License.
- Home rows load one at a time as they come near the screen (`lazy` in `homePage`). Add new rows there, and keep requests light.
- Library search runs in the browser: `libraryIndex()` loads names once and `searchIndex()` ranks them (typos, accents,
  artist + title together). Test with `node --test tests/search.js`. Keep the `const fold=` ... `let songIndex=null` block free of DOM code.

## Collections (`collections.js`)
- Home's Collections row, `#/collections`, `#/collection/<id>`, the chips on a film's page and collection results in Search. Loaded by `loadCols()`
  when needed. The lists are written by hand at the top of the file: a film is `title|year|IMDb id`, a collection has one or more running orders.
- They don't use Jellyfin's own collections (TMDb Box Sets): those miss orders that cross series, and a login only sees them if it
  has access to the Collections folder. Films someone doesn't have are left out; two films make a collection.
- `colIndex()` asks for every film once an hour per device (ids and paths only). Don't make that request heavier or more frequent.
- The same film can be there twice: the stored copy opens, and having watched either copy counts. Test: `node tests/collections.js`.

## Profile button and several people on one device
- `#who` in the top bar opens `whoMenu()`: switch, add another person, Settings, Sign out. On phones it takes the Settings icon's place.
- Others signed in on this device are in `mq_people`, each with their own token and device id. `changePerson()` reloads the page so nothing in
  memory crosses over. Anything new kept in localStorage must have the user id in its key, or be added to `MINE`.
- Signing out forgets only that person. Test: `node tests/profile.js`.

## Starting films and choosing the soundtrack
- Chrome and Edge now answer yes to "can you play HLS?". Never use that alone to mean Safari: use `canNativeHls()`. Offering them Dolby (AC-3/E-AC-3)
  makes the first try fail and the film restart as a 720p conversion.
- `pickAudio` skips audio description and commentary, and prefers English unless the default track is the title's `OriginalLanguage`; a track picked in the player always wins. Send `MediaSourceId` with any track number or Jellyfin ignores it. `canPlayFile` stops us playing a file untouched when the
  browser would use a different track. Then Jellyfin repackages it (video copied, sound converted), which is much quicker than a full conversion.
- `playVideo` is the way in: it shows the "Opening…" screen at once and, if the title doesn't open, the reason with Try again. `openVideo` does the work
  and throws on failure. Titles not stored on the NAS can keep `PlaybackInfo` waiting for a minute or more, so never leave Play without feedback.
- Tests: `node --test tests/video_start.js`.

## Subtitles
- Jellyfin's own subtitle address reads the whole film first (16 to 26 minutes was measured), so never use it for text tracks inside a file unless
  the quick way failed. `streamSubs` asks `GET /api/subtitles?item=&source=&track=&from=` (`server/subtitles.py`) for 5 minutes at a time from where
  you are, adds the lines as they arrive, and starts a new stretch after a jump. Separate subtitle files still come from Jellyfin.
- The NAS disks read some films at only 2-3 times their playing speed, so every extra second read costs time and competes with the film:
  keep the start close to the current moment and the reading gentle. Opening the CC menu warms up the English track (`warmSubs`).
- Changing a text track never restarts the film. Picture ones (PGS, DVD) are drawn into the video by the server, so those do (`subInPicture`).
- It must be an event stream: the tunnel holds back other kinds of answer until they are complete.
- Tests: `python3 -m unittest tests.test_subtitles`, `node --test tests/subtitles.js`.

## Watch together

Rooms where every player follows one timeline (`server/together.py`, "watch together" block in
`index.html`). It does not use Jellyfin's SyncPlay.

- The room says "at server time `at` the film is at `pos`". Each window works out the server's clock
  from its quickest `GET /api/together/time` round trips and places itself (`tgTick`, 10 times a second).
  A play is set a moment ahead so all screens start together; small gaps are closed by playing up to 8%
  faster or slower; bigger ones by waiting on a frame just ahead of the room (`TG.jump`).
- `/api/together/{create,join,leave,act,poll,time}`, signed-in users only, in memory. Changes arrive by
  long poll, which passes through the existing nginx and tunnel. After a restart (410) the first window
  back brings the room with it (`revive`).
- After a skip or a new film the room waits up to 10 s for everyone to buffer. Late joiners never hold it up.
- Open rooms reach other windows through the remote-control poll (`rooms`), which shows the Join banner. Never to someone in the
  room under the same login, never for an `idle` room (paused 5 min, or the film ran out), and never again once closed
  (`tgHide`, kept 12 h). The film's own page always offers Join while its room is open.
- A window that dies silently stops polling, so `_sweep` clears it. Don't rely on polls alone for that.
- In a room, anything that plays, pauses or seeks the video must go through `vToggle` / `vSeekTo`, and
  opening another film through `playVideo`, or that screen will simply be pulled back to the room.
- The iPhone app is in the same rooms (`ios/Marquee/Together.swift`), so keep what the endpoints answer the same for both.
- Tests: `python3 -m unittest tests.test_together`, and `ios/tests/together.sh` on a Mac.

## Playground (`fun.js`)
- Marquee TV, visuals, sing-along, sound lab, Guess the song, Movie match, film crates and film glow live in `fun.js`, loaded by `loadFun()`
  after sign-in. It shares the page's globals. Home row and page tiles come from `FUN` in `index.html`; pages are `#/fun/<id>`.
- Marquee TV works out what's on from the clock and the item ids, so every device agrees and the server does nothing. It plays with
  `{tv:true}`, which skips Jellyfin's playback reports: tuning in halfway must never touch Continue watching.
- Music goes deck -> Auto Mix chain -> `out()` (one bus) -> Sound lab -> speakers. Never connect to `ctx.destination` directly.
  Slowed / sped up set `labRate`, and Auto Mix stands down while it isn't 1.
- `visuals*.min.js` are Butterchurn and its presets (MIT), unmodified, fetched only when Visuals opens.
- Movie match rooms are in memory in `server/moviematch.py`. Test: `python -m unittest tests.test_moviematch`.
- In the kids' home (`look.home`), TV channels, match and crates only use little ones' titles.

## Liquid Glass (optional, Settings, per device)
- The styles are one block at the end of the CSS in `index.html`, all under `html[data-liquid-glass=true]`; with it off nothing may change.
- Only floating things (top bar, tab bar, mini player, back button, menus, dialogs) get `backdrop-filter`. Buttons, chips and fields use the painted
  `--fill` + `--rims`. Don't add a blur to anything that repeats on a page: dozens of them make phones stutter.
- `glassLens(el)` bends the page around a panel's rim with an SVG filter. Only Chromium with a mouse gets it; Safari and phones keep `--frost`.
- Text must stay readable over white and busy posters in all three looks, so check `--gt` (tint) and `--frost` against those before making the glass clearer.

## Christmas look (Settings, per device)
- A layer over whichever look is on: snow, lights, settled snow and a forest at the end of each page. `setWinter()` puts `data-winter` on `<html>`;
  Automatic means December to 6 January (`christmas()`). The CSS is the last block of the styles, all under `html[data-winter]`; off must change nothing.
- `winterArt()` draws every picture as SVG in the look's colours (`WINTER`) and hands them over as `--w-...`. A new look needs a `WINTER` entry.
- Snow is three big tiles that move with `translate`, not one element per flake, so phones stay smooth. It never covers a film or Now Playing.
  Test: `node tests/winter.js` (needs Playwright).
