# Components and distribution

This repository publishes code and results for inspection. Third-party components retain their own terms. This release does not grant a general license for the original code.

| Component | Source and modifications |
|---|---|
| Pocket TTS | [Kyutai](https://github.com/kyutai-labs/pocket-tts). Local Rust adaptation with piped text input, cancellation, and JSON vocabulary support. [MIT notice](native/rust/LICENSE). |
| Tokenization | [Hugging Face Tokenizers](https://github.com/huggingface/tokenizers). Minimal Rust adapter. The two Cargo projects specify versions and features. |
| Spanish rules | [num2words](https://github.com/savoirfairelinux/num2words) 0.5.14. The bundled source subset exposes Spanish number conversion. [LGPL](licenses/num2words-LGPL.txt). |
| Speech and text | [MLX](https://github.com/ml-explore/mlx), [MLX LM](https://github.com/ml-explore/mlx-lm), [CTranslate2](https://github.com/OpenNMT/CTranslate2), and [faster-whisper](https://github.com/SYSTRAN/faster-whisper). The runtime uses a reduced set of modules and dependencies. See the [MLX patch](native/mlx-0.33.0.patch). |
| Speech detection | [Silero VAD](https://github.com/snakers4/silero-vad). Parameters derived from the ONNX model distributed with Pipecat 1.4.0. Inference runs locally in NumPy. [Silero license](https://github.com/snakers4/silero-vad/blob/master/LICENSE). |
| Script and audio | The script is fictional. Lola generates caller audio in memory by default. The optional Paulina setup creates local audio files during installation. |

The native archive includes a licenses directory with notices for Python, NumPy, inference libraries, and Rust dependencies. It contains a reduced interpreter, Python modules, arm64 libraries, Metal kernels, the speech detector, and compiled executables. The repository includes sources for reviewing the adapters and local modifications. A reproducible build of the entire environment from scratch remains open work.

## Reviewing the native code

- [inicio.c](native/inicio.c) restricts the interpreter to expected paths. The installer compiles [pre.c](native/pre.c) with a locally generated list of hashes.
- [native/lex](native/lex) exposes the tokenizer library. [native/rust](native/rust) accepts text and returns samples or a cancellation acknowledgment.
- The release archive contains the other reduced modules.

To build the Rust components offline, install a Rust toolchain and populate the local dependency cache first.

```bash
cargo build --locked --offline --release --manifest-path native/lex/Cargo.toml
cargo build --locked --offline --release --features accelerate --manifest-path native/rust/Cargo.toml
```

## Offline kit weights

The [revision table](docs/instalacion.md#model-provenance) links to each original file set. The [manifest](tools/models.json) pins the prepared files. Keep these notices with redistributed copies.

- **Whisper Small** by OpenAI, converted to CTranslate2 by SYSTRAN. [MIT](licenses/Whisper-MIT.txt). The shared tokenizer lives in `base/`.
- **Qwen3.5-4B** by the Qwen team, quantized to 4 bits by mlx-community. [Apache 2.0](licenses/Apache-2.0.txt). Ligero Voz removed vision tensors from model.safetensors and adapted config.json for text inference. The tokenizer and retained tensor values are unchanged.
- **Pocket TTS without voice cloning** by Kyutai, Spanish weights, vocabulary and Lola preset. [CC BY 4.0](licenses/CC-BY-4.0.txt). Ligero Voz removed unused encoder tensors from model.safetensors. The vocabulary and Lola embedding are unchanged. No endorsement is implied.
