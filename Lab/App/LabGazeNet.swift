//
//  LabGazeNet.swift
//
//  EXPERIMENTAL gaze (docs/specs/lab.md R44): the appearance models (UniGaze, converted to Core ML). Their weights are for
//  NON-COMMERCIAL use only: they are never in the repository, the app or a release. The app loads them from
//  `~/Library/Application Support/Greenroom Lab/Models/` (`Lab/scripts/install-gaze-models.sh` puts them there); the
//  GREENROOM_LAB_MODELS_DIR environment variable points somewhere else (tests and measuring). Without them the basic
//  method is used. A package is compiled once, into `Compiled/` beside it.
//
import CoreML
import Foundation

/// The method a gaze file or calibration came from (the file's `method` field).
enum LabGazeMethod: String, Equatable {
    case uniGazeH14 = "unigaze-h14"
    case uniGazeB16 = "unigaze-b16"
    case vision = "vision-features"
}

protocol LabGazeNet: AnyObject, Sendable {
    var method: LabGazeMethod { get }
    var modelName: String { get }
    /// `crop`: 224 × 224 RGB (`LabGazeGeometry.warp`). The answer is (pitch, yaw) in radians.
    func angles(_ crop: [UInt8]) throws -> SIMD2<Double>
}

enum LabGazeModelKind: CaseIterable {
    /// For the live view: small and fast.
    case b16
    /// For after a recording: the most accurate.
    case h14

    var fileName: String { self == .b16 ? "UniGazeB16" : "UniGazeH14" }
    var modelName: String { self == .b16 ? "UniGaze B16" : "UniGaze H14" }
    var method: LabGazeMethod { self == .b16 ? .uniGazeB16 : .uniGazeH14 }

    /// Chosen by measurement on an M5 Pro. B16 takes about 5 ms on the Neural Engine and leaves the GPU to the video. H14
    /// takes about 30 ms on the GPU and 50 ms on the Neural Engine, so it runs on the GPU, when nothing is recording.
    var computeUnits: MLComputeUnits { self == .b16 ? .cpuAndNeuralEngine : .cpuAndGPU }
}

enum LabGazeModels {
    static let directoryVariable = "GREENROOM_LAB_MODELS_DIR"

    static var directory: URL {
        if let path = ProcessInfo.processInfo.environment[directoryVariable], !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Greenroom Lab/Models", isDirectory: true)
    }

    /// The model's file in `directory`, compiled form first. Nil when it is not installed.
    static func source(_ kind: LabGazeModelKind, in directory: URL = directory) -> URL? {
        ["mlmodelc", "mlpackage"].map { directory.appendingPathComponent("\(kind.fileName).\($0)") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func installed(_ kind: LabGazeModelKind, in directory: URL = directory) -> Bool { source(kind, in: directory) != nil }

    /// The compiled model, compiling a package into `Compiled/` the first time and again when the package is newer.
    static func compiled(_ kind: LabGazeModelKind, in directory: URL = directory) throws -> URL {
        guard let source = source(kind, in: directory) else { throw CocoaError(.fileNoSuchFile) }
        if source.pathExtension == "mlmodelc" { return source }
        let files = FileManager.default
        let cache = directory.appendingPathComponent("Compiled", isDirectory: true)
        let target = cache.appendingPathComponent("\(kind.fileName).mlmodelc", isDirectory: true)
        if let made = modified(target), let from = newest(source), made >= from { return target }
        let fresh = try MLModel.compileModel(at: source)
        try files.createDirectory(at: cache, withIntermediateDirectories: true)
        try? files.removeItem(at: target)
        try files.moveItem(at: fresh, to: target)
        try? files.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
        return target
    }

    private static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private static func newest(_ directory: URL) -> Date? {
        let inside = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return ([directory] + inside).compactMap(modified).max()
    }

    /// One lock per model (loading the large one takes seconds and must not hold up the small one), and one for the tables.
    private static let locks: [LabGazeModelKind: NSLock] = [.b16: NSLock(), .h14: NSLock()]
    private static let lock = NSLock()
    private static var loaded: [LabGazeModelKind: LabGazeCoreNet] = [:]
    private static var broken: Set<LabGazeModelKind> = []

    /// The loaded model, loading it the first time (seconds: never call this on the main thread). Nil when it is not
    /// installed or will not load; a model that would not load is not tried again until Lab is reopened.
    static func net(_ kind: LabGazeModelKind) -> LabGazeNet? {
        locks[kind]!.lock(); defer { locks[kind]!.unlock() }
        lock.lock()
        let have = loaded[kind], bad = broken.contains(kind)
        lock.unlock()
        if let have { return have }
        guard !bad, installed(kind) else { return nil }
        do {
            let net = try LabGazeCoreNet(kind: kind, compiled: compiled(kind))
            lock.lock(); loaded[kind] = net; lock.unlock()
            return net
        } catch {
            lock.lock(); broken.insert(kind); lock.unlock()
            NSLog("Lab gaze: %@ would not load: %@", kind.modelName, error.localizedDescription)
            return nil
        }
    }

    /// Frees a model's memory (H14 holds more than a gigabyte); it loads again when asked for.
    static func release(_ kind: LabGazeModelKind) {
        lock.lock(); loaded[kind] = nil; lock.unlock()
    }
}

/// One loaded model. Predictions run one at a time, whoever asks.
final class LabGazeCoreNet: LabGazeNet, @unchecked Sendable {
    let method: LabGazeMethod
    let modelName: String
    private let model: MLModel
    private let input: String
    private let output: String
    private let queue = DispatchQueue(label: "lab.gaze.model")

    init(kind: LabGazeModelKind, compiled: URL, computeUnits: MLComputeUnits? = nil) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits ?? kind.computeUnits
        model = try LabCoreMLGuard.loadModel(at: compiled, configuration: configuration)
        guard let input = model.modelDescription.inputDescriptionsByName.keys.first,
              let output = model.modelDescription.outputDescriptionsByName.keys.first else { throw CocoaError(.fileReadCorruptFile) }
        self.input = input; self.output = output
        method = kind.method; modelName = kind.modelName
        // A model that loads but cannot answer is found out now, not in the middle of a take.
        _ = try angles([UInt8](repeating: 0, count: LabGazeGeometry.cropSize * LabGazeGeometry.cropSize * 3))
    }

    func angles(_ crop: [UInt8]) throws -> SIMD2<Double> {
        let size = LabGazeGeometry.cropSize, pixels = size * size
        guard crop.count == pixels * 3 else { throw CocoaError(.coderInvalidValue) }
        return try queue.sync {
            try autoreleasepool {
                let array = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
                array.withUnsafeMutableBytes { raw, strides in
                    let out = raw.bindMemory(to: Float32.self)
                    for c in 0..<3 {
                        for v in 0..<size {
                            let row = c * strides[1] + v * strides[2]
                            for u in 0..<size { out[row + u * strides[3]] = Float32(crop[(v * size + u) * 3 + c]) / 255 }
                        }
                    }
                }
                let answer = try LabCoreMLGuard.predict(model, input: MLDictionaryFeatureProvider(dictionary: [input: array]))
                guard let values = answer.featureValue(for: output)?.multiArrayValue, values.count == 2 else { throw CocoaError(.coderValueNotFound) }
                let result = SIMD2(values[0].doubleValue, values[1].doubleValue)
                guard result.x.isFinite, result.y.isFinite else { throw CocoaError(.coderInvalidValue) }
                return result
            }
        }
    }
}
