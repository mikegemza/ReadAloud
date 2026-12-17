import Foundation
import CryptoKit

enum ModelState: Equatable {
    case appleOnly, missing, damaged, verified(Int64)
    var ready: Bool { if case .verified = self { return true }; return false }
}

struct VoiceModel {
    static let runtimeLibrary = "libsherpa-onnx-c-api.dylib"
    static let archiveDigest = "60703707bc05ccd48d60e1eb723f38b07d6e474795a0b6a588d7220400e0f7a4"
    let contents: URL
    let managedRoot: URL?
    var library: URL { contents.appendingPathComponent("Frameworks/" + Self.runtimeLibrary) }
    var assets: URL {
        managedRoot?.appendingPathComponent("Kokoro-v1") ?? contents.appendingPathComponent("Resources/Kokoro")
    }

    static var current: VoiceModel {
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
        #if LOCAL_MODEL_STORE
        let base = URL.applicationSupportDirectory.appendingPathComponent("io.github.mikegemza.readaloud/Models")
        return Self(contents: contents, managedRoot: base)
        #else
        return Self(contents: contents, managedRoot: nil)
        #endif
    }

    enum Failure: Error { case integrity, archive, destination }

    private static func hash(_ url: URL) throws -> (SHA256.Digest, Int64) {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Failure.integrity }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256(), size: Int64 = 0
        while let block = try file.read(upToCount: 1 << 20), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
            size += Int64(block.count)
        }
        return (hash.finalize(),size)
    }

    // Check each file, including the two native libraries in the signed app.
    // Only data is ever imported. Native code never comes from a user-selected path.
    func verify(at candidate: URL? = nil) throws -> Int64 {
        let fm = FileManager.default
        let folder = candidate ?? assets
        let libraries = library.deletingLastPathComponent()
        for url in [contents, libraries, folder] {
            guard url.resolvingSymlinksInPath().path == url.path else { throw Failure.integrity }
        }
        var files = [Self.runtimeLibrary, "libonnxruntime.1.17.1.dylib"].map {
            ($0, libraries.appendingPathComponent($0))
        }
        for name in try fm.subpathsOfDirectory(atPath: folder.path) {
            let url = folder.appendingPathComponent(name)
            let kind = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard kind.isSymbolicLink != true else { throw Failure.integrity }
            if kind.isDirectory != true { files.append((name, url)) }
        }
        guard files.count == 363 else { throw Failure.integrity }
        var total = SHA256(), size: Int64 = 0
        for (name,url) in files.sorted(by:{ $0.0 < $1.0 }) {
            let (digest, length) = try Self.hash(url)
            total.update(data: Data(name.utf8) + Data([0]))
            total.update(data: Data(digest))
            if url.deletingLastPathComponent() != libraries { size += length }
        }
        guard total.finalize().map({ String(format:"%02x",$0) }).joined() ==
            "0d6b59ca78ae1e3b10bed1482edadd751fa509bb5e11913e519a6f594c2429b3" else { throw Failure.integrity }
        return size
    }

    func inspect() -> ModelState {
        if managedRoot != nil && !FileManager.default.fileExists(atPath: assets.path) { return .missing }
        do { return .verified(try verify()) } catch { return .damaged }
    }

    // Stage and hash a private copy before unpacking. Require a second, independent
    // tree digest and an atomic rename before the model becomes available.
    func install(from source: URL) throws {
        let fm = FileManager.default
        guard let root = managedRoot, root.resolvingSymlinksInPath().path == root.path,
              !fm.fileExists(atPath: assets.path) else { throw Failure.destination }
        let meta = try source.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard source.isFileURL, meta.isRegularFile == true, meta.isSymbolicLink != true,
              meta.fileSize == 349886476 else { throw Failure.archive }
        try fm.createDirectory(at:root, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        let stage = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:stage) }
        let copy = stage.appendingPathComponent("source.tar.bz2")
        try fm.copyItem(at:source,to:copy)
        let (hash, _) = try Self.hash(copy)
        guard hash.map({ String(format:"%02x",$0) }).joined() == Self.archiveDigest else { throw Failure.archive }
        let data = stage.appendingPathComponent("data")
        try fm.createDirectory(at:data,withIntermediateDirectories:false)
        let process = Process()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/tar")
        process.arguments = ["-xjf",copy.path,"-C",data.path,"--strip-components","1"] +
            ["voices.bin","model.onnx","tokens.txt","lexicon-us-en.txt","espeak-ng-data","LICENSE","README.md"]
                .map { "kokoro-multi-lang-v1_0/" + $0 }
        process.environment = [:]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure.archive }
        _ = try verify(at:data)
        try Task.checkCancellation()
        try fm.moveItem(at:data,to:assets)
    }

    func remove(moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at:$0, resultingItemURL:nil) }) throws {
        guard managedRoot != nil, assets.resolvingSymlinksInPath().path == assets.path else {
            throw Failure.destination
        }
        try moveToTrash(assets)
    }
}
