import Foundation
import CoreML
import Embeddings
import Hub
import Tokenizers

public actor MiniLMEmbedder: TextEmbedder {
    private let modelFiles: MiniLMModelFiles
    private var loadingTask: Task<any MiniLMInference, Error>?
    private var previousOperation: Task<Void, Never>?

    public init(modelDirectory: URL? = nil) {
        modelFiles = MiniLMModelFiles(directory: modelDirectory)
    }

    public func modelInfo() async throws -> EmbeddingModelInfo {
        try Task.checkCancellation()
        _ = try await inference()
        try Task.checkCancellation()
        return EmbeddingModelInfo(
            id: "all-MiniLM-L6-v2:\(MiniLMModelFiles.revision):bert0.0.16:tokenizer0.1.20:masked-mean-l2-v1",
            name: "MiniLM · Local",
            dimension: 384
        )
    }

    public func embed(_ texts: [String]) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        try Task.checkCancellation()
        let engine = try await inference()
        let predecessor = previousOperation
        let operation = Task {
            await predecessor?.value
            try Task.checkCancellation()
            return try await engine.embed(texts)
        }
        previousOperation = Task { _ = try? await operation.value }
        return try await withTaskCancellationHandler {
            try await operation.value
        } onCancel: {
            operation.cancel()
        }
    }

    private func inference() async throws -> any MiniLMInference {
        if let loadingTask { return try await loadingTask.value }
        let modelFiles = modelFiles
        let task = Task<any MiniLMInference, Error> {
            guard #available(macOS 15.0, *) else { throw MiniLMFailure.unsupportedSystem }
            let directory = try await modelFiles.prepare()
            return try MiniLMEngine(directory: directory)
        }
        loadingTask = task
        do {
            return try await task.value
        } catch {
            loadingTask = nil
            throw error
        }
    }
}

private protocol MiniLMInference: Sendable {
    func embed(_ texts: [String]) async throws -> [[Float]]
}

@available(macOS 15.0, *)
private actor MiniLMEngine: MiniLMInference {
    private let bundle: Bert.ModelBundle

    init(directory: URL) throws {
        let tokenizerConfiguration = try Self.configuration(at: directory.appendingPathComponent("tokenizer_config.json"))
        let tokenizerData = try Self.configuration(at: directory.appendingPathComponent("tokenizer.json"))
        let tokenizer = try AutoTokenizer.from(tokenizerConfig: tokenizerConfiguration, tokenizerData: tokenizerData)
        let configuration = try Bert.loadConfig(at: directory.appendingPathComponent("config.json"))
        let model = try Bert.loadModel(weightsUrl: directory.appendingPathComponent("model.safetensors"), config: configuration)
        bundle = Bert.ModelBundle(model: model, tokenizer: TokenizerWrapper(tokenizer))
    }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        var vectors: [[Float]] = []
        vectors.reserveCapacity(texts.count)
        for offset in stride(from: 0, to: texts.count, by: 16) {
            try Task.checkCancellation()
            let batch = Array(texts[offset..<min(offset + 16, texts.count)])
            let tokens = try batch.map { try bundle.tokenizer.tokenizeText($0, maxLength: nil, addSpecialTokens: true) }
            guard tokens.allSatisfy({ $0.count <= 256 }) else { throw MiniLMFailure.textTooLong }
            guard tokens.allSatisfy({ $0.count >= 2 }) else { throw MiniLMFailure.invalidTokens }
            let longest = tokens.map(\.count).max() ?? 2
            let length = ((longest + 31) / 32) * 32
            let padded = tokens.flatMap { $0 + [Int32](repeating: 0, count: length - $0.count) }
            let masks = tokens.flatMap { [Float](repeating: 1, count: $0.count) + [Float](repeating: 0, count: length - $0.count) }
            let values = await withMLTensorComputePolicy(.cpuAndGPU) {
                let input = MLTensor(shape: [batch.count, length], scalars: padded)
                let mask = MLTensor(shape: [batch.count, length], scalars: masks)
                let output = bundle.model(inputIds: input, attentionMask: mask).sequenceOutput
                let expandedMask = mask.expandingShape(at: -1)
                let pooled = (output * expandedMask).sum(alongAxes: 1) / expandedMask.sum(alongAxes: 1)
                return await pooled.cast(to: Float.self).shapedArray(of: Float.self).scalars
            }
            try Task.checkCancellation()
            guard values.count == batch.count * 384, values.allSatisfy(\.isFinite) else { throw MiniLMFailure.invalidVector }
            for row in batch.indices {
                let vector = Array(values[(row * 384)..<((row + 1) * 384)])
                let magnitude = sqrt(vector.reduce(Float.zero) { $0 + $1 * $1 })
                guard magnitude > 0 else { throw MiniLMFailure.invalidVector }
                vectors.append(vector.map { $0 / magnitude })
            }
        }
        return vectors
    }

    private static func configuration(at url: URL) throws -> Config {
        let data = try Data(contentsOf: url)
        guard let dictionary = try JSONSerialization.jsonObject(with: data) as? [NSString: Any] else {
            throw MiniLMFailure.invalidModel
        }
        return Config(dictionary)
    }
}

enum MiniLMFailure: LocalizedError {
    case unsupportedSystem
    case missingModel
    case invalidModel
    case downloadFailed
    case textTooLong
    case invalidTokens
    case invalidVector

    var errorDescription: String? {
        switch self {
        case .unsupportedSystem: return "Local semantic search requires macOS 15 or later. Keyword search is still available."
        case .missingModel: return "The selected model folder is incomplete. It needs the MiniLM weights and tokenizer files."
        case .invalidModel: return "The local search model could not be verified. Remove its cached files and retry the download."
        case .downloadFailed: return "The local search model could not be downloaded. Check your connection and try again."
        case .textTooLong: return "This search is too long for the local model. Try a shorter phrase."
        case .invalidTokens, .invalidVector: return "The local search model returned an invalid result."
        }
    }
}
