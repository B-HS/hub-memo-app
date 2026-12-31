#if DEBUG
    import MemoKit
    import SwiftUI

    /// Files that are made when they are asked for, for pictures and tests of the app.
    enum SampleFiles {
        static func make() -> [(id: String, info: FileInfo, content: URL)] {
            let folder = FileManager.default.temporaryDirectory.appending(path: "sample-files-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            func keep(_ id: String, _ file: NewFile?) -> (String, FileInfo, URL)? {
                guard let file, case .data(let data) = file.content else { return nil }
                let url = folder.appending(path: file.info.name)
                try? data.write(to: url)
                return (id, file.info, url)
            }
            let drawing = DrawingFiles(plan, [:], name: "화분 자리")
            return [
                keep("photo", photo.flatMap { DrawingInk.encode($0, as: .jpeg) }.map { MediaReader.read($0, name: "텃밭.jpg", type: .jpeg) }),
                keep("guide", MediaReader.read(guide, name: "토마토 기르기.pdf", type: .pdf)), keep("sound", sound), keep("plan", drawing?.picture),
                keep("planSource", drawing?.source),
            ].compactMap(\.self)
        }

        static var thumbnail: String? {
            photo.flatMap { DrawingInk.encode($0, as: .jpeg, quality: 0.4) }.map { "data:image/jpeg;base64,\($0.base64EncodedString())" }
        }

        private static var photo: CGImage? {
            DrawingInk.render(width: 1600, height: 900) { context in
                func fill(_ red: Double, _ green: Double, _ blue: Double, _ rect: CGRect) {
                    context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
                    context.fill(rect)
                }
                fill(0.80, 0.88, 0.92, CGRect(x: 0, y: 0, width: 1600, height: 620))
                fill(0.62, 0.50, 0.40, CGRect(x: 0, y: 620, width: 1600, height: 280))
                for index in 0..<4 {
                    let x = 130 + Double(index) * 370
                    fill(0.72, 0.36, 0.24, CGRect(x: x, y: 520, width: 230, height: 200))
                    context.setFillColor(CGColor(srgbRed: 0.24, green: 0.50, blue: 0.27, alpha: 1))
                    for leaf in 0..<6 {
                        let turn = Double(leaf) / 6 * .pi
                        context.fillEllipse(in: CGRect(x: x + 75 + cos(turn) * 85, y: 400 - sin(turn) * 120, width: 90, height: 60))
                    }
                    fill(0.24, 0.50, 0.27, CGRect(x: x + 110, y: 400, width: 12, height: 120))
                }
            }
        }

        private static var plan: Drawing {
            func pot(_ x: Double, _ name: String) -> [DrawingItem] {
                [
                    DrawingItem(.shape(.ellipse, color: .green, size: 6, at: Place(x, 150), width: 170, height: 150)),
                    DrawingItem(.text(name, color: .black, size: 34, at: Place(x + 34, 200))),
                ]
            }
            let edge = DrawingStroke(
                tool: .pen, color: .black, size: 6, points: (0...60).map { InkPoint(60 + Double($0) * 14.5, 90 + sin(Double($0) / 3) * 5, 0.5) })
            return Drawing(
                height: 420,
                items: [DrawingItem(.stroke(edge)), DrawingItem(.text("창문", color: .gray, size: 28, at: Place(470, 34)))] + pot(90, "토마토")
                    + pot(410, "상추") + pot(730, "바질"))
        }

        private static var guide: Data {
            let data = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: 420, height: 594)
            guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
            for title in ["토마토 기르기", "물과 햇빛"] {
                context.beginPDFPage(nil)
                context.translateBy(x: 0, y: box.height)
                context.scaleBy(x: 1, y: -1)
                DrawingInk.draw(
                    [
                        DrawingItem(.text(title, color: .black, size: 26, at: Place(40, 48))),
                        DrawingItem(.text("하루 여섯 시간 넘게 볕이 드는 곳에 둔다.\n겉흙이 마르면 흠뻑 준다.", color: .gray, size: 14, at: Place(40, 110))),
                    ], [:], in: context)
                context.endPDFPage()
            }
            context.closePDF()
            return data as Data
        }

        /// Three seconds of a low tone.
        private static var sound: NewFile {
            let (rate, count) = (8000, 24_000)
            func bytes(_ value: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
            var data = Data("RIFF".utf8) + bytes(36 + count, 4) + Data("WAVEfmt ".utf8)
            data += bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(rate, 4) + bytes(rate, 4) + bytes(1, 2) + bytes(8, 2) + Data("data".utf8) + bytes(count, 4)
            data += (0..<count).map { UInt8(128 + 40 * sin(Double($0) / Double(rate) * 220 * 2 * .pi)) }
            return NewFile(.data(data), FileInfo(kind: .audio, name: "물 주는 소리.wav", mimeType: "audio/wav", sizeBytes: data.count, durationMs: 3000))
        }
    }
#endif
