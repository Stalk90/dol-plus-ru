import XCTest
@testable import DoLPlusLauncher

final class AppLogicTests: XCTestCase {
    func testAppInfoFormatting() {
        XCTAssertEqual(AppInfo.formatted(version: "1.9.1", build: "12"), "1.9.1 (12)")
        XCTAssertEqual(AppInfo.formatted(version: nil, build: nil), "? (?)")
        XCTAssertEqual(AppInfo.formatted(version: "2.0.0", build: nil), "2.0.0 (?)")
    }

    func testZoomClamp() {
        XCTAssertEqual(WebViewStore.clampZoom(0.1), WebViewStore.minZoom, accuracy: 0.0001)
        XCTAssertEqual(WebViewStore.clampZoom(2.0), WebViewStore.maxZoom, accuracy: 0.0001)
        XCTAssertEqual(WebViewStore.clampZoom(0.66), 0.66, accuracy: 0.0001)
    }

    func testLayoutSizeReflowsToVirtualWidth() {
        let size = CGSize(width: 430, height: 932)
        let scaled = GameContainerView.layoutSize(for: size, zoom: 0.5)
        XCTAssertEqual(scaled.width, 860, accuracy: 0.001)
        XCTAssertEqual(scaled.height, 1864, accuracy: 0.001)

        let full = GameContainerView.layoutSize(for: size, zoom: 1.0)
        XCTAssertEqual(full.width, 430, accuracy: 0.001)
    }

    func testLayoutSizeGuardsZeroZoom() {
        let scaled = GameContainerView.layoutSize(for: CGSize(width: 100, height: 100), zoom: 0)
        XCTAssertTrue(scaled.width.isFinite)
        XCTAssertTrue(scaled.height.isFinite)
        XCTAssertGreaterThan(scaled.width, 0)
    }

    func testTopInsetClearsDynamicIsland() {
        XCTAssertEqual(GameContainerView.topInset(safeAreaTop: 59), 50.15, accuracy: 0.01)
        XCTAssertEqual(GameContainerView.topInset(safeAreaTop: 59, factor: 1), 59, accuracy: 0.01)
        XCTAssertEqual(GameContainerView.topInset(safeAreaTop: 0), 0, accuracy: 0.01)
        XCTAssertEqual(GameContainerView.topInset(safeAreaTop: 59, factor: 2), 59, accuracy: 0.01)
    }

    // MARK: - Update manifest

    static let manifestJSON = """
    {
      "schema": 3,
      "game": {"version": "0.5.12.11", "build": 74, "tag": "game-0.5.12.11-r74"},
      "translation": {
        "tag": "game-0.5.12.11-r74",
        "version": "0.5.12.11",
        "build": 74,
        "date": "2026-12-12",
        "notes": ["Интерфейс переведён."],
        "history": [
          {"tag": "game-0.5.12.11-r73", "version": "0.5.12.11", "build": 73,
           "date": "2026-12-10", "notes": ["Предыдущая сборка."]}
        ]
      },
      "html": {
        "name": "DoLPlus_RU_html.zip",
        "path": "DoLPlus_RU.html",
        "rawName": "DoLPlus_RU.html",
        "size": 67612692,
        "sha256": "b1dd76a2f5fbbffad7f753a9574dd1362340e92532835469a4471e5176ff6e3f",
        "packedSize": 11619234,
        "packSha256": "8e053e8ca3fc0d09b9aaecd9f8efd6186697cb640635398f05ea619484bb1a62",
        "chunkList": {
          "name": "html-chunks.json", "size": 70188, "sha256": "aa",
          "count": 640, "algorithm": "gear", "min": 16384, "mask": 65535, "max": 131072
        }
      },
      "img": {
        "name": "DoLPlus_img.zip",
        "size": 130414412,
        "sha256": "7fd9f3b31ca20151a22adde051ae28178d5efa3b8cb70d3366948a16b8ba5cad",
        "bytes": 125012464,
        "files": 33077
      }
    }
    """

    func testManifestDecoding() throws {
        let manifest = try decodedManifest()
        XCTAssertEqual(manifest.schema, 3)
        XCTAssertEqual(manifest.game.tag, "game-0.5.12.11-r74")
        XCTAssertEqual(manifest.game.build, 74)
        XCTAssertEqual(manifest.html.size, 67612692)
        XCTAssertEqual(manifest.html.packedSize, 11619234)
        XCTAssertEqual(manifest.html.chunkList?.count, 640)
        XCTAssertEqual(manifest.img.files, 33077)
    }

