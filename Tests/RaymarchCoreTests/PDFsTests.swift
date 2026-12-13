import Foundation
import Testing
@testable import RaymarchCore

@Suite struct PDFsTests {
    @Test func listsNewestFirstAndSkipsOthers() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("raymarch-pdfs-\(UUID().uuidString)").resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("sub/.hidden"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        func make(_ name: String, age: TimeInterval) throws {
            let url = root.appendingPathComponent(name)
            try Data().write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
        }
        try make("old.pdf", age: 300)
        try make("sub/New Book.PDF", age: 10)
        try make("notes.txt", age: 1)
        try make("sub/.hidden/secret.pdf", age: 1)
        try make("node_modules/pkg/dep.pdf", age: 1)
        #expect(PDFs.list(in: [root.path]).count == 3)
        let docs = PDFs.list(in: [root.path, root.appendingPathComponent("sub").path], excluding: ["node_modules"])
        #expect(docs.map(\.name) == ["New Book", "old"])
        #expect(PDFs.search(docs, " ") == docs)
        #expect(PDFs.search(docs, "book").map(\.name) == ["New Book"])
        #expect(PDFs.isPDF("/a/b.Pdf") && !PDFs.isPDF("/a/pdf"))
    }
}
