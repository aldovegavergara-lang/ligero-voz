# Lola 1.6 · experimental macOS source

Personal answers in Spanish with local speech or text. It restores Qwen's fixed system instructions from a verified tensor file and can stop a spoken answer when interrupted. Dictation transcribes without generating a reply. Meetings can flag questions, tasks and failures. Codex integration requires an explicit build option.

The [design and measurements](../../docs/SDD.md#fixed-instructions-and-barge-in) cover local development builds. In the last room comparison the median story start fell from 5.12 to 4.24 seconds, with 18 of 20 correct starts against 19 of 20 on the reference build. The two misses followed interruptions under loud noise. The reference installation stays on 1.4.

## What ships here

This is a source snapshot for developers with existing sealed profiles. It includes the Swift UI, native supervisor, recognition bridge, Python engine changes and test sources. The [released client](../../README.md#talk-to-lola-on-your-mac) has a different runtime. Its v0.2.0 kit alone cannot build this experiment. No user profiles, model weights, generated caches, audio, transcripts, app binaries or service endpoints are bundled here.

```mermaid
flowchart TD
    A[Mode selector] --> P[Personal]
    A --> D[Dictation]
    A --> M[Meeting audio]
    A --> C[Codex]
    P --> T[Local endpoint and TinyASR helper]
    D --> T
    T -->|Personal only| G[Direct answers or Qwen]
    G --> V[Written response or Pocket TTS]
    M --> F[Local findings]
    F -->|Explicit opt-in| I[Configured local Codex channel]
    C -->|Explicit opt-in| I
    I --> X[External Codex service may use the network]
```

## Build contract

Use Apple Silicon, macOS 14.4 or later, Xcode command line tools, Python 3.12 and a Rust toolchain. Start in this directory with a fresh, private working copy. Use a reviewed [TinyASR checkout](https://github.com/dkaraush/tinyasr/commit/82df8aaa266baacd80f54f80459028dd24e55b31) with a trusted Cargo.lock and its dependencies already cached. The build uses Cargo offline and locked.

Supply two **previously provisioned, independently verified** profiles. Each must have an executable `iniciar`, a `previo` integrity checker and a sealed `manifest.json`. The launcher must verify the full manifest before executing any model code. The build pins the three files, but cannot establish their provenance.

- The adaptive profile provides the session engine and the Spanish TinyASR and Silero assets checked in [the helper](src/ASR/main.swift). See [adaptive](adaptive) for the Python sources.
- The Personal profile uses [these engine sources](personal), the local MLX environment and Qwen weights, the matching system state, Pocket TTS executable and voice, and `app/vad.bin`. The [offline export tool](tools/export_system.py) expects a trusted, pre-cache baseline profile that computes the fixed prefix on import with matching weights and tokenizer, plus a new output directory. Include its output in the new profile's verified manifest. Never export an active conversation.

Keep the JSON file outside the checkout. Replace each placeholder with a canonical absolute path or the independently verified lowercase SHA-256 digest for that file. Both directories must be private and owned by the build user.

```json
{
  "personal": {"path": "<personal>", "iniciar": "<digest>", "previo": "<digest>", "manifest.json": "<digest>"},
  "adaptive": {"path": "<adaptive>", "iniciar": "<digest>", "previo": "<digest>", "manifest.json": "<digest>"}
}
```

```sh
python3.12 -IB build.py --tinyasr "$TINYASR" --profiles "$PINS"
codesign --verify --deep --strict out/Lola.app
python3.12 -IB tests/long/lengths.py
clang tests/boundary.c out/bridge.o out/guard.o -o out/boundary
out/boundary "$PWD/out/Recognizer"
```

The builder refuses an existing `out` directory. Ad hoc signing supports local tests only. Generated files include machine-specific paths. Do not distribute them. Default builds deny network access in the UI sandbox and leave the Codex endpoint empty. A connected build additionally takes `--codex-socket` with an existing private, user-owned local endpoint. The separate Codex service can transmit text externally. Do not enable it on an offline machine.

## Reproduce the paired room test

This separate test app uses the actual microphone and speakers. Run it only in a private room with the built-in input and output selected at a comfortable volume. It plays synthetic Spanish prompts plus repeatable fan and tap noise. The test records counts and boolean matches in the terminal. It keeps captured audio in memory and bypasses answer generation. The normal app excludes the experimental filter.

Start with a fresh output directory and a locally installed Spanish system voice.

```sh
python3.12 -IB build.py --tinyasr "$TINYASR" --profiles "$PINS" --noise-probe
bash tests/noise/prepare.sh
LOLA_ROOM_TEST=1 out/LolaTest.app/Contents/MacOS/Lola
```

The first prompt is a quiet control. Score the next 15 separately. Count a missed endpoint as a failure. Each `variants` bit reports an exact normalized transcript on the same captured turn. From left to right the versions are raw, shortened lead, spectral attenuation with shortened lead, pre-emphasis alone, pre-emphasis after shortening, pre-emphasis after attenuation and shortening, two alternate pre-emphasis strengths after shortening, and trimming both ends. `containsTail` only checks for a substring. It cannot prove a correct answer. `lowContrast` is a diagnostic flag.

Use `VOICE=Mónica` during fixture preparation for the second voice. Set `MODERATE=1` or `LOW=1` at runtime for lower noise. `SLOW=1` changes only the two-plus-two fixture and `NEAR=1` increases fixture gain without touching system volume. The other Swift test entry points are development harnesses requiring their own local fixtures and build configuration.

## Optional Personal retry experiment

Build with `--clarity-trial` instead of `--noise-probe` to try a conservative, on-screen retry prompt. This build rejects a configured Codex socket. After interruption handling and before submitting a Personal request, it compares 32 ms frames against the lower median energy of six trailing quiet frames. If the floor reaches 120 RMS on signed 16-bit PCM, at least four earlier frames must exceed or equal ten times that energy. Otherwise the UI requests a repeat and keeps listening without consuming a turn. This is a visible warning only. No retry sound plays.

A loud background can suppress legitimate input. This setting is unsuitable as a general confidence or authorization check. It does not change the interruption classifier, dictation or the meeting pipeline. No additional model runs. See [room results](../../docs/SDD.md#loud-noise).

Run the following from this directory after a fresh clarity build. The UI check uses a stub audio device and a synthetic clear fixture after two rejected windows.

```sh
swiftc -O -D TESTING src/Clarity.swift tests/clarity/main.swift -o out/clarity-check
out/clarity-check
clang -O2 -fsanitize=address,undefined tests/noise/{filter,check}.c -framework Accelerate -o out/filter-check
out/filter-check
bash tests/noise/prepare.sh
bash tests/clarity-ui/run.sh
```
