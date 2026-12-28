# Marquee for iPhone and iPad

A SwiftUI app for your own Jellyfin server and Marquee's music service. It needs iOS 18, and uses Liquid Glass on iOS 26.

`Config.xcconfig` holds a placeholder address. Put your own Marquee address and app identifier there for a local build, and
don't commit them. The GitHub workflow builds with the placeholders, so its unsigned `.ipa` needs `MarqueeHost` and
`CFBundleIdentifier` set in `Info.plist` before it is signed.

`tests/screens.sh` runs the app in the simulator against a pretend server with made-up titles.

`collections.mjs` copies the film collections from the website's `collections.js`; run it from the repo root after changing them there.

Looks (`Looks.swift`, `Winter.swift`) follow the login, as on the website. Their pictures come from the server after signing in:
never add character artwork to this repo. The fonts are the website's, under the SIL Open Font License.

## Watch together
`Together.swift` joins the website's rooms (`server/together.py`) and keeps the film on the room's moment; `TogetherViews.swift` has the
button, panel and invites. The sums are the ones in `index.html` (`tgTick`): change both together. Apple's player has its own buttons, so
presses are noticed by what they do to the film (`pressed`): anything in the app that moves the film itself must go through `hold`, `go` or
`move`, or it counts as the person's press. Another film played while in a room takes the room along. `tests/together.sh` goes through
an evening with a pretend friend, using the real room code.

## AutoMix
The server renders each change of song (`GET /api/mixlive`, see `docs/automix.md`). `AutoMix.swift` downloads that and the next song, finds
where they fit by comparing the sound, and builds the transition plus the rest of the next song as one item. `MusicPlayer` starts it on a second
`AVQueuePlayer` at an exact host time, so nothing depends on timers and it works with the screen locked. If anything isn't ready or doesn't
line up, the songs simply play one after another. `MusicPlayer.player` is replaced at every mix: never keep a reference to it.
`MixCheck.swift` compares both joins with the untouched songs in the simulator (`MIXCHECK` lines in the log).

## Downloads
`Downloads.swift` keeps songs, covers and lyrics in Application Support, per person, using a background session. When the server can't be
reached the app opens on them. A file is only kept if it is really sound and as long as the song.

## Playground
`Playground.swift` has the games. `PlaygroundTV.swift` works out what is on from the clock, with the same sums as the website's `fun.js`, so
that every screen shows the same programme: change both together. `SoundLab.swift` changes the sound of songs with an audio tap, which iOS
only allows on whole files, so a streaming song is fetched and swapped in first. `PlaygroundStage.swift` has Visuals (its Metal shaders are
compiled when it opens) and Sing along. `python3 tests/mock.py` answers for Movie match too.
