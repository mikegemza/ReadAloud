import Vision

enum OCR {
    /// Run on a worker, keeping only the recognized text after this call.
    static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { observation -> (CGRect, String)? in
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= 0.45 else { return nil }
            return (observation.boundingBox, candidate.string)
        }
        // Vision uses bottom-left origins. Group fragments on the same line
        // before ordering them left to right in the single reply column.
        var rows: [[(CGRect, String)]] = []
        for item in lines.sorted(by: { $0.0.midY > $1.0.midY }) {
            if let first = rows.last?.first,
               abs(first.0.midY - item.0.midY) <= 0.5 * min(first.0.height, item.0.height) {
                rows[rows.count - 1].append(item)
            } else {
                rows.append([item])
            }
        }
        return rows.flatMap { $0.sorted { $0.0.minX < $1.0.minX } }
            .map { $0.1 }.joined(separator: " ")
    }
}
