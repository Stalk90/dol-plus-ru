import Foundation
import CryptoKit

/// Splitting the game into parts: the manifest describes the current release.
///
/// The launcher downloads `manifest.json`, compares hashes with the installed
/// copy and fetches only the parts that changed.  `chunks` is reserved for
/// chunked HTML updates and may be absent.
struct GameManifest: Decodable, Equatable {
    struct Game: Decodable, Equatable {
        let version: String
        let build: Int
        let tag: String
    }

    struct HTML: Decodable, Equatable {
        let name: String
        let path: String
        let size: Int
        let sha256: String
        let packedSize: Int?
        let packSha256: String?
    }

    struct Img: Decodable, Equatable {
        let name: String
        let size: Int
        let sha256: String
        let bytes: Int?
        let files: Int?
    }

    struct Chunk: Decodable, Equatable {
        let index: Int
        let size: Int
        let sha256: String
    }

    let schema: Int
    let game: Game
    let html: HTML
    let img: Img
    let chunks: [Chunk]?
}

/// What is currently installed, persisted between launches.
struct GameInstallState: Codable, Equatable {
    var tag: String?
    var htmlSHA: String?
    var imgSHA: String?
}

/// Which parts of the package must be downloaded.
struct GameInstallPlan: Equatable {
    let html: Bool
    let img: Bool

    var isEmpty: Bool { !html && !img }
}

enum GameUpdateLogic {
    static let stateKey = "installedGameState"
    static let legacyVersionKey = "installedGameVersion"

    static func loadState(from defaults: UserDefaults = .standard) -> GameInstallState {
        guard let data = defaults.data(forKey: stateKey),
              let state = try? JSONDecoder().decode(GameInstallState.self, from: data) else {
            return GameInstallState(tag: defaults.string(forKey: legacyVersionKey))
        }
        return state
    }

    static func saveState(_ state: GameInstallState, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: stateKey)
        defaults.set(state.tag, forKey: legacyVersionKey)
    }

    /// Decides what to download.  `localHTMLSHA` is the hash of the installed
    /// HTML when it is already known (migration from the full-ZIP installs).
    static func plan(
        manifest: GameManifest,
        state: GameInstallState,
        localHTMLSHA: String?,
        htmlExists: Bool
    ) -> GameInstallPlan {
        let installedHTML = localHTMLSHA ?? state.htmlSHA
        let htmlNeeded = !htmlExists || installedHTML != manifest.html.sha256
        let imgNeeded = state.imgSHA != manifest.img.sha256
        return GameInstallPlan(html: htmlNeeded, img: imgNeeded)
    }

    static func needsUpdate(
        manifest: GameManifest,
        state: GameInstallState,
        localHTMLSHA: String?,
        htmlExists: Bool
    ) -> Bool {
        if state.tag != manifest.game.tag { return true }
        return !plan(
            manifest: manifest,
            state: state,
            localHTMLSHA: localHTMLSHA,
            htmlExists: htmlExists
        ).isEmpty
    }

    /// `game-0.5.12.11-r74` -> `0.5.12.11-r74`
    static func displayVersion(for tag: String) -> String {
        tag.hasPrefix("game-") ? String(tag.dropFirst("game-".count)) : tag
    }
}

enum FileDigest {
    static func sha256(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(ofFile url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
