# Marquee for iPhone and iPad

A SwiftUI app for your own Jellyfin server and Marquee's music service. It needs iOS 18, and uses Liquid Glass on iOS 26.

`Config.xcconfig` holds a placeholder address. Put your own Marquee address and app identifier there for a local build, and
don't commit them. The GitHub workflow builds with the placeholders, so its unsigned `.ipa` needs `MarqueeHost` and
`CFBundleIdentifier` set in `Info.plist` before it is signed.

`tests/screens.sh` runs the app in the simulator against a pretend server with made-up titles.

`collections.mjs` copies the film collections from the website's `collections.js`; run it from the repo root after changing them there.

Looks (`Looks.swift`, `Winter.swift`) follow the login, as on the website. Their pictures come from the server after signing in:
never add character artwork to this repo. The fonts are the website's, under the SIL Open Font License.
