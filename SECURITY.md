# Seguridad y límites de confianza

**Estado experimental.** Usa datos sintéticos o de bajo riesgo. Antes de un despliegue crítico, valida el sistema anfitrión, la distribución de los modelos, la firma del software y la salida de tráfico desde un punto de observación independiente.

## Qué cubre el diseño

- Las descargas se hacen por separado. El instalador consume archivos locales y comprueba sus huellas. El motor usa tuberías de proceso y no necesita un servidor HTTP ni una clave de API.
- Se eliminó el soporte de descarga del adaptador de tokenización. La variante de MLX de la distribución desactiva componentes distribuidos. La configuración de Pocket usa archivos locales y una voz fija.
- El lanzador vacía las variables de entorno heredadas para el motor, desactiva volcados de núcleo en los procesos Python y crea un temporal privado. Dos perfiles de macOS restringen red, escrituras, ejecución y acceso a determinados servicios. Las reglas de lectura dependen del modo.
- El verificador nativo controla el árbol de ejecución previo a Python. Después se contrasta el inventario completo. Las entradas WAV se abren dentro del aislamiento y se validan por nombre, propietario, permisos, enlaces, formato y tamaño.
- El modo de ensayo utiliza un guion inventado. El monitor conserva las respuestas sintéticas y datos de rendimiento en el archivo que elijas.

## Qué sigue fuera

Los perfiles parten de permisos generales con denegaciones específicas. Se permite el acceso a servicios del sistema necesarios para Metal y a ciertos metadatos. El intérprete y bibliotecas nativas conservan carga dinámica. El aislamiento depende de macOS y de la disponibilidad de sandbox-exec. La demo, los comandos de desarrollo, el instalador y el monitor son programas del anfitrión.

Las firmas ad hoc y las huellas incluidas permiten detectar cambios, pero el propietario de los archivos puede reemplazar también los verificadores. Conservar las huellas fuera del equipo mejora la comparación. Las actualizaciones de verificador y manifiesto se hacen en dos pasos. Una interrupción puede impedir el arranque.

La terminal puede conservar texto y nombres de archivos. El WAV de entrada permanece en disco. Un cierre forzado puede dejar temporales. Las reglas reconocen expresiones concretas y el modelo generativo puede equivocarse. No conectes sus respuestas directamente a acciones sensibles.

## Informes

Para errores sin información sensible, abre un issue con la versión, el entorno y un ejemplo inventado. No publiques grabaciones, credenciales, rutas personales ni datos de otras personas. Para hallazgos delicados utiliza un canal privado del mantenedor antes de compartir detalles.
