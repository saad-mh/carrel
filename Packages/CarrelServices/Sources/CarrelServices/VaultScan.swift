// SPDX-License-Identifier: GPL-3.0-only
//
//  VaultScan.swift
//  CarrelServices
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// the files under a vault folder, as paths relative to it.
public enum VaultScan {
    // shortcut: stops here so a stray home folder can't eat the memory; raise once measured.
    public static let limit = 50_000

    /// nil when the folder can't be read or the task is cancelled, so a good index is never wiped.
    public static func files(in folder: URL) -> [String]? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil,
              let walk = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs])
        else { return nil }
        var found: [String] = []
        for case let url as URL in walk {
            if Task.isCancelled { return nil }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            found.append(url.relativePath)
            if found.count == limit { break }
        }
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// one row of the sidebar tree. `children` is nil for files.
public struct FileNode: Identifiable, Equatable, Sendable {
    public let name: String
    /// relative to the vault folder.
    public let path: String
    public let children: [FileNode]?
    public var id: String { path }

    /// folders first, then files, each in the order given.
    public static func tree(_ paths: [String]) -> [FileNode] {
        build(paths.map { $0.split(separator: "/")[...] }, under: "")
    }

    private static func build(_ paths: [ArraySlice<Substring>], under prefix: String) -> [FileNode] {
        var order: [Substring] = []
        var inside: [Substring: [ArraySlice<Substring>]] = [:]
        var files: [FileNode] = []
        for parts in paths {
            guard let first = parts.first else { continue }
            if parts.count == 1 {
                files.append(FileNode(name: String(first), path: prefix + first, children: nil))
            } else {
                if inside[first] == nil { order.append(first) }
                inside[first, default: []].append(parts.dropFirst())
            }
        }
        let folders = order.sorted { String($0).localizedStandardCompare(String($1)) == .orderedAscending }
            .map { name in
                FileNode(name: String(name), path: prefix + name,
                         children: build(inside[name] ?? [], under: prefix + name + "/"))
            }
        return folders + files
    }
}
