# Voice setup on Apple Silicon

[Home](../README.md) · [Architecture](arquitectura.md) · [Security](../SECURITY.md)

For the rules-only demo, run `python3 -I -B demo.py` from the repository root with Python 3.10 or later. Follow the steps below for open-ended chat, WAV input, and voice benchmarks.

## Requirements

- An arm64 Mac with Metal. This release was tested on an M1 Pro running macOS 26. The experimental native package is signed ad hoc and has not been notarized.
- Python 3.12 for installation, Xcode Command Line Tools to compile the verifier, and `/usr/bin/sandbox-exec`. The installed runtime uses a private interpreter.
- A local volume with room for the original files and about 3.14 GiB for the prepared installation. Choose a permanent location. If you need to move it, reinstall into a fresh directory.

## Offline kit

Allow 11 GiB of free space for the download, extraction and installation. On a connected computer, download both parts and SHA256SUMS from [v0.2.0](https://github.com/aldovegavergara-lang/ligero-voz/releases/tag/v0.2.0) into an empty directory. Alternatively, use the GitHub CLI once.

```bash
gh release download v0.2.0 -R aldovegavergara-lang/ligero-voz -D kit
```

Transfer the kit directory to the offline Mac. Run these commands from its parent directory. Stop if verification fails. The hashes check integrity, not publisher identity.

```bash
cd kit && shasum -a 256 -c SHA256SUMS &&
  cat ligero-voz.tar.part01 ligero-voz.tar.part02 | tar -xf - &&
  ./ligero-voz/install-offline
```

If you already have the joined file, extract it with `tar -xf ligero-voz.tar` in an empty directory and run `./ligero-voz/install-offline`. The installer checks all inputs and tests the new installation. Launch with `./mi-ligero/iniciar --texto`. For the remaining examples, enter the source folder with `cd ligero-voz` and set `runtime=./ligero-runtime-macos-arm64.tar.gz`. For Paulina, use `./modelos` as the model directory in the kit.

## Model provenance

The kit already includes prepared weights. For a manual build from source, use the v0.2.0 source, the [v0.1.0 native runtime](https://github.com/aldovegavergara-lang/ligero-voz/releases/tag/v0.1.0) and the following upstream files. Put the runtime and a modelos directory alongside the source folder. Drop upstream directory prefixes. See [model credits and changes](../THIRD_PARTY.md#offline-kit-weights).

| Pinned source | Upstream files | Destination |
|---|---|---|
| [SYSTRAN Whisper Small](https://huggingface.co/Systran/faster-whisper-small/tree/536b0662742c02347bc0e980a01041f333bce120) | model.bin, config.json, tokenizer.json, vocabulary.txt | modelos/small/ |
| [Qwen3.5 4B MLX 4-bit](https://huggingface.co/mlx-community/Qwen3.5-4B-MLX-4bit/tree/32f3e8ecf65426fc3306969496342d504bfa13f3) | model.safetensors, tokenizer.json | modelos/qwen/ |
| [Pocket Spanish model](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/tree/1e08e6a23401048648a9fdcfde2f89348215c2a7/languages/spanish) | languages/spanish/model.safetensors | modelos/voice/ |
| [Pocket Spanish vocabulary](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/tree/4e1e0a3e611c51c0b4ed8174fc10f32a54644303/languages/spanish) | languages/spanish/tokenizer.json | modelos/voice/ |
| [Lola preset voice](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/tree/0fc18535ef60b43603130f82832a2b6dbbe6b04b/languages/spanish/embeddings) | languages/spanish/embeddings/lola.safetensors | modelos/voice/ |

Use regular files on local storage. Avoid symbolic links and cloud placeholders. The installer checks SHA-256 hashes, uses the included text configuration, and copies the required tensors. The `*-layout.json` files describe names, types, dimensions, and offsets without storing model weights.

The installer also accepts preprocessed weights matching [models.json](../tools/models.json). Installation was tested with local copies of these prepared weights. Conversion from the full upstream weights requires the exact revisions above and has not been verified end to end.

## Manual installation only

Run these commands from the source directory as a regular user. Compare the two hashes before installing. The destination directory must not already exist.

```bash
runtime="../ligero-runtime-macos-arm64.tar.gz"
shasum -a 256 "$runtime"
cat tools/runtime.sha256
python3.12 -I -B tools/instalar.py "$runtime" ../modelos ../mi-ligero
../mi-ligero/iniciar --check
```

The installer verifies the package hash, creates the directory, builds the native verifier, and runs a self-test. On failure it removes only the newly created directory. If macOS displays a warning, review the source, signature, and system policy before proceeding. Leave system protections enabled.

## Ask a question in Spanish

```bash
../mi-ligero/iniciar --texto
```

Enter one question per line. Try `¿Cuál es la capital de Francia?` (What is the capital of France?). A session holds facts in memory for up to 24 turns, with a maximum of 512 characters per line. Type `/salir` to exit.

### Get a written answer from a WAV file

Use 16-bit mono PCM at 16 kHz with a canonical 44-byte header. Duration must be between 64 ms and 29 seconds. The private `audio` directory accepts files owned by the current user with one hard link and permissions of 0400 or 0600. Pass a simple filename without spaces or a directory path.

```bash
install -m 600 pregunta.wav ../mi-ligero/audio/pregunta.wav
../mi-ligero/iniciar --wav pregunta.wav
```

The file stays in the audio directory until you remove it.

## Check isolation and run the benchmark

```bash
python3.12 -I -B tests/aislamiento.py ../mi-ligero
python3.12 -I -B tools/medir.py resultado ../mi-ligero/iniciar
```

The monitor writes `resultado.json`. If a content check fails, inspect the turn number and response in the JSON. The [default run](mediciones.md) had five such failures. Running `../mi-ligero/iniciar` without arguments runs the benchmark without the monitor and prints JSON to stdout.

## Compare caller voices

By default, Lola voices both the caller and the agent. If the Paulina voice is already available on your Mac, install to a second location to use Paulina as the caller. Keep the same shell session so the `runtime` variable from setup is available.

```bash
python3.12 -I -B tools/instalar.py "$runtime" ../modelos ../ligero-paulina --paulina
python3.12 -I -B tools/medir.py resultado-paulina ../ligero-paulina/iniciar
```

During setup, the installer runs `say` with network access denied to that process. It generates 25 synthetic clips in the private benchmark directory, checks their format, and includes them in the inventory. Lola still voices the agent. If Paulina is unavailable, omit the option. The distribution contains no recordings generated by macOS voices.

## Maintenance

The runtime uses private paths and a manifest of expected files. For intentional changes to your own installation, review the diff, provenance, and hash before running `python3.12 -I -B ../mi-ligero/sellar.py`. Maintenance requests local owner authentication. If you find unexpected changes, preserve the evidence and reinstall from a trusted source.
