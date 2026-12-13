//
//  DocumentType.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 29/09/16.
//

import Foundation

/**
 * A `<!DOCTYPE>` node.
 */
public class DocumentType: Node {
    static let PUBLIC_KEY = "PUBLIC".utf8Array
    static let SYSTEM_KEY = "SYSTEM".utf8Array
    private static let NAME = "name".utf8Array
    private static let PUB_SYS_KEY = "pubSysKey".utf8Array // PUBLIC or SYSTEM
    private static let PUBLIC_ID = "publicId".utf8Array
    private static let SYSTEM_ID = "systemId".utf8Array
    private static let nameKeySlice = ByteSlice.fromArray(NAME)
    private static let pubSysKeySlice = ByteSlice.fromArray(PUB_SYS_KEY)
    private static let publicIdKeySlice = ByteSlice.fromArray(PUBLIC_ID)
    private static let systemIdKeySlice = ByteSlice.fromArray(SYSTEM_ID)
    // todo: quirk mode from publicId and systemId

    /**
     Create a new doctype element.
     - parameter name: the doctype's name
     - parameter publicId: the doctype's public ID
     - parameter systemId: the doctype's system ID
     - parameter baseUri: the doctype's base URI
     */
    public convenience init(_ name: String, _ publicId: String, _ systemId: String, _ baseUri: String) {
        self.init(name.utf8Array, publicId.utf8Array, systemId.utf8Array, baseUri.utf8Array)
    }
    
    public init(_ name: [UInt8], _ publicId: [UInt8], _ systemId: [UInt8], _ baseUri: [UInt8]) {
        super.init(baseUri)
        do {
            let attrs = ensureAttributesForWrite()
            try attrs.put(attribute: Attribute(keySlice: DocumentType.nameKeySlice, valueSlice: ByteSlice.fromArray(name)))
            try attrs.put(attribute: Attribute(keySlice: DocumentType.publicIdKeySlice, valueSlice: ByteSlice.fromArray(publicId)))
            try attrs.put(attribute: Attribute(keySlice: DocumentType.systemIdKeySlice, valueSlice: ByteSlice.fromArray(systemId)))
            if (has(DocumentType.PUBLIC_ID)) {
                try attrs.put(attribute: Attribute(keySlice: DocumentType.pubSysKeySlice, valueSlice: ByteSlice.fromArray(DocumentType.PUBLIC_KEY)))
            } else if (has(DocumentType.SYSTEM_ID)) {
                try attrs.put(attribute: Attribute(keySlice: DocumentType.pubSysKeySlice, valueSlice: ByteSlice.fromArray(DocumentType.SYSTEM_KEY)))
            }
        } catch {}
    }

    /**
     Create a new doctype element.
     - parameter name: the doctype's name
     - parameter pubSysKey: (unknown)
     - parameter publicId: the doctype's public ID
     - parameter systemId: the doctype's system ID
     - parameter baseUri: the doctype's base URI
     */
    public init(_ name: [UInt8], _ pubSysKey: [UInt8]?, _ publicId: [UInt8], _ systemId: [UInt8], _ baseUri: [UInt8]) {
        super.init(baseUri)
        do {
            let attrs = ensureAttributesForWrite()
            try attrs.put(attribute: Attribute(keySlice: DocumentType.nameKeySlice, valueSlice: ByteSlice.fromArray(name)))
            if let pubSysKey {
                try attrs.put(attribute: Attribute(keySlice: DocumentType.pubSysKeySlice, valueSlice: ByteSlice.fromArray(pubSysKey)))
            }
            try attrs.put(attribute: Attribute(keySlice: DocumentType.publicIdKeySlice, valueSlice: ByteSlice.fromArray(publicId)))
            try attrs.put(attribute: Attribute(keySlice: DocumentType.systemIdKeySlice, valueSlice: ByteSlice.fromArray(systemId)))
        } catch {}
    }

    @usableFromInline
    internal init(nameSlice: ByteSlice, pubSysKeySlice: ByteSlice?, publicIdSlice: ByteSlice, systemIdSlice: ByteSlice, baseUri: [UInt8]) {
        super.init(baseUri)
        do {
            let attrs = ensureAttributesForWrite()
            try attrs.put(attribute: Attribute(keySlice: DocumentType.nameKeySlice, valueSlice: nameSlice))
            if let pubSysKeySlice {
                try attrs.put(attribute: Attribute(keySlice: DocumentType.pubSysKeySlice, valueSlice: pubSysKeySlice))
            }
            try attrs.put(attribute: Attribute(keySlice: DocumentType.publicIdKeySlice, valueSlice: publicIdSlice))
            try attrs.put(attribute: Attribute(keySlice: DocumentType.systemIdKeySlice, valueSlice: systemIdSlice))
        } catch {}
    }


    public override func nodeNameUTF8() -> [UInt8] {
        return nodeName().utf8Array
    }
    
    public override func nodeName() -> String {
        return "#doctype"
    }


