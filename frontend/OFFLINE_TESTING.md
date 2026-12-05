# Validación del encolado offline en Android

La cola offline utiliza Supabase Auth para identificar al usuario y Render para
previsualizar cuando se recupera la conexión. No ejecuta el modelo en el móvil.
Solo está activa en Android, con `AUTH_MODE=supabase` y `API_BASE_URL` definida.

## Verificaciones automatizadas

- `flutter test --no-pub --concurrency=1`: la suite cubre sesión, cifrado AES-GCM,
  aislamiento por propietario, pérdida de respuesta, reenvío del original tras
  reiniciar, expiración, descarga de imagen, PDF y HTTP. SQLite se ejercita con
  FFI en el equipo;
  **la apertura nativa SQLCipher se debe confirmar en Android**.
- `flutter analyze --no-pub`: sin observaciones.
- El APK anterior no incluye el guardado de originales. Este cambio se ha
  validado sin generar APK; el release requiere el keystore original, según
  `RELEASE.md`.

## Prueba manual pendiente en un teléfono Android

1. Iniciar sesión con red, activar modo avión y abrir la app de nuevo. La cuenta
   debe mostrarse sin consultar `profiles`; un refresh fallido no debe expulsarla.
2. Seleccionar una imagen admisible y pulsar Analizar. Al fallar la conexión,
   aceptar **Guardar pendiente**. Reiniciar la app en modo avión: Historial debe
   mostrar el pendiente de esa cuenta, sin un resultado remoto inventado.
   Tocarlo abre su **detalle local** (como otro análisis del historial, marcado
   «Pendiente local · aún no subido»): imagen desencriptada ampliable, qué
   pasará al reconectar, estimación local orientativa y un botón para
   descartar (borra la fila y el archivo `.enc`). El tile muestra un spinner
   y «Previsualizando al reconectar…» mientras la subida automática está en
   curso.
3. Volver a tener conexión con la app abierta o reabrirla. Al completarse la
   previsualización debe aparecer **Resultado listo**: Ver resultado abre la
   vista y Más tarde lo mantiene accesible desde Historial. Si la señal de red
   no llega, el reintento al reabrir y cada minuto sirven de respaldo. El aviso
   no debe repetirse para el mismo resultado ni aparecer por fallos de red.
   Salir de la vista sin guardar conserva la imagen pendiente y no crea un
   registro remoto.
4. Volver a abrirlo, asignar nombre y confirmar Guardar. Comprobar un único
   registro en el historial remoto, `has_image=true`, la presencia del original
   en el bucket privado y que desaparece el pendiente local. Reabrir el detalle
   y exportar PDF después de reiniciar: la imagen debe seguir disponible.
5. Repetir con una cuenta distinta en el mismo dispositivo: ningún pendiente de
   la cuenta anterior debe verse ni enviarse. Probar cierre de sesión conservando
   y borrando pendientes.
6. Probar con token expirado, red intermitente y cierre de la app durante un
   guardado. Al volver, consultar el registro por su ID antes de reintentar el
   mismo comprobante; no debe aparecer un duplicado.
7. Verificar en el manifest Android fusionado `allowBackup=false`, que la base
   de datos se abre con SQLCipher y que los archivos `.enc` no contienen bytes de
   imagen en claro. Si falta el plugin o la clave de Android Keystore, el encolado
   debe fallar sin guardar imágenes en texto claro.

Las nuevas rutas de Render necesitan `ANALYSIS_PROOF_SECRET` configurado en el
servidor. El comprobante no se guarda en Flutter hasta que se confirma Guardar;
si caduca sin registro remoto, hace falta una nueva previsualización y decisión.
