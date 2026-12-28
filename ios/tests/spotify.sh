#!/bin/bash
# Exercise the real import methods with in-memory responses, without a server or Apple SDK.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
{
  echo 'import Foundation'
  sed -n '/^struct ItemList:/,/^enum AccountStore/{ /^enum AccountStore/!p; }
          /^struct Problem:/,/^}/p' Marquee/Jellyfin.swift
  cat <<'SWIFT'
@MainActor final class Jellyfin {
    var me: Account? = Account(servers: [], token: "", userId: "owner", userName: "", device: "")
    var hidesExplicit = true
    var saved: [String: Any] = [:]
    var calls: [String] = []
    static let decoder = JSONDecoder()
    func allowed(_ items: [Item]) -> [Item] { items.filter { !$0.isExplicit } }
    func get<T: Decodable>(_ path: String, _ values: [String: Any?]) async throws -> T {
        let ids = path == "/Items" ? ["a","b"] : ["a"]
        return ItemList(items: ids.map { id in var it = Item(id: id); it.type = "Audio"; return it }) as! T
    }
    func send(_ path: String, _ values: [String: Any?] = [:], method: String, body: [String: Any]? = nil) async throws -> Data {
        calls.append(path)
        if path == "/Playlists" { precondition(body?["Ids"] as? [String] == ["a","b"]) }
        else { precondition(values["ids"] as? String == "b") }
        return Data(#"{"id":"abcd"}"#.utf8)
    }
    func serviceData(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 25) async throws -> Data {
        if method == "PUT" { saved = body! }
        return Data(#"{"id":"abc","name":"Mock","owner":"Test","tracks":[{"title":"A","lib":"a"},{"title":"B","yt":{"videoId":"v"}},{"title":"C","yt":{"videoId":"c","explicit":true}},{"title":"D"},{"title":"E","lib":"b"}]}"#.utf8)
    }
}
SWIFT
  sed -n '/^\/\/ MARK: Spotify imports/,$p' Marquee/Jellyfin.swift
  cat <<'SWIFT'
@main struct Test {
    @MainActor static func main() async throws {
        let link = "spotify:playlist:0123456789012345678901"
        precondition(SpotifyList.accepts(link))
        precondition(!SpotifyList.accepts("spotify:track:0123456789012345678901"))
        let jf = Jellyfin()
        var result = try await jf.spotifyList(link: link)
        precondition(result.songs.map(\.id) == ["a","yt:v","b"])
        precondition(result.hidden == 1 && result.missing.first?.title == "D")
        _ = try await jf.saveImport(result)
        precondition(jf.saved["owner"] as? String == "Test" && jf.saved["url"] as? String == link)
        result.jf = jf.saved["jf"] as? String
        _ = try await jf.saveImport(result)
        precondition(jf.calls == ["/Playlists","/Playlists/abcd/Items"])
        print("Spotify import checks passed")
    }
}
SWIFT
} > "$tmp/Test.swift"
swiftc -parse-as-library "$tmp/Test.swift" -o "$tmp/check"
"$tmp/check"
