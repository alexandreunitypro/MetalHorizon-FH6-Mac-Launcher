import XCTest

final class LocalPackagingTests: XCTestCase {
    func testSingleAppBundlesTheLocalRunnerWithTheOtherEditions() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("for script in metalhorizon-common.sh metalhorizon-play.sh metalhorizon-steam.sh metalhorizon-custom.sh metalhorizon-tool.sh; do"))
        XCTAssertTrue(script.contains("ditto -c -k --norsrc --keepParent"))
    }
}