    func testTranslationDecoding() throws {
        let translation = try decodedManifest().translation
        XCTAssertEqual(translation?.tag, "game-0.5.12.11-r74")
        XCTAssertEqual(translation?.notes?.count, 1)
        XCTAssertEqual(translation?.history?.first?.tag, "game-0.5.12.11-r73")
    }

    func testManifestWithoutOptionalFieldsDecodes() throws {
        let json = """
        {"schema": 1,
         "game": {"version": "1", "build": 1, "tag": "game-1-r1"},
         "html": {"name": "h.zip", "path": "h.html", "size": 1, "sha256": "a"},
         "img": {"name": "i.zip", "size": 1, "sha256": "b"}}
        """
        let manifest = try JSONDecoder().decode(GameManifest.self, from: Data(json.utf8))
        XCTAssertNil(manifest.translation)
        XCTAssertNil(manifest.html.chunkList)
        XCTAssertNil(manifest.html.packedSize)
        XCTAssertNil(manifest.html.rawName)
    }

    // MARK: - Install planning

    func testPlanInstallsEverythingWhenNothingIsInstalled() throws {
        let manifest = try decodedManifest()
        let plan = GameUpdateLogic.plan(
            manifest: manifest,
            state: GameInstallState(tag: nil, htmlSHA: nil, imgSHA: nil),
            localHTMLSHA: nil,
            htmlExists: false
        )
        XCTAssertTrue(plan.html)
        XCTAssertTrue(plan.img)
    }

    func testPlanSkipsMatchingParts() throws {
        let manifest = try decodedManifest()
        let state = GameInstallState(
            tag: manifest.game.tag,
            htmlSHA: manifest.html.sha256,
            imgSHA: manifest.img.sha256
        )
        let plan = GameUpdateLogic.plan(
            manifest: manifest,
            state: state,
            localHTMLSHA: manifest.html.sha256,
            htmlExists: true
        )
        XCTAssertTrue(plan.isEmpty)
        XCTAssertFalse(
            GameUpdateLogic.needsUpdate(
                manifest: manifest,
                state: state,
                localHTMLSHA: manifest.html.sha256,
                htmlExists: true
            )
        )
    }

    func testPlanDownloadsHTMLOnlyWhenImagesMatch() throws {
        let manifest = try decodedManifest()
        let state = GameInstallState(tag: "game-old", htmlSHA: "old", imgSHA: manifest.img.sha256)
        let plan = GameUpdateLogic.plan(
            manifest: manifest,
            state: state,
            localHTMLSHA: "old",
            htmlExists: true
        )
        XCTAssertTrue(plan.html)
        XCTAssertFalse(plan.img)
        XCTAssertTrue(
            GameUpdateLogic.needsUpdate(
                manifest: manifest,
                state: state,
                localHTMLSHA: "old",
                htmlExists: true
            )
        )
    }

    func testPlanDownloadsImagesWhenMissing() throws {
        let manifest = try decodedManifest()
        let state = GameInstallState(tag: manifest.game.tag, htmlSHA: manifest.html.sha256, imgSHA: nil)
        let plan = GameUpdateLogic.plan(
            manifest: manifest,
            state: state,
            localHTMLSHA: manifest.html.sha256,
            htmlExists: true
        )
        XCTAssertFalse(plan.html)
        XCTAssertTrue(plan.img)
    }

    func testMissingHTMLAlwaysReinstalls() throws {
        let manifest = try decodedManifest()
        let state = GameInstallState(
            tag: manifest.game.tag,
            htmlSHA: manifest.html.sha256,
            imgSHA: manifest.img.sha256
        )
        let plan = GameUpdateLogic.plan(
            manifest: manifest,
            state: state,
            localHTMLSHA: manifest.html.sha256,
            htmlExists: false
        )
        XCTAssertTrue(plan.html)
        XCTAssertTrue(
            GameUpdateLogic.needsUpdate(
                manifest: manifest,
                state: state,
                localHTMLSHA: manifest.html.sha256,
                htmlExists: false
            )
        )
    }

    func testDisplayVersionStripsGamePrefix() {
        XCTAssertEqual(GameUpdateLogic.displayVersion(for: "game-0.5.12.11-r74"), "0.5.12.11-r74")
        XCTAssertEqual(GameUpdateLogic.displayVersion(for: "v1"), "v1")
    }

