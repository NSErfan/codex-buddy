# Third-party components

Codex Buddy's [MIT License](LICENSE) covers its original source. The components below retain their upstream licenses.

## Bundled source

- **Marked 13.0.3** (MIT): the vendored script is [`marked.min.js`](Sources/CodexBuddyPlugin/Resources/marked.min.js). Its [license and upstream notices](Sources/CodexBuddyPlugin/Resources/marked-LICENSE.md) are included in the plugin resource bundle.

## Build dependencies

SwiftPM fetches these packages at the revisions in [`Package.resolved`](Package.resolved).

| Package | Version | Upstream license |
| --- | --- | --- |
| Jinja | 1.1.2 | [MIT](https://github.com/johnmai-dev/Jinja/blob/31c4dd39bcdc07eaa42a384bdc88ea599022b800/LICENSE) |
| Swift Argument Parser | 1.4.0 | [Apache 2.0 with Swift Runtime Library Exception](https://github.com/apple/swift-argument-parser/blob/0fbc8848e389af3bb55c182bc19ca9d5dc2f255b/LICENSE.txt) |
| Swift Collections | 1.7.5 | [Apache 2.0 with Swift Runtime Library Exception](https://github.com/apple/swift-collections/blob/f96b909e1a9e469620bc5037c1e24e00153f376f/LICENSE.txt) |
| swift-embeddings | 0.0.16 | [MIT](https://github.com/jkrukowski/swift-embeddings/blob/d24803eaadcbefccc94bc829a6745474fea5f9ad/LICENSE.md) |
| swift-safetensors | 0.1.1 | [MIT](https://github.com/jkrukowski/swift-safetensors/blob/3852f0bd561071588361c26c49c016d344234c60/LICENSE.md) |
| swift-sentencepiece | 0.0.6 | [MIT](https://github.com/jkrukowski/swift-sentencepiece/blob/36a8b2b45733f6adb3092100f16e4c7d38a10a7c/LICENSE.md) |
| swift-transformers | 0.1.20 | [Apache 2.0](https://github.com/huggingface/swift-transformers/blob/940a4fac109d7d68817b22382de4894a8ea945c3/LICENSE) |

The swift-sentencepiece wrapper fetches a checksum-pinned [SentencePiece XCFramework](https://github.com/jkrukowski/swift-sentencepiece/releases/tag/0.0.5). It contains [Google SentencePiece 0.2.0](https://github.com/google/sentencepiece/blob/v0.2.0/LICENSE) (Apache 2.0). Its headers also carry notices for Abseil compatibility code (Apache 2.0), Protocol Buffers Lite and [Darts-clone](https://github.com/s-yata/darts-clone/blob/master/COPYING.md) (BSD 3-Clause), and esaxx and SAIS-Lite (MIT). The binary artifact is not vendored in this repository.

The Swift package links to [system SQLite](https://www.sqlite.org/copyright.html) on macOS. It does not bundle SQLite source.

## Runtime model

Smart search downloads [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2/tree/c9745ed1d9f207416be6d2e6f8de32d1f16199bf) (Apache 2.0). Its files are separate from this repository and the local plugin package.

## Windows runtime

The Windows package bundles CPython, its SQLite library, and the Python packages needed for local ONNX inference and Unicode text processing. The package includes the dependencies' license notices under `licenses/`. Windows downloads the [ONNX export and tokenizer of all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2/tree/855bcf54d21334332f75db10bdd48970ff0ef547) (Apache 2.0).
