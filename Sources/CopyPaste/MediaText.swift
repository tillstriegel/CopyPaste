import AppKit
import PDFKit
import Vision

extension Clip {
    var supportsTextExtraction: Bool { kind == .image || kind == .pdf }
}

extension Payload {
    var pdfData: Data? {
        items.first?.first { $0.type == NSPasteboard.PasteboardType.pdf.rawValue }?.data
    }

    // Keep decoding off the main actor. Only the resulting text goes back to History.
    func readText(for kind: Kind) async throws -> String {
        if kind == .pdf { return try readPDF() }
        guard kind == .image, let imageData else { throw AppError.damagedItem }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        do { try VNImageRequestHandler(data: imageData).perform([request]) }
        catch { throw AppError("Could not read the text in this image.") }
        return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
    }

    private func readPDF() throws -> String {
        guard let pdfData, let document = PDFDocument(data: pdfData) else { throw AppError.damagedItem }
        guard !document.isLocked, document.allowsCopying else {
            throw AppError("This PDF does not allow text extraction.")
        }
        var result = ""
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { throw AppError.damagedItem }
            guard let text = page.string?.trimmingCharacters(in: .newlines), !text.isEmpty else { continue }
            if !result.isEmpty { result.append("\n") }
            guard result.utf8.count + text.utf8.count <= Capture.maximumBytes else {
                throw AppError("The PDF text exceeds the 64 MiB limit. Select a smaller passage.")
            }
            result.append(text)
        }
        return result
    }
}
