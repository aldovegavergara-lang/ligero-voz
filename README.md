# Ligero Voz

**A local test bench for Spanish voice agents on Apple Silicon.** Can an agent remember a correction, answer quickly, and stop speaking when interrupted? Ligero Voz lets you test all three on your Mac.

[Quick start](#quick-start) · [Voice setup](docs/instalacion.md) · [Architecture](docs/arquitectura.md) · [Lola SDD (local prototype)](docs/SDD.md) · [Benchmarks](docs/mediciones.md) · [Offline kit v0.2.0](https://github.com/aldovegavergara-lang/ligero-voz/releases/tag/v0.2.0)

**[Experimental Lola 1.6 source](experimental/lola/README.md)** brings Personal, Codex, Meetings and Dictation into one window. It needs separate, verified local runtimes. The instructions below still cover the released client.

## Talk to Lola on your Mac

[Build the hands-free app from source](docs/hands-free.md) to speak without holding a button, interrupt playback, or switch to written answers and transcription. The app uses the v0.2.0 kit for models and runtime. It requires an additional local Rust and Swift build. Opening the app activates the microphone after permission.

## Quick start

Run this from the repository root with Python 3.10 or later. The demo uses Spanish rules and requires no model downloads, extra packages, or account.

```bash
python3 -I -B demo.py <<'FIN'
El paseo será en el parque el miércoles.
Corrección, será el viernes.
¿Qué día es el paseo?
¿Dónde es el paseo?
¿A qué hora es el paseo?
Si salgo a las nueve y media y viajo media hora, ¿a qué hora llego?
FIN
```

The speaker moves a Wednesday outing to Friday, then asks about the day, place, and time. The final question asks when a half-hour trip starting at 9:30 ends.

| Actual Spanish output | English translation |
|---|---|
| Entendido, el paseo es el miércoles. | Got it, the outing is on Wednesday. |
| Ya, entonces el viernes. | Okay, Friday it is. |
| El viernes. | Friday. |
| En el parque. | At the park. |
| No me lo dijiste. | You haven't told me. |
| A las diez. | At ten. |

Changing the day leaves the location intact. The agent also distinguishes a missing start time from an arrival time it can calculate. For open-ended questions, follow the [full setup guide](docs/instalacion.md).

## How it works

```mermaid
flowchart LR
    A["Text"] --> C{"Can rules answer?"}
    B["Local WAV"] --> V["Silero · speech detection"] --> W["Whisper Small"] --> C
    C -->|Yes| R["Facts and arithmetic"]
    C -->|No| Q["Qwen3.5 · 4B · MLX"]
    R --> T["Text response"]
    Q --> T
    T -->|Benchmark| L["Pocket TTS · Lola"]
    L --> P["24 kHz PCM in memory"]
    V -.->|Interrupt during benchmark| L
```

| Mode | What you get |
|---|---|
| Hands-free Mac app | Automatic turn detection, progressive speech, explicit turn discard and adjustable pause length. |
| Text chat | Up to 24 turns per session. Qwen loads on the first question the rules cannot answer. |
| WAV input | A written answer to a local recording up to 29 seconds long. |
| Voice benchmark | A synthetic 24-turn conversation with four interruptions and a fifth cut during a replay of the summary. |
| Performance report | JSON with responses, per-turn latency, audio sample counts, CPU time, and estimated memory use. |

The benchmark generates and processes audio in memory. It does not use a microphone, play through speakers, or make phone calls. The distribution contains no recorded conversations.

## What changed when we switched voices?

On a MacBook Pro with an M1 Pro chip, we ran the same Spanish script with two synthetic callers. Lola voiced the agent in both runs.

| Caller | Turns passing content checks | Median time to first audio | Under one second | Confirmed interruptions |
|---|---:|---:|---:|---:|
| Paulina, optional macOS voice | 24/24 | 766 ms | 21/24 | 5/5 |
| Lola, default | 19/24 | 560 ms | 23/24 | 5/5 |

The faster run dropped an item from the food list and misunderstood how the group planned to travel. Read [all 48 responses in Spanish](docs/resultados.json) or [see the five failures explained in English](docs/mediciones.md).

Latency ends when the first audio samples cross the detection threshold in memory. A microphone, speakers, or a phone connection would add delays.

## What's included

- **Source code** for the demo, coordinator, speech detector, rules, Rust adapters, and integrity checks.
- **A macOS arm64 runtime** with a private interpreter, native libraries, Metal acceleration, and speech detection. The [offline kit](docs/instalacion.md) includes Whisper Small, Qwen3.5 4B 4-bit, Pocket TTS Spanish and Lola. Git clones and GitHub source archives contain code and documentation only.
- **Technical documentation** with [four detailed diagrams](docs/arquitectura.md), [security limits](SECURITY.md), and [third-party notices](THIRD_PARTY.md).

### Run the tests without models

```bash
python3.12 -I -B -m unittest discover -s tests
```

This is an experimental release with ad hoc code signatures. Review the [trust boundaries](SECURITY.md) before using sensitive data.
