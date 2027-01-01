# Security and trust boundaries

**Experimental release.** Use synthetic or low-risk data. Before a critical deployment, verify the host, model supply chain, and code signatures. Monitor outbound traffic from an independent system.

## Controls in the full runtime

- The offline kit includes the runtime and prepared models. The installer reads local files and checks their hashes. The engines communicate through pipes and need no HTTP server or API key.
- The tokenizer adapter has no download support. The bundled MLX build disables distributed backends. Pocket TTS uses local files and a fixed voice.
- The launcher clears inherited environment variables for the engine and creates a private temporary directory. The Python processes disable core dumps. Two macOS sandbox profiles restrict networking, writes, process execution, and access to selected services. Read permissions depend on the mode.
- A native verifier checks the runtime tree before Python starts. The Python verifier then checks the full inventory. The runtime opens WAV files inside the sandbox and validates the filename, owner, permissions, link count, format, and size.
- The benchmark uses a fictional script. Its monitor saves synthetic responses and performance data to the output file you specify.

## Limits

The profiles start with broad permissions and apply specific denials. They allow access to system services required by Metal and to some file metadata. The interpreter and native libraries retain dynamic loading capabilities. Isolation depends on macOS and the availability of `sandbox-exec`. The standalone demo, development commands, installer, and monitor run as host tools outside the engine sandbox.

Ad hoc signatures and bundled hashes help detect changes. An account that owns the files can also replace the verifiers. Keep an independent copy of the hashes off the machine for comparison. Maintenance updates the verifier and manifest in separate steps. An interruption between those steps can prevent startup.

Your terminal may retain text and filenames. WAV input stays on disk. Forced termination can leave temporary files behind. The rules recognize specific phrases, and the generative model can make mistakes. Keep sensitive actions under human control.

## Reporting an issue

For routine bugs, open an issue with the version, environment, and a synthetic example. Keep recordings, credentials, personal paths, and other people's data out of public reports. For sensitive findings, contact the maintainer privately before sharing details.

## Hands-free app

Opening the app requests microphone access and starts listening when authorized. The audio path uses local pipes and in-memory playback. The UI displays recognized speech and answers. Pause or quit before discussing sensitive material. Turn discard changes the conversation context and does not guarantee secure memory erasure. Bystanders and speaker output can affect recognition.

The Swift client launches the adjacent engine before applying its own network denial through the deprecated macOS sandbox_init API. It exits if that restriction fails. The UI is outside the engine's filesystem policy. Protect the entire installation directory, including the launcher and adjacent motor directory. The local Rust build is trusted input to the seal. An ad hoc code signature cannot establish the author's identity. These controls do not cover the operating system, build tools, or other apps.
