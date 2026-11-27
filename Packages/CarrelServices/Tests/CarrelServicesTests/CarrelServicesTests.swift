// SPDX-License-Identifier: GPL-3.0-only
import XCTest
@testable import CarrelServices

final class CarrelServicesTests: XCTestCase {
    func testName() {
        XCTAssertEqual(CarrelServices.name, "CarrelServices")
    }
}
