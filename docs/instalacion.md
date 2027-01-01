# Instalación de voz en Apple Silicon

[Inicio](../README.md) · [Arquitectura](arquitectura.md) · [Seguridad](../SECURITY.md)

## Requisitos

- Mac arm64 con Metal. La prueba de esta edición se hizo en un M1 Pro con macOS 26. El paquete nativo es experimental y tiene firma ad hoc local. No está notarizado.
- Python 3.12 para la instalación, herramientas de línea de comandos de Xcode para compilar el verificador, y `/usr/bin/sandbox-exec`. La ejecución posterior usa un intérprete privado.
- Un volumen local con espacio para los originales y otra copia preparada de unos 3,14 GiB. Elige el destino definitivo. Si lo mueves, vuelve a instalar en una carpeta nueva.

La demo de reglas solo necesita Python 3.10 o posterior. Usa `python3 -I -B demo.py` desde la raíz del código.

## Descargas previas

En la [versión v0.1.0](https://github.com/aldovegavergara-lang/ligero-voz/releases/tag/v0.1.0) están el archivo de fuentes y `ligero-runtime-macos-arm64.tar.gz`. Deja el archivo del runtime sin descomprimir junto a la carpeta del código. Comprueba las versiones y condiciones de los modelos en sus páginas de origen. Los enlaces son para la preparación manual. El instalador y los motores no descargan archivos.

Prepara una carpeta local `modelos` junto a la carpeta del código. Conserva los nombres de destino exactos.

| Origen fijado | Archivos del origen | Carpeta de destino |
|---|---|---|
| [Whisper Small de SYSTRAN](https://huggingface.co/Systran/faster-whisper-small/tree/536b0662742c02347bc0e980a01041f333bce120) | model.bin, config.json, tokenizer.json, vocabulary.txt | modelos/small/ |
| [Qwen3.5 4B MLX 4 bits](https://huggingface.co/mlx-community/Qwen3.5-4B-MLX-4bit/tree/32f3e8ecf65426fc3306969496342d504bfa13f3) | model.safetensors, tokenizer.json | modelos/qwen/ |
| [Pocket español · modelo](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/tree/1e08e6a23401048648a9fdcfde2f89348215c2a7/languages/spanish) | languages/spanish/model.safetensors | modelos/voice/ |
| [Pocket español · vocabulario](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/tree/4e1e0a3e611c51c0b4ed8174fc10f32a54644303/languages/spanish) | languages/spanish/tokenizer.json | modelos/voice/ |
| [Lola · voz fija](https://huggingface.co/kyutai/pocket-tts-without-voice-cloning/tree/0fc18535ef60b43603130f82832a2b6dbbe6b04b/languages/spanish/embeddings) | languages/spanish/embeddings/lola.safetensors | modelos/voice/ |

Usa archivos normales, sin enlaces simbólicos ni archivos pendientes de sincronizar. El instalador compara los SHA-256, usa la configuración de texto incluida y copia los tensores requeridos. Los archivos `*-layout.json` describen nombres, tipos, dimensiones y posiciones. No contienen parámetros numéricos del modelo. Se acepta también el formato ya recortado cuyas huellas están en [models.json](../tools/models.json). La instalación se probó con copias locales de los pesos ya preparados. La conversión desde los pesos completos requiere las revisiones exactas de la tabla.

## Instalar y verificar

Ejecuta desde la raíz del código fuente en una cuenta sin privilegios especiales. Los comandos suponen que el destino todavía no existe.

```bash
runtime="../ligero-runtime-macos-arm64.tar.gz"
shasum -a 256 "$runtime"
cat tools/runtime.sha256
python3.12 -I -B tools/instalar.py "$runtime" ../modelos ../mi-ligero
../mi-ligero/iniciar --check
```

El instalador comprueba la huella del paquete, prepara el directorio, compila el control previo y ejecuta la autoprueba. Si falla, retira únicamente el directorio nuevo. Ante una advertencia de macOS, revisa procedencia, firma y política de tu sistema antes de continuar. No desactives las protecciones del sistema.

## Usar

```bash
../mi-ligero/iniciar --texto
```

Escribe una pregunta por línea. La sesión admite 24 turnos, con un máximo de 512 caracteres por línea. Termina con `/salir`. Los hechos se guardan en memoria durante esa sesión.

Para obtener una respuesta escrita a un WAV, usa PCM mono, 16 kHz, 16 bits, cabecera canónica de 44 bytes y entre 64 ms y 29 s. La carpeta privada audio admite archivos del propietario, de un solo enlace y con modo 0400 o 0600. Usa un nombre sencillo sin espacios ni rutas.

```bash
install -m 600 pregunta.wav ../mi-ligero/audio/pregunta.wav
../mi-ligero/iniciar --wav pregunta.wav
```

El archivo permanece en esa carpeta hasta que lo retires. Para el ensayo de voz sintética y la prueba de aislamiento ejecuta lo siguiente.

```bash
python3.12 -I -B tests/aislamiento.py ../mi-ligero
python3.12 -I -B tools/medir.py resultado ../mi-ligero/iniciar
```

El monitor escribe `resultado.json`. Si falla un criterio de contenido, revisa el número de turno y la respuesta en el JSON. Si usaste la misma voz para generar y contestar, algunos turnos pueden fallar. El modo sin argumentos de `iniciar` ejecuta el mismo ensayo sin el monitor y devuelve JSON por stdout.

## Mantenimiento

El entorno usa rutas privadas y una lista de archivos sellada. Para cambios deliberados en una instalación propia, revisa el diff, la procedencia y la huella antes de usar `python3.12 -I -B ../mi-ligero/sellar.py`. El mantenimiento solicita autenticación local del propietario. Ante cambios inesperados, conserva la evidencia y reinstala desde una fuente confiable.

## Comparar voces de entrada

Por defecto, Lola interpreta tanto al interlocutor como al agente. Si ya tienes la voz Paulina disponible en tu Mac, puedes generar las entradas de prueba al instalar en otro destino.

```bash
python3.12 -I -B tools/instalar.py "$runtime" ../modelos ../ligero-paulina --paulina
python3.12 -I -B tools/medir.py resultado-paulina ../ligero-paulina/iniciar
```

En este modo se ejecuta `say` durante la preparación con la red denegada al proceso. Se crean 25 fragmentos sintéticos en el directorio privado del ensayo. Se verifica su formato y se incluyen en el inventario. La respuesta del agente sigue usando Lola. Si falta Paulina, omite la opción. No se incluye audio generado por las voces del sistema en la distribución.
