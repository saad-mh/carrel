// SPDX-License-Identifier: GPL-3.0-only
//
//  LinesTests.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import XCTest
@testable import CarrelServices

final class LinesTests: XCTestCase {
    private func line(_ from: Double, _ to: Double, y: Double = 0) -> CGRect {
        CGRect(x: from, y: y, width: to - from, height: 10)
    }

    func testCuttingTheMiddleLeavesBothEnds() {
        XCTAssertEqual(Lines.subtract([line(30, 60)], from: [line(0, 100)]), [line(0, 30), line(60, 100)])
    }

    func testCoveredByAdjoiningPiecesLeavesNothing() {
        XCTAssertEqual(Lines.subtract([line(0, 50), line(50.5, 100)], from: [line(0, 100)]), [])
    }

    func testOtherLinesAreUntouched() {
        XCTAssertEqual(Lines.subtract([line(0, 100, y: 20)], from: [line(0, 100)]), [line(0, 100)])
    }
}
