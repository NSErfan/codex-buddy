import CryptoKit
import Foundation

struct MiniLMModelFiles: Sendable {
    static let revision = "c9745ed1d9f207416be6d2e6f8de32d1f16199bf"
    static let requiredFiles = ["config.json", "tokenizer_config.json", "tokenizer.json", "model.safetensors"]
    static let weightsSHA256 = "53aa51172d142c89d9012cce15ae4d6cc0ca6895895114379cacb4fab128d9db"

    private let directory: URL
    private let permitsDownload: Bool

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Codex Buddy/Models/all-MiniLM-L6-v2", isDirectory: true)
        permitsDownload = directory == nil
    }

    func prepare() async throws -> URL {
        let missing = Self.requiredFiles.filter { !FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
        guard missing.isEmpty || permitsDownload else { throw MiniLMFailure.missingModel }
        if !missing.isEmpty { try await download(files: missing) }
        try validate()
        return directory
    }

    private func download(files: [String]) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 600
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        do {
            for file in files {
                try Task.checkCancellation()
                let address = "https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2/resolve/\(Self.revision)/\(file)"
                guard let url = URL(string: address) else { throw MiniLMFailure.downloadFailed }
                let (temporaryURL, response) = try await session.download(from: url)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MiniLMFailure.downloadFailed }
                try Self.validate(file: file, at: temporaryURL)
                let destination = directory.appendingPathComponent(file)
                try FileManager.default.moveItem(at: temporaryURL, to: destination)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as MiniLMFailure {
            throw error
        } catch {
            throw MiniLMFailure.downloadFailed
        }
    }

    private func validate() throws {
        for file in ["model.safetensors"] + Self.requiredFiles.filter({ $0 != "model.safetensors" }) {
            try Self.validate(file: file, at: directory.appendingPathComponent(file))
        }
    }

    private static func validate(file: String, at url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if file == "model.safetensors" {
            let checksum = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard checksum == weightsSHA256 else { throw MiniLMFailure.invalidModel }
            return
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MiniLMFailure.invalidModel
        }
        switch file {
        case "config.json":
            guard json["hidden_size"] as? Int == 384,
                  json["num_hidden_layers"] as? Int == 6,
                  json["vocab_size"] as? Int == 30522,
                  json["model_type"] as? String == "bert" else { throw MiniLMFailure.invalidModel }
        case "tokenizer_config.json":
            guard json["tokenizer_class"] as? String == "BertTokenizer",
                  json["do_lower_case"] as? Bool == true else { throw MiniLMFailure.invalidModel }
        case "tokenizer.json":
            guard let model = json["model"] as? [String: Any],
                  let vocabulary = model["vocab"] as? [String: Int],
                  model["type"] as? String == "WordPiece", vocabulary.count == 30522,
                  vocabulary["[PAD]"] == 0, vocabulary["[UNK]"] == 100,
                  vocabulary["[CLS]"] == 101, vocabulary["[SEP]"] == 102 else { throw MiniLMFailure.invalidModel }
        default:
            throw MiniLMFailure.invalidModel
        }
    }
}
