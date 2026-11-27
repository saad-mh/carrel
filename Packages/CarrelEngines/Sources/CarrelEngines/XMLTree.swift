// SPDX-License-Identifier: GPL-3.0-only
//
//  XMLTree.swift
//  CarrelEngines
//
//  Created by Saad on 27/11/26.
//

import Foundation

/// one element. names and attributes lose their prefixes, which differ between tools.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    var children: [XMLNode] = []
    var text = ""

    init(_ name: String, _ attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ attribute: String) -> String? { attributes[attribute] }

    func child(_ name: String) -> XMLNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }

    /// the first match at any depth.
    func find(_ name: String) -> XMLNode? {
        for child in children {
            if child.name == name { return child }
            if let found = child.find(name) { return found }
        }
        return nil
    }

    /// shortcut: the whole part is held as a tree. fine for documents; sheets will need streaming.
    static func parse(_ data: Data) throws -> XMLNode {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), let root = builder.root else { throw builder.failure ?? .damaged }
        return root
    }
}

private final class Builder: NSObject, XMLParserDelegate {
    var root: XMLNode?
    var failure: OfficeError?
    private var open: [XMLNode] = []
    private var count = 0

    private func stop(_ parser: XMLParser, _ error: OfficeError) {
        failure = error
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        count += 1
        // the parsers recurse, so depth is bounded as well as size
        guard open.count < 128, count <= 1_000_000 else { return stop(parser, .tooLarge) }
        let local = attributes.map { (String($0.key.split(separator: ":").last ?? ""), $0.value) }
        let node = XMLNode(name, Dictionary(local) { first, _ in first })
        if let parent = open.last { parent.children.append(node) } else { root = node }
        open.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        open.removeLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { open.last?.text += string }

    // office files declare no entities; ones that do are trying to expand without end
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        stop(parser, .damaged)
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String,
                publicID: String?, systemID: String?) {
        stop(parser, .damaged)
    }
}