    func testInstallStateRoundTrip() {
        let defaults = UserDefaults(suiteName: "AppLogicTests.\(UUID().uuidString)")!
        let state = GameInstallState(tag: "game-1-r1", htmlSHA: "abc", imgSHA: "def")
        GameUpdateLogic.saveState(state, to: defaults)
        XCTAssertEqual(GameUpdateLogic.loadState(from: defaults), state)
        XCTAssertEqual(defaults.string(forKey: GameUpdateLogic.legacyVersionKey), "game-1-r1")
    }

    func testSHA256OfKnownData() {
        XCTAssertEqual(
            FileDigest.sha256(of: Data("abc".utf8)),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    // MARK: - Content-defined chunking

    static let chunkListJSON = """
    {
      "schema": 1,
      "algorithm": "gear",
      "min": 4,
      "mask": 0,
      "max": 8,
      "size": 8,
      "count": 2,
      "chunks": [
        {"offset": 0, "size": 4, "sha256": "88d4266fd4e6338d13b845fcf289579d209c897823b9217da3e161936f031589"},
        {"offset": 4, "size": 4, "sha256": "e5e088a0b66163a0a26a5e053d2a4496dc16ab6e0e3dd1adf2d16aa84a078c9d"}
      ]
    }
    """

    func testContentChunkerMatchesPythonVectors() {
        var seed = Data("0".utf8)
        var buffer = Data()
        while buffer.count < 40000 {
            seed = Data(FileDigest.sha256Bytes(of: seed))
            buffer.append(seed)
        }
        let data = buffer.prefix(40000)
        XCTAssertEqual(data.count, 40000)

        let chunks = ContentChunker.chunks(in: data, minSize: 1024, mask: 1023, maxSize: 4096)
        XCTAssertEqual(chunks.count, 16)
        XCTAssertEqual(chunks[0].offset, 0)
        XCTAssertEqual(chunks[0].size, 1871)
        XCTAssertEqual(chunks[1].offset, 1871)
        XCTAssertEqual(chunks[1].size, 2022)
        XCTAssertEqual(chunks[2].offset, 3893)
        XCTAssertEqual(chunks[2].size, 2041)
        XCTAssertEqual(chunks[4].size, 4096)
    }

    func testChunkPlanReusesMatchingChunks() throws {
        let list = try decodedChunkList()
        let index = LocalChunkIndex(localHTML: Data("abcdXXXX".utf8), parameters: list)
        XCTAssertNotNil(index)
        let plan = ChunkPlanner.plan(local: index, chunks: list.chunks)
        XCTAssertEqual(plan.changed, [1])
        XCTAssertEqual(plan.totalBytes, 4)
    }

    func testChunkPlanIsEmptyForIdenticalFile() throws {
        let list = try decodedChunkList()
        let index = LocalChunkIndex(localHTML: Data("abcdefgh".utf8), parameters: list)
        let plan = ChunkPlanner.plan(local: index, chunks: list.chunks)
        XCTAssertEqual(plan.changed, [])
        XCTAssertEqual(plan.totalBytes, 0)
    }

    func testChunkPlanWithoutLocalIndexDownloadsEverything() throws {
        let list = try decodedChunkList()
        let plan = ChunkPlanner.plan(local: nil, chunks: list.chunks)
        XCTAssertEqual(plan.changed, [0, 1])
        XCTAssertEqual(plan.totalBytes, 8)
    }

    func testAssembleCombinesLocalAndDownloadedChunks() throws {
        let list = try decodedChunkList()
        let index = LocalChunkIndex(localHTML: Data("abcdXXXX".utf8), parameters: list)
        let data = ChunkPlanner.assemble(
            localHTML: Data("abcdXXXX".utf8),
            local: index,
            chunks: list.chunks,
            downloaded: [1: Data("efgh".utf8)]
        )
        XCTAssertEqual(data, Data("abcdefgh".utf8))
    }

    func testAssembleFailsWithoutAChangedChunk() throws {
        let list = try decodedChunkList()
        let index = LocalChunkIndex(localHTML: Data("abcdXXXX".utf8), parameters: list)
        XCTAssertNil(ChunkPlanner.assemble(
            localHTML: Data("abcdXXXX".utf8),
            local: index,
            chunks: list.chunks,
            downloaded: [:]
        ))
    }

    func testAssembleRejectsCorruptChunk() throws {
        let list = try decodedChunkList()
        let index = LocalChunkIndex(localHTML: Data("abcdXXXX".utf8), parameters: list)
        XCTAssertNil(ChunkPlanner.assemble(
            localHTML: Data("abcdXXXX".utf8),
            local: index,
            chunks: list.chunks,
            downloaded: [1: Data("wxyz".utf8)]
        ))
    }

    // MARK: - Helpers

    private func decodedManifest() throws -> GameManifest {
        try JSONDecoder().decode(GameManifest.self, from: Data(Self.manifestJSON.utf8))
    }

    private func decodedChunkList() throws -> ChunkList {
        try JSONDecoder().decode(ChunkList.self, from: Data(Self.chunkListJSON.utf8))
    }

    func testBuildNumberParsing() {
        XCTAssertEqual(UpdateNotifier.buildNumber(fromTag: "game-0.5.12.11-r115"), 115)
        XCTAssertEqual(UpdateNotifier.buildNumber(fromTag: "game-0.5.12.11"), 0)
        XCTAssertEqual(UpdateNotifier.buildNumber(fromTag: nil), 0)
        XCTAssertEqual(UpdateNotifier.buildNumber(fromTag: "game-0.5.12.11-r"), 0)
    }

    func testNotificationDecision() {
        XCTAssertTrue(UpdateNotifier.shouldNotify(remoteBuild: 116, installedBuild: 115, lastNotifiedBuild: 0))
        XCTAssertFalse(UpdateNotifier.shouldNotify(remoteBuild: 115, installedBuild: 115, lastNotifiedBuild: 0))
        XCTAssertFalse(UpdateNotifier.shouldNotify(remoteBuild: 114, installedBuild: 115, lastNotifiedBuild: 0))
        XCTAssertFalse(UpdateNotifier.shouldNotify(remoteBuild: 116, installedBuild: 115, lastNotifiedBuild: 116))
    }

    // MARK: - Save reading

    func testSaveChunkRangesCoverTheWholeText() {
        XCTAssertEqual(SaveReader.chunkRanges(length: 0), [])
        XCTAssertEqual(SaveReader.chunkRanges(length: 5, chunkSize: 10), [0..<5])

        let ranges = SaveReader.chunkRanges(length: 25, chunkSize: 10)
        XCTAssertEqual(ranges, [0..<10, 10..<20, 20..<25])
        XCTAssertEqual(ranges.map(\.count).reduce(0, +), 25)
        XCTAssertEqual(ranges.first?.lowerBound, 0)
        XCTAssertEqual(ranges.last?.upperBound, 25)

        let exact = SaveReader.chunkRanges(length: 20, chunkSize: 10)
        XCTAssertEqual(exact, [0..<10, 10..<20])
    }

    func testSaveProbeUsesWindowSerializeGame() {
        // `Save` is not a page global in DoL; only `window.SerializeGame` is.
        XCTAssertTrue(SaveReader.probeScript.contains("window.SerializeGame"))
        XCTAssertFalse(SaveReader.probeScript.contains("Save.serialize()"))
    }

    func testSaveReadFailureReasons() {
        XCTAssertEqual(SaveReader.failure(from: ["reason": "notReady"]), .notReady)
        XCTAssertEqual(SaveReader.failure(from: ["reason": "disallowed"]), .disallowed)
        XCTAssertEqual(SaveReader.failure(from: ["reason": "ironman"]), .ironman)
        XCTAssertEqual(SaveReader.failure(from: ["reason": "empty"]), .empty)
        XCTAssertEqual(
            SaveReader.failure(from: ["reason": "game", "message": "boom"]),
            .game("boom")
        )
        XCTAssertEqual(
            SaveReader.failure(from: ["reason": "game"]),
            .game("неизвестная ошибка")
        )
        if case .bridge = SaveReader.failure(from: ["reason": "???"]) {
            // expected
        } else {
            XCTFail("unknown reason must fall back to the bridge error")
        }
    }

    func testSaveReadFailureMessagesMentionTheCause() {
        XCTAssertTrue(SaveReadFailure.notReady.message.contains("загружается"))
        XCTAssertTrue(SaveReadFailure.disallowed.message.contains("запрещает"))
        XCTAssertTrue(SaveReadFailure.ironman.message.contains("Железного Человека"))
        XCTAssertTrue(SaveReadFailure.empty.message.contains("пустое"))
        XCTAssertTrue(SaveReadFailure.game("boom").message.contains("boom"))
        XCTAssertTrue(SaveReadFailure.bridge("timeout").message.contains("timeout"))
        for failure in [
            SaveReadFailure.notReady, .disallowed, .ironman, .empty,
            .game("x"), .bridge("y")
        ] {
            XCTAssertFalse(failure.message.isEmpty)
        }
    }
}
