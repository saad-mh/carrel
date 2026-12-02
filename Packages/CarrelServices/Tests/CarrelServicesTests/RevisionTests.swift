// SPDX-License-Identifier: GPL-3.0-only
//
//  RevisionTests.swift
//  CarrelServices
//
//  Created by Saad on 03/12/26.
//

import XCTest
@testable import CarrelServices

final class RevisionTests: XCTestCase {
    func testGroupsByPageAndQuotesEveryLine() {
        let text = Revision.markdown(title: "Book", [
            Revision.Excerpt(page: "1", quote: "one\ntwo", note: "why"),
            Revision.Excerpt(page: "1", note: "a thought"),
            Revision.Excerpt(page: "2", quote: "three"),
        ])
        XCTAssertEqual(text, """
        # Book

        ## Page 1

        > one
        > two

        - why

        - a thought

        ## Page 2

        > three

        """)
    }
}