    override func outerHtmlHead(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) {
        if (out.syntax() == OutputSettings.Syntax.html && !has(DocumentType.PUBLIC_ID) && !has(DocumentType.SYSTEM_ID)) {
            // looks like a html5 doctype, go lowercase for aesthetics
            accum.append("<!doctype")
        } else {
            accum.append("<!DOCTYPE")
        }
        if (has(DocumentType.NAME)) {
            if let slice = attributes?.valueSliceCaseSensitive(DocumentType.NAME), !slice.isEmpty {
                accum.append(" ").append(slice)
            }

        }

        if (has(DocumentType.PUB_SYS_KEY)) {
            if let slice = attributes?.valueSliceCaseSensitive(DocumentType.PUB_SYS_KEY), !slice.isEmpty {
                accum.append(" ").append(slice)
            }
        }

        let keyword = attributes?.valueSliceCaseSensitive(DocumentType.PUB_SYS_KEY)?.toArray() ?? []
        let isPublic = keyword.equalsIgnoreCase(string: DocumentType.PUBLIC_KEY)
        let isSystem = keyword.equalsIgnoreCase(string: DocumentType.SYSTEM_KEY)
        let publicID = attributes?.valueSliceCaseSensitive(DocumentType.PUBLIC_ID) ?? .empty
        let systemID = attributes?.valueSliceCaseSensitive(DocumentType.SYSTEM_ID) ?? .empty

        // PUBLIC requires its first literal even when it is empty; otherwise
        // the system identifier is reparsed as the public identifier.
        if isPublic || has(DocumentType.PUBLIC_ID) {
            appendQuotedIdentifier(publicID, to: accum)
        }
        // XML PUBLIC declarations also require a system literal. HTML permits
        // it to be absent. Preserve whitespace in explicitly supplied literals.
        if isSystem || (isPublic && (!systemID.isEmpty || out.syntax() == .xml)) || has(DocumentType.SYSTEM_ID) {
            appendQuotedIdentifier(systemID, to: accum)
        }
        accum.append(">")
    }

    private func appendQuotedIdentifier(_ identifier: ByteSlice, to accum: StringBuilder) {
        // DOCTYPE literals do not decode character references, so escaping a
        // quote as &quot; would change the identifier. Use the other delimiter.
        let quote: UInt8 = identifier.contains(0x22) && !identifier.contains(0x27) ? 0x27 : 0x22
        accum.append(" ").append(quote).append(identifier).append(quote)
    }

    override func outerHtmlTail(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) {
    }

    private func has(_ attribute: [UInt8]) -> Bool {
        guard let attributes else { return false }
        do {
            return !(try attributes.getIgnoreCaseSlice(key: attribute).trim().isEmpty)
        } catch {
            return false
        }
    }

	public override func copy(with zone: NSZone? = nil) -> Any {
		let clone = DocumentType(
            nameSlice: attributes?.valueSliceCaseSensitive(DocumentType.NAME) ?? ByteSlice.empty,
            pubSysKeySlice: attributes?.valueSliceCaseSensitive(DocumentType.PUB_SYS_KEY),
            publicIdSlice: attributes?.valueSliceCaseSensitive(DocumentType.PUBLIC_ID) ?? ByteSlice.empty,
            systemIdSlice: attributes?.valueSliceCaseSensitive(DocumentType.SYSTEM_ID) ?? ByteSlice.empty,
            baseUri: baseUri!
        )
		return copy(clone: clone)
	}

	public override func copy(parent: Node?) -> Node {
		let clone = DocumentType(
            nameSlice: attributes?.valueSliceCaseSensitive(DocumentType.NAME) ?? ByteSlice.empty,
            pubSysKeySlice: attributes?.valueSliceCaseSensitive(DocumentType.PUB_SYS_KEY),
            publicIdSlice: attributes?.valueSliceCaseSensitive(DocumentType.PUBLIC_ID) ?? ByteSlice.empty,
            systemIdSlice: attributes?.valueSliceCaseSensitive(DocumentType.SYSTEM_ID) ?? ByteSlice.empty,
            baseUri: baseUri!
        )
		return copy(clone: clone, parent: parent)
	}

    override func copyForDeepClone(parent: Node?) -> Node {
        let clone = DocumentType(
            nameSlice: attributes?.valueSliceCaseSensitive(DocumentType.NAME) ?? ByteSlice.empty,
            pubSysKeySlice: attributes?.valueSliceCaseSensitive(DocumentType.PUB_SYS_KEY),
            publicIdSlice: attributes?.valueSliceCaseSensitive(DocumentType.PUBLIC_ID) ?? ByteSlice.empty,
            systemIdSlice: attributes?.valueSliceCaseSensitive(DocumentType.SYSTEM_ID) ?? ByteSlice.empty,
            baseUri: baseUri!
        )
        return copy(clone: clone, parent: parent, copyChildren: false, rebuildIndexes: false)
    }

	public override func copy(clone: Node, parent: Node?) -> Node {
		return super.copy(clone: clone, parent: parent)
	}

}
