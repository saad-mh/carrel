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

    /// the whole part as a tree. anything as long as a sheet is streamed instead.
    static func parse(_ data: Data) throws -> XMLNode {
        let builder = Builder()
        try builder.read(data)
        guard let root = builder.root else { throw OfficeError.damaged }
        return root
    }
}

/// the base of every xml reader here, so none of them can be talked into expanding entities.
class SafeXML: NSObject, XMLParserDelegate {
    private var failure: Error?

    func read(_ data: Data) throws {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { throw failure ?? OfficeError.damaged }
    }

    func stop(_ parser: XMLParser, _ error: Error) {
        failure = error
        parser.abortParsing()
    }

    // office files declare no entities; ones that do are trying to expand without end
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        stop(parser, OfficeError.damaged)
    }

    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String,
                publicID: String?, systemID: String?) {
        stop(parser, OfficeError.damaged)
    }
}

private final class Builder: SafeXML {
    var root: XMLNode?
    private var open: [XMLNode] = []
    private var count = 0

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        count += 1
        // the parsers recurse, so depth is bounded as well as size
        guard open.count < 128, count <= 1_000_000 else { return stop(parser, OfficeError.tooLarge) }
        let local = attributes.map { (String($0.key.split(separator: ":").last ?? ""), $0.value) }
        var named = Dictionary(local) { first, _ in first }
        // slide lists carry both id and r:id, so the relation keeps its prefix too
        named["r:id"] = attributes["r:id"]
        let node = XMLNode(name, named)
        if let parent = open.last { parent.children.append(node) } else { root = node }
        open.append(node)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        open.removeLast()
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { open.last?.text += string }
}
