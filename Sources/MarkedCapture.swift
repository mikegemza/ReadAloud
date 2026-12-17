import ScreenCaptureKit
import Vision

/// Search anywhere on one display, but only request pixels for on-screen
/// windows attributed by macOS to Skydive. Never fall back to a desktop image.
enum MarkedCapture {
    static func validate(_ sources: [ReplySource], pinned: ReplySource?) throws {
        guard !sources.isEmpty else {
            throw pinned == nil ? MarkedWatch.Problem.noSource : MarkedWatch.Problem.lost
        }
        guard sources.count <= 6, sources.allSatisfy({ $0.eligible }),
              Set(sources.map(\.process)).count == 1, Set(sources.map(\.bundle)).count == 1 else {
            throw MarkedWatch.Problem.ambiguous
        }
        if let pinned, sources != [pinned] { throw MarkedWatch.Problem.lost }
    }

    static func frames(displayID: CGDirectDisplayID, pinned: ReplySource?) async throws -> [MarkedFrame] {
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw MarkedWatch.Problem.displayChanged
        }
        var windows: [(SCWindow, ReplySource)] = []
        for window in content.windows {
            guard window.isOnScreen, window.frame.intersects(display.frame),
                  let owner = window.owningApplication, owner.applicationName == "Skydive",
                  owner.processID != ProcessInfo.processInfo.processIdentifier else { continue }
            let source = ReplySource(app: owner.applicationName, bundle: owner.bundleIdentifier,
                                     process: owner.processID, window: window.windowID)
            guard source.eligible, pinned == nil || source == pinned else { continue }
            windows.append((window, source))
        }
        try validate(windows.map { $0.1 }, pinned: pinned)
        var frames: [MarkedFrame] = []
        for (window, source) in windows {
            try Task.checkCancellation()
            let rect = window.frame.intersection(display.frame)
            guard rect.width >= 80, rect.height >= 14 else { continue }
            let filter = SCContentFilter(display: display, including: [window])
            filter.includeMenuBar = false
            let config = SCScreenshotConfiguration()
            config.fileURL = nil
            config.showsCursor = false
            config.includeChildWindows = false
            config.dynamicRange = .sdr
            config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            let scale = min(2, CGFloat(filter.pointPixelScale))
            config.width = Int(rect.width * scale)
            config.height = Int(rect.height * scale)
            guard config.width > 0, config.height > 0 else { throw MarkedWatch.Problem.capture }
            let shot = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config)
            try Task.checkCancellation()
            guard let image = shot.sdrImage else { throw MarkedWatch.Problem.capture }
            frames.append(MarkedFrame(source: source, lines: try lines(in: image)))
        }
        return frames
    }

    static func lines(in image: CGImage) throws -> [MarkedFrame.Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let line = observation.topCandidates(1).first else { return nil }
            return MarkedFrame.Line(line.string, confidence: line.confidence)
        }
    }
}
