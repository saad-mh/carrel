// SPDX-License-Identifier: GPL-3.0-only
//
//  CarrelEnginesTests.swift
//  CarrelEnginesTests
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelEngines

final class CarrelEnginesTests: XCTestCase {
    func testName() {
        XCTAssertEqual(CarrelEngines.name, "CarrelEngines")
    }
}
