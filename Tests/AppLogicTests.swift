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
}
