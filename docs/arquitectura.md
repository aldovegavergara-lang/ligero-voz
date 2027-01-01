# Del turno al primer sonido

[Inicio](../README.md) · [Instalación](instalacion.md) · [Mediciones](mediciones.md)

## 1. Tres recorridos y sus costes

La demo usa exclusivamente el módulo de reglas. En la instalación completa, cada ejecución inicia una sesión. La voz del ensayo se sintetiza en la misma Mac. El modo WAV procesa un archivo y termina.

```mermaid
flowchart TD
    CLI["iniciar · zsh"] --> Gate["Verificación y sandbox"]
    Gate --> Session["sesion.py · grupo de procesos"]
    Session -->|--texto| T["Texto · 24 turnos como máximo"]
    Session -->|--wav| W["audio/ · un nombre simple"]
    W --> F{"¿Propietario, tamaño y PCM válidos?"}
    F -->|No| E["Rechazo sin transcripción"]
    F -->|Sí| V{"Silero detecta voz"}
    V -->|No| E
    V -->|Sí| ST["Whisper Small · CPU int8"]
    T --> R["Operaciones y memoria de hechos"]
    ST --> R
    R --> D{"¿Respuesta determinada?"}
    D -->|Sí| O["Texto por stdout"]
    D -->|No| M["Carga MLX y recupera turnos pendientes"]
    M --> Q["Qwen3.5 4B · 4 bits"]
    Q --> O
    Session -->|Sin argumentos| B["piloto.py · ensayo de conversación"]
    B --> I["Guion sintético → Pocket TTS → PCM 16 kHz"]
    I --> VA["Silero · bloques de 32 ms"]
    VA --> ASR["Whisper Small · una pasada por intento"]
    ASR --> LM["Reglas y Qwen con caché por turno"]
    LM --> OUT["Pocket TTS · Lola · PCM 24 kHz"]
    OUT --> J["Primer audio, cortes y respuestas en JSON"]
```

**Lectura del diagrama.** La carga diferida de Qwen solo corresponde a las entradas escritas y WAV. El ensayo calienta los tres motores y mantiene procesos residentes durante la conversación. En texto, después de la primera pregunta abierta, Qwen sigue cargado hasta cerrar la sesión.

## 2. Hablar durante una respuesta

El coordinador consume PCM del sintetizador y escucha el audio sintético entrante a ritmo real. El reloj comienza al suministrar ese audio. La detección y el acuse del motor se miden por separado.

```mermaid
sequenceDiagram
    autonumber
    participant P as Coordinador Python
    participant V as Silero
    participant R as Lector Rust
    participant S as Pocket TTS
    P->>R: Longitud u32 LE + texto UTF-8
    R->>S: Trabajo y bandera de cancelación propia
    S-->>P: Longitud + primer bloque PCM
    loop Cada 32 ms hasta detectar voz
        P->>V: 512 muestras mono a 16 kHz
        V-->>P: Estado de voz
    end
    Note over P,V: SPEAKING termina el intervalo de detección
    P->>R: Longitud cero por la misma tubería
    R->>S: AtomicBool activa el corte
    S->>S: Interrumpe generación y omite nuevos bloques
    S-->>P: 0xffffffff tras salir del generador
    Note over P,S: El acuse termina el intervalo de cancelación
    P->>P: Verifica que se emitió menos audio que en el control
    P->>R: Siguiente frase en el mismo proceso
```

El protocolo usa enteros de 32 bits en orden little endian. A la salida, cero indica fin normal y el máximo de u32 indica cancelación. Una respuesta ya entregada al dispositivo de sonido necesitaría una segunda operación para vaciar la cola del reproductor. Este ensayo termina antes de esa frontera.

## 3. Evitar que una pausa cambie los hechos

```mermaid
stateDiagram-v2
    [*] --> Escucha
    Escucha --> Voz: Silero confirma habla
    Voz --> Pausa: Baja la probabilidad
    Pausa --> Voz: Continúa antes del anticipo
    Pausa --> Provisional: Tres bloques de pausa
    Provisional --> Descartado: Vuelve la voz
    Descartado --> Voz: Ignora el candidato anterior
    Provisional --> Cerrado: Detector en QUIET
    Cerrado --> Respuesta: Identificador del intento vigente
    Respuesta --> Escucha: Conserva la clave aceptada
    Escucha --> [*]: Fin de sesión
```

El detector usa 19 bloques consecutivos sin habla para cerrar un turno. Tras los primeros tres bloques de pausa se puede empezar a transcribir. En una reanudación se invalida la clave de ese intento. El proceso de lenguaje trabaja con una copia de la caché y los hechos confirmados. Solo promueve el candidato cuando recibe su clave aceptada. Una transcripción descartada puede haber consumido CPU. El identificador evita incorporarla al siguiente turno.

## 4. Qué se comprueba antes de iniciar

```mermaid
flowchart TD
    A["Paquete local y modelos aportados por el usuario"] --> B["Comprobar SHA-256 del runtime y modelos"]
    B --> C["Copiar solo tensores previstos y comprobar resultado"]
    C --> D["Inventario de app, entorno y lanzador"]
    D --> E["Compilar previo con huellas y recuento de env"]
    E --> F["iniciar · entorno limpio y temporal privado"]
    F --> G["Sandbox de comprobación · sin red ni escritura"]
    G --> H{"previo verifica entorno y manifiesto"}
    H -->|Error| X["Detener"]
    H -->|Correcto| I["runner.py calcula el inventario completo"]
    I --> K{"¿Coincide?"}
    K -->|No| X
    K -->|Sí| L["Segundo sandbox según modo"]
    L --> M["Ejecución local con acceso limitado"]
    M --> N["Cierre del grupo y limpieza normal"]
```

El verificador nativo se ejecuta antes del intérprete privado en cada arranque. Instalación y mantenimiento son operaciones separadas. La huella inicial depende de la confianza en la descarga y en el equipo que la compila. Consulta [los límites de seguridad](../SECURITY.md).
