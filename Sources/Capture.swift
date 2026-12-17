import ScreenCaptureKit

enum Capture {
    enum Failure: Error { case emptyImage }

    static func configuration(for region: Region) -> SCScreenshotConfiguration {
        let config = SCScreenshotConfiguration()
        config.showsCursor = false
        config.dynamicRange = .sdr
        config.width = Int(region.selection.width * region.scale)
        config.height = Int(region.selection.height * region.scale)
        config.fileURL = nil
        return config
    }

    /// The public rect API accepts global display points. There is no
    /// full-display fallback, window enumeration, video stream or audio input.
    static func read(_ region: Region) async throws -> String {
        try Task.checkCancellation()
        let shot = try await SCScreenshotManager.captureScreenshot(
            rect: region.captureRect, configuration: configuration(for: region))
        try Task.checkCancellation()
        guard let image = shot.sdrImage else { throw Failure.emptyImage }
        return try OCR.recognize(image)
    }
}
