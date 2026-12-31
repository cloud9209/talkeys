# Third-party notices

Talkeys includes or downloads the following. Each keeps its own license.

| Component | Use | License |
|---|---|---|
| [speech-swift](https://github.com/soniqo/speech-swift) (soniqo) | Cohere Transcribe 2 inference on Apple Silicon | Apache-2.0 |
| [MLX Swift](https://github.com/ml-explore/mlx-swift) (Apple) | GPU computation, `mlx.metallib` shipped in the app | MIT |
| [swift-transformers](https://github.com/huggingface/swift-transformers) (Hugging Face) | Tokenizer | Apache-2.0 |
| [Cohere Transcribe 2](https://huggingface.co/CohereLabs/cohere-transcribe-2.0) and Nano (Cohere Labs), MLX 8-bit conversions by [aufklarer](https://huggingface.co/aufklarer) | Speech recognition model, downloaded on first use (not bundled) | Apache-2.0 |
| [Qwen3-ASR](https://huggingface.co/Qwen/Qwen3-ASR-1.7B) via Homebrew `speech` (optional) | Optional engine, only if the user installs it | Apache-2.0 |

Other Swift packages resolved by `Package.resolved` are dependencies of speech-swift; see their repositories for licenses.
