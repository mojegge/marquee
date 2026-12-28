# Marquee for iPhone and iPad

A SwiftUI app for your own Jellyfin server and Marquee's music service. It needs iOS 18, and uses Liquid Glass on iOS 26.

`Config.xcconfig` holds a placeholder address. Put your own Marquee address and app identifier there for a local build, and
don't commit them. The GitHub workflow builds with the placeholders, so its unsigned `.ipa` needs `MarqueeHost` and
`CFBundleIdentifier` set in `Info.plist` before it is signed.

`tests/screens.sh` runs the app in the simulator against a pretend server with made-up titles.
