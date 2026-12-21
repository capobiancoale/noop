import Foundation
import CoreGraphics
import ImageIO
import Vision
import WhoopStore

// MARK: - Text from a workout photo (on-device)
//
// Reads the text of a workout photo or screenshot with Apple's Vision text recognizer: on the device, free,
// offline, nothing leaves the phone. The recognizer is told the language (Italian and English) and the words
// to expect (`WodMovementCatalog.vocabulary`: "Thruster", "AMRAP", "Wall Ball"…), so a board's handwriting
// reads as the movement rather than a look-alike dictionary word.
//
// Vision returns pieces of text with their position. `lines(from:)` puts them back into the lines of the
// picture: pieces at the same height are one line, left to right; a piece far to the right of the rest
// (a second column, a leaderboard) stays a line of its own. The result goes to `WodPhotoText.labelled`.

public enum WodPhotoOCR {

    public enum Failure: Error, Equatable {
        /// The data is not an image ImageIO can read.
        case unreadableImage
    }

    /// One recognized piece of text and its box in the picture, normalized 0…1 with the origin at the
    /// bottom left (Vision's coordinates).
    public struct Piece: Equatable, Sendable {
        public let text: String
        public let box: CGRect
        public init(text: String, box: CGRect) { self.text = text; self.box = box }
    }

    /// The lines of text in encoded image data (JPEG, PNG, HEIC…), top to bottom, honouring the photo's
    /// EXIF orientation.
    public static func lines(inImageData data: Data) async throws -> [String] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.unreadableImage }
        var orientation = CGImagePropertyOrientation.up
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let raw = props[kCGImagePropertyOrientation] as? UInt32,
           let o = CGImagePropertyOrientation(rawValue: raw) {
            orientation = o
        }
        return try await lines(in: image, orientation: orientation)
    }

    /// The lines of text in an image, top to bottom.
    public static func lines(in image: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> [String] {
        let pieces = try await recognize(image, orientation: orientation)
        return lines(from: pieces)
    }

    /// The recognized pieces of text in an image.
    public static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> [Piece] {
        // `perform` is synchronous and can take a second on a big photo: off the caller's thread.
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let wanted = ["it-IT", "en-US"]
            if let supported = try? request.supportedRecognitionLanguages() {
                let langs = wanted.filter { supported.contains($0) }
                if !langs.isEmpty { request.recognitionLanguages = langs }
            }
            request.customWords = WodMovementCatalog.vocabulary
            let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
            try handler.perform([request])
            return (request.results ?? []).compactMap { obs -> Piece? in
                guard let best = obs.topCandidates(1).first else { return nil }
                let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : Piece(text: text, box: obs.boundingBox)
            }
        }.value
    }

    /// Pieces of text put back into lines, top to bottom. Two pieces are on one line when they sit side by
    /// side (no more than a sliver of horizontal overlap) and their vertical spans overlap by at least half
    /// the smaller one: on a tilted photo the boxes of two stacked lines overlap in height, but one is above
    /// the other, not beside it. On a line, pieces read left to right; a gap wider than a third of the
    /// picture splits it (a second column), left part first.
    public static func lines(from pieces: [Piece]) -> [String] {
        let sorted = pieces.sorted { $0.box.midY > $1.box.midY }
        var rows: [[Piece]] = []
        for p in sorted {
            // The nearest row above that this piece sits beside (a tilted photo interleaves rows).
            if let i = rows.indices.reversed().prefix(3).first(where: { i in
                rows[i].contains(where: { sameRow($0.box, p.box) }) && !rows[i].contains(where: { stacked($0.box, p.box) })
            }) {
                rows[i].append(p)
            } else {
                rows.append([p])
            }
        }
        var out: [String] = []
        for row in rows {
            let ordered = row.sorted { $0.box.minX < $1.box.minX }
            var current: [Piece] = []
            for p in ordered {
                if let last = current.last, p.box.minX - last.box.maxX > 0.33 {
                    out.append(current.map(\.text).joined(separator: " "))
                    current = []
                }
                current.append(p)
            }
            if !current.isEmpty { out.append(current.map(\.text).joined(separator: " ")) }
        }
        return out
    }

    static func sameRow(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return overlap >= 0.5 * min(a.height, b.height)
    }

    /// One box above the other: they share more than a fifth of the narrower one's width.
    static func stacked(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        return overlap > 0.2 * min(a.width, b.width)
    }
}
