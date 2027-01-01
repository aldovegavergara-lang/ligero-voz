# Benchmark results and failure analysis

[Home](../README.md) · [All 48 responses](resultados.json) · [Scoring rules](../tests/funcional.py)

A MacBook Pro with an M1 Pro chip ran the [same script](../app/guion.json) with two synthetic callers. The speaker plans an outing, changes the day and time, revises the food list, asks a multiplication question, and requests a summary. The language model receives the audio transcript. The original script supplies only the caller's speech.

| Metric | Paulina → Lola | Lola → Lola |
|---|---:|---:|
| Turns passing content checks | 24/24 | 19/24 |
| Median time to first audio | 766 ms | 560 ms |
| 95th percentile, nearest rank | 1,594 ms | 696 ms |
| Responses under one second | 21 | 23 |
| Estimated peak aggregate memory | 4.12 GiB | 4.10 GiB |
| Total CPU time | 64.4 s | 80.7 s |
| Interruption times on turns 3, 10, 14, and 20 | 182, 141, 147, 153 ms | 143, 147, 139, 151 ms |
| Interruption during a fresh synthesis of the summary | 283 ms | 247 ms |

## Five failures with Lola as the caller

| Turn | What happened |
|---|---|
| 7 | The destination came back as “la play,” an incomplete rendering of “la playa” (the beach). |
| 15 | The agent left bread off the food list. |
| 16 | It answered 64 when asked for seven times eight. |
| 23 | The caller said “vamos en tren” (we're taking the train). The agent replied “vamos a entrar” (we're going inside). |
| 24 | The summary carried earlier mistakes forward, including the incomplete destination and missing bread. |

The logs cannot establish which errors came from transcription and which came from the language model. The checks look for expected words and reject some superseded facts. A passing turn can still contain inaccuracies. This scenario was used to tune the rules. Independent tests with different speakers, accents, background noise, and natural pauses are still needed.

## Interpreting the measurements

- Each voice ran once during packaging. Other installation tasks ran on the Mac during part of the test. The results cannot isolate the effect of voice choice.
- Timing starts at the end of the input buffer and stops when synthesized samples first exceed the amplitude threshold. Trailing silence can vary. Startup time and caller audio generation are excluded.
- CPU time sums work across observed processes and excludes the GPU. The Lola run generates caller audio during the benchmark. The Paulina run uses audio prepared at install time. Sampled memory estimates can count shared resources more than once.
- Four tests interrupt a long control phrase. The fifth interrupts a new synthesis of the summary. Each test requires partial audio, a cancellation acknowledgment, and fewer samples than the uninterrupted control. The engine speaks again after cancellation.
- The monitor observed no sockets during these runs. Sampling can miss activity between observations. See [security limits](../SECURITY.md).

## Repeating the benchmark

After [installation](instalacion.md), run this from the repository root.

```bash
python3.12 -I -B tools/medir.py resultado ../mi-ligero/iniciar
```

The monitor saves the JSON before its final checks. It exits with an error if content checks fail, interruptions are incomplete, or network observations need review. With the default voice, a completed run can still report a regression. Inspect `report.errors` and `answer.rows` to locate the affected turns.

The [published results](resultados.json) retain the original Spanish field names and responses. `voz` identifies the caller, `fallos` lists failed turns, `mediana` gives median latency in milliseconds, `rapidas` counts responses under one second, and `cortes` lists interruption times in milliseconds. Each entry in `resp` pairs a turn number (`turno`) with its response (`respuesta`) and latency (`ms`).
