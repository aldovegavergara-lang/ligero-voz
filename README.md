# Ligero Voz

**Un laboratorio de voz en español para Apple Silicon.** Prueba si un agente recuerda una corrección, cuánto tarda en responder y qué ocurre cuando le hablas encima. Los modelos se ejecutan en tu Mac.

[Probar en texto](#en-un-minuto) · [Instalar voz](docs/instalacion.md) · [Ver diagramas](docs/arquitectura.md) · [Consultar resultados](docs/mediciones.md) · [Descargar v0.1.0](https://github.com/aldovegavergara-lang/ligero-voz/releases/tag/v0.1.0)

## En un minuto

Con Python 3.10 o posterior, desde la carpeta del proyecto. Esta demo usa reglas en español y no requiere modelos, paquetes adicionales ni una cuenta.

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

```text
Entendido, el paseo es el miércoles.
Ya, entonces el viernes.
El viernes.
En el parque.
No me lo dijiste.
A las diez.
```

El cambio de día conserva el lugar. La hora queda sin definir hasta que se aporta un dato. Para preguntas abiertas se necesita la [instalación completa](docs/instalacion.md).

## Sigue el recorrido de una frase

```mermaid
flowchart LR
    A["Texto"] --> C{"¿Bastan las reglas?"}
    B["WAV local"] --> V["Silero · voz"] --> W["Whisper Small"] --> C
    C -->|Sí| R["Hechos y cálculo"]
    C -->|No| Q["Qwen3.5 · 4B · MLX"]
    R --> T["Respuesta escrita"]
    Q --> T
    T -->|Ensayo| L["Pocket TTS · Lola"]
    L --> P["PCM 24 kHz en memoria"]
    V -.->|Interrupción durante el ensayo| L
```

| Para qué sirve | Qué se obtiene |
|---|---|
| Conversar por escrito | Hasta 24 turnos. Qwen se carga cuando las reglas dejan de bastar. |
| Hacer una pregunta por audio | Un WAV local de hasta 29 segundos entra y la respuesta sale por texto. |
| Medir la voz | Una conversación sintética de 24 turnos, cuatro interrupciones y una repetición del resumen para un quinto corte. |
| Revisar lo que ocurre | Un JSON con las respuestas, latencia por turno, muestras de audio, CPU y memoria estimada. |

El ensayo produce audio en memoria. El proyecto no abre el micrófono, reproduce por altavoz ni realiza llamadas. Las voces de entrada se generan localmente. No se distribuyen grabaciones de conversaciones.

## Resultados que se pueden revisar

**La misma pregunta puede cambiar de resultado al cambiar la voz.** En un MacBook Pro M1 Pro, el mismo guion dio estos resultados con dos interlocutoras sintéticas. Lola generó las respuestas en ambos ensayos.

| Voz de entrada | Turnos que pasaron los criterios | Mediana | Bajo un segundo | Cortes confirmados |
|---|---:|---:|---:|---:|
| Paulina, opción de macOS | 24/24 | 766 ms | 21/24 | 5/5 |
| Lola, opción por defecto | 19/24 | 560 ms | 23/24 | 5/5 |

En el ensayo más rápido, el agente perdió un ingrediente y confundió el transporte. Puedes revisar las [48 respuestas](docs/resultados.json) y repetir el guion en tu equipo.

La latencia termina cuando el motor entrega las primeras muestras audibles. Una conversación por micrófono, altavoz o teléfono añade otras demoras. El [informe](docs/mediciones.md) incluye el método, las respuestas y los turnos que fallaron.

## Qué incluye la descarga

- **Código fuente** con demo, coordinador, detector, reglas, adaptadores nativos en Rust y controles de integridad.
- **Paquete para macOS arm64** con intérprete privado, bibliotecas, aceleración Metal, detector y motores nativos. La instalación de voz requiere los [modelos por separado](docs/instalacion.md).
- **Documentación técnica** con [cuatro diagramas](docs/arquitectura.md), [límites de seguridad](SECURITY.md) y [procedencia de componentes](THIRD_PARTY.md).

### Pruebas sin modelos

```bash
python3.12 -I -B -m unittest discover -s tests
```

Esta edición es experimental. La distribución tiene firma local ad hoc. Antes de trabajar con información sensible, revisa la [frontera de confianza](SECURITY.md).
