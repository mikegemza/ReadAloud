import ScreenCaptureKit
import Security
import Vision
import AppKit

/// Observed on Skydive 26.1214.1002552. Layer numbers and appearance are
/// implementation details, not an API contract. Never substitute a display.
enum FollowCapture {
    static let bundle = "com.openai.sky.dive"

    struct Surface: Sendable {
        let owner: ReplySource
        let layer: Int
        let untitled: Bool
        let onScreen: Bool
        let frame: CGRect

        func eligible(process: Int32, displays: [CGRect]) -> Bool {
            owner.eligible && owner.bundle == bundle && owner.process == process &&
            onScreen && untitled && layer == 102 && displays.contains(frame)
        }
    }

    static func signedOwner(_ pid: Int32) -> Bool {
        let attrs = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        var code: SecCode?
        var requirement: SecRequirement?
        let rule = #"anchor apple generic and identifier "com.openai.sky.dive" and certificate leaf[subject.OU] = "2DC432GLL2""#
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static func configuration() -> SCScreenshotConfiguration {
        let config = SCScreenshotConfiguration()
        config.fileURL = nil
        config.showsCursor = false
        config.includeChildWindows = false
        config.ignoreShadows = true
        config.dynamicRange = .sdr
        return config
    }

    static func read(pinned: Int32?, progress: FollowWatch.Progress) async throws -> FollowSample {
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let pids = Set(content.applications.filter { $0.bundleIdentifier == bundle && $0.applicationName == "Skydive" }
            .map(\.processID))
        guard pids.count == 1, let pid = pids.first, pid > 0,
              pinned == nil || pinned == pid, signedOwner(pid) else { throw FollowProblem.owner }
        let displays = content.displays.map(\.frame)
        let windows = content.windows.filter { w in
            guard let app = w.owningApplication, app.processID == pid else { return false }
            let source = ReplySource(app: app.applicationName, bundle: app.bundleIdentifier,
                                     process: app.processID, window: w.windowID)
            return Surface(owner: source, layer: w.windowLayer, untitled: w.title?.isEmpty != false,
                           onScreen: w.isOnScreen, frame: w.frame).eligible(process: pid, displays: displays)
        }
        guard windows.count <= displays.count, Set(windows.map { $0.frame }).count == windows.count
        else { return FollowSample(process: pid, result: .uncertain) }
        var result: OverlayResult = windows.isEmpty ? .noOverlay : .empty
        for w in windows {
            try Task.checkCancellation()
            await progress(.capture)
            try Task.checkCancellation()
            let filter = SCContentFilter(desktopIndependentWindow: w)
            let shot: SCScreenshotOutput = try await SCScreenshotManager.captureScreenshot(
                contentFilter: filter, configuration: configuration())
            try Task.checkCancellation()
            guard let image = shot.sdrImage else { throw FollowProblem.capture }
            await progress(.recognition)
            try Task.checkCancellation()
            let found = try AnnotationOCR.read(image, points: w.frame.size)
            if case .empty = found { continue }
            // Never choose between two populated overlays or read through ambiguity.
            guard case .empty = result else { return FollowSample(process: pid, result: .uncertain) }
            result = found
        }
        return FollowSample(process: pid, result: result)
    }
}

enum OverlayResult: Sendable {
    case noOverlay, empty, uncertain
    case reply(String, CGRect, platter: Bool)
}

/// Serialize cold starts even across rapid Stop/Start. This work uses only
/// synthetic pixels. A canceled watcher never waits with a live frame in hand.
actor FollowPreparation {
    static let shared = FollowPreparation()
    private var ready = false

    func prepare() throws {
        try Task.checkCancellation()
        guard !ready else { return }
        guard let ctx = CGContext(data: nil, width: 480, height: 96, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FollowProblem.preparation }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 480, height: 96))
        ctx.textPosition = CGPoint(x: 24, y: 30)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Local reader", attributes: [
            .font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.white
        ])), ctx)
        guard let tile = ctx.makeImage() else { throw FollowProblem.preparation }
        do {
            _ = try AnnotationOCR.recognize(tile)
            ready = true
        } catch { throw FollowProblem.preparation }
    }
}

