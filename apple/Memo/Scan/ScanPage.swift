import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import SwiftUI
import Vision

/// A photo of a page.
nonisolated struct ScanPage: Identifiable, Equatable, @unchecked Sendable {
    nonisolated enum Filter: String, CaseIterable, Sendable { case color, grayscale, bw, photo }

    /// The whole photo without its edge, for a photo in which no paper was found.
    private static let whole = [CGPoint(x: 0.06, y: 0.06), CGPoint(x: 0.94, y: 0.06), CGPoint(x: 0.94, y: 0.94), CGPoint(x: 0.06, y: 0.94)]
    static let maxSide = 2400

    let id = UUID()
    let photo: CGImage
    /// Shares of the width and the height of the photo, from the top left one on.
    var corners = ScanPage.whole
    var filter: Filter
    var quarters = 0

    static func == (left: ScanPage, right: ScanPage) -> Bool {
        left.id == right.id && left.corners == right.corners && left.filter == right.filter && left.quarters == right.quarters
    }
}

/// Finds paper in photos and lays it flat.
nonisolated enum ScanPress {
    /// The longer side of A4 in points.
    private static let pageLength = 842.0
    private static let quality = 0.85
    nonisolated(unsafe) private static let context = CIContext()

    @concurrent static func makePage(_ photo: CGImage, _ filter: ScanPage.Filter) async -> ScanPage {
        var page = ScanPage(photo: photo, filter: filter)
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cgImage: photo).perform([request])
        if let paper = request.results?.first {
            // Vision counts from the lower edge.
            page.corners = [paper.topLeft, paper.topRight, paper.bottomRight, paper.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
        }
        return page
    }

    /// Cuts the page out of its photo. `side` is the longer side of the photo that it is made from.
    @concurrent static func flatten(_ page: ScanPage, side: Int = ScanPage.maxSide) async -> CGImage? {
        let scale = min(1, Double(side) / Double(max(page.photo.width, page.photo.height)))
        let photo = CIImage(cgImage: page.photo).transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let place = { (corner: CGPoint) in CGPoint(x: corner.x * photo.extent.width, y: (1 - corner.y) * photo.extent.height) }
        let cut = CIFilter.perspectiveCorrection()
        cut.inputImage = photo
        (cut.topLeft, cut.topRight, cut.bottomRight, cut.bottomLeft) = (place(page.corners[0]), place(page.corners[1]), place(page.corners[2]), place(page.corners[3]))
        guard var paper = cut.outputImage else { return nil }
        if page.filter != .photo {
            let enhancer = CIFilter.documentEnhancer()
            (enhancer.inputImage, enhancer.amount) = (paper, 1)
            paper = enhancer.outputImage ?? paper
        }
        if page.filter == .grayscale || page.filter == .bw {
            let gray = CIFilter.colorControls()
            (gray.inputImage, gray.saturation) = (paper, 0)
            paper = gray.outputImage ?? paper
        }
        if page.filter == .bw {
            let split = CIFilter.colorThresholdOtsu()
            split.inputImage = paper
            paper = split.outputImage ?? paper
        }
        guard let flat = context.createCGImage(paper, from: paper.extent) else { return nil }
        return PictureEditor.turned(flat, page.quarters)
    }

    /// Makes a PDF with one picture on each page.
    @concurrent static func makePDF(_ pages: [ScanPage]) async -> Data? {
        var pictures: [CGImage] = []
        for page in pages {
            guard let picture = await flatten(page) else { return nil }
            pictures.append(picture)
        }
        return makePDF(of: pictures)
    }

    static func makePDF(of pictures: [CGImage]) -> Data? {
        let data = NSMutableData()
        guard let target = CGDataConsumer(data: data), let document = CGContext(consumer: target, mediaBox: nil, nil) else { return nil }
        for picture in pictures {
            // A picture that was opened from a JPEG goes into the document as it is, and stays small.
            guard let content = DrawingInk.encode(picture, as: .jpeg, quality: quality), let source = CGImageSourceCreateWithData(content as CFData, nil),
                let packed = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            let scale = pageLength / Double(max(picture.width, picture.height))
            var page = CGRect(x: 0, y: 0, width: Double(picture.width) * scale, height: Double(picture.height) * scale)
            document.beginPage(mediaBox: &page)
            document.draw(packed, in: page)
            document.endPage()
        }
        document.closePDF()
        return data as Data
    }
}
