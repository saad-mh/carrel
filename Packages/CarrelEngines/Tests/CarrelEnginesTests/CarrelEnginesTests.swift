// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import CarrelEngines

final class CarrelEnginesTests: XCTestCase {
    func testName() {
        XCTAssertEqual(CarrelEngines.name, "CarrelEngines")
    }
}
