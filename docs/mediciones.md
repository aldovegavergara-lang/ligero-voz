# Qué se midió y qué salió mal

[Inicio](../README.md) · [Ver las 48 respuestas](resultados.json) · [Leer los criterios](../tests/funcional.py)

Un MacBook Pro M1 Pro ejecutó el [mismo diálogo](../app/guion.json) con dos voces de entrada. El guion organiza un paseo, cambia el día y la hora, corrige la lista de alimentos, intercala una multiplicación y pide un resumen. El modelo recibe la transcripción del audio. Las frases originales solo se usan para generar el audio de entrada.

| Medida | Paulina → Lola | Lola → Lola |
|---|---:|---:|
| Criterios de contenido | 24 de 24 | 19 de 24 |
| Mediana del tiempo hasta las primeras muestras | 766 ms | 560 ms |
| Percentil 95 por rango | 1.594 ms | 696 ms |
| Respuestas bajo un segundo | 21 | 23 |
| Pico de memoria agregado estimado | 4,12 GiB | 4,10 GiB |
| Tiempo de CPU acumulado | 64,4 s | 80,7 s |
| Cortes en los turnos 3, 10, 14 y 20 | 182, 141, 147 y 153 ms | 143, 147, 139 y 151 ms |
| Corte de una nueva síntesis del resumen | 283 ms | 247 ms |

## Cinco fallos que importan

Con Lola como entrada, el turno 7 terminó en «la play». En el 15 faltó el pan. El 16 dio sesenta y cuatro para siete por ocho. En el 23, «vamos en tren» recibió «vamos a entrar». En el 24, el resumen arrastró errores anteriores. El registro no basta para atribuir cada fallo al reconocimiento o al modelo de lenguaje.

El ensayo comprueba palabras esperadas y descarta algunos datos sustituidos. Una coincidencia no garantiza una respuesta correcta en todos sus matices. Las reglas se ajustaron durante el desarrollo con este escenario. Faltan pruebas independientes con distintas personas, ruido, acentos y pausas naturales.

## Cómo leer los números

- Se hizo una corrida por voz durante la preparación del paquete. Hubo otras tareas de instalación en la Mac durante parte de la prueba. No son estimaciones de la diferencia causal entre voces.
- Se mide desde el final del búfer de entrada hasta la disponibilidad de las primeras muestras que superan el umbral del sintetizador. El silencio final de las entradas puede variar. El tiempo de arranque y el de generar la voz de entrada quedan fuera de esa cifra.
- La CPU agrega trabajo de los procesos observados y excluye la GPU. El ensayo con Lola genera la entrada en la misma ejecución. Paulina prepara las entradas antes del ensayo. La memoria se estima por muestreo y puede contar recursos compartidos más de una vez.
- Cuatro pruebas interrumpen una frase larga de control. La quinta vuelve a sintetizar el resumen. Cada una exige audio parcial, acuse de cancelación y menos muestras que en la síntesis completa. El motor vuelve a hablar después del corte.
- El monitor no observó sockets en estas corridas. El muestreo no demuestra ausencia absoluta de comunicaciones. Consulta los [límites](../SECURITY.md).

## Repetir

Tras [instalar](instalacion.md), ejecuta desde la raíz del repositorio.

```bash
python3.12 -I -B tools/medir.py resultado ../mi-ligero/iniciar
```

Se guarda el JSON antes de comprobar los criterios finales. El monitor devuelve un estado de error ante fallos de contenido, cortes incompletos o resultados de red que requieran revisión. Con la voz por defecto es posible recibir un error de regresión con el ensayo completo. Inspecciona `report.errors` y `answer.rows` para localizarlo.
