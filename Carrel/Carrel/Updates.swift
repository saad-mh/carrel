// SPDX-License-Identifier: GPL-3.0-only
//
//  Updates.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AppKit
import Sparkle

/// updates and bug reports. each stays hidden until Info.plist says where to go.
enum Updates {
    /// nil in builds without a feed and the key that signs it. sparkle asks before it first checks.
    static let updater: SPUStandardUpdaterController? = value("SUFeedURL") != nil && value("SUPublicEDKey") != nil
        ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        : nil

    /// the project's github page.
    static let problemURL = value("CarrelRepository").flatMap { URL(string: $0 + "/issues/new") }

    private static func value(_ key: String) -> String? {
        let text = Bundle.main.object(forInfoDictionaryKey: key) as? String
        return text?.isEmpty == false ? text : nil
    }
}