/// Find the ink afresh in *window-local* pixels. The window can be as large as
/// a display, but the image must be transparent outside one annotation.
enum AnnotationOCR {
    static func read(_ image: CGImage, points: CGSize) throws -> OverlayResult {
        let w = image.width, h = image.height
        let scale = CGFloat(w) / points.width
        guard (0.9...3).contains(scale), abs(CGFloat(h) / points.height - scale) < 0.02,
              w * h <= 36_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { throw FollowProblem.capture }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        var left = w, top = h, right = -1, bottom = -1
        var ink = 0, white = 0, dark = 0
        for y in 0..<h {
            let row = bytes + y * w * 4
            for x in 0..<w where row[x * 4 + 3] > 96 {
                let p = row + x * 4
                let alpha = Int(p[3])
                ink += 1
                if Int(min(p[0], p[1], p[2])) * 5 >= alpha * 4 { white += 1 }
                if alpha >= 215 && max(p[0], p[1], p[2]) < 60 { dark += 1 }
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard ink > 0 else { return .empty }
        let box = CGRect(x: left, y: top, width: right-left+1, height: bottom-top+1)
        guard left > 0, top > 0, right < w-1, bottom < h-1,
              (12...1200).contains(box.width / scale), (9...700).contains(box.height / scale),
              ink < w * h / 3 else { return .uncertain }
        let density = CGFloat(ink) / (box.width * box.height)
        // Platter: a dark body (translucent or solid) with light glyphs. text1:
        // isolated white glyphs whose antialiasing lives in the alpha channel.
        let platter = density > 0.84 && dark * 2 > ink && white > 4 &&
            [top, bottom].allSatisfy { y in
                [left, right].allSatisfy { x in bytes[4 * (y * w + x) + 3] <= 96 }
            }
        let plain = (0.025...0.64).contains(density) && white * 10 >= ink * 9
        guard platter || plain else { return .uncertain }
        try Task.checkCancellation()
        guard let crop = image.cropping(to: box) else { throw FollowProblem.capture }
        // Supply contrast and margins even for white-on-transparent text1.
        let factor = scale < 1.5 ? 2 : 1
        let margin = 14
        let width = crop.width * factor + margin * 2, height = crop.height * factor + margin * 2
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FollowProblem.capture }
        canvas.setFillColor(gray: 0, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.interpolationQuality = .high
        canvas.draw(crop, in: CGRect(x: margin, y: margin, width: width-2*margin, height: height-2*margin))
        guard let tile = canvas.makeImage() else { throw FollowProblem.capture }
        let observations = try recognize(tile).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        guard (1...24).contains(observations.count) else { return .uncertain }
        var lines: [String] = []
        var bounds = CGRect.null
        var previous: CGRect?
        for observation in observations {
            guard let line = observation.topCandidates(1).first, line.confidence >= 0.85 else { return .uncertain }
            let rect = VNImageRectForNormalizedRect(observation.boundingBox, width, height)
            if let previous {
                let lineHeight = max(previous.height, rect.height)
                let gap = previous.minY - rect.maxY
                guard gap >= -0.35 * lineHeight, gap <= lineHeight,
                      abs(rect.minX - previous.minX) < lineHeight ||
                      abs(rect.midX - previous.midX) < lineHeight else { return .uncertain }
            }
            previous = rect
            bounds = bounds.union(rect)
            lines.append(line.string)
        }
        let padding = CGFloat(margin) + (platter ? 32 : 8) * scale * CGFloat(factor)
        let text = lines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard bounds.minX <= padding, bounds.minY <= padding,
              CGFloat(width) - bounds.maxX <= padding, CGFloat(height) - bounds.maxY <= padding,
              text.count <= 1600, text.contains(where: { $0.isLetter || $0.isNumber }) else { return .uncertain }
        return .reply(text, box, platter: platter)
    }

    fileprivate static func recognize(_ tile: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        #if LATENCY_CHECK
        LatencyCheck.mark(.vision)
        #endif
        try VNImageRequestHandler(cgImage: tile, options: [:]).perform([request])
        #if LATENCY_CHECK
        LatencyCheck.mark(.recognized)
        #endif
        return request.results ?? []
    }
}
