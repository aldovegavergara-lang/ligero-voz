# Hands-free voice on Apple Silicon

The experimental Mac app starts listening when you open it and grant microphone access. It shows the last exchange in Spanish. Use the pause button to stop the microphone. Changing modes resets the conversation. Closing the window quits the app.

## Build on a Mac

Use a fresh checkout of main, Python 3.12, Xcode Command Line Tools and a Rust toolchain supporting edition 2024. Follow the [offline kit instructions](instalacion.md#offline-kit) to verify and extract the v0.2.0 archive. Only its runtime and prepared models are needed. Keep the extracted directory separate from this checkout.

The native build uses Cargo offline. Prepare the locked dependencies beforehand on a connected build machine with `cargo fetch --locked --manifest-path native/rust/Cargo.toml`. For an isolated build transfer the populated Cargo cache, including Git checkouts, via a trusted channel. Review dependencies and build scripts before use. This preparation step requires internet access. The installed app does not run Cargo.

From the checkout, set the path to the extracted kit. Choose a new directory on a private local volume.

```sh
kit="../kit/ligero-voz"
dest="../local-voice"
./macos/install "$kit/ligero-runtime-macos-arm64.tar.gz" "$kit/modelos" "$dest"
python3.12 -I -B tests/aislamiento.py "$dest/motor"
open "$dest/Ligero Voz.app"
```

Keep the app and its sibling `motor` directory together in the original location. The installer builds an ad hoc signed app and a local streaming adapter. It checks the base runtime and model hashes, seals the resulting engine and runs its self-check. It never opens the microphone. The older `install-offline` script remains the CLI installer.

## Try a correction

Say “El paseo es el sábado”, then “Corrección, el domingo”. Speak over Lola to interrupt playback and ask “¿Qué día es el paseo?”. The expected answer is Sunday. Repeat from a cleared session and click **Descartar turno** during the correction response. The expected answer is Saturday. **Borrar sesión** resets all context. The written and transcription modes still use the microphone.

```mermaid
sequenceDiagram
    participant A as Mac app
    participant E as Local engine
    participant V as Pocket TTS
    A->>E: Mono 16 kHz turn over pipe
    E->>E: Whisper, rules or Qwen
    E->>V: Spanish phrase
    loop While accepted
        V-->>E: PCM frame with flow control
        E-->>A: Up to 160 ms at 24 kHz
        A->>E: Continue, stop or discard
    end
    alt User speaks
        A->>A: Stop player and invalidate queued audio
        E->>V: Cancel pending synthesis
    else Normal completion
        E-->>A: End of stream
        A->>E: Acknowledge after rendering
    end
```

The queue holds up to three scheduled blocks plus one waiting. Each session allows 24 turns, with a roughly 28-second microphone turn ceiling and a 1,024-token generation ceiling. To exercise the protocol without opening audio devices, run `python3.12 -I -B tests/stream.py "$dest/motor" synthetic.wav` with a short mono 16 kHz 16-bit PCM Spanish speech sample.

## What we measured

In a paired local run with 24 synthetic turns per engine, median time from submitting a complete input to receiving the first audio block fell from 748 to 476 ms. The first text fragment matched in all 24 comparisons. Sampled aggregate resident memory at turn boundaries was about 3.4 GiB at its highest in both runs. These are engine timings. They exclude endpoint detection and speaker latency. One open question still took 4.3 seconds. Open-ended answers can drift off topic.

The client passed five simulated playback turns. Physical echo, overlapping voices and interruption timing need validation on each setup. Avoid sensitive conversations. See [security limits](../SECURITY.md).
