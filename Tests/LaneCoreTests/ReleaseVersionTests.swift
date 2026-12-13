import XCTest
import LaneCore

final class ReleaseVersionTests: XCTestCase {
    func testReleaseAndBundleVersionsUseNumericOrdering() throws {
        let installed = try XCTUnwrap(ReleaseVersion("0.9.10"))
        XCTAssertEqual(ReleaseVersion("v0.9.10"), installed)
        XCTAssertLessThan(installed, try XCTUnwrap(ReleaseVersion("v0.10.0")))
        XCTAssertLessThan(installed, try XCTUnwrap(ReleaseVersion("1.0.0")))
        XCTAssertEqual(installed.description, "0.9.10")
    }

    func testMalformedAndPrereleaseTagsAreRejected() {
        for tag in ["1.0", "v1.0.0-beta.2", "1.2.3.4", "1..1", "1.2.03", "v1.0.-1", "\n1.2.3", "v1.2.+3"] {
            XCTAssertNil(ReleaseVersion(tag), tag)
        }
    }
}
