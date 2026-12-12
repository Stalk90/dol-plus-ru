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
        let rawName: String?
        let chunkSize: Int?
        let chunks: [Chunk]?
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

/// Which HTML chunks changed and how many bytes they need.
struct ChunkPlan: Equatable {
    let changed: [Int]
    let totalBytes: Int

    var isEmpty: Bool { changed.isEmpty }
}

enum ChunkPlanner {
    /// Returns nil when the manifest has no chunk table.
    static func plan(localHTML: Data?, html: GameManifest.HTML) -> ChunkPlan? {
        guard let chunkSize = html.chunkSize, chunkSize > 0,
              let chunks = html.chunks, !chunks.isEmpty else {
            return nil
        }
        var changed: [Int] = []
        var totalBytes = 0
        for chunk in chunks {
            let start = chunk.index * chunkSize
            var matches = false
            if let local = localHTML, start >= 0, chunk.size > 0, start + chunk.size <= local.count {
                let data = local.subdata(in: start..<(start + chunk.size))
                matches = FileDigest.sha256(of: data) == chunk.sha256
            }
            if !matches {
                changed.append(chunk.index)
                totalBytes += chunk.size
            }
        }
        return ChunkPlan(changed: changed, totalBytes: totalBytes)
    }

    /// Rebuilds the HTML from the local file and the downloaded chunks.
    /// Returns nil when a chunk is missing or does not match its hash.
    static func assemble(
        localHTML: Data?,
        html: GameManifest.HTML,
        downloaded: [Int: Data]
    ) -> Data? {
        guard let chunks = html.chunks else { return nil }
        var out = Data()
        out.reserveCapacity(chunks.reduce(0) { $0 + $1.size })
        for chunk in chunks {
            if let data = downloaded[chunk.index] {
                guard data.count == chunk.size,
                      FileDigest.sha256(of: data) == chunk.sha256 else { return nil }
                out.append(data)
                continue
            }
            guard let local = localHTML else { return nil }
            let start = chunk.index * chunkSize(html)
            guard start >= 0, chunk.size > 0, start + chunk.size <= local.count else { return nil }
            let data = local.subdata(in: start..<(start + chunk.size))
            guard FileDigest.sha256(of: data) == chunk.sha256 else { return nil }
            out.append(data)
        }
        return out
    }

    private static func chunkSize(_ html: GameManifest.HTML) -> Int {
        max(html.chunkSize ?? 1, 1)
    }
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
