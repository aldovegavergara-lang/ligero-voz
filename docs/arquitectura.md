# From a spoken turn to the first audio sample

[Home](../README.md) · [Installation](instalacion.md) · [Benchmarks](mediciones.md)

## 1. Three paths through the runtime

The standalone demo uses only the rules engine. In the full installation, each invocation starts a new session. WAV mode processes one file and exits. The benchmark runs a conversation between two synthetic speakers.

```mermaid
flowchart TD
    CLI["iniciar · zsh"] --> Gate["Integrity checks and sandbox"]
    Gate --> Session["sesion.py · process group"]
    Session -->|--texto| T["Text · up to 24 turns"]
    Session -->|--wav| W["audio/ · one filename"]
    W --> F{"Valid owner, size and PCM format?"}
    F -->|No| E["Reject before transcription"]
    F -->|Yes| V{"Silero detects speech?"}
    V -->|No| E
    V -->|Yes| ST["Whisper Small · CPU int8"]
    T --> R["Arithmetic and session facts"]
    ST --> R
    R --> D{"Can rules answer?"}
    D -->|Yes| O["Text on stdout"]
    D -->|No| M["Load MLX and replay pending turns"]
    M --> Q["Qwen3.5 4B · 4-bit"]
    Q --> O
    Session -->|No arguments| B["piloto.py · voice benchmark"]
    B --> I["Synthetic caller · 16 kHz PCM"]
    I --> VA["Silero · 32 ms frames"]
    VA --> ASR["Whisper Small · one pass per attempt"]
    ASR --> LM["Rules and Qwen · per-turn cache"]
    LM --> OUT["Pocket TTS · Lola · 24 kHz PCM"]
    OUT --> J["First audio, interruptions and responses in JSON"]
```

Text and WAV modes defer loading Qwen. Once a text session needs Qwen, it stays loaded until the session ends. The benchmark warms up all three engines and keeps their processes running throughout the conversation.

## 2. Interrupting a response

The coordinator reads PCM from the synthesizer while feeding synthetic caller audio to the speech detector in real time. Timing starts with the incoming audio. The benchmark measures speech detection and cancellation acknowledgment separately.

```mermaid
sequenceDiagram
    autonumber
    participant P as Python coordinator
    participant V as Silero
    participant R as Rust input reader
    participant S as Pocket TTS
    P->>R: Little-endian u32 length + UTF-8 text
    R->>S: Job with its own cancellation flag
    S-->>P: Length + first PCM block
    loop Every 32 ms until speech is detected
        P->>V: 512 mono samples at 16 kHz
        V-->>P: Speech state
    end
    Note over P,V: SPEAKING ends the detection interval
    P->>R: Zero length on the same pipe
    R->>S: Set the AtomicBool flag
    S->>S: Stop generation and suppress further blocks
    S-->>P: Return 0xffffffff after the generator exits
    Note over P,S: Acknowledgment ends the cancellation interval
    P->>P: Check sample count against the uninterrupted run
    P->>R: Send the next phrase to the same process
```

The protocol uses little-endian 32-bit integers. On output, zero means normal completion and the largest unsigned 32-bit value means cancellation. A playback device would need a separate operation to flush queued audio. The benchmark stops at the synthesizer.

## 3. Keeping a pause from changing the conversation

```mermaid
stateDiagram-v2
    [*] --> Listening
    Listening --> Speaking: Silero confirms speech
    Speaking --> Pause: Speech probability drops
    Pause --> Speaking: Speech resumes early
    Pause --> Tentative: Three quiet frames
    Tentative --> Discarded: Speech resumes
    Discarded --> Speaking: Invalidate previous attempt
    Tentative --> Closed: Detector reports QUIET
    Closed --> Response: Use current attempt ID
    Response --> Listening: Save accepted key
    Listening --> [*]: Session ends
```

Transcription can start after three quiet frames, or 96 ms. The detector closes a turn after 19 consecutive quiet frames, or 608 ms. If speech resumes before then, the coordinator invalidates the attempt ID.

The language process works on a copy of the confirmed cache and facts. It commits that candidate only when it receives the matching acceptance key. A discarded attempt can consume CPU, but its facts stay out of the next turn.

## 4. Installation and startup checks

```mermaid
flowchart TD
    A["Local package and user-supplied models"] --> B["Check runtime and model SHA-256 hashes"]
    B --> C["Copy required tensors and verify output"]
    C --> D["Inventory app, environment and launcher"]
    D --> E["Compile previo with hashes and env entry count"]
    E --> F["iniciar · clean environment and private temp directory"]
    F --> G["Verification sandbox · network and writes denied"]
    G --> H{"Does previo accept the environment and manifest?"}
    H -->|No| X["Stop"]
    H -->|Yes| I["runner.py computes the full inventory"]
    I --> K{"Does it match?"}
    K -->|No| X
    K -->|Yes| L["Second sandbox selected by mode"]
    L --> M["Local execution with restricted access"]
    M --> N["Close process group and clean up on normal exit"]
```

Installation compiles the native verifier. On subsequent launches, it runs before the private interpreter. The initial hashes depend on the integrity of the downloads and the machine that builds the verifier. See [security limits](../SECURITY.md).
