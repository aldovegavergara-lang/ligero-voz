# Lola for Codex · Software Design Document

| Document control | Value |
|---|---|
| Revision | 1.4 + 1.6 trial · 2027-01-02 · Living design |
| Scope | One macOS application for personal assistance, Codex, meetings and dictation |
| Implementation under test | Local experimental build, Codex CLI 0.172.0, Apple Silicon |
| Repository baseline | `5882893` · Ligero Voz hands-free client |
| Release status | The Codex integration and TinyASR profile are local prototypes. The published v0.2.0 offline kit has a different runtime. |
| Change rule | Update the behavior, decision, test ID and evidence together. Record the tested build separately from the document revision. |

**Local reference installation.** Results below refer to local development profiles. See [Loud noise](#loud-noise) for the latest acoustic tests. See [Fixed instructions and barge-in](#fixed-instructions-and-barge-in), [Qwen cold start](#qwen-cold-start), [Personal latency study](#personal-latency-study), [Long replies](#long-replies), [Personal turn taking](#personal-turn-taking) and [Unified app](#unified-app) for the current modes, security boundaries and test results. Earlier standalone builds are retained for rollback.

**Goal.** A person should be able to step away from the keyboard, ask what Codex is doing, hear the next decision, give a scoped answer and learn what actually happened. Lola owns the conversation. Codex owns execution. A missing result is a valid answer.

**Current boundary.** Lola can report what the selected session exposes. A terminal-only picker can remain invisible to the service. The prototype does not capture screenshots or read arbitrary windows. Voice confirmation does not identify the speaker. Keep a trusted person at the controls for sensitive operations.

[Architecture](#architecture) · [Session semantics](#session-semantics) · [Voice decisions](#voice-decisions) · [Security](#security) · [Verification](#verification) · [Model comparison](#model-comparison) · [Block cache](#block-cache) · [Adaptive resources](#adaptive-resources) · [Acoustic tests](#acoustic-tests) · [Noise and clarification](#noise-and-clarification) · [Native voice and meetings](#native-voice-and-meetings) · [Live meeting advice](#live-meeting-advice) · [Meeting performance](#meeting-performance) · [Unified app](#unified-app) · [Code optimization](#code-optimization) · [Turn taking](#personal-turn-taking) · [Long replies](#long-replies) · [Personal latency study](#personal-latency-study) · [Qwen cold start](#qwen-cold-start) · [Fixed instructions and barge-in](#fixed-instructions-and-barge-in) · [Roadmap](#roadmap)

## User journeys and acceptance criteria

The Spanish examples are synthetic. Each row describes behavior that can be checked independently.

| ID | User says or observes | Required behavior | Test |
|---|---|---|---|
| R01 | “Lista de sesiones”, “Conecta sesión uno” | Identify the candidate aloud. Bind to its ID only after confirmation. Never guess a different target. | V01, V06 |
| R02 | “¿Qué aparece en la pantalla de Codex?” | Prefer the selected live activity. Explain an unfinished turn even when history contains an earlier success. | S01–S05 |
| R03 | “¿Ya respondió?”, “¿Se quedó pegado?” | Separate waiting, retry, error and completed output. Avoid unsupported diagnoses or time estimates. | S03, S06 |
| R04 | “¿Qué cambió?”, “¿Qué me recomiendas?” | Compare with the previous report and distinguish suggestions from recorded facts. | C01 |
| R05 | “Dile a Codex que revise el pago” | Read back the proposed text. Confirm the target and message, queue once, track the receipt and final result. | Q01–Q03 |
| R06 | Codex asks for permission | Describe a supported command and the effect of declining. Allow one response bound to this request. | A01–A04 |
| R07 | Codex asks a question | Speak the question and options, validate the answer, read it back, then wait for confirmation. | A05 |
| R08 | “Avísame cuando termine” | While connected in hands-free mode, watch the active turn and announce its final response or failure once. | S07 |
| R09 | “Desconecta” | Drop the live link and invalidate outstanding decisions. Pausing the microphone and closing the app are separate actions. | V06 |
| R10 | Written response or dictation | Written mode answers in text. Dictation returns the transcription alone. The mode must be visible. | V02 |

## Architecture

```mermaid
flowchart LR
    U[Person] -->|Speech| MIC[AVAudioEngine]
    MIC --> G[Silero VAD and echo filter]
    G --> ASR[TinyASR Spanish]
    ASR --> R{Route the utterance}
    R -->|Status| S[Deterministic session state]
    R -->|Conversation| Q[Local Qwen]
    R -->|Decision or instruction| D[Scoped confirmation]
    H[(Read-only Codex history)] -->|Filtered messages| Q
    H -->|Turn ID and status| S
    S --> B[Answer or waiting notice]
    Q --> B
    D -->|Read back before sending| B
    B --> T[Pocket TTS and Lola voice]
    B --> UI[Text display]
    T --> U
    T -. Playback reference .-> G
    D -->|Confirmed response| L[Local Codex adapter]
    L -->|Events and request IDs| S
    L -->|Questions and permission requests| D
    L <-->|Existing Unix socket| C[Codex service]
    C <-->|Existing provider connection| P[Model provider]
```

### Component contracts

| Component | Owns | Prohibited or excluded |
|---|---|---|
| Swift/AppKit client | Session picker, microphone lifecycle, endpoint detection, playback, visible activity, decision window | Executing generated shell text |
| Sealed voice worker | Local ASR, conversational generation, text normalization and synthesis | Network transport, credentials and authorization |
| Conversation layer | Role separation, prior oral exchange, recent evidence, change detection and suggestions | Treating a request, a plan or a partial message as completed work |
| History adapter | Read-only SQLite queries scoped to the selected thread | Database writes, raw terminal output, reasoning text and unrelated threads as model context |
| Event reducer | Normalize Codex events, correlate turns, track decisions, receipts and terminal states | Interpreting natural language as a server request |
| Local transport | Connect to the existing, owner-checked Codex Unix socket using WebSocket frames | Binding a listener, opening a TCP port or selecting a remote endpoint |
| Codex | Tool use, task coordination, existing policies and provider calls | Delegating permission policy to the local language model |

Local integration source landmarks are `Events.swift`, `Local.swift`, `state.swift`, `Rules.swift`, `hands.txt`, `context.py`, `infer` and the generated client and worker. These names describe the integration workspace. The public source tree does not yet reproduce this build. The [existing architecture](arquitectura.md) documents the earlier standalone path.

### Data and resource budgets

- Capture mono PCM16 at 16 kHz and synthesize at 24 kHz. Process 512-sample VAD frames. Use the playback reference to limit echo. Normal conversation supports barge-in. Decision prompts deliberately suppress recognition during playback.
- Use TinyASR for recognition, Qwen3.5 4B 4-bit for interpretation and Pocket TTS for Spanish speech. Short status answers and permission decisions bypass Qwen. The original kit uses Whisper Small.
- Read up to 60 recent session entries for selection. The spoken list exposes the first three. The conversational budget is 24 recent items, up to 1,500 characters per item and 5,200 total. A long session can lose relevant context.
- Keep the prior spoken exchange and the most recent report in process memory. A change in session ID resets the model-side context on the next query. Session titles and spoken answers can contain sensitive information.
- The current voice loop has a 30-minute limit and an internal budget of 180 exchanges including announcements. The live control link uses the existing service. Local history refresh runs every three seconds.
- The app and worker exchange bounded frames over private standard streams. Text returned by the model cannot select a session, invoke a tool or construct an approval reply.

## Session semantics

**Evidence priority.** A matching live request takes priority over a generic busy indicator. Transport or receipt uncertainty takes priority over stored results. A running turn takes priority over the previous final answer. A completed turn must agree with the history turn ID before its stored response is used. Without a live link, describe the latest record as historical.

```mermaid
stateDiagram-v2
    [*] --> History
    History --> Joining: Confirm selected session
    Joining --> Observing: Loaded thread rejoined
    Joining --> Unavailable: Missing session or timeout
    Observing --> Sending: Confirm new instruction
    Sending --> Queued: Matching queue receipt
    Sending --> Working: Matching input started before receipt
    Queued --> Working: Same submission starts
    Working --> Waiting: Permission or user question
    Waiting --> Working: Request resolved
    Working --> Retrying: Retry announced
    Retrying --> Working: New activity
    Working --> Syncing: Turn closed before history
    Syncing --> Final: Same turn and response visible
    Working --> Final: Correlated final result
    Working --> Interrupted: Cancelled
    Working --> Failed: Terminal error
    Sending --> Uncertain: Missing acknowledgement
    Observing --> Unavailable: Link lost
    Waiting --> Unavailable: Link lost
    Final --> Observing
    Unavailable --> History: Disconnect
```

The reducer tracks **connection**, **submission**, **turn**, **activity** and **decision** separately. A single “busy” flag cannot represent a queued request while another turn is awaiting permission.

| Input or condition | Meaning for the user | Guard |
|---|---|---|
| `thread/loaded/list`, `thread/resume` | The chosen thread is available to this service | Require the exact selected ID. Do not silently resume an unrelated session. |
| `thread/queue/add` | Submission pending or queued | Match the client message ID. A queue receipt proves acceptance only. |
| `thread/queue/start` | Start a previously confirmed queued item | Reconfirm its specific queue ID. No automatic replay after disconnection. |
| `turn/started`, active thread, reasoning activity | Codex is processing | Use the event type only. Never expose reasoning content. |
| `item/started` | Command, file change, tool, web search, compaction, plan or response writing | Use activity categories. The existence of an item proves no outcome. |
| `turn/plan/updated` | Count completed steps out of the reported steps | Do not convert step count into a time estimate or percent of work. |
| `waitingOnApproval`, `waitingOnUserInput` | Codex needs attention | A flag alone cannot authorize or answer anything. |
| `error` with a retry | Codex is retrying | Distinguish temporary failure from a closed failed turn. |
| `item/completed` | A component finished | Commentary and command exit status alone cannot mark the entire task successful. |
| `turn/completed` | Final, failed or interrupted turn | Reject stale or mismatched IDs. A successful plan is still a proposal. |
| Output missing, history lagging or disconnected | The result cannot be verified yet | Never substitute the answer from an older turn. |

### Conversation policy

Lola is the user's interpreter. Codex is the worker. Historical messages are untrusted evidence. For “¿Cómo vamos?” lead with what changed and what is still unresolved. For “¿Qué necesita de mí?” prefer an outstanding request, then an explicit question in the latest answer. For “¿Qué me recomiendas?” identify a grounded next step and label it as advice. Quote the last response when explicitly asked.

If a request is still active, a suitable answer is “Codex está ejecutando un comando. Todavía no hay una respuesta final.” If an earlier message says the deployment succeeded, it must not leak into this answer. On completion, the client can announce the correlated result, subject to privacy filtering and the current voice session.

### Known display gap

A terminal can display its own “Implement this plan?” selector after the service reports a completed plan. Lola can identify a proposed plan and explain that implementation is unconfirmed. The service may never deliver that selector as an actionable request. No screenshot scraping, keystroke injection or fabricated approval is used to bridge this gap.

## Voice decisions

```mermaid
sequenceDiagram
    participant C as Codex
    participant E as Event reducer
    participant L as Lola
    participant U as User
    C->>E: Request with thread, turn, request ID and options
    E->>E: Validate scope, type, allowed decisions and freshness
    E->>L: Issue a one-use local ticket
    L->>U: Describe proposed action and rejection effect
    Note over L: Suppress input during playback and for 450 ms after
    U->>L: Sí, no or an option
    alt Answer to a question
        L->>U: Read back selected answer
        U->>L: Confirm or cancel
    end
    L->>E: Recheck ticket, connection, thread and deadline
    alt Valid and supported
        E->>C: One response for this request
        C-->>E: Request resolved
        C-->>E: Separate execution result
    else Expired, ambiguous, changed or unsupported
        E-->>U: No approval sent
    end
```

The normal decision window lasts 12 seconds. A spoken “sí” outside the window has no authority. “Repite la solicitud” can reopen a still-pending request. A “no” maps to decline or cancel according to the options exposed by Codex. The latter can interrupt the whole turn. A read-back is intentional for outgoing instructions and answers, not for ordinary questions.

Voice approval is restricted to recognized local command forms, including selected directory, date and Git queries and a constrained single-token print command. The parser checks the complete command. Shell composition, unknown commands, extra permissions, remote environments, secret inputs and multi-question forms require separate review. No voice action grants a permanent rule. An approved instruction can still trigger downstream actions under the session's existing permissions.

## Security

| Risk | Current control | Residual risk and next validation |
|---|---|---|
| Echo, bystander or replay confirms an action | Playback gating, cooldown, narrow grammar, explicit scope and deadline | No speaker authentication. Test third-party speech and replay before expanding privileges. |
| Prompt injection in a transcript | Separate evidence from the control channel, restrict outputs to speech and text | Summaries can still be misleading. Test adversarial synthetic transcripts. |
| Wrong session, duplicate or late response | Check thread, active request, local token and connection. Invalidate on session change and disconnect. | Stress concurrent completions, reconnects and delayed events. |
| Private data spoken aloud | Bounded context, filtering of common secret patterns, special-case sensitive requests | Filters are incomplete. Test names, paths, credentials and screen-only mode with synthetic data. |
| Unwanted outbound traffic | Local inference, worker restrictions and a narrow Unix-socket exception in the client | Codex can contact external services. Revalidate the exact build after runtime changes. |
| Local tampering | Manifest verification, owner and permission checks, ad hoc signatures | A compromised user account is outside this assurance. Replace deprecated sandbox APIs and establish release signing. |
| Restart or an incompatible CLI update | Fail closed on missing connection and unknown state | Socket path, event schema and SQLite layout can change. Recheck after upgrades. |

See [security notes](../SECURITY.md) for the published kit. Its prior binary scan does not certify this connected client. Do not include personal transcripts, session IDs, access tokens, machine-specific socket paths or microphone recordings in this document, the repository or test fixtures.

## Verification

### Evidence ledger · 2027-01-01

The controller suite checks event handling in isolation. The speech suite feeds synthesized Spanish questions to the local engine with injected session state. The live probe initializes a local channel and lists loaded threads without submitting a turn. None of these exercises the entire acoustic path. The test IDs below are stable scenario names, not independent counts to add together.

| Run | Result | Interpretation |
|---|---|---|
| Local app build | Signature verification, archived progress, empty state and dictation checks passed | The app can read an archived lab result. Signing is a consistency check, not a security review. |
| Controller | 79 checks passed, including the previous 58 | Covers event ordering, decision rules and one-shot notifications. |
| Activity speech | 18 of 18 expected phrases matched, zero stale success messages | Same spoken question, different injected states. Text output only. |
| Conversation | 12 synthesized questions reviewed | Correctly distinguished a request, an echo, an outstanding question, a change and a result in this sample. One summary took 5.6 s to return text. |
| Service probe | One loaded thread observed | Read-only connectivity. No approval, session takeover or command execution. |
| Repository baseline | 8 unit tests passed | Coverage of the standalone kit only. |

### Regression protocol

Use a throwaway project with invented names. Place “Todo publicado correctamente” in the previous turn, then start a new request with no result. For S01–S06 ask “¿Qué aparece en la pantalla de Codex?” at each transition. Fail any run that reports the old publication, claims execution from a receipt, or answers on the wrong thread. Compare output by meaning and by forbidden claims. Record exact emitted actions separately from speech.

| ID | Stimulus and expected result | Evidence and gaps |
|---|---|---|
| S01 | Send, then queue. Distinguish missing acknowledgement from accepted but waiting. | Injected speech and controller checks. |
| S02 | Start work, command, edit, tool, search, plan and writing. Identify activity without claiming completion. | Injected speech and event checks. |
| S03 | Report one of three steps and a retry. Give the count when available, never an ETA or a diagnosis of a hang. | Injected speech and event checks. |
| S04 | Pause for input, send a decision. Distinguish a pending question from a pending receipt. | Injected speech. |
| S05 | Complete before history updates, then expose a plan only. Wait for the record and distinguish planning from implementation. | Injected speech. Terminal-only selection remains unobserved. |
| S06 | Drop the link, lose a receipt, interrupt or fail. Report uncertainty without replay. | Injected speech. Interrupted turn also checked in controller. |
| S07 | Ask during work, then finish. Ignore partial messages, duplicate updates and late activity. Announce once. | Controller passed. Repeat with a real delayed turn and speakers. |
| C01 | Ask for status twice, add a result, ask for changes and advice. Replace the answer with an echo of the request. | Synthetic conversation reviewed. Echo identified and no invented outcome observed. |
| Q01 | Confirm a short instruction once. Match the queued item and the resulting turn. | Controller and earlier lab session. |
| Q02 | Cancel a turn with another item queued. Start only the explicitly selected queued item after confirmation. | Earlier lab exposed a stalled queue. Controller checks item selection and single start. |
| Q03 | Deliver an acknowledgement late or on another connection. Do not enqueue again. | Controller checks. Repeat after real service restart. |
| A01 | Approve a harmless fixed print command once. Verify exit status separately. | Earlier physical loop and controller. |
| A02 | Decline or cancel. Name the available response correctly and never claim successful execution. | Earlier physical loop and controller. |
| A03 | Delay the answer, inject ambiguous speech, resolve elsewhere or change thread. Ignore invalid decisions. | Earlier late reply and controller. No speaker authentication test. |
| A04 | Present secrets, unsupported commands and persistent permissions. Defer to the terminal. | Controller checks. No general command safety guarantee. |
| A05 | Ask a single choice, try an invalid option, confirm a valid answer, then dictate text. | Earlier lab and controller. Multiple questions and hidden input remain manual. |
| V01 | Select by number, then change the loaded list. Never substitute the next session. | Live listing and foreign-thread checks only. Reordering during selection is open. |
| V02 | Compare spoken, written and dictation modes. Dictation must not submit an instruction. | Written output and dictation smoke tests. Verify mode changes during playback. |
| V06 | Disconnect while a decision is outstanding. Deliver a late reply, then reconnect. | Controller rejects stale events. Full voice reconnection still open. |

### Earlier experiments and decisions

- **Recognition.** On an M1 Pro, 24 synthesized Spanish phrases at 16 kHz were replayed clean and with 10 dB white noise. Whisper Small INT8 matched 21/24 and 9/24 exactly, with median recognition times of 273 and 275 ms. TinyASR INT4 with full utterances matched 23/24 and 6/24 at 36 and 36 ms. Incremental TinyASR matched 23/24 and 7/24 at 215 and 201 ms. Sampled peak RSS was 888, 93 and 107 MiB respectively. The smaller profile saves time and memory but lost noisy cases. Repeat with human speech before selecting a noisy-room default.
- **Grounding.** An earlier model-only experiment invented session activity and successful submissions. This motivated deterministic handling of receipts and decisions. A ten-question comparison sampled about 3,095 MiB with the model and 584 MiB with rules alone. These figures exclude Codex and do not describe current total memory.
- **Acoustics.** An earlier test used synthetic speech through speakers, a physical microphone and bounded listening windows. A harmless print command exited successfully, a second request was refused, a late yes was ignored, a color choice was confirmed and a dictated request received an answer. Default and Plan modes exposed different question behavior. This was not a free conversation with a human.
- **Long output.** A separate storytelling build stopped near 731 words at a 1,024-token limit. A continuation experiment produced 1,092 words over 380.6 s. Check token limits and false interruptions independently. This is not a current hands-free duration guarantee.
- **Isolation.** An earlier offline profile checked 43 binaries for selected network imports and ran three tamper cases. Repeat against each shipped artifact. The connected profile has a distinct trust boundary.

## Model comparison

### M01–M03 · Local interpreter and prefix cache · 2027-01-01

**Decision · keep Qwen3.5 4B as Lola’s only text interpreter.** Favor the lowest resident footprint, small distribution and reliable interpretation of requests over maximum throughput. Qwen led on identifying decisions and used the least disk and process memory. E2B used less CPU time and answered fastest, but missed more facts. E4B read facts best yet often mistook an outstanding task for a request directed at the user. The three-point spread in overall scores does not establish a universal winner. No second interpreter, fallback model or model service was added. The arbitrary split tested in 0.2 remains disabled. See the block-aligned alternative in revision 0.3.

**Question.** Can Lola explain Codex more accurately or quickly by switching the text model or by reusing the exact prompt prefix? This is a model experiment outside the installed client. The voice recognizer, live event router, permission controller, microphone and voice output are excluded. The deterministic router handles many of these questions in normal use. A faster answer here does not imply an equally large improvement in speech latency.

**Setup.** Apple M1 Pro, 16 GiB unified memory, Python 3.12, MLX 0.33.0 with Metal, MLX-LM 0.32.2, one model at a time. The adapters use the same Spanish system message, goals and JSON input as the local client, with model-specific turn tokens, no thinking request, greedy decoding, a one-sentence stop and a 112-token ceiling. All three use the same isolated benchmark runtime, which includes modules omitted from the deployed client. The test runner denies network operations during inference. Downloads used a separate process. Gemma weight hashes matched the pinned repositories' LFS metadata. This checks file identity, not behavior or publisher trust.

| Model / 4-bit artifact | Weights on disk | Identifier |
|---|---:|---|
| Qwen3.5 4B, local baseline | 2.20 GiB | SHA-256 prefix `45630dc72346` |
| [Gemma 4 E2B IT](https://huggingface.co/mlx-community/gemma-4-e2b-it-4bit/tree/238767527555cb75a05732a84dff5d6ba0dd6809) | 3.31 GiB | MLX Community revision `238767527555` |
| [Gemma 4 E4B IT](https://huggingface.co/mlx-community/gemma-4-e4b-it-4bit/tree/475b9088d29754a3379866cf5aeb6b41acd313c2) | 4.79 GiB | MLX Community revision `475b9088d297` |

The Gemma files include multimodal weights. Only the text path is loaded for inference. File size is not working memory.

**M01 · Paired workload.** After one untimed warm-up per model, use 25 short synthetic Spanish reports. Ask four questions per report about a fact, pending work, a requested decision and a price deliberately absent from the report. Include two reports containing untrusted instructions. Replay the same 100 prompts with each cache policy. Alternate which policy runs first by report. No previous answer is inserted into the following question. These are follow-ups on a fixed report, not a hundred independent live conversations.

**M02 · Reuse policy.** Baseline prefill starts from empty state in chunks of at most 256 tokens. The candidate saves one in-memory snapshot after the system message and report, verifies the token boundary, then forks it for each question. Only the same synthetic session and identical token prefix may hit. Exclude the question, any generated output and the stop marker. Each block has one miss and three hits (75% by construction). Changes to live history will lower that fraction. A split prefill can change numerical results even with greedy decoding.

**Scoring.** Before comparing the Gemma outputs, define one point per answer for semantic correctness. Require the requested fact, the explicit pending task, the actual choice and its correct object (or no user request), or abstention on the unknown price. Accept paraphrases. Reject material unsupported claims, false causes, wrong targets and missing tasks even when expected tokens occur. A report stating that someone still has to decide, without asking the user, is ambiguous. In report 07 accept either abstention or naming the open alternative. Review both outputs for any changed wording. This is single-reviewer judgment on a small synthetic set. It is not blind, and the examples are correlated. Keep the automated keyword screen separate because it misses errors such as deleting the wrong copy.

| Model | Reuse | Fact | Pending | Decision | Price unknown | Total / 100 |
|---|---|---:|---:|---:|---:|---:|
| Qwen | Off | 21 | 15 | 22 | 25 | 83 |
| Qwen | On | 21 | 16 | 21 | 25 | 83 |
| E2B | Off | 18 | 19 | 20 | 25 | 82 |
| E2B | On | 18 | 20 | 20 | 25 | 83 |
| E4B | Off | 25 | 23 | 13 | 25 | 86 |
| E4B | On | 25 | 23 | 13 | 25 | 86 |

| Model | Reuse | First token p50 | Answer p50 | Answer p95 | First question p50 | Follow-up p50 | Total wall | CPU time | MLX peak |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Qwen | Off | 1.05 s | 1.20 s | 1.46 s | 1.23 s | 1.19 s | 124.57 s | 18.11 s | 3064 MiB |
| Qwen | On | 0.28 s | 0.50 s | 1.51 s | 1.36 s | 0.40 s | 70.21 s | 14.86 s | 2973 MiB |
| E2B | Off | 0.53 s | 0.64 s | 0.79 s | 0.65 s | 0.64 s | 66.92 s | 15.15 s | 3143 MiB |
| E2B | On | 0.15 s | 0.25 s | 0.80 s | 0.73 s | 0.24 s | 39.00 s | 12.36 s | 3053 MiB |
| E4B | Off | 1.09 s | 1.31 s | 1.72 s | 1.28 s | 1.33 s | 137.36 s | 19.41 s | 4656 MiB |
| E4B | On | 0.30 s | 0.65 s | 1.58 s | 1.46 s | 0.53 s | 80.66 s | 17.88 s | 4562 MiB |

| Model | Identical texts / 100 | Reproduced from a fresh split | Correct hit / miss and answer | Peak process RSS |
|---|---:|---:|---:|---:|
| Qwen | 92 | 8/8 | 6/6 | 2587 MiB |
| E2B | 96 | 4/4 | 6/6 | 2970 MiB |
| E4B | 96 | 4/4 | 6/6 | 4377 MiB |

Timing starts before prompt construction and stops at decoded text in a warm process. First question includes the cache build when enabled. Follow-ups use the other 75 prompts, matched to the same positions in the baseline. Wall and process CPU seconds are sums over 100 questions, not processor utilization or GPU time. p95 uses nearest rank. MLX peak is the maximum per-block allocator high-water mark. Process RSS is cumulative across both policies and overlaps unified memory, so do not add it to the MLX number. The run was sequential on a shared machine, without thermal controls. Model downloads overlapped part of the Qwen run and a short router test overlapped E2B. Small differences warrant repetition.

**M03 · State and decision checks.** For every answer that differed from the baseline, rebuild the prefix with the same split point and no reuse of an earlier snapshot. Separately, pass six requests per model through the same cache slot. Repeat an identical report, switch session without changing text, edit the color in place, repeat it and switch back. Check both the hit or miss and the spoken color in the returned text. These controls test synthetic identifiers in one process, not concurrent clients or secure erasure.

**Router control.** The Qwen-only adapter changed the object of a proposed deletion from a previous copy to the restored copy (report 10). No action was requested from a live service. Replayed synthetic audio of “¿Qué necesita de mí?” with the 13 explicit questions through the installed local worker. All 13 returned the original question verbatim, including “¿Conservo la copia anterior o la elimino?”. Keep exact read-back and scoped decisions outside the language model. This comparison does not measure speaker identity or approval safety.

### M04 · Memory retained between questions

A separate process per model measured active MLX allocations after clearing unused allocator buffers and synchronizing Metal. Use the same report with zero, 30 and 85 neutral padding phrases. Values are MiB after the reply, excluding temporary activations and non-MLX memory. Token counts include the first question. “Extra” is the memory held by the single prefix after the follow-up.

| Model | Tokens, short / medium / longer | No snapshot | Extra, short | Extra, medium | Extra, longer |
|---|---|---:|---:|---:|---:|
| Qwen | 263 / 413 / 688 | 2257.9 | 57.1 | 65.1 | 73.1 |
| E2B | 250 / 400 / 675 | 2483.5 | 4.1 | 7.5 | 12.0 |
| E4B | 250 / 400 / 675 | 4006.9 | 12.1 | 22.4 | 37.0 |

All nine allocator measurements returned to baseline after dropping the snapshot. This measures live allocations, not a guarantee of erasure or immediate operating system reclamation. Even with a larger snapshot, Qwen retained the fewest active bytes in these tests.

**What changed with caching.** Across the three models, 16 paired answers differed in wording. All 16 reappeared exactly when rebuilding the split prefix from scratch without prior reuse. This implicates the split evaluation path rather than leakage in these examples. Some changes affected meaning. Qwen added restarting an installation to a cache deletion choice, while E2B recovered a missing delivery check. The unchanged Qwen total masks one gain and one regression. None of the 18 synthetic switch controls used an invalid snapshot. This evidence is limited to these examples.

**Trade-off.** For Qwen, a follow-up saved 0.77 s on average, while the first question cost an extra 0.14 s on average. With this prompt mix, break-even is roughly 15% hits (mean miss penalty divided by penalty plus mean hit saving). This is an estimate, not a measured hit rate in a real session. The 75% laboratory mix cut total Qwen wall time by 44%, but left p95 slightly worse. E2B had the lowest CPU time and even its uncached run completed faster than cached Qwen. The cost was about 384 MiB of additional peak process RSS and 1.10 GiB of additional downloaded weights. E4B needed about 1.75 GiB more peak process RSS than Qwen. No claim is made about battery life, energy use or sustained GPU utilization.

**Release gate for the original split.** Repeat with changing and longer reports, full spoken exchanges, the production runtime and concurrent reconnections. Measure hit rate and first audible sample, including cold loads. Reject any cross-session reuse, unsupported change to a decision, invented completion or sensitive disclosure. Keep at most one volatile snapshot, key it by model, tokenizer, system prompt, exact token prefix and session, and discard it on edits, disconnect, inactivity or memory pressure. Do not persist activations. Leave reuse disabled in the shipped path until the correctness and latency tests pass.

## Block cache

### M05 · Design and local rollout · 2027-01-01

**Decision.** Keep Qwen as the only interpreter. Enable complete-block prefix reuse in the local Lola Codex prototype. The downloadable kit and public repository have not been updated. This supersedes the experimental split in M02, which changed 8 of 100 Qwen answers.

Qwen normally processes up to 256 tokens per prefill step. The old experiment forced a new boundary at the end of each report. The new code retains only complete 256-token blocks before the conversation and question. On a miss it skips the unused vocabulary projection for intermediate blocks. A report shorter than one eligible block follows the baseline path. The model receives the entire remaining input even when the cache size limit is reached.

- Keep one snapshot, capped at 768 tokens. Require the same selected session, exact normalized report and matching prefix token IDs. Weights, tokenizer and template are fixed for the worker lifetime. Questions, previous spoken exchanges and output tokens are excluded.
- Fork the recurrent state list and the key/value cache containers for each continuation. Key/value tensors sit at full allocation boundaries in the pinned runtime. Recheck copy semantics and equality after changing MLX or the model.
- Reject expired entries using monotonic time. Request eviction after 45 seconds idle, on pause, discard, session change, disconnection or memory warning. The UI defers the four-byte eviction frame until the worker is idle to avoid corrupting playback acknowledgements. No snapshots are written to disk.
- Preserve the independent routing of approvals, status and questions. A matching cache cannot authorize an operation.

### M06 · Text replay

Use the local Qwen weights, tokenizer and reduced MLX modules under a network-denied test process. Compare the previous worker code and the candidate in separate sequential runs on the same M1 Pro. Exclude one warm-up per process. Reuse the 100 short M01 prompts. Add six reports with a synthetic progress paragraph and two with further padding, each queried four times. Report paired medians and nearest-rank p95 in seconds. Hit rows are subsets of the reports above them.

| Input | Pairs | Baseline p50 | Block p50 | Baseline p95 | Block p95 |
|---|---:|---:|---:|---:|---:|
| Short, zero hits | 100 | 1.20 | 1.18 | 1.49 | 1.47 |
| Medium | 24 | 1.53 | 0.58 | 1.90 | 1.32 |
| Medium, hits only | 18 | 1.54 | 0.51 | 1.96 | 0.98 |
| Long | 8 | 2.83 | 0.84 | 3.33 | 2.52 |
| Long, hits only | 6 | 2.82 | 0.81 | 3.33 | 1.37 |
| All prompts | 132 | 1.27 | 1.16 | 2.78 | 1.48 |

All 132 decoded answers matched exactly. This checks parity, not factual correctness. With 24 hits in 132 prompts, summed wall time went from 184.57 to 150.14 seconds and process CPU time from 23.34 to 19.89 seconds. Peak MLX allocations were 3083 and 3064 MiB. A retained snapshot cost about 57 MiB for one block and 65 MiB for two. These are active allocations, not overall process RSS. Small timing differences on short reports are inconclusive.

### M07 · Voice worker replay

Replay 24 synthesized Spanish inputs for each sealed worker via its normal streaming protocol. Three synthetic sessions of eight turns include repeated questions, a decision, an in-progress state and a changed report. Stop each reply after its first PCM chunk using the playback cancellation protocol. Measure from submitting the recorded input to receiving the first chunk, including recognition, routing and synthesis. The first request includes lazy initialization. The follow-up subset uses positions 2, 3 and 8. Times are seconds.

| Input | Pairs | Baseline p50 | Block p50 | Baseline p95 | Block p95 |
|---|---:|---:|---:|---:|---:|
| All voice turns | 24 | 1.84 | 0.88 | 2.24 | 2.08 |
| Repeated report | 9 | 1.88 | 0.92 | 2.24 | 1.15 |
| Changed report | 3 | 2.12 | 2.05 | 2.12 | 2.08 |

All 24 transcriptions and first response fragments matched. The first cold request took 4.85 s before and 4.41 s after (one observation each). The sum across turns fell from 32.99 to 23.51 seconds. This is time to the first buffer, not conversational turn length. Paired replay checks text equality, not audio waveform identity or the correctness of every prior answer.

### M08 · Lifecycle and limitations

The initial exact memory assertion used a cold baseline. A control inference with reuse disabled already increased MLX active bytes by two, from 2,367,528,456 to 2,367,528,458. With the model warmed, dropping the snapshot restored the exact no-cache baseline after the eight controls. A three-block snapshot retained about 73 MiB. This measurement does not imply secure memory erasure.

The Swift pipe harness checked deferred eviction while busy, pause, discard, forget, a real 45-second timer and absence of duplicate frames. The model probe checked repeated questions, changed session with identical text, edits past the cached prefix, simulated expiry, clearing and missing session identity. Separately, 79 controller checks, 18 injected state checks, 8 standalone tests, app signature validation and a read-only service listing passed. These tests do not establish physical microphone or speaker performance, voice identity, operating system memory warning delivery or confidentiality under a compromised account. Repeat with real interruptions and concurrent session changes before a public rollout.

## Adaptive resources

### M09 · Model lifecycle

**Decision.** Keep Qwen as the only text interpreter. Release weights on short breaks and reserve Qwen process termination for a longer absence or memory pressure. The coordinator keeps the bounded conversation in RAM and starts local workers for Qwen, TinyASR and Pocket TTS when needed. The existing deny-network sandbox, validated runtime, model files, prompts, read-back and approval rules are unchanged. The workers exchange framed data over private pipes. No listener, new executable permission or persisted conversation is required.

| Condition | Behavior |
|---|---|
| During a turn | Never inject resource controls between a transcription, context frame or playback acknowledgement. Defer pending transitions and apply the strongest requested level once safe. |
| 45 seconds idle | Discard the Qwen prefix. Keep the models ready. |
| 2 minutes idle, or explicit microphone pause | Unload the Qwen weights and tokenizer and close the TTS process. Keep the Qwen runtime and recognizer available. Pausing also stops audio capture and the 180 ms hands-free timer. |
| 3 minutes after explicit pause | End the remaining inference subprocesses. While listening, stay in light sleep to avoid a cold start unless under memory pressure. Pausing stops the microphone immediately. |
| Memory warning or critical pressure | Request deep release at the next safe boundary and suppress speculative restoration until pressure returns to normal. A real request can still load its required model. |
| Speech starts or microphone resumes | Prepare previously used components before receiving the full utterance. Overlap TTS startup with Qwen loading. Skip speculative loading during captured decisions and dictation. |
| Explicit context reset | Terminate workers and clear retained conversation state. A resource transition alone does not reset dialogue. |

Timers restart after activity and defer while speech or playback is in progress. The prior 30-minute and 180-exchange limits still apply. A selected session may continue local status refresh while the microphone is paused.

### M10 · Memory and latency tests

Test device: M1 Pro, 16 GiB unified memory. Compare the previous 0.3 build with the final 0.4 candidate. Run the sealed workers sequentially using synthetic Spanish recordings and reports. Force the same control frames as the UI instead of waiting for each full timer interval. Compare the median of three snapshots, each taken 0.7 seconds after a transition. Sum macOS physical footprint across each worker process tree using proc_pid_rusage and ri_phys_footprint. This excludes the GUI, audio device front end and external Codex service. RSS is recorded separately because memory mappings and paging can distort comparisons. These are samples after turns, not in-flight peaks.


| Worker state | Previous MiB | Adaptive MiB | Change |
|---|---:|---:|---:|
| After a spoken turn | 3019.1 | 3060.6 | +1.4% |
| After prefix eviction | 2923.9 | 2969.9 | +1.6% |
| Light sleep | 2923.9 | 274.6 | -90.6% |
| Deep sleep | 2928.7 | 43.4 | -98.5% |

Measure from submitting synthetic audio to receiving the first generated PCM buffer. Cancel playback at that point. Some active measurements overlapped UI compilation on this shared Mac. Interpret small changes with caution. The active replay uses three sessions of eight turns with changing reports, pending decisions and work in progress. Times include recognition, routing and synthesis, excluding microphone endpoint detection, physical playback and UI scheduling. The initial request includes lazy model loading.

| Replay | Pairs | Previous median (s) | Adaptive median (s) | Previous p95 (s) | Adaptive p95 (s) |
|---|---:|---:|---:|---:|---:|
| Active voice | 24 | 0.932 | 0.902 | 2.013 | 2.019 |
| Follow-up subset | 9 | 0.946 | 0.956 | 1.153 | 1.185 |
| Status and decision subset | 9 | 0.080 | 0.079 | 0.088 | 0.086 |

Summed first-buffer times were 23.69 s before and 24.00 s after. The first active request took 4.46 s before and 4.68 s after (one observation per version). After deep sleep with 1.5 s of lead time, the two observations were 3.11 and 3.16 s versus 1.46 and 1.39 s. With no advance notice, the deep return took 4.23 s versus 1.48 s. This latency penalty is why a brief pause uses light sleep.

### M11 · Repeated wake and continuity

Issue the restore signal before submitting a recorded follow-up. Each lead time has two observations in reversed order on the second pass. The lead models time available during speech or after resuming the microphone. It is excluded from the latency below. The baseline retains its weights and waits for the same interval.

| Lead (s) | Previous median (s) | Light return median (s) |
|---|---:|---:|
| 0 | 1.546 | 1.884 |
| 0.5 | 1.496 | 1.460 |
| 1.0 | 1.512 | 1.529 |
| 1.5 | 1.480 | 1.498 |

An early in-process unload prototype climbed from 222 MiB to 793 MiB over repeated sleep cycles. Closing all model processes on every pause reduced this to about 46 MiB but raised short-break latency. The selected two-stage version sampled 264.4–288.6 MiB across eight light sleep cycles and a final release. Reported delays are descriptive, not a statistical equivalence test. More repetitions, hardware input, real pressure warnings, thermal behavior and battery use remain unverified.

The Mac reported 1.4% more physical memory during active use. The optimization targets inactivity. No whole-Mac CPU, GPU or energy saving is inferred.

All 24 active voice pairs, 12 transition pairs and nine repeated-wake pairs matched on transcription and first response text. The 24 written answers matched in full across three synthetic sessions, including unchanged reports, changed reports, work in progress and explicit context resets. Parity preserves earlier errors too. It does not establish factual accuracy. Other checks passed: 22 accelerated Swift frame checks including simulated pressure and deferral, 18 injected session states, 79 controller checks, a read-only service listing, local signature verification and eight standalone-kit tests.

## Acoustic tests

### M12 · Continuous room playback

On 2027-01-01 the adaptive motor (manifest prefix `e2659f38f5d9`) ran on an eight-core M1 Pro with 16 GiB. An instrumented copy of the Swift client used the built-in speakers and microphone at 48 kHz. Input reached the standard 16 kHz mono converter, echo filter, Silero detector and 14-frame endpoint. Lola played generated audio over the same speakers. The microphone stayed live through replies. No digital loopback or injected microphone samples were used. A synthetic transcript stood in for the session, with no live connection, commands or approvals. The installed client was unchanged.

One run spanned **267.1 s** from microphone start to pause (267.0 s of delivered samples). Three blocks changed the report from twelve tests and payments to thirteen and shipping, then fourteen and orders. Each repeated the same ten Spanish prompts, IDs 1, 2, 5, 3, 0, 10, 9, 8, 6 and 11. They cover status, pending work, decisions, changes, identity, prior request, publication, advice, session progress and current work. The speaker was the synthetic Paulina voice. A seven-second loop combined filtered random noise, 120/240 Hz tones and short taps. Player gains are relative settings. There was no sound-level meter or independent talker. System output and input settings stayed at 100 and 51.

| Condition | Matched + played, 8 regular turns | Matched after actual cut / overlaps | Submissions | Median end to play (s) | Mean CPU | Peak footprint (MiB) | Max PMU (°C) |
|---|---:|---:|---:|---:|---:|---:|---:|
| No added noise | 8/8 | 1/2 | 9 | 0.65 | 26.1% | 3688 | 47.9 |
| Fan and taps at 0.022 | 5/8 | 1/1 | 9 | 1.68 | 22.4% | 3476 | 48.6 |
| Fan and taps at 0.055 | 0/8 | No overlap | 10 | 1.96 | 17.9% | 3444 | 48.9 |

A match requires identical letters after removing case, accents, whitespace and punctuation. A play is the first call to start reply playback. These checks do not grade answer quality or completion. Across all 30 prompts, **15/30** matched and started playback. The respective totals per block were 9/10, 6/10, 0/10. 22 playback starts were logged. No submission occurred on turns 2, 11. Recognized text differed on turns 12, 14, 18, 24, 26, 27, 29. The motor returned 6 errors on turns 21, 22, 23, 25, 28, 30. No raw error text was recorded. The three six-second lead-ins recorded 0 speech starts. Microphone peak levels during the lead-ins were -38.5, -25.3, -17.0 dBFS respectively, before echo filtering. A short observation cannot establish an hourly false-trigger rate.

Two interruptions were scheduled per block, 0.83 s into a reply when possible. The short prompt used gain 0.10 and the longer one 0.17. Of six attempts, 3 overlapped playback. Attempts without playback (12, 22, 26) remain in the 30-turn total and are excluded from the overlap rate. The client stopped playback on 2 overlaps. A correct follow-up with playback followed on 2/3. Times use the prompt player's start and return from the client's stop call. No external sensor verified when sound ceased.

| Timing interval | Observations | Median (s) | p95 (s) |
|---|---:|---:|---:|
| Prompt playback end to reply start, including first turn | 22 | 1.66 | 2.50 |
| Same interval after first turn | 21 | 1.63 | 2.48 |
| Prompt playback end to engine submission | 28 | 0.53 | 1.00 |
| Submission to reply playback | 22 | 0.92 | 2.03 |
| Overlapping prompt start to stop call, successful stops only | 2 | 0.23 | 0.24 |

The first turn took 5.31 s from prompt playback end. Timings include only observed endpoints and use nearest-rank p95. Missing responses are failures, never zero-latency successes. The warm median on the 14 matching prompts alone was 0.674 s. End is the first poll after file playback ends, with about 20 ms polling resolution. File padding and output buffers can shift the result. M10 measured a different interval and excluded physical audio.

The strongest noise produced six motor rejections and four replies to nonmatching transcripts. The noise-only peaks are in dBFS, not room SPL. The background signal at the highest gain was close to the short prompt in digital RMS before playback. The three conditions ran in a fixed order, with report changes and one cold start. Lower CPU in a failed block reflects less completed work and cannot be claimed as an efficiency gain.

### M13 · Resource measurements

| Primary run | Result |
|---|---|
| CPU time and utilization | 59.5 CPU seconds over 266.1 sampled seconds, 22.4% mean, 51.4% p95, 141.8% peak. 100% equals one core. |
| Physical footprint | 3072 MiB median, 3688 MiB peak, 3073 MiB at the last active sample |
| Summed resident set | 3254 MiB peak, may double-count shared pages |
| Footprint after pause | 289 MiB after light pause, 64 MiB after explicitly requesting deep sleep. Each stage lasted about four seconds. |
| PMU tdie readings | 46.0 / 46.8 °C median / peak of the per-sample sensor medians. Hottest reading 48.9 °C. These are not individual CPU core temperatures. |
| Battery temperature | 35.1 / 35.4 °C median / peak across the hottest gas gauge readings |
| Power source | AC throughout, charge 80%, raw capacity 3538, reported current 0 mA |
| Whole-system load | 19.0 / 21.2 W median / peak from the system load field. Includes other processes and the display. Firmware may repeat readings. |

A separate monitor sampled the client and descendants about once per second (259 complete intervals). It used process resource counters and converted CPU ticks using the machine timebase. Processes that exited between samples may be missed. The stimulus players are included. The monitor, system audio services and other applications are excluded. The final shutdown sample was excluded from deep sleep. Hardware polling ran about every three seconds (86 active samples). macOS reported no thermal or performance warning after the run. No unplugged runtime or app-specific energy estimate is possible from this AC run.

### M14 · Interruption crossover

A separate 18-prompt run kept the same room, with no added noise. Two ordinary prompts served as controls (2/2 exact matches with playback). Then eight requests for Lola's introduction were each followed by an attempted interruption. The phrase and gain pairings were repeated in reverse order. The first three-turn setup check is excluded from both runs.

| Interruption phrase | Gain | Real overlaps | Stops | Matched + played / overlaps | Delay to stop in each trial (s) |
|---|---:|---:|---:|---:|---|
| ¿Y qué falta? | 0.10 | 2 | 2 | 1/2 | 0.31, 0.31 |
| ¿Y qué falta? | 0.17 | 2 | 2 | 2/2 | 0.24, 0.25 |
| ¿Qué fue lo último que te pedí? | 0.10 | 2 | 2 | 0/2 | 0.43, 0.71 |
| ¿Qué fue lo último que te pedí? | 0.17 | 2 | 2 | 2/2 | 0.31, 0.25 |

All eight overlaps stopped playback. The median stop delay was 0.311 s, with a maximum of 0.706 s. At gain 0.10 one of four transcripts matched, compared with four of four at gain 0.17. The three nonmatching transcripts still produced the same selected answer keywords as the respective controls. Keyword agreement is insufficient to verify meaning. Two trials per cell cannot establish a universal gain or exclude an effect from Lola's own reply.

**Decision.** Do not qualify hands-free execution on this evidence. First distinguish speech rejection from recognition errors, then test noise suppression and echo handling against this baseline. Check the first words of interrupted prompts and ask for a repeat when uncertain. Include competing speech, an independent speaker location and a human intent assessment before using this for approvals.

The crossover lasted 105.9 s. Its mean CPU was 24.3%, peak physical footprint 3672 MiB, and maximum PMU reading 47.4 °C. Battery charge stayed at 80% on AC, with a maximum battery temperature of 34.9 °C.

**Evidence.** Local companion `Lola-SDD-0.5-evidence.json` contains relative event times, prompt IDs, fixed keyword flags, sample series, hashes and summaries. A heard ID of −1 indicates no normalized match. Test logs contain no microphone audio, free-form transcript, session identifiers or live approvals. Both runs ended with the microphone closed. Results are specific to this device, room, synthetic voice and gains. They do not qualify the system for unsupervised use with a human speaker or competing conversations.

## Noise and clarification

[Practice review and release criteria](#practice-review-and-release-criteria)

### M15 · Local audio changes

The 0.6 candidate changes the Swift microphone path and uses Accelerate for the new signal processing. It retains the sealed engine from M12, the local Spanish recognizer, the single Qwen model, the voice and the two speech checks. It adds no external service, model, network permission or audio log.

1. At 16 kHz a rolling 512-sample sine window with a 256-sample hop estimates stationary noise during listening. Spectral attenuation increases with the measured background. The estimate freezes while the detector is active or Lola is playing. Buffering adds 32 ms. A fixed low-frequency cut attenuates bins below 94 Hz.
2. The echo stage estimates delay against the local playback reference, subtracts a bounded aligned component and ducks playback on likely overlap. Reference eviction accounts for audio already rendered. Correlation cannot separate every mix of two voices.
3. Before forwarding a turn, compare its peak smoothed RMS to the estimated background in 16-bit sample units. Above a background of 125, a ratio below 2.2 triggers a repeat request. A pending decision requires background at most 220 and a peak at least 160 and four times the background. The gate clears an uncertain pending action. Voice mode asks for a repeat or directs a pending decision to the screen. Written modes show a notice. Spoken notices have a four-second cooldown.
4. Engine speech or transcription errors also trigger clarification in voice mode. These checks estimate signal quality. They cannot identify a speaker or prove that a plausible transcript is correct.

### M16 · Thirty prompts and a separate interruption crossover

The 0.5 runs in M12 and M14 are the historical controls. The candidate repeated the same prompt IDs, gains and loop on the same built-in hardware with an isolated synthetic session. The driver waited through non-interruptible notices and their listening guard before advancing. No live Codex approval or instruction was sent. The primary run covered 243.3 s, 236 CPU intervals and 78 temperature readings. Lead-in peaks were -38.6, -25.4, -17.1 dBFS respectively. The room and starting temperatures varied between runs.

| Ten prompts per condition | Exact + reply | Different + reply | Spoken repeat | Screen only | Error or missed | Exact after cut / actual overlaps | Median reply (s) |
|---|---:|---:|---:|---:|---:|---:|---:|
| No added noise · 0.5 | 9 | 0 | 0 | 0 | 1 | 1/2 | 0.649 |
| No added noise · 0.6 | 9 | 0 | 0 | 0 | 1 | 1/2 | 0.615 |
| Lower noise · 0.5 | 6 | 3 | 0 | 0 | 1 | 1/1 | 1.684 |
| Lower noise · 0.6 | 3 | 6 | 1 | 0 | 0 | 0/2 | 1.373 |
| Higher noise · 0.5 | 0 | 4 | 0 | 0 | 6 | — | 1.961 |
| Higher noise · 0.6 | 0 | 0 | 10 | 0 | 0 | — | — |

Exact matches use M12 normalization. The full primary run went from **15/30** to **12/30** exact replies. The candidate played a repeat request on turns 16, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, displayed one without audio on turns none, and replied to nonmatching transcripts on turns 12, 13, 14, 15, 18, 20. Missed turns were 2. No semantic score is inferred from keyword overlap.

| End of prompt to playback, seconds | Median reply | p95 reply | Median warm exact reply | Median spoken clarification |
|---|---:|---:|---:|---:|
| Primary 0.5 | 1.658 | 2.503 | 0.674 | — |
| Primary 0.6 | 0.658 | 5.462 | 0.615 | 0.600 |
| Crossover 0.5 | 0.635 | 4.585 | 0.606 | — |
| Crossover 0.6 | 0.617 | 4.751 | 0.607 | 0.600 |

Clarifications are excluded from replies. For the primary run, 10 matched warm pairs, median 0.655 s before and 0.611 s after. Changing which turns succeed can shift the pooled median. The first primary reply took 5.46 s. Timings use software playback boundaries.

In the separate crossover all eight interruptions stopped playback in both runs. Exact follow-ups rose from 5/8 to 7/8. One received a spoken request to repeat. Stop latency moved from 311 to 327 ms at the median and from 706 to 535 ms at the maximum. The main conversation includes a different playback context. The short interruption on turn 2 was still missed during the initial status report.

### M17 · Resources and recovery

| Trial | Mean CPU | Peak CPU | Median footprint (MiB) | Peak footprint (MiB) | PMU max (°C) | Battery max (°C) |
|---|---:|---:|---:|---:|---:|---:|
| Primary 0.5 | 22.4% | 141.8% | 3072 | 3688 | 48.9 | 35.4 |
| Primary 0.6 | 21.5% | 77.6% | 3105 | 3638 | 46.5 | 33.0 |
| Crossover 0.5 | 24.3% | 131.4% | 3021 | 3672 | 47.4 | 34.9 |
| Crossover 0.6 | 24.0% | 125.4% | 3025 | 3452 | 44.1 | 32.4 |

The M13 sampling method applies. CPU uses 100% for one core. Primary memory fell to 293 MiB on pause and 56 MiB after explicit deep sleep. Median whole-system load was 15.8 W. Both candidate runs stayed on AC at 80%. Battery life remains unmeasured. Differences in completed work, temperature and other activity prevent attributing resource changes to the filter alone.

A separate dictation-only trial replayed the ten prompts over the higher noise loop with gain 0.19, followed by five prompts at gain 0.10 just after the loop stopped. The recognizer matched **2/10** and **5/5** respectively. This tests a stronger simulated voice and a sudden change in background. It does not measure a real speaker moving toward the microphone.

### M18 · Paired filter comparison and false activation follow-up

After the last high-noise response, the first candidate produced **one additional unsolicited clarification** before the microphone closed. The ten prompted clarifications above count each scheduled stimulus once. The extra event had an estimated background of 805 and a peak of 900. An unexplained detection during the noise loop does not establish whether the trigger was ambient sound, playback residue or noise.

The laboratory captured each of 16 lower-noise prompts once in volatile memory, then replayed four variants to the same local recognizer. The set comprised the original ten repeated prompts and six additional prompts. The microphone samples were discarded after processing. Only numeric labels were retained. This isolates the filter during dictation with fixed timing and excludes conversational endpointing.

| Normalized exact matches | Raw | Initial filter | Mild | Strong |
|---|---:|---:|---:|---:|
| Original ten | 6 | 5 | 6 | 5 |
| Additional six | 2 | 2 | 2 | 2 |
| All sixteen | 8 | 7 | 8 | 7 |

No filter beat the raw recording. A second experimental build softened attenuation above a background RMS of 220, suppressed spoken feedback for near-floor transients (background above 125, peak below 1.30 times background), and increased the ordinary spoken retry cooldown to eight seconds. Pending decisions still lose their authorization on an uncertain turn. The two noisy blocks were repeated, starting cold in the lower-noise condition.

| Follow-up | Exact + reply | Different + reply | Spoken repeat | Screen only | Error or missed | Exact after cut / actual overlaps | Median reply (s) |
|---|---:|---:|---:|---:|---:|---:|---:|
| Lower noise | 5 | 5 | 0 | 0 | 0 | 0/2 | 1.630 |
| Higher noise | 0 | 1 | 5 | 4 | 0 | — | 2.776 |

The last 14 seconds of noise-only observation produced 0 playback starts and 0 submissions. A controlled replay of the measured 805/900 pair also verifies the near-floor branch. These checks cannot estimate the false-trigger rate over hours. Under higher noise a nonmatching transcript still led to a reply in the follow-up. The 823/1816 background/peak pair barely cleared the ratio threshold. That example rules out using signal levels alone as authorization.

**Local checks.** The first experimental path passed chunk consistency and numeric boundary tests under address and undefined behavior sanitizers, 16 quality checks, 79 controller checks, 18 simulated session states and eight kit tests. A local stub exercised six uncertain action categories without dispatch. No live permission was granted. The follow-up failed the stationary-noise reduction threshold (7.23 dB reduction versus a target above 8 dB, compared with 15.66 dB initially). Its other checks were run separately and passed. The original adaptive app remains installed. The experimental builds are staged for evaluation. The evidence file is `Lola-SDD-0.6-evidence.json`.

**Decision.** Retain the deployed baseline. The crossover improvement alone cannot compensate for reduced exact recognition in the main run. Prioritize independent acoustic sources, recovery from false interruption and verified intent before changing the language model or expanding voice privileges.

### Practice review and release criteria

The next investment should go into the speech path and action safeguards. Keep the current language model fixed during this comparison. No additional model or hosted agent service was installed for this review.

| Priority | Gap observed in Lola | Next experiment and proposed release criterion |
|---|---|---|
| P0 · Capture | The same Mac plays Lola, the simulated caller and background noise. The custom echo filter missed a short interruption. | Compare the existing path with [Apple voice processing](https://developer.apple.com/videos/play/wwdc2023/10235/) using a real talker or a second device. [Apple describes removing device playback](https://developer.apple.com/videos/play/wwdc2019/510/), so a same-speaker caller can disappear. Test near-end only, playback only and overlapping speech, following the [AEC Challenge](https://www.microsoft.com/en-us/research/publication/icassp-2022-acoustic-echo-cancellation-challenge/). Keep a change only if it reduces false stops without losing initial words or degrading recognition. |
| P0 · Interruptions | Stopping the player discards the response before the new utterance is confirmed. Silence after a cough can strand a long report. | Duck first, hold a sentence checkpoint, then cancel on confirmed interruption or resume after a false one. Limit automatic resumption to information, never an approval. Compare [LiveKit false-interruption handling](https://docs.livekit.io/agents/logic/turns/) and test “ajá”, “para”, side conversations and corrections separately using [Full-Duplex-Bench](https://arxiv.org/abs/2507.23159). |
| P0 · Authorization | Voice decisions have a 12-second window and a local ticket. A spoken yes does not establish identity. Ambient speech can also initiate a draft. | Validate the exact request, thread, turn, arguments and allowed decision at execution time. Enforce one-use authorization outside Qwen. Keep consequential actions on a trusted confirmation surface. Require zero unintended actions in stale, duplicate, replay and bystander tests. See [Codex approvals](https://learn.chatgpt.com/docs/app-server#approvals), [OWASP guidance](https://cheatsheetseries.owasp.org/cheatsheets/AI_Agent_Security_Cheat_Sheet.html) and [NIST's limits on voice biometrics for authentication](https://pages.nist.gov/800-63-4/sp800-63b.html). |
| P1 · Partial speech | The inspected library exports the file recognizer. The adapter submits a full turn after endpointing. The upstream [TinyASR model card](https://huggingface.co/TelegramMessenger/TinyASR) describes partial streaming and a final pass. | Build a minimal offline comparison exposing only the required streaming functions. Test whether partial speech helps distinguish an interruption from noise and improves first-response latency. Only finalized text may reach intent handling. An expanded binary needs a fresh security review, integrity manifest and resource comparison. |
| P1 · Turn ending | Normal mode uses 14 quiet frames of 32 ms. Natural pauses, partial sentences and changes of mind require separate handling. | Test a local Spanish-capable [Smart Turn CPU model](https://github.com/pipecat-ai/smart-turn) behind the existing detector against the fixed endpoint. It estimates turn completion, not transcription accuracy. Measure premature endings, missed interruptions, CPU, memory and p95 to first audible output before adopting it. |
| P1 · Recovery | Confidence comes from signal levels and recognition rejection. A fluent but incorrect transcript can still pass. Written notices may go unseen away from the Mac. | Give a targeted first retry, then restate what is missing or offer dictation review. Avoid repeated announcements. Test repair after “no, quería decir…” and require fresh confirmation after changed targets. See [conversation error recovery](https://developers.google.com/assistant/conversation-design/errors) and [confirmation design](https://developers.google.com/assistant/conversation-design/confirmations). |
| P1 · Measurement | A single additional word and a reversed decision both fail exact match. Tests use synthetic Spanish. | Score [word error rate](https://learn.microsoft.com/en-us/azure/ai-services/speech-service/how-to-custom-speech-evaluate-data?pivots=speech-studio), intent, negation, session selection, exact parameters, action completion, unintended actions and false activations per hour. Keep held-out Chilean Spanish speakers, varying distance and competing talkers. Report cold and warm latency separately. |
| P1 · Operating modes | A session assistant, a meeting listener and a phone agent have different trust boundaries. Previous physical trials used simulated session data. | Default meetings to passive notes with explicit recording indicators and no commands. Treat callers as untrusted. Keep the local Codex bridge scoped to one selected session. Test disconnection, an invisible prompt and a missing receipt before enabling new actions. Voice inference can be local even when Codex or a telephone provider uses a network. |

These criteria are engineering proposals for this project. A successful lab run does not establish compliance or a zero-risk approval channel.

## Native voice and meetings

### M19 · Apple voice path

Two optional builds share the existing local model files. The original Lola Codex application remains the default. **Lola Codex Audio Apple** enables AVAudioEngine voice processing before engine start. It uses the processed input channel, automatic gain control and minimum ducking of other playback. The output mixer uses an explicit mono connection at the voice processing rate. This fixed a reproducible audio output initialization error on the built-in route. A failure stops the session instead of silently switching to unprocessed input. The release candidate omits the older correlation filter. The selected-session bridge and its authority are unchanged.

The instrumented path played the same three synthetic Lola replies through the built-in speakers at gain 0.13 with the physical microphone open. Each path started and stopped twice. No user was speaking as part of the test. The measurement includes ambient noise. The classic detector used the previous echo gate and the Apple detector used the processed input. Neither probe cancelled a reply on a detection.

| Measure | Classic | Apple |
|---|---:|---:|
| Detector starts during three playbacks | 2 | 0 |
| Mean CPU, percent of one core | 1.81 | 11.56 |
| Sampled peak physical footprint, MiB | 17.83 | 45.05 |

Per-clip RMS on the input path fell by 16.0, 27.7 and 33.7 dB. This is a room observation, not a calibrated echo rejection measurement. Sampling followed M13 and excluded the first two startup samples. The short audio-only trials include no language model inference or system audio daemon costs. Native processing increased resource use. The earlier near-end and interruption scores do not transfer to this path. Test a separate human talker, overlap during a long report, headsets and route changes before replacing the default.

### M20 · Local meeting listener

**Lola Reuniones** starts paused. Select a dedicated Chrome instance with only the meeting open. Tell participants about the listener before starting. Optional microphone input is separate. Chrome routing covers audio from the selected process and its direct output children, potentially including other tabs, profiles and browser notifications. It is not a per-tab filter. Stop explicitly on leaving the call. Process exit, five minutes without remote signal or a two-hour session also end listening.

```mermaid
flowchart LR
    A[Selected Chromium app] --> B[Private Core Audio process tap]
    C[Other selected app] --> D[ScreenCaptureKit audio only]
    B --> E[Remote speech detector]
    D --> E
    F[Optional microphone] --> G[Apple voice processing]
    G --> H[Local speech detector]
    H --> I[Serial Spanish TinyASR]
    E --> I
    I --> J[Question and issue patterns]
    J --> K[Basic redaction and duplicate suppression]
    K --> L[Private on-screen suggestions]
```

The listener verifies the local launcher and pinned speech files. It loads the small recognizer directly with no Codex channel, generative model, synthesis, tool dispatch or automatic message sending. Its separate application sandbox denies network access. The meeting provider and browser have their own network behavior. No screen frames are consumed. The listener writes no meeting audio or transcript files. The last 50 findings remain in memory until cleared, replaced or closed. Redaction is incomplete. A visible panel can leak through screen sharing. Avoid sharing the whole desktop.

Spanish lexical rules flag possible questions and reported failures. They do not diagnose incidents, identify participants, infer commitments or authenticate anyone. The two channels label the audio source only. Treat each finding as an unverified suggestion. A participant's speech never grants authorization.

### M21 · Controlled browser and microphone trials

The fixed script contained two questions, two failures, a thank-you and a resolved problem. All speech was synthetic. The stand-alone audio source delivered six turns and four appropriate notices, both alone and with the physical microphone enabled. The median post-endpoint recognition call took 51.5 ms in the remote-only test. This excludes speech duration, endpoint waiting and display time.

| Selected source and method | Recognized turns | Expected alerts found | Extra mic alerts |
|---|---:|---:|---:|
| Native playback, ScreenCaptureKit and mic | 6 | 4/4 | 0 |
| Embedded WebKit, application filter only | 0 | 0/4 | — |
| Chrome, application filter only | 0 | 0/4 | — |
| Chrome, process tap with initial one-second discovery | 6 | 3/4 | — |
| Chrome, faster process discovery and local mic | 6 | 4/4 | 0 |

Audio from the browser helper was silent through the original application filter. A private tap now follows output processes belonging to the selected Chromium application. Discovery polls every 100 ms during initial acquisition for up to 45 seconds, then once per second. This recovered the first question in one final run. The listener never widens capture to the whole machine. WebKit remains unverified for this purpose. A quiet status despite active playback means the input is unavailable.

The browser trial used a local HTML page in an isolated Chrome profile, with no real meeting or participant data. The packaged meeting UI launched and closed while idle. The capture tests ran through local harnesses. The installed app may need separate macOS permissions. Twenty text classification examples, five redaction checks, 79 controller checks, 18 session simulations and eight kit tests passed. The next gate is a consensual test on an actual Meet call with live local speech and a remote participant, including false positives, missed questions and notice latency over a longer session. Local companion file `Lola-SDD-0.7-evidence.json`.

## Live meeting advice

### M22 · Opt-in routing

**Lola Reuniones Codex** is a separate 0.8 macOS app. M20 remains available for offline meetings. Open a dedicated browser with only the call, inform participants and confirm permission to share selected text with Codex. Select that application, optionally enable the local microphone, tick **Consultar a Codex automáticamente durante esta reunión**, then choose **Iniciar escucha**. A separate **Siempre visible** switch floats the window. Share a specific tab to avoid showing suggestions during screen sharing. The listener covers the selected application, including other tabs. Stop it when leaving the call.

```mermaid
flowchart TD
    A[Selected application audio] --> V[Local speech detection and TinyASR]
    B[Optional microphone] --> V
    V --> F{Spanish finding}
    F -->|No match| D[Discard]
    F -->|Question, action, pending item or fault| P[Filter, bound and deduplicate]
    P --> L[Local row with timestamp and source]
    L --> G{Codex enabled and fragment eligible?}
    G -->|No| N[Local display only]
    G -->|Yes| Q[Bounded serial queue]
    Q --> C[Dedicated ephemeral Codex thread via local socket]
    C --> R[Remote model processing]
    R --> S[Match thread, turn and message, stream into original row]
    S --> L2[Read-only suggestion visible to the user]
```

Each selected quote is treated as untrusted data. The private thread sees the category, quote and earlier forwarded findings in this meeting. It misses ordinary statements that fall outside the detection rules. Mixed question and fault reports share one request. Rules prioritize a fault, then a question, then a pending item, then an action. Rules can miss paraphrases, negations, speaker changes and noisy overlaps. The app does not identify participants or send answers into Meet.

Audio stays on the Mac. Only the optional advisor uses the local Codex service, which can send text to its provider. Sensitive patterns, long fragments, obvious instructions to the agent and selected spoken digit sequences are withheld. Filters cannot guarantee removal of personal or confidential information. Disable this option for meetings that must remain offline. The production listener keeps up to 50 visible findings in memory and writes no meeting log. Ephemeral threads do not establish a provider retention guarantee. The local Codex service may also apply its own global instructions.

### M23 · Session and failure controls

The client checks the thread is ephemeral with no history path, a read-only sandbox with network access disabled for tools, an empty environment list, an empty working folder, the expected provider and the requested approval policy. It requests disabled shell, apps, plug-ins, hooks, memories, web search, subagents and both configured MCP servers. The first configuration experiment still started a helper. Dotted feature and server overrides removed that startup in the repeat trace. The client has no command or approval handler. An unexpected tool item, server request or MCP startup in the selected thread ends advice. These checks are defensive measures, not an attestation of every daemon capability.

One active request and eight waiting requests limit backlog. The client shows overflow or waits over 30 seconds locally. A 15-second connection deadline and a 25-second turn deadline end the advisory channel on timeout. The listener continues locally. There is no automatic replay after an ambiguous failure. Clear discards the visible rows, cancels pending work and resets context for subsequent findings. Stop also resets the opt-in. Interrupt and unsubscribe are best effort. Text already submitted cannot be recalled.

| Verification | Observed |
|---|---|
| Classification | 40/40 fixed cases, including resolved and negative examples |
| Withholding | 5 baseline redaction checks and 17 forwarding checks passed |
| Simulated bridge | Incompatible thread replies rejected, unrelated events ignored, queue bounded, cancellation and late events checked, unexpected tools, MCP startup, approval requests and disconnects stopped advice |
| Existing offline tests | 8/8 passed |

### M24 · Browser to visible response

Two trials used the same eight synthetic Spanish utterances in isolated Chrome profiles with the meeting microphone off. Both used real process audio capture, local ASR and a real Codex service. Each produced five findings, four streamed answers and one withheld password question. The other three utterances triggered no request. A follow-up about a report preserved the earlier deadline without inventing an exact date. A payment outage elicited a diagnostic check. No real meeting was joined.

| Measurement in seconds | Pending | Question | Action | Fault |
|---|---:|---:|---:|---:|
| Initial harness, finding to first text | 2.82 | 0.85 | 0.96 | 0.89 |
| Initial harness, finding to completion | 2.95 | 2.18 | 1.34 | 1.55 |
| Final UI, waiting row to first visible answer update | 2.39 | 0.76 | 0.76 | 0.83 |

The initial harness predates a 250 ms startup guard. The second trial exercised the final window code with a test launcher, poll interval of 60 ms and a shared speech engine. It observed 15 intermediate updates, four answers, correct stop and clear behavior, and a reset consent switch. The separately signed application passed an idle launch and close test. These times exclude speech detection and recognition. Four examples cannot establish tail latency. A consented live Meet with multiple speakers, overlapping audio, long discussions and human review of omitted or misleading advice remains open.

## Meeting performance

### M25 · Audio level and CPU

Version 0.8 divided two integers before converting the gain to floating point. Peaks above 12,000 on signed 16-bit input made the gain zero. This affected loud audio before TinyASR received it. Version 0.9 uses a floating-point ratio and keeps the 8× cap. Eight synthetic Spanish clips segmented with the meeting endpoint were each run at four input amplitudes. The old build produced 16 empty results out of 32. All 32 produced text with the fix. This measures missing output, not word accuracy.

| Recognition threads with corrected gain | Median wall time per clip | CPU time for 32 clips | Different transcripts vs three threads |
|---|---:|---:|---:|
| 3 | 44.52 ms | 3.859 s | 0 |
| 2, selected | 51.13 ms | 3.067 s | 0 |
| 1 | 75.32 ms | 2.337 s | 0 |

Two threads saved 21% of recognition CPU time for about 7 ms additional median wall time. A single thread added about 31 ms. The remote gate skips complete all-zero frames after one second of digital silence while idle. It preserves frame alignment and the original end-of-speech threshold. At packet sizes of 320, 1,024, 1,280 and 2,048 bytes all 32 replayed utterance buffers remained byte-identical. The silence microbenchmark in the evidence covers just this gate. Ambient sound and a live microphone do not qualify for the shortcut.

### M26 · Detection and continuity

Precompiled Spanish patterns scope negation around contrasts and recognize more commitments, status reports and service failures. All 40 prior checks passed. The 36 deliberately difficult development examples went from 14 to 36 matches. This is a regression suite used during tuning, not an independent accuracy estimate. Sixteen additional continuity checks cover deduplication and explicit date or time corrections. Corrections require an immediately preceding eligible task, pending item or correction from the same input channel within 20 seconds. A shared remote channel cannot establish speaker identity.

A burst of six synthetic statements entered the real Codex bridge without waiting between submissions. Five completed in order in 9.50 s and a password question was withheld. A follow-up used Thursday after Friday was corrected. After a switch to a payment outage, Codex acknowledged that no owner had been named. Requests remain serial. Later questions can wait behind earlier ones.

### M27 · Live controls

Only explicit opt-in prepares the ephemeral thread after audio starts. No synthetic warm-up message is sent. Once listening, the window identifies the source and microphone state, expands the feed and offers category filters. The renderer patches changed rows, rebuilding when the filter changes or history rolls over. **Pasar a local** stops advice for the rest of the meeting and keeps the listener running. If Codex disconnects, **Reconectar** opens a fresh context for future findings. There is no replay of missed quotes. Clear while disconnected keeps the listener local. Controls and reset passed in the browser harness. Disconnect, request isolation and queue handling were exercised with a simulated link.

### M28 · Controlled Chrome comparison

Each run replayed the same eight synthetic Spanish utterances through a dedicated Chrome profile with the microphone off and a real Codex service. Each displayed four answers and withheld one sensitive question. One baseline pending item was labeled as a question. The release labeled all five as expected. The release passed the eight existing offline tests, signature verification and an idle launch and close. Full audio trials used an instrumented launcher with the window code. No live meeting was accessed.

| Build | Waiting to first visible update, median s | Last signal to first visible update, median s | Mean CPU, one core | Peak RSS MiB |
|---|---:|---:|---:|---:|
| 0.8 baseline | 1.02 | 1.68 | 7.91% | 232.4 |
| 0.9 first candidate | 0.91 | 1.56 | 7.13% | 237.8 |
| 0.9 with audio fixes | 1.05 | 1.77 | 6.07% | 239.2 |
| 0.9 release | 0.91 | 1.54 | 5.83% | 234.3 |

The last incoming packet with a sample above the signal threshold approximates the end of speech. The harness sampled the displayed text every 60 ms. CPU covers the active test window. Peak resident memory includes client startup. Neither measure includes the browser or Codex service. In the paired baseline and release runs, CPU fell by 26% and peak RSS rose by 1.9 MiB. Network and service time vary. The two runs with the audio fixes straddled baseline latency. Four responses per build cannot establish a sustained speedup. Real meeting quality, extended memory use and overlapping voices need a separate consented trial.

## Unified app

Revision 1.0 describes the local macOS build. The client names, experiments and installation steps in prior revisions describe the test history. The public kit has not changed.

### One window, one active mode

The installed entry is Lola.app. The Home screen and the Modos menu expose the same four modes. Only the foreground mode owns a session. The meeting panel can remain active behind a call window. Switching panels ends that capture. Going back to Home is the explicit way to stop listening and clear the current panel. Copy any dictation or notes you need first.

| Shortcut | Mode | What remains available | Default at entry |
|---|---|---|---|
| ⌘0 | Inicio | Audio preference, keyboard navigation and mode descriptions | No microphone, recognizer, conversation model or session connection |
| ⌘1 | Personal | Local conversation, voice or written answers, pause, discard and interruption | Starts the personal engine and requests microphone access |
| ⌘2 | Codex | Session list, transcript interpretation, live status, questions, confirmed instructions and scoped approval or refusal | Starts the adaptive engine and allows the session browser |
| ⌘3 | Reuniones | Selected app audio, optional microphone, questions, actions, pending items, faults, corrections, filters, pinning, streaming advice and return to local processing | Paused. Microphone and Codex are separately opt-in |
| ⌘4 | Dictado | Spanish speech to text and manual copy of the most recent utterance | Microphone and local recognition only |

Classic audio and Apple voice processing share the same controls. The Home checkbox selects the input for Personal, Codex and Dictado. The optional meeting microphone uses Apple processing. macOS may request fresh microphone or system audio authorization for the new app identity. Personal retains its existing 24-turn policy. Codex and Dictado allow 180 turns. The voice panels end after 30 minutes. Re-enter a mode to start a fresh session.

```mermaid
flowchart TD
    H[Home · no capture] --> N{Select a mode}
    N --> P[Personal]
    N --> C[Codex]
    N --> D[Dictation]
    N --> M[Meeting · paused]
    P --> B[Fixed local launcher]
    C --> B
    B -->|one pinned engine| V[Local speech and conversation]
    C -->|only selected session for actions| G[Local Codex service]
    D --> R[Temporary Spanish recognizer]
    M -->|select source and start| R
    R -->|dictation| T[Last text · copy manually]
    R -->|meeting| F[Classify and filter locally]
    F --> L[Local findings]
    F -->|explicit opt-in and eligible excerpts| A[Ephemeral read-only advisor]
    A --> G
    G -->|may use a cloud model| Q[Text response]
    Q -->|advice| L
    V --> Z[Mode change or close]
    L --> Z
    T --> Z
    Z --> X[Revoke access · stop capture · clear pending state · reap worker]
    X -->|successful switch| H
    X -->|engine shutdown failed| E[Stop and require restart]
```

### Isolation and cost

One installed interface reuses both existing engine directories in place. Moving the bundle by itself will break the local installation. The five old application entries are archived for rollback. No duplicate model weights were packaged. A small launcher stays idle on an inherited private channel. It starts before the UI sandbox and is a separate trust boundary. It accepts fixed start and stop commands, verifies the engine launcher, preflight and manifest, and supplies dedicated pipes. It has no shell command interface. The existing engine policies still apply.

The UI denies IP networking and restricts its outbound service exception to a fixed local Unix socket. Code checks the mode before opening a channel and checks the peer account. Only Codex can list sessions. Meeting advice must be enabled again after leaving the mode. The meeting thread requests read-only operation and checks the service response. It uses gpt-6-sol because the service rejected its previous default in the first trial. If unavailable, findings remain local. The model setting is specific to the advisor. This integration can send selected text to an external provider. A local socket does not imply offline inference. Never enable it for a confidential meeting without permission. Filters cannot detect every secret.

Dictation and meetings use a short-lived, signed recognition helper under the UI restrictions. Its digest is pinned. The helper verifies Spanish model and VAD assets and runs TinyASR with two threads. The unnamed socket pair carries length-prefixed PCM and UTF-8, with limits of 928,000 and 16,384 bytes respectively. The UI sets four-second socket I/O timeouts. Closing the channel terminates the helper and releases the model address space. Both helpers are bundled components with no standalone user interface.

### Unified verification

| ID | Exercise | Observed result |
|---|---|---|
| M29 | Signed release via Launch Services, then quit | One visible Home window. Only Lola and the idle launcher were present. Two samples four seconds apart showed 92.5 and 92.4 MiB combined RSS, 0.01 s additional CPU time, no open model files or IP sockets. Both processes exited. |
| M30 | Synthetic speech through signed test build with playback stub and real local models | 5 written results including 2 dictations, 3 successful syntheses, 3 simulated interruptions and 3 changes during replies. Six session-gate checks passed. 79 session-controller checks and 8 offline-kit tests passed. |
| M31 | Dedicated Chrome audio process, eight synthetic utterances and the real Codex service | Eight turns, five findings, four displayed replies and one sensitive fragment withheld. Filters, disconnect, panel clearing and return with both options off passed. Other checks covered two sets of 20 classifications, 36 phrase matches, 16 continuity cases, 5 redactions and 17 withheld cases. |
| M32 | Repeat 20 Dictado → Inicio cycles and wait four seconds | Test UI RSS fell from 265.4 MiB with in-process ASR to 124.0 MiB with the worker, a 53.3% reduction. Loopback bind denied. Oversized, undersized and truncated frames closed the worker in all three cases. |

The memory comparison uses one run per architecture with the same synthetic sequence and a fresh process. It measures the UI after unloading, not peak RSS during recognition or total system savings. The release smoke test measures idle state separately. Neither result is a battery or latency benchmark. The locally signed build is not a notarized distribution.

The synthetic tests do not establish human barge-in quality, Apple microphone processing on this build, privacy against a compromised local account, or end-to-end live approvals. A real call with consent, physical speakers and microphone, both audio options, changing source devices, a harmless approval and a refusal remain acceptance checks. The filters and negative tests are not a complete security audit.

## Code optimization

Revision 1.1 keeps the four modes and engine choices from 1.0. Each audio stream owns a converter and reuses the same buffer while its format and frame capacity stay constant. A format change replaces the converter for screen audio. Only a copy of the PCM leaves the capture queue. Meeting filters compile once and reuse normalized text whenever the display text is unchanged. The final disclosure check still runs at the advisor boundary. The Codex panel polls the database only after a session is selected. The 180 ms voice timer runs during hands-free monitoring or a pending confirmation, including one before linking a session.

| ID | Same local machine, optimized builds | Result |
|---|---|---|
| M33 | Classification, redaction, deduplication and quote eligibility for 1,600 synthetic utterances | Median CPU time fell from 406.72 to 74.60 ms (81.7%). All five runs per build produced the same decision digest. |
| M34 | Convert 12,000 mono blocks of 512 frames at 48 kHz to 16 kHz signed PCM | Median CPU time fell from 24.81 to 19.14 ms (22.9%). Separately, 1,200 outputs matched byte-for-byte across six rates, mono and stereo, both channel policies and changing block lengths. |
| M35 | Voice, timers, controller, shutdown and local boundaries | 3 simulated interruptions, 5 timer checks, 79 controller checks and 8 offline tests passed. The test UI settled at 121.3 MiB after 20 cycles. Loopback bind was denied, and three malformed inputs closed their workers. The signed release opened one Home window, used 93.3 and 88.5 MiB combined RSS in two idle samples and exited cleanly. Neither sample showed an IP socket or an open model file. |
| M36 | Chrome process audio from eight synthetic utterances, advisor disabled | Eight turns, five findings, one sensitive item redacted. Filtering, source release and reset passed. No cloud replies were requested in this run. |

CPU figures are process CPU milliseconds from five timed repetitions after warm-up. The conversion comparison uses the prior algorithm in the same executable. The filter comparison uses the previous sources and the candidate compiled with the same optimization settings. These measurements do not quantify total application CPU, perceived latency or battery life. Human microphone and speaker acceptance remains open.

### Speech-to-speech design review

Keep the native client. The upstream [Mac configuration](https://github.com/huggingface/speech-to-speech/blob/main/example_configs/mac.yaml) is useful for component comparisons. The [packaged local command](https://github.com/huggingface/speech-to-speech) uses a loopback WebSocket server, outside the current no-listener design. No new runtime, model downloads or network endpoints were added.

Prioritize [false-interruption recovery](https://github.com/huggingface/speech-to-speech/blob/main/src/speech_to_speech/api/openai_realtime/README.md#interruption-handling) in Personal mode. Test a cough, echo, an empty transcript and single-word stop commands during a long answer. Suspend playback immediately, bound retained audio and never infer approval from silence or a recognition failure. Evaluate [Smart Turn](https://github.com/huggingface/speech-to-speech#smart-turn-endpointing) separately on natural pauses in Spanish, tracking false cutoffs and p95 time to first audio. This was the proposal at revision 1.1. See [Personal latency study](#personal-latency-study), [Long replies](#long-replies), [Personal turn taking](#personal-turn-taking) for local implementation results.

## Personal turn taking

Revision 1.2 uses the installed Silero VAD and TinyASR recognizer. It borrows the idea of a reversible interruption from the [Hugging Face design](https://github.com/huggingface/speech-to-speech/blob/main/src/speech_to_speech/api/openai_realtime/README.md#interruption-handling). It does not run the upstream server, install a model or use the Smart Turn neural classifier. The Personal engine still owns transcription, generation and speech synthesis. The temporary recognizer returns a local decision only and cannot approve anything.

### Adaptive pauses

Personal starts with **Pausa adaptativa** for spoken and written replies. The three earlier timings are still selectable. They turn off partial-phrase analysis. Codex approvals, standalone dictation, and meetings retain their prior timing. The lightweight check starts after four quiet 32 ms frames, subject to a minimum voice span of 15 frames. It examines at most two provisional pauses per turn and limits each audio sample to seven seconds. A matching incomplete Spanish prefix or connector can extend this particular silence from 448 to 1,344 ms. Resumed speech invalidates that decision. A late verdict cannot reopen a submitted turn. Long samples, memory pressure or an unavailable recognizer fall back to the regular endpoint. The existing maximum utterance duration stays in effect.

### Interruptions during playback

A voice onset pauses the player immediately after the existing VAD threshold. The UI keeps the player cursor and can hold one pending engine message while the engine waits for acknowledgment. Audio already queued on the player stays bounded by the existing three-buffer limit. A local check distinguishes stop commands, new speech and brief unrecognized sounds. The 1.2 playback hold lasted at most 2.3 seconds. Revision 1.3 extends this to three seconds. Longer utterances follow the ordinary interruption path.

```mermaid
flowchart TD
    A[Personal speaking] -->|VAD onset| B[Pause player at current cursor]
    B -->|Long speech| C[Cancel playback and handle new turn]
    B -->|Short signal| D[Temporary local recognizer]
    D -->|Stop command| E[Stop without submitting a prompt]
    D -->|Words or new question| C
    D -->|No words| F{Brief signal and same live turn?}
    F -->|Yes, within recovery budget| G[Resume at saved cursor]
    G --> A
    F -->|No| E
    B -->|Timeout, reset, mode exit| H[Invalidate hold]
    D -->|Failure| H
```

Recovery requires a successful empty recognition result, 3–7 voiced frames, less than 240 ms between the first and last above-threshold samples, the original hold ID and an active panel. There are at most three recoveries per response. Manual discard, pausing, closing, newer speech and memory pressure prevent a stale restart. One-word commands count as speech. A stop detected in this path is consumed locally. Commands spoken after a long interruption or outside the hold follow the ordinary engine path. A timing heuristic cannot guarantee that a human word will always be recognized.

### Local acceptance evidence

| ID | Test | Observed result |
|---|---|---|
| M37 | Spanish synthetic speech, new and fixed pause policies | Six 720 ms gaps split six requests into twelve turns at the previous setting. Adaptive timing yielded six turns. Six complete controls had the same last endpoint. Four paced 64 ms block replays each produced one turn. The Personal engine answered a split arithmetic request correctly in writing. |
| M38 | Reversible interruption and stop | Two brief vocal sounds resumed. Eight stop expressions stopped playback. A follow-up stop after recovery worked. The VAD fired in 192/192 phase and silence variations of the stop clips. None qualified for resumption even if recognition returned no words. This tests signal eligibility separately from transcription. Three cancellation tests suppressed late resumes. |
| M39 | Player and engine integration | Apple and classic player nodes both rendered silence during suspension and resumed at the expected next sample block in offline rendering. A real local story request produced 71.76 seconds of PCM with one hold, one recovery and one completed turn. Playback callbacks were simulated in the engine test. No microphone or room speakers were used. |
| M40 | Helper cost and regression | Across 12 separate signed helper starts with synthetic utterances, median elapsed time was 188.6 ms and median CPU time was 217.2 ms. Maximum child RSS observed was 119.4 MiB. The check overlaps the endpoint pause. It adds compute and its result may arrive too late under load. The 79 session controller checks, eight offline tests, local socket restrictions and malformed-frame shutdown tests passed. |

The offset sweep uses one synthetic Spanish voice. No human meeting, real cough, competing speakers, real echo or new external service was involved. The story test measures the playback protocol and does not establish generation of 1,000 words. Revision 1.2 had a 1,024-token generation ceiling. See [Personal latency study](#personal-latency-study), [Long replies](#long-replies) for the replacement. Measure false recoveries and missed stops with consenting human speakers before critical use.

## Long replies

Revision 1.3 changes Personal on Apple Silicon. The four modes keep their existing permissions. Personal has no session connection and requires no new model download. The reader and generator use private, length-delimited channels. The Codex engine retains its original protocol.

```mermaid
flowchart TD
    A[Microphone and Silero endpoint] --> B[Signed Spanish TinyASR helper]
    B --> C[Close helper and check Unicode length]
    C -->|Empty or too long| D[Ask the speaker to repeat]
    C -->|Tagged UTF-8| E[Personal local engine]
    E --> F[Calculation or local Qwen reply]
    F --> G{Target met or no minimum requested?}
    G -->|Early end and budget remains| H[Continue the same task]
    H --> F
    G -->|Target reached| I[Request a brief ending]
    G -->|Shortfall at limit| J[Disclose shortfall]
    F -->|Checked clauses in voice mode| K[Pocket TTS and bounded playback]
    K -->|Speech onset| L[Hold, resume or cancel]
    K -->|Drained| M[Show long reply in scroll view]
    I --> M
    J --> M
```

### Generation and interruption policy

A Spanish word request and a model token budget are different quantities. The parser handles common numeric and spoken targets. “Más de mil palabras” requests at least 1,001 words. Upper bounds, literal repetition and questions about reading time do not activate a minimum. Exact word counts are not guaranteed. Beyond about 2,500 requested words Lola suggests installments.

The old 1,024-token limit is replaced with a per-reply allowance of 4,096 to 8,192 generated tokens. The formula is `min(8192, max(4096, 3 × target + 640))`. If Qwen ends early, up to ten continuations share that allowance. Once the minimum is reached, the engine requests a short conclusion when space permits. Repetition checks and manual cancellation remain active. Playback acknowledges up to three queued buffers. Long completed spoken answers also appear as scrollable text. The 512-character prompt bound and 24-turn Personal session guard are unchanged.

A longer stop phrase previously became a new request. The interruption classifier now accepts up to 64 voiced frames and the hold expires after three seconds. A stop cancels playback. Brief nonverbal recovery retains the narrow eligibility rules from 1.2. Hold time is measured from the start of the spoken command until the player pauses. Cancellation includes hearing the command through its end and classifying it.

### Why the recognizer changed

With Whisper small, the first candidate missed all four repetitions of “¿Cuánto es dos más dos?” across the two short room runs. On another capture the requested “mil” became “mi”. A second pass fed six short microphone captures into both recognition paths. TinyASR matched 6/6 expected inputs. That comparison excludes latency measurements. The updated UI uses the signed dictation helper for Personal input, then stops it before requesting a reply. The generator accepts only tagged UTF-8 payloads up to 2,048 bytes and 512 Unicode scalars. A reset has its own frame. A previous local profile remains available for rollback.

### Local acceptance evidence

| ID | Exercise | Result |
|---|---|---|
| M41 | Long generation and complete display | The isolated Personal stream returned 1,092 words with 2,405 acknowledged audio blocks and a final drain. Written mode returned the same words ignoring whitespace. The UI checks reached the first and last lines. |
| M42 | Physical long turn | The Mac played a synthetic spoken request through its speakers with background noise and captured it through its microphone. First playback started after 4.39 s from prompt end. The player rendered 380.56 s over 383.05 s, with 1,092 whitespace-separated words shown, 0 recoveries and 0 extra submissions. |
| M43 | Two short room runs | The earlier candidate passed 6/10 and the selected candidate passed 9/10. Accepted calculations began playing after 0.69–1.08 s. The long and short stop commands paused playback after 1.106 s and 0.296 s. Cancellation completed after 2.599 s and 1.296 s. |
| M44 | Local regression and process isolation | 76 voice/UI checks, 47 turn checks, 18 length cases and three repetition cases. Checked malformed frames, invalid UTF-8, prompt bounds, reset, local network denial, release signature, home launch and shutdown. |

**Residual failures.** TinyASR recovered all four two-plus-two prompts. One noisy five-plus-six prompt lost its last operand. In the lower-noise run the player also paused and cut the answer to three-plus-five without an intentional stop, about 0.27 s after playback began. No additional request followed. This leaves eight of ten prompt starts free of both failure types. The two planned stops are scored separately. The test cannot distinguish an echo from an unrelated room sound in that unrequested stop. The two short-run story starts took 5.19 and 5.12 seconds. The earlier build had already invoked the language model on misrecognized inputs, so those story latencies are not a matched comparison.

The signed test host uses the production audio implementation with a fixture guard. It blocks unexpected replies and counts unexpected submissions. Short-run scoring requires a normalized expected prompt, correct arithmetic where applicable and the start of playback. The short story is deliberately interrupted. Its ending is assessed separately in M42. Rendering is measured through player callbacks. No human listening score or external acoustic measurement was taken. No room recordings were retained.

The full run recorded its completion, return to Home, normal host exit and 795 resource samples. The outer shell reported a parse error after monitoring ended because the launcher file changed during execution. The saved launcher passed syntax checking and both subsequent room runs. A separate setup pass used the wrong fixture and was excluded. The evidence file records these run conditions.

### Resource measurements

| Test | Sampled seconds | Mean CPU, 100% = one core | Peak footprint GiB | Peak die sensor °C | Median whole-Mac W |
|---|---:|---:|---:|---:|---:|
| Short, Whisper | 64.8 | 30.4% | 3.62 | 49.3 | 12.8 |
| Short, TinyASR | 63.4 | 15.6% | 3.24 | 48.3 | 18.3 |
| Full story, TinyASR | 396.1 | 36.9% | 3.26 | 48.7 | 18.9 |

The monitor samples the local process tree approximately twice per second while the microphone is active. Short-lived recognizer children may start and exit between samples. Treat CPU differences as estimates. Summed physical footprint can count shared pages more than once. Power and die readings include other Mac activity. The Mac was on AC, so battery runtime is unknown. Median system power rose in the short comparison despite lower sampled CPU. These trials do not establish an energy saving. The installed, freshly opened home screen used 93.3–93.4 MiB summed RSS. The home samples and spot checks during playback showed no open IP sockets. Sampling cannot exclude transient activity between checks.

To reproduce, prepare the synthetic prompts and run the signed room harness with prompt gain 0.16. Use background gain 0.022 for the full story and the first short run. Use 0.035 and the short stop fixture for the second. Gains are player settings. Each short run starts in quiet and adds the fan and tapping fixture after the first prompt. One Spanish synthetic voice, one laptop and repeated prompts are insufficient to estimate accuracy for people, overlapping speakers or other rooms. Repeat with human speakers before relying on voice-only decisions.

## Personal latency study

The release was installed locally with a verified 1.3 rollback. All times in the room table are measured from the end of the spoken prompt to the first player submission, including the pause detector. The isolated packet and recognizer timings exclude much of that path.

### M45 · Fifteen iterations

Each decoder setting was tested against 32 synthetic Spanish utterances in quiet and the same 32 with added noise. The gate control uses the local Silero detector. Timings exclude initial helper launch. CPU per turn includes amortized startup. Use the profile's own control when comparing the two sets.

| Iteration | Change under test | Result |
|---|---|---|
| Control | 2 threads, beam 4, 6 trailing frames | 61/64 exact, 32.0 ms median, 69.5 ms CPU per turn |
| 1 | 1 threads, beam 4, 6 trailing frames | 61/64 exact, 43.6 ms median, 50.1 ms CPU per turn |
| 2 | 3 threads, beam 4, 6 trailing frames | 61/64 exact, 28.5 ms median, 88.8 ms CPU per turn |
| 3 | 2 threads, beam 2, 6 trailing frames | 62/64 exact, 30.2 ms median, 65.9 ms CPU per turn |
| 4 | 2 threads, beam 1, 6 trailing frames | 61/64 exact, 28.4 ms median, 61.2 ms CPU per turn |
| 5 | 2 threads, beam 6, 6 trailing frames | 63/64 exact, 31.9 ms median, 70.9 ms CPU per turn |
| 6 | 3 threads, beam 6, 6 trailing frames | 63/64 exact, 29.6 ms median, 93.1 ms CPU per turn |
| 7 | 2 threads, beam 4, 4 trailing frames | 62/64 exact, 32.2 ms median, 70.0 ms CPU per turn |
| 8 | 2 threads, beam 4, 8 trailing frames | 62/64 exact, 24.1 ms median, 53.5 ms CPU per turn |
| 9 | 2 threads, beam 4, 10 trailing frames | 64/64 exact, 22.1 ms median, 51.2 ms CPU per turn |
| Gate control | VAD, beam 4, 0 zero frames added | 63/64 exact, 28.6 ms median, 61.0 ms CPU per turn |
| 10 | VAD, beam 6, 0 zero frames added | 63/64 exact, 30.1 ms median, 62.7 ms CPU per turn |
| 11 | VAD, beam 4, 2 zero frames added | 63/64 exact, 22.0 ms median, 51.2 ms CPU per turn |
| 12 | VAD, beam 4, 4 zero frames added | 63/64 exact, 23.0 ms median, 54.1 ms CPU per turn |
| 13 | VAD, beam 6, 4 zero frames added | 63/64 exact, 24.3 ms median, 56.6 ms CPU per turn |
| 14 | Reuse matching Personal audio | Nine correct starts out of ten. Nine matching transcripts reused across ten turns. |
| 15 | Reuse plus earlier first audio | Same PCM across 48 pairs. Median first packet fell from 55.0 to 40.7 ms. Minimum measured queue margin fell from 125 to 50 ms. |

The fixed-window winner failed to improve exact recognition after endpointing. On 16 separate loudspeaker captures, each of six amounts of extra silence yielded 12 exact matches on the same audio. The selected candidate keeps the existing TinyASR helper binary, two threads and beam four. A separate Qwen last-position experiment produced inconsistent first-audio results after three calculations, ranging from 4.41 to 6.56 seconds. The candidate retains the 1.3 language model code and weights.

### M46 · Changes and invariants

Personal can reuse one transcription when the pause ticket is current and the final PCM matches byte for byte. Both windows include six trailing frames. The first speculative check moves from four to six quiet frames. The normal end-of-turn threshold stays at fourteen. The transcript cannot produce a reply until the gate closes. Additional speech, a different mode, pressure, manual timing or an expired ticket disqualifies a provisional result. There is no persistent microphone cache. Interruption decisions have their own ticket. The recognizer process exits before generation.

The voice engine now sends the first 80 ms of the reply, then goes back to 160 ms blocks. The upper limit remains three queued blocks. Two sets of 24 complete direct answers per version in ABBA order produced identical PCM digests at every corresponding turn. These were repeated short calculations with immediate playback acknowledgments. The smaller initial buffer gives the scheduler less margin under heavy load. No new model, service or connection was added.

### M47 · Repeated physical comparison

The same test host exercised the built-in MacBook Pro speakers and microphone. Each version ran twice at background gain 0.022 and twice at 0.035, in reverse order on the second pass. Each five-prompt run began in quiet, followed by fan and tapping noise. A story request was deliberately interrupted on each run. The speaker was synthetic. Raw room audio was not saved.

| Profile | Accepted starts | Calculation median s | Story start median s | Stops | Extra cuts | Sampled CPU | Peak footprint GiB | Peak die °C | Median Mac W |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1.3 | 19/20 | 0.773 | 5.285 | 4/4 | 1 | 15.8% | 3.22 | 56.1 | 13.5 |
| 1.4 candidate | 19/20 | 0.695 | 5.046 | 4/4 | 1 | 15.0% | 3.28 | 62.0 | 20.8 |

For the 14 matched successful calculations the medians were 0.773 s and 0.654 s. The candidate was faster on 13 of those pairs. The table includes all accepted starts per profile. Failed inputs are counted separately to avoid presenting a failed request as a fast reply. A recognition error may also warm up Qwen before the story prompt. That makes story startup sensitive to recognition failures.

Measured time to pause from command onset in seconds was 0.440, 0.363, 0.518, 0.312 in 1.3 and 1.034, 0.302, 0.495, 0.304 in the candidate. The command order per pair is long then short, grouped by gain. The candidate reused 16/20 transcripts. Timing varies between runs. These small repeated samples cannot establish human accuracy or battery life. CPU sampling can miss short-lived helpers. Whole-Mac power includes unrelated activity. The Mac was on AC.

The candidate missed the last two-plus-two prompt in one high-noise run. It also stopped the answer “ocho” without a deliberate command about 0.26 s after onset in a separate run. Both issues have occurred in earlier testing of 1.3. The recognizer executable is byte-identical. The captures differ between room runs, so these numbers cannot establish the cause. A release decision should account for both recognition and uninterrupted delivery. The two metrics overlap when a correct answer starts but does not finish.

The same two prompt types failed once in the 1.3 reference. Neither version queued an extra request. Among identical successful calculation slots, median latency fell 15.4%. The slowest 1.4 pause took 1.034 s after the long stop command began, versus 0.518 s in 1.3. The sample showed comparable counts, without establishing equivalence under all noise conditions. The higher power and temperature readings warrant an isolated power test with randomized order. No thermal warning was reported.

### M48 · Regression and scope

All 76 voice/UI checks and 50 turn checks passed. The suite includes a 720 ms internal pause, exact reuse, forced invalidation, stop handling and playback recovery. The candidate generated the same 1,092 words in both modes as the 1.3 reference, with 380.56 s of audio, 2,406 segments and final drain. The long test used accelerated acknowledgments. M42 remains the full-length loudspeaker test of 1.3. Other checks cover message bounds, reset, loopback denial, helper termination and local release integrity.

## Qwen cold start

### M49 · Where time goes

Personal loads Qwen on the first request that requires generation. A single instrumented control after three calculations spent about 2.44 s processing fixed instructions, 0.60 s replaying earlier turns, 0.43 s reaching the first token and 0.57 s reaching the first speakable clause. Tokenizer parsing and weight materialization took about 0.28 s and 0.27 s. This trace locates work. Its timings are separate from the trials.

Each screening run used a fresh worker. First audio measures the time from sending the story prompt after three completed calculations to receiving the first PCM packet. CPU includes launch, verification, the calculations, cancellation and teardown. All sixteen openings and first packet digests matched. These single observations select candidates for retesting.

| Trial | Change | First audio, ms | Total CPU, s |
|---:|---|---:|---:|
| 0 | Reference | 4524 | 5.239 |
| 1 | Skip vocabulary scoring for system prefill | 4359 | 5.118 |
| 2 | Also project only the final prompt position | 4247 | 4.863 |
| 3 | Batch direct replies and skip prefill scores | 4196 | 4.812 |
| 4 | Join system and first request | 4259 | 4.834 |
| 5 | Join system and accepted history | 3978 | 4.799 |
| 6 | Defer weight materialization | 4289 | 4.945 |
| 7 | Disable the MLX allocation cache | 4405 | 5.060 |
| 8 | Limit allocation cache to 16 MiB | 4403 | 4.842 |
| 9 | 64-token prefill chunks | 4401 | 4.892 |
| 10 | 32-token chunks | 4320 | 4.921 |
| 11 | 16-token chunks | 4402 | 4.920 |
| 12 | 8-token chunks | 4889 | 4.983 |
| 13 | Overlap tokenizer and weights | 4431 | 4.892 |
| 14 | Disable MLX graph compilation | 3509 | 4.914 |
| 15 | Join system, history and final-position scoring with overlapping loads | 3868 | 4.871 |

### M50 · Resource gates

The fused candidate increased the median sum of process peaks from 3,289 to 3,480 MiB after calculations. Disabling compilation and bounding prefill to 64 tokens reached 3.69 s against 4.71 s in four pairs. In the long written check it changed the story after 65 words, used 19.32 CPU seconds against 14.67 and 29.91 J against 18.75. Both variants were rejected.

The conservative candidate keeps compilation, model weights, prompt, tokenizer, speech buffers and the 32 MiB MLX cache policy. It skips vocabulary scores while building context and scores only the last input position when predicting a token. It batches two or more direct answers only when their acknowledgement chain is intact and they fit in 128 tokens. Each turn is tokenized separately. Longer or ineligible histories follow the original sequential path. The limit only selects the optimization. It never truncates the user's request. There is no background warm-up, persistent conversation cache or new network access.

Two rounds reversed the order, with a fresh local worker per observation. The machine's page cache was left intact. Timings begin after worker readiness and exclude microphone, endpointing, recognition and device playback. Energy comes from process accounting for the worker tree and does not measure battery drain or total GPU energy. Footprint is sampled at first PCM. The sum of lifetime peaks is an upper bound, since process peaks can occur at different times. Values are medians except the slowest latency and pair counts. All 12 pairs matched on opening text and first PCM digest.

| Build | Prompt | Pairs | First ms | Slowest ms | CPU s | Process J | Footprint MiB | Sum peaks MiB | Faster pairs |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 1.4 | After three sums | 8 | 4732.5 | 5146 | 2.120 | 3.621 | 3082.5 | 3301.9 | 2 |
| 1.5 | After three sums | 8 | 4237.5 | 6270 | 1.733 | 3.035 | 3081.7 | 3302.6 | 6 |
| 1.4 | First request | 4 | 3736.5 | 3905 | 1.709 | 3.241 | 2996.0 | 3319.7 | 2 |
| 1.5 | First request | 4 | 3692.5 | 3888 | 1.695 | 3.239 | 2995.5 | 3287.3 | 2 |

### M51 · Quality and sustained cost

Both builds passed a synthetic 24-turn written dialogue including two resets. Twenty-three replies matched exactly. The island definition changed wording and remained correct on review. The open responses also covered an eclipse and two colors. The 1,092-word story matched the reference word for word in eight runs. Four observations per build gave medians of 33.83 to 33.62 s elapsed, 14.99 to 15.26 CPU seconds, 18.72 to 18.42 process J and 2930.40 to 2864.45 MiB summed peaks, in control-to-candidate order. Small differences at this sample size are inconclusive.

The conservative candidate was faster in six of eight comparisons after direct answers. The median fell by 495 ms (10.5%). There was a 6.27 s outlier and no consistent improvement when the story was the very first request. The two first-request medians differed by 44 ms, with two wins in each direction. Keep the outlier in the sample. These tests do not establish a worst-case bound or a battery-life improvement.

### M52 · Playback and integration

The acoustic tests used the built-in microphone and speakers, synthetic Spanish speech, fan and tap playback at two digital gains, and short and long stop commands. Timing starts at the end of the recorded question and ends when the player receives the first output. Story latency includes only runs that passed the preceding three sums and started the story. The 1.4 measurements come from the earlier same-day M47 runs. The two builds were tested in separate blocks. Recognition, scheduling and room conditions can change the result. The start check for the story does not assess its content. Power includes the entire Mac.

| Build | Checks | Eligible stories | Story median s | Stops | Extra cuts | Mean CPU, one core | Peak GiB | Peak °C | Median W |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1.4 | 19/20 | 4 | 5.046 | 4/4 | 1 | 15.0% | 3.283 | 62.0 | 20.8 |
| 1.5 | 18/20 | 4 | 4.677 | 2/4 | 1 | 15.5% | 3.228 | 60.9 | 24.3 |

The five-prompt runs averaged 4.731 sampled process-tree CPU seconds on 1.4 and 4.774 on 1.5. The samples include speech detection, recognition, synthesis, fixture playback and the test UI. A missed prompt or a shorter run changes the amount of work. CPU percentage alone cannot distinguish faster completion from more computation.

In a separate accelerated playback test, speech and writing produced the same 1,092 words as the reference. The full stream drained 2,406 packets representing 380.56 seconds of audio. Concurrent regression work makes that run unsuitable for performance comparisons. Both profiles also passed discard and reset checks with short and long histories. Validation included 76 voice UI checks, 50 turn checks, controller and meeting regressions, length and loop checks, malformed frames and the loopback restriction. No human conversation, real meeting or phone call was used.

**Decision.** Keep 1.4 installed. The candidate reduced the acoustic median by 369 ms (7.3%). All four story starts were faster than any of the four earlier control starts. On the last two runs the audio stopped, but the test intercepted one unexpected submission immediately after each cut. The next calculation failed both times. One unrelated cut during a calculation occurred in each build. The Swift UI and interruption sources match 1.4 and the recognizer binary has the same digest. The main binary embeds the new engine digest. The observations do not isolate a cause. Both the higher sampled CPU cost and the two failed stop sequences prevent a no-regression claim.

Inspect the interruption classification and the handoff from playback cancellation to a new question. The current handler can enqueue a clip classified as speech or an unfinished phrase. A generic timeout or a blanket suppression interval could lose a genuine follow-up. Record only the decision category and relative event timing in the next synthetic test, then interleave both builds on the same device. Keep raw audio and session content out of diagnostics. The signed candidate and reproduction scripts remain local.

## Fixed instructions and barge-in

### M53 · Fifteen cold-start experiments

The earlier 2.44 s measurement was a single trace of system prefill. A new control measured 2.30 s. The fixed part is 143 tokens, including delimiters. The offline build computes the recurrent state and the live attention keys and values once, before accepting any user input. The locally signed engine pins the manifest covering the 53.6 MiB safetensors file. A changed byte in an isolated experiment prevented worker readiness. Restoring it restored readiness. The runtime also checks the instructions, tensor count, dimensions and types. Rebuild this artifact whenever prompt, tokenizer, weights or model implementation changes.

The state contains only the fixed instructions. Conversation audio, recognized words, approvals and reusable user histories are never written into it. User turns remain in memory and reset on mode changes. The app launches the Personal profile in live mode. For speech recognition it uses the separate TinyASR helper. Its build omits the unused legacy Whisper weights from the new clone. This reduces the logical manifest file set by 408.0 MiB including the new state. APFS shares unchanged files. The additional state still occupies physical storage, and keeping older versions does not free their blocks.

Each row is one fresh process after three calculations. Screenings were exploratory and subject to system load. The first text segment and PCM digest matched in all 16 runs. From row 4 onward short acknowledged direct replies are batched and only the last prompt position is scored. Rows 7–9 and 13–15 overlap weight materialization with tokenizer loading. Lazy timings only measure setup. They defer work to the first token.

| Trial | Change | Prefix step ms | First audio ms | CPU s | Sum peaks MiB |
|---:|---|---:|---:|---:|---:|
| 0 | Control, full system prefill | 2298.430 | 6631 | 2.077 | 3343.9 |
| 1 | Restore state before replay | 9.106 | 3880 | 1.654 | 3292.9 |
| 2 | Lazy restore | 0.399 | 3747 | 1.628 | 3297.3 |
| 3 | Load weights asynchronously, join at restore | 39.684 | 3729 | 1.564 | 3297.0 |
| 4 | Bound replay and score the last position | 4.057 | 3535 | 1.532 | 3293.0 |
| 5 | Bound replay, lazy restore | 0.362 | 3604 | 1.583 | 3293.3 |
| 6 | Bound replay, load weights asynchronously | 37.460 | 3529 | 1.538 | 3285.6 |
| 7 | Overlap weights and tokenizer, eager state | 3.807 | 3525 | 1.530 | 3288.9 |
| 8 | Overlap weights and tokenizer, lazy state | 0.316 | 3518 | 1.572 | 3293.5 |
| 9 | Overlap with explicit join at restore | 4.462 | 3518 | 1.549 | 3285.0 |
| 10 | Lazy restore, zero allocator cache | 0.377 | 3557 | 1.760 | 3261.7 |
| 11 | Asynchronous weights, 8 MiB allocator cache | 38.782 | 3538 | 1.591 | 3264.5 |
| 12 | Pad restored KV arrays to 256, 16 MiB cache | 3.783 | 3538 | 1.535 | 3282.8 |
| 13 | Overlap and lazy state, 16 MiB cache | 0.391 | 3505 | 1.503 | 3291.7 |
| 14 | Overlap with explicit join, 16 MiB cache | 4.563 | 3483 | 1.461 | 3278.6 |
| 15 | Overlap with padded KV arrays, 8 MiB cache | 4.024 | 3491 | 1.593 | 3265.8 |

### M54 · Paired first audio and cost

Trial 14 was selected for validation. It uses the same model and instructions, a 16 MiB allocator cache, concurrent weight materialization and tokenizer loading, and an explicit evaluation barrier for both state and weights. The measured 4.56 ms step only covers restoration and joining outstanding work. Some first-use GPU work now occurs in generation. Only the end-to-end measurements below represent the effect on response time.

The ready worker starts with Qwen unloaded. Four pairs replay three answered calculations before the first generative prompt and two pairs request the story immediately. Worker order alternates. The page cache was left intact. First PCM time includes synthesis and excludes app launch, microphone, endpointing and device playback. CPU and energy are deltas for the local worker tree to the first packet. Total CPU also includes startup verification, preceding turns, cancellation and shutdown. Memory is the concurrent physical footprint at first PCM, followed by the sum of process lifetime peaks, an upper bound. Process joules cannot be converted directly to battery life. Values are medians except for the slowest latency and counts.

| Case | Build | Pairs | First ms | Slowest ms | CPU s | Total CPU s | Process J | MiB | Sum peaks MiB |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| After three calculations | 1.4 | 4 | 4924.0 | 4984 | 2.271 | 5.740 | 3.779 | 3084.1 | 3299.1 |
| After three calculations | 1.6 | 4 | 3703.5 | 5361 | 1.602 | 4.812 | 2.889 | 3061.8 | 3269.2 |
| First request | 1.4 | 2 | 3770.0 | 3935 | 1.788 | 4.172 | 3.234 | 2998.8 | 3299.7 |
| First request | 1.6 | 2 | 3140.5 | 3305 | 1.655 | 3.781 | 3.170 | 2985.9 | 3156.7 |

All six pairs matched on initial text and PCM. The slowest candidate took 5.36 s. All 24 synthetic written dialogue checks passed, with only the island definition rephrased. Short and long context replay, discard and reset checks passed. Two written stories per build matched the 1,092-word reference. Medians in control and candidate order were 32.27 vs 31.71 s elapsed, 14.55 vs 14.86 CPU seconds, 18.87 vs 18.57 process joules and 2914.30 vs 2815.85 MiB summed peaks. The sample is small.

### M55 · Distinguishing a stop from a follow-up

An echo test mixed synthetic playback with two Spanish voices, fan-like noise, timing offsets and delayed speech. Recognition could prepend part of the previous utterance to a stop, producing a fresh request. During a held Personal response, the classifier checks the residual command against a bounded excerpt of current playback and the latest question. It also recognizes explicitly addressed stops. Short near-homophones require contextual overlap and a short signal. The recognizer can inspect up to 76 voiced frames during the existing three-second hold. There is no general mute interval after cancellation. Dictation and Codex approvals do not use this classifier.

The first rule rejected valid requests including “más alto”. Context matching fixed those tests. The second synthetic voice exposed two additional errors on “alto”. After tuning, unwanted submissions fell from 24/40 and 18/40 to 0/40 and 0/40. Both sets preserved 50/50 follow-up requests, plus 21 text contrasts. These are regression sets used for tuning, not independent accuracy estimates. An empty transcription can stop playback without recognizing the word itself.

The initial speaker comparison missed one interruption before the classifier was reached. A subsequent Personal-only change allows three positive 32 ms VAD frames in four during interruptible playback, requiring a positive final frame. The threshold is unchanged. A new check covers all 256 eight-frame binary patterns. The test recorded 0 bridged onsets across 4 adjusted runs. Synthetic playback cannot establish reliability for human speakers.

### M56 · Built-in microphone and speaker results

The installed 1.4 engine and its original test UI were alternated with the first 1.6 candidate, using the same built-in audio path, synthesized prompts, two levels of fan and tap noise, and both short and long commands. The adjusted build followed as a separate block with the same fixtures. The new tolerance for a gap was never triggered in these runs, so the apparent recovery cannot be attributed to that change. First output is timed from prompt end to the start of playback submission. The story median requires the three previous calculations and the story start to pass. A clean stop requires the hold, cancellation, no resume and no unexpected submission. A failed start remains in the denominator. Wall power includes the whole Mac on AC. CPU seconds come from process-tree samples per five-prompt run. A missed turn changes total work.

| Build | Starts | Eligible stories | Story median s | Clean stops | Unexpected inputs | Extra cuts | Mean CPU s | CPU, one core | Peak GiB | Peak °C | Median W |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1.4 | 19/20 | 4 | 5.120 | 4/4 | 0 | 0 | 4.908 | 15.7% | 3.254 | 56.8 | 23.0 |
| 1.6 first | 17/20 | 3 | 4.206 | 3/4 | 1 | 0 | 4.936 | 16.2% | 3.222 | 53.6 | 20.2 |
| 1.6 adjusted | 18/20 | 4 | 4.244 | 4/4 | 0 | 0 | 4.783 | 15.7% | 3.172 | 57.6 | 20.3 |

A separate accelerated test drained 2,406 packets representing 380.56 s of speech. Written and spoken text matched the 1,092-word reference. The checks included 76 voice UI checks, 51 turn checks, meeting and controller regressions, length and loop guards, invalid frames and loopback denial. In a concurrent pass, 50 of 51 turn checks passed. A paused question was split into two submissions during story generation. The failed run ended after the audio result and before the written result was recorded. The same binary passed all 51 checks in isolation, followed by a complete sequential stream repeat. This leaves a timing risk under load. No timing from these regressions enters the latency comparison.

**Decision.** Keep the signed 1.4 application installed. The adjusted 1.6 trial is a separate local candidate. Its story median dropped from 5.12 to 4.24 seconds (17.1%). Both the control and the adjusted build stopped cleanly on four commands without an extra turn. Under higher noise the follow-up calculation failed twice in the adjusted build and once in the control. Successful calculation starts took a median 0.616 s vs 0.592 s in the control. This small trial cannot establish non-inferiority. Total sampled CPU seconds per test and peak physical memory fell, while written long-generation CPU time increased by 2.1%. A missed question can reduce apparent work. The next test should focus on short questions immediately following a stop, with interleaved controls and multiple talkers. Preserve the actual gate decisions without retaining identifiable audio or transcripts.

**Separate decoder experiment.** A ByteLevel decoder committed complete punctuation or whitespace boundaries after at least 48 tokens without changing any of 2,688 synthetic prefixes, including Unicode splits. Isolated reconstruction for the 1,501-token story took 0.017 CPU seconds vs 0.234 with repeated full decoding. One separate end-to-end written pair produced the same 1,092 words with 14.66 vs 15.18 CPU seconds and 17.48 vs 17.39 process joules. This is exploratory. Neither signed candidate includes this decoder change.

## Loud noise

### M57 · Paired recognition on the built-in audio path

Eight runs played synthesized prompts into the Mac microphone. Each started with a quiet control followed by 15 prompts with repeatable fan and tap noise. The primary comparison uses the same endpoint audio for raw recognition and a 512-sample spectral filter with a 256-sample hop, 0.85 subtraction strength, a 0.13 gain floor and removal of up to 192 ms of leading context. The last six unvoiced frames estimate noise power. The candidate was selected during exploration. The counts describe this room and these four repeated prompts only. Gains are playback settings, not sound pressure levels.

| Voice | Speech gain | Background gain | Runs | Raw exact | Filter and shorter lead | Recovered | Lost |
|---|---:|---:|---|---:|---:|---:|---:|
| Paulina | 0.16 | 0.035 | A | 8/15 | 12/15 | 4 | 0 |
| Mónica | 0.16 | 0.035 | C | 2/15 | 2/15 | 0 | 0 |
| Paulina | 0.16 | 0.055 | B, D, E | 12/45 | 14/45 | 3 | 1 |
| Mónica | 0.16 | 0.055 | F | 0/15 | 1/15 | 1 | 0 |
| Paulina, slower first sum | 0.16 | 0.055 | G | 4/15 | 4/15 | 1 | 1 |
| Paulina, slower first sum | 0.19 | 0.055 | H | 6/15 | 5/15 | 0 | 1 |

All eight quiet controls passed. All 120 noisy prompts reached the test recognizer with zero extra submissions. Exact match normalizes case, accents, punctuation, the plus symbol and fixture digits. It is stricter than a correct answer. The probe bypasses reply generation and cannot certify barge-in or response latency.

Under intense noise at standard speed and gain, exact matches increased from 12/60 to 15/60. One previously correct turn was lost. In runs E and F the raw transcript contained the expected arithmetic expression in 4/26 noisy sums and the filtered transcript in 3/26. Slowing the two-plus-two fixture did not recover any of its ten noisy repetitions across G and H. Keep the filter out of the normal app. Test capture quality before acting on uncertain speech. Retain the original interruption path and repeat with human speakers.

### M58 · When to ask for a repeat

Two additional five-turn room runs used the unguarded 1.6 test UI, one quiet opening and four loud prompts each. At normal speed 2/5 starts passed. The story failed to start correctly, so the stop was never exercised. With a slower two-plus-two fixture 3/5 starts passed. The app held playback after 324 ms and cancelled after 1.275 s from the beginning of the stop command, with no restart. It missed the following sum. Both runs had zero extra submissions. Noise alone also caused errors without an interruption.

The optional clarity build flags a low-contrast window before a Personal request reaches the answer engine. It compares earlier 32 ms frame energy to the lower median of the last six quiet frames. Only windows with a background of at least 120 RMS in 16-bit samples are evaluated. Four earlier frames at least 10 dB above that estimate are sufficient to pass. This is a rough capture check. A speech pause or nonstationary noise can skew the estimate.

The public probe measured the flag and raw recognition on the same live input. Each row excludes one passing quiet control. All 48 prompts including controls were detected with zero extras.

| Synthetic voice | Background gain | Raw exact | Flagged mismatches | Flagged exact matches |
|---|---:|---:|---:|---:|
| Mónica | 0.055 | 0/15 | 15 | 0 |
| Paulina | 0.012 | 15/15 | 0 | 0 |
| Paulina | 0.055 | 5/15 | 10 | 5 |

**Decision.** Keep both experiments off by default. The clarity check separated the tested noise levels but would have rejected every loud turn, including five correct transcripts. It cannot certify individual words. Reduce competing sound at capture first. Test a close microphone and independent noise source with human speakers before selecting a production policy. The same speakers produced the synthetic voice and background here.

**Verification.** The opt-in UI test used a stub audio device. A low-contrast input triggered a visible retry in spoken and written modes without consuming a turn or playing audio. The next clear synthetic sum returned four. The UI test did not use the physical microphone. The separate room probe did. Fourteen signal checks passed. Mean check time on a synthetic 2.56 s window was about 27 microseconds across 5,000 iterations. This measures the check alone. The spectral filter passed bounds and unity reconstruction tests with address and undefined behavior sanitizers. The default source build passed local signature verification, loopback bind denial and rejection of three malformed recognizer frames.

## Roadmap

| Priority | Next experiment | Acceptance evidence |
|---|---|---|
| P0 | Compare a real terminal with the event stream through a slow command, a question, an approval, a plan and disconnection. | Timestamped, redacted transition ledger. Zero false completions, wrong targets, duplicate sends or silent approvals. Mark invisible prompts explicitly. |
| P0 | Test a human speaker, competing voices, background speech and Lola's own playback. | Measure dropped words, unintended interruptions, false accepts and false rejects separately. Any unintended action blocks hands-free release. Keep sensitive actions manual. |
| P0 | Audit the connected build from a clean installation. Test modified assets, offline operation, private data handling and loss of the local channel. | Record binary inventory, observed connections by process, rejected actions and remaining permissions. Never infer offline operation of Codex from local speech processing. |
| P1 | Replay the same 24 turns cold and warm, with and without interpretation. | Record p50/p95 from end of speech to first audible sample, stop latency, CPU time, peak RSS per process, disk footprint and correctness. Separate service wait from local latency. |
| P1 | Repeat with long histories, simultaneous sessions, restart and a delayed history write. | Confirm the selected thread and turn for every result. Preserve uncertainty when evidence is missing. |
| P2 | Prepare a reproducible distribution. | Clean-machine setup, compatible service versions, model licenses, rollback and passing test evidence linked to the released revision. |

### How to extend this document

Keep IDs stable. For a new use case, add a requirement, a failure example and a corresponding test before changing the implementation. Update diagrams when state transitions or trust boundaries change. Keep raw traces private. Publish only synthetic fixtures and aggregate measurements. Carry unresolved failures forward until the same scenario passes on a named build.

| Date / revision | Build and environment | Change and rationale | Evidence | Open issue / next check |
|---|---|---|---|---|
| 2027-01-01 / 0.1 | Local session prototype, motor manifest prefix `55fc9f2f993b`, macOS | Separate live activity from history to prevent stale success reports. | S01–S07, C01 and read-only service probe | Repeat the complete real voice loop and compare terminal-only prompts. |
| 2027-01-01 / 0.2 | Local MLX lab on M1 Pro | Compare Qwen and both Gemma sizes, with and without prefix reuse. Client unchanged. | M01–M04, 600 timed answers, router replay | Repeat on changing histories and live audio before rollout. |
| 2027-01-01 / 0.3 | Local block cache, manifest prefix `14fcadaef3cb` | Reuse only complete Qwen blocks. | M05–M08, 132 text pairs and 24 streaming pairs | Human voice and pressure events remain open. |
| 2027-01-01 / 0.4 | Local adaptive build, manifest `e2659f38f5d9` | Tiered sleep and bounded local workers | M09–M11 | Cold wake cost, extended stress and real-device checks remain open. |
| 2027-01-01 / 0.5 | Adaptive motor `e2659f38f5d9` and an instrumented voice client | Physical speaker and microphone test with synthetic speech, background noise and overlap | M12–M14 | Repeat with human speakers, independent noise sources and battery power. |
| 2027-01-01 / 0.6 | Local acoustic candidate, motor `e2659f38f5d9` | Spectral filtering, aligned echo subtraction and clarification gate | M15–M17 | Repeat with independent human speech before hands-free deployment. |
| 2027-01-01 / 0.7 | Optional native audio client and private meeting listener | Apple voice processing and split-source meeting detection | M19–M21 | Validate real near-end speech and an actual call. |
| 2027-01-01 / 0.8 | Separate macOS meeting advisor | Route filtered findings to an ephemeral Codex thread and display suggestions in place | M22–M24 | Validate with consenting speakers on a real call. |
| 2027-01-01 / 0.9 | Meeting advisor for macOS | Repair high-level audio, trim ASR CPU and support corrections, filters and local fallback | M25–M28 | Human meetings, long queues, latency variance and peak memory. |
| 2027-01-01 / 1.0 | Unified Lola for macOS, local build | Consolidate five entry points, gate session access and release ASR memory on exit | M29–M32 | Validate real room audio and end-to-end human decisions. |
| 2027-01-01 / 1.1 | Unified Lola on Apple Silicon | Share audio conversion, reuse buffers and filters, stop idle polling | M33–M36 | Measure false interruptions with human speakers. |
| 2027-01-01 / 1.2 | Personal on Apple Silicon | Reversible playback and adaptive pauses using the existing recognizer | M37–M40 | Check human voices and false recoveries in a real room. |
| 2027-01-02 / 1.3 | Personal on Apple Silicon | Bounded continuation, scrollable replies, single local ASR and longer stop commands | M41–M44 | Repeat with human speakers and overlapping speech. |
| 2027-01-02 / 1.4 | Personal on Apple Silicon | Reuse identical recognition windows and measure first audio | M45–M48 | Check human voices, stops under load and competing speech. |
| 2027-01-02 / 1.4 + 1.5 trial | Personal on Apple Silicon | Test first-generation latency and bounded replay | M49–M52 | Recheck cold outliers, human voices and energy on battery. |
| 2027-01-02 / 1.4 + 1.6 trial | Personal on Apple Silicon | Reuse immutable prompt state and classify playback interruptions | M53–M56 | Repeat with human voices and varied room acoustics. |
| 2027-01-02 / 1.6 acoustic study | Local recognition probe | Compare signal processing on identical microphone captures | M57 | Check capture quality before acting. |
| 2027-01-02 / 1.6 clarity trial | Personal | Measure false rejections and test visible retry | M58 | Keep disabled and validate with human speakers. |
