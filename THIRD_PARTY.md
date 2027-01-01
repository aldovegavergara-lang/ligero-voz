# Procedencia y distribución

Este repositorio publica código y resultados para inspección. Los componentes de terceros conservan sus propias condiciones. Esta versión no añade una licencia general para el código original.

| Componente | Procedencia y cambios |
|---|---|
| Pocket TTS | [Kyutai](https://github.com/kyutai-labs/pocket-tts). Adaptación Rust local para texto por tubería, cancelación y vocabulario JSON. [Aviso MIT](native/rust/LICENSE). |
| Tokenización | [Hugging Face Tokenizers](https://github.com/huggingface/tokenizers). Adaptador Rust mínimo. Las versiones y características están fijadas en los dos proyectos Cargo. |
| Reglas en español | [num2words](https://github.com/savoirfairelinux/num2words), versión 0.5.14. Se incluye una selección de fuentes que expone la variante española. [LGPL](licenses/num2words-LGPL.txt). |
| Voz y texto | [MLX](https://github.com/ml-explore/mlx), [MLX LM](https://github.com/ml-explore/mlx-lm), [CTranslate2](https://github.com/OpenNMT/CTranslate2) y [faster-whisper](https://github.com/SYSTRAN/faster-whisper). Se redujeron módulos y dependencias. El parche de MLX se encuentra en native/. |
| Detector | [Silero VAD](https://github.com/snakers4/silero-vad). Parámetros derivados del ONNX distribuido en Pipecat 1.4.0, con inferencia local en NumPy. [Licencia de Silero](https://github.com/snakers4/silero-vad/blob/master/LICENSE). |
| Guion y audio | El guion es sintético. La instalación genera el audio de ensayo en memoria. Whisper, Qwen, la voz Lola y el modelo de síntesis se obtienen por separado con las condiciones de sus respectivos autores. |

El archivo nativo contiene su directorio de licencias, incluidos avisos de Python, NumPy, bibliotecas de inferencia y dependencias Rust. Incluye un intérprete reducido, módulos Python, bibliotecas arm64, kernels Metal, el detector y ejecutables compilados. Las fuentes incluidas permiten revisar adaptadores y cambios propios. La compilación reproducible de todo el entorno desde cero queda pendiente.

## Para revisar el código nativo

- `native/inicio.c` restringe el intérprete a las rutas previstas. `native/pre.c` se compila al instalar con una lista de huellas generada localmente.
- `native/lex` expone la biblioteca de tokenización. `native/rust` recibe texto y genera muestras o una confirmación de corte.
- `native/mlx-0.33.0.patch` documenta los cambios sobre MLX. Los demás módulos reducidos están en el archivo de ejecución de la versión.
- Los comandos siguientes requieren un toolchain Rust y dependencias disponibles en la caché local.

```bash
cargo build --locked --offline --release --manifest-path native/lex/Cargo.toml
cargo build --locked --offline --release --features accelerate --manifest-path native/rust/Cargo.toml
```
