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

    // MARK: - Update manifest

    static let manifestJSON = """
    {
      "schema": 1,
      "game": {"version": "0.5.12.11", "build": 74, "tag": "game-0.5.12.11-r74"},
      "html": {
        "name": "DoLPlus_RU_html.zip",
        "path": "DoLPlus_RU.html",
        "size": 67612692,
        "sha256": "b1dd76a2f5fbbffad7f753a9574dd1362340e92532835469a4471e5176ff6e3f",
        "packedSize": 11619234,
        "packSha256": "8e053e8ca3fc0d09b9aaecd9f8efd6186697cb640635398f05ea619484bb1a62"
      },
      "img": {
        "name": "DoLPlus_img.zip",
        "size": 130414412,
        "sha256": "7fd9f3b31ca20151a22adde051ae28178d5efa3b8cb70d3366948a16b8ba5cad",
        "bytes": 125012464,
        "files": 33077
      },
      "chunks": []
    }
    """

    func testManifestDecoding() throws {
        let data = Data(Self.manifestJSON.utf8)
        let manifest = try JSONDecoder().decode(GameManifest.self, from: data)
        XCTAssertEqual(manifest.schema, 1)
        XCTAssertEqual(manifest.game.tag, "game-0.5.12.11-r74")
        XCTAssertEqual(manifest.game.build, 74)
        XCTAssertEqual(manifest.html.size, 67612692)
        XCTAssertEqual(manifest.html.packedSize, 11619234)
        XCTAssertEqual(manifest.img.files, 33077)
        XCTAssertEqual(manifest.chunks?.count, 0)
    }

    func testManifestWithoutChunksDecodes() throws {
        let json = """
        {"schema": 1,
         "game": {"version": "1", "build": 1, "tag": "game-1-r1"},
         "html": {"name": "h.zip", "path": "h.html", "size": 1, "sha256": "a"},
         "img": {"name": "i.zip", "size": 1, "sha256": "b"}}
        """
        let manifest = try JSONDecoder().decode(GameManifest.self, from: Data(json.utf8))
        XCTAssertNil(manifest.chunks)
        XCTAssertNil(manifest.html.packedSize)
    }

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

    private func decodedManifest() throws -> GameManifest {
        try JSONDecoder().decode(GameManifest.self, from: Data(Self.manifestJSON.utf8))
    }
}
