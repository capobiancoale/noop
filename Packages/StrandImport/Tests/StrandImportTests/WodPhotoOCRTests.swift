import XCTest
import CoreGraphics
import StrandImport

/// How recognized pieces of text are put back into lines (Vision's boxes: normalized, origin bottom-left).
final class WodPhotoOCRTests: XCTestCase {

    private func piece(_ text: String, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat = 0.03) -> WodPhotoOCR.Piece {
        WodPhotoOCR.Piece(text: text, box: CGRect(x: x, y: y, width: w, height: h))
    }

    func testPiecesSideBySideAreOneLineReadLeftToRight() {
        let lines = WodPhotoOCR.lines(from: [
            piece("Thruster", x: 0.40, y: 0.80, w: 0.20),
            piece("21-15-9", x: 0.10, y: 0.805, w: 0.20),
            piece("Pull-up", x: 0.10, y: 0.70, w: 0.20),
        ])
        XCTAssertEqual(lines, ["21-15-9 Thruster", "Pull-up"])
    }

    func testStackedLinesOfATiltedPhotoStayApart() {
        // Tilted: each line's box is tall and overlaps the next one in height, but they sit one above the
        // other, not side by side.
        let lines = WodPhotoOCR.lines(from: [
            piece("12' Emom", x: 0.10, y: 0.60, w: 0.30, h: 0.08),
            piece("6-12 Pike Push Up", x: 0.12, y: 0.57, w: 0.50, h: 0.08),
            piece("10 Russian Twist", x: 0.14, y: 0.54, w: 0.45, h: 0.08),
        ])
        XCTAssertEqual(lines, ["12' Emom", "6-12 Pike Push Up", "10 Russian Twist"])
    }

    func testAFarSecondColumnIsItsOwnLine() {
        let lines = WodPhotoOCR.lines(from: [
            piece("Thrusters 43/30", x: 0.05, y: 0.50, w: 0.30),
            piece("Marco 4:32", x: 0.75, y: 0.50, w: 0.20),
        ])
        XCTAssertEqual(lines, ["Thrusters 43/30", "Marco 4:32"])
    }

    func testUnreadableDataThrows() async {
        do {
            _ = try await WodPhotoOCR.lines(inImageData: Data("not an image".utf8))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? WodPhotoOCR.Failure, .unreadableImage)
        }
    }
}
