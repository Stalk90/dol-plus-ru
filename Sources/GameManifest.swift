import Foundation
import CryptoKit

/// Splitting the game into parts: the manifest describes the current release.
///
/// The launcher downloads `manifest.json`, compares hashes with the installed
/// copy and fetches only the parts that changed.  The HTML chunk table lives in
/// a separate `html-chunks.json` so periodic update checks stay small.
struct GameManifest: Decodable, Equatable {
    struct Game: Decodable, Equatable {
        let version: String
        let build: Int
        let tag: String
    }

    /// Current translation version plus a short changelog.
    struct Translation: Decodable, Equatable {
        struct Entry: Decodable, Equatable {
            let tag: String?
            let version: String?
            let build: Int?
            let date: String?
            let notes: [String]?
        }

        let tag: String?
        let version: String?
        let build: Int?
        let date: String?
        let notes: [String]?
        let history: [Entry]?
    }

    struct ChunkListInfo: Decodable, Equatable {
        let name: String
        let size: Int?
        let sha256: String?
        let count: Int?
        let algorithm: String?
        let min: Int?
        let mask: Int?
        let max: Int?
    }

    struct HTML: Decodable, Equatable {
        let name: String
        let path: String
        let size: Int
        let sha256: String
        let packedSize: Int?
        let packSha256: String?
        let rawName: String?
        let chunkList: ChunkListInfo?
    }

    struct Img: Decodable, Equatable {
        let name: String
        let size: Int
        let sha256: String
        let bytes: Int?
        let files: Int?
    }

    let schema: Int
    let game: Game
    let html: HTML
    let img: Img
    let translation: Translation?
}

/// Content-defined chunk descriptors published in `html-chunks.json`.
struct ChunkList: Decodable, Equatable {
    struct Chunk: Decodable, Equatable {
        let offset: Int
        let size: Int
        let sha256: String
    }

    let schema: Int
    let algorithm: String
    let min: Int
    let mask: Int
    let max: Int
    let size: Int
    let count: Int
    let chunks: [Chunk]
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

/// Hashes of the installed HTML chunks, used to reuse unchanged bytes.
struct LocalChunkIndex {
    private(set) var chunks: [String: (offset: Int, size: Int)] = [:]

    init?(localHTML: Data, parameters: ChunkList) {
        for (offset, size) in ContentChunker.chunks(
            in: localHTML,
            minSize: parameters.min,
            mask: parameters.mask,
            maxSize: parameters.max
        ) {
            guard offset + size <= localHTML.count else { return nil }
            let data = localHTML.subdata(in: offset..<(offset + size))
            chunks[FileDigest.sha256(of: data)] = (offset, size)
        }
    }

    func entry(for chunk: ChunkList.Chunk) -> (offset: Int, size: Int)? {
        chunks[chunk.sha256]
    }
}

enum ChunkPlanner {
    static func plan(local: LocalChunkIndex?, chunks: [ChunkList.Chunk]) -> ChunkPlan {
        var changed: [Int] = []
        var totalBytes = 0
        for (position, chunk) in chunks.enumerated() {
            if local?.entry(for: chunk) == nil {
                changed.append(position)
                totalBytes += chunk.size
            }
        }
        return ChunkPlan(changed: changed, totalBytes: totalBytes)
    }

    /// Rebuilds the HTML from the installed file and the downloaded chunks.
    static func assemble(
        localHTML: Data?,
        local: LocalChunkIndex?,
        chunks: [ChunkList.Chunk],
        downloaded: [Int: Data]
    ) -> Data? {
        var out = Data()
        out.reserveCapacity(chunks.reduce(0) { $0 + $1.size })
        for (position, chunk) in chunks.enumerated() {
            if let data = downloaded[position] {
                guard data.count == chunk.size,
                      FileDigest.sha256(of: data) == chunk.sha256 else { return nil }
                out.append(data)
                continue
            }
            guard let entry = local?.entry(for: chunk),
                  let localHTML,
                  entry.size == chunk.size,
                  entry.offset + entry.size <= localHTML.count else { return nil }
            out.append(localHTML.subdata(in: entry.offset..<(entry.offset + entry.size)))
        }
        return out
    }
}

/// Gear-hash content-defined chunking. Parameters and the gear table must match
/// `build_game_packs.py` exactly; boundaries follow content, so inserted text
/// only affects nearby chunks.
enum ContentChunker {
    static let gear: [UInt32] = (0..<256).map { value in
        let digest = SHA256.hash(data: Data([UInt8(value)]))
        let bytes = Array(digest)
        return UInt32(bytes[0])
            | UInt32(bytes[1]) << 8
            | UInt32(bytes[2]) << 16
            | UInt32(bytes[3]) << 24
    }

    static func chunks(in data: Data, minSize: Int, mask: Int, maxSize: Int) -> [(offset: Int, size: Int)] {
        var result: [(offset: Int, size: Int)] = []
        let minSize = max(minSize, 1)
        let maxSize = max(maxSize, minSize)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var start = 0
            var rolling: UInt32 = 0
            for index in 0..<bytes.count {
                rolling = (rolling << 1) &+ gear[Int(bytes[index])]
                let size = index - start + 1
                if (size >= minSize && (Int(rolling) & mask) == 0) || size >= maxSize {
                    result.append((start, size))
                    start = index + 1
                    rolling = 0
                }
            }
            if start < bytes.count {
                result.append((start, bytes.count - start))
            }
        }
        return result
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

    static func sha256Bytes(of data: Data) -> [UInt8] {
        Array(SHA256.hash(data: data))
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
