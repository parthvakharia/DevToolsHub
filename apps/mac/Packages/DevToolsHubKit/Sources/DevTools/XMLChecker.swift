import Foundation
import libxml2

/// Checks XML with the library macOS includes. `XMLParser` uses it too, but needs 15 times the
/// document's size in memory and doesn't say what's wrong.
enum XMLChecker {
    private static let pieceSize = 1 << 17

    static func check(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        guard let base = bytes.baseAddress, bytes.contains(where: { !$0.isSpace }) else {
            throw ToolError("Invalid XML. There’s no XML here.")
        }
        // Keep the defaults for entities and DOCTYPE, but don't build a document.
        var handler = xmlSAXHandler()
        xmlSAXVersion(&handler, 2)
        handler.startElementNs = nil
        handler.endElementNs = nil
        handler.characters = nil
        handler.ignorableWhitespace = nil
        handler.cdataBlock = nil
        handler.comment = nil
        handler.processingInstruction = nil
        handler.reference = nil
        handler.warning = nil
        handler.error = nil
        handler.fatalError = nil
        handler.serror = { _, _ in } // Otherwise it prints mistakes to the console.

        guard let context = xmlCreatePushParserCtxt(&handler, nil, nil, 0, nil) else { throw ToolError("Couldn’t check this XML.") }
        defer {
            if let document = context.pointee.myDoc { xmlFreeDoc(document) }
            xmlFreeParserCtxt(context)
        }
        // The text is already decoded, so an encoding named in the first line no longer applies.
        xmlCtxtUseOptions(context, Int32(XML_PARSE_NONET.rawValue | XML_PARSE_IGNORE_ENC.rawValue))

        var position = 0
        while position < bytes.count, context.pointee.wellFormed != 0 {
            try Task.checkCancellation()
            let size = min(pieceSize, bytes.count - position)
            (base + position).withMemoryRebound(to: CChar.self, capacity: size) {
                _ = xmlParseChunk(context, $0, Int32(size), 0)
            }
            position += size
        }
        let failedBeforeEnd = context.pointee.wellFormed == 0
        if !failedBeforeEnd { xmlParseChunk(context, nil, 0, 1) }
        guard context.pointee.wellFormed == 0 else { return }

        let error = context.pointee.lastError
        let reason = switch error.code {
        case 5: failedBeforeEnd ? "There’s something extra after the end." : "The document ends too early."
        case 26: "It uses an entity that isn’t defined."
        case 42: "A tag has the same attribute twice."
        case 68: "There’s a & or < that should be written as &amp; or &lt;."
        case 76: "A closing tag doesn’t match its opening tag."
        case 77: "A tag is never closed."
        default: "There’s a syntax mistake."
        }
        throw ToolError("Invalid XML near line \(error.line), column \(error.int2). \(reason)")
    }
}
