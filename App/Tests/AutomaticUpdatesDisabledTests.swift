import XCTest
@testable import Capso

@MainActor
final class AutomaticUpdatesDisabledTests: XCTestCase {
    /// Guards against an upstream merge re-enabling Sparkle, whose feed would
    /// replace this fork's build with the official release.
    func testAppNeverCreatesAnUpdateManager() {
        XCTAssertNil(AppDelegate().updateManager)
    }
}
