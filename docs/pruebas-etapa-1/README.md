# Etapa 1 — Pruebas del backend publicado en Render

**Fechas de ejecución:** 26–27 de noviembre de 2026 (hora local UTC−05).  
**Rama / commit probado:** `Nerilum-Pruebas` / `47fdcf9` (punta local al iniciar).  
**Objetivo único:** `https://nerilum-tcsm.onrender.com/api/v1`.  
**Estado:** línea base, carga controlada pública y autenticada, control de acceso
entre dos cuentas, reintento idempotente y análisis pasivo ZAP ejecutados. En
conjunto k6 registró **290 solicitudes HTTP 200, sin errores**. Los resultados
son observaciones iniciales, **no un certificado de capacidad ni de seguridad**.

## 1. Herramientas y método

| Herramienta | Versión comprobada | Propósito | Estado |
| --- | --- | --- | --- |
| k6 | 2.1.0, Windows x64 | Línea base, carga escalonada, latencia y errores HTTP. Script: [`render.k6.js`](render.k6.js). | Disponible y ejecutado. |
| Python / pytest / httpx | 3.14.0 / 9.1.1 / 0.28.1 | Acceso anónimo, aislamiento de cuentas y reintento tras pérdida de respuesta. Script remoto: [`test_render.py`](test_render.py). | Ejecutado con dos cuentas; el reintento creó un registro de prueba. |
| OWASP ZAP | 2.17.0 (Java 21) | Análisis pasivo de tres rutas públicas, sin JWT ni escaneo activo. Plan: [`zap-publico.yaml`](zap-publico.yaml). | Ejecutado; alertas detalladas en sección 5. |
| Panel de Render | N/A | Comparar solicitudes con CPU, memoria, reinicios y logs del servidor. | No disponible desde esta sesión: no se capturaron métricas de infraestructura. |

Los scripts de carga no escriben registros; `preview` tampoco persiste análisis,
pero sí ejecuta inferencia. La prueba de recuperación con guardado se ejecutó
con `NERILUM_RUN_WRITE_TEST=1`, una imagen JPEG de prueba autorizada y la
cuenta A; **dejó un registro de prueba** en el historial porque no hay ruta de
borrado. Los access tokens de las dos cuentas se leyeron desde archivos DPAPI
en la carpeta temporal local, sin pasarlos como argumentos ni imprimirlos.
No se han guardado JWT, credenciales, imágenes de usuarios ni valores de
`save_proof` en esta carpeta.

### Cómo repetir los bloques ejecutados

Desde la raíz del repositorio, con k6 instalado:

```powershell
k6 run --quiet --summary-export docs/pruebas-etapa-1/evidencias/k6-baseline-health.json -e MODE=baseline docs/pruebas-etapa-1/render.k6.js
k6 run --quiet --summary-export docs/pruebas-etapa-1/evidencias/k6-load-health.json -e MODE=load docs/pruebas-etapa-1/render.k6.js
k6 run --quiet --summary-export docs/pruebas-etapa-1/evidencias/k6-post-load-health.json -e MODE=baseline docs/pruebas-etapa-1/render.k6.js
.\back\.venv\Scripts\python.exe -m pytest docs/pruebas-etapa-1/test_render.py -q -rs
```

Cada repetición **sobrescribe** el JSON de la corrida previa: para comparar
distintas fechas, elegir otro nombre antes de ejecutar. Los tiempos dependen
del estado de Render, red local y hora de ejecución; la prueba se ejecutó desde
Windows en Perú y no desde infraestructura dentro de Render.

## 2. Línea base de rendimiento (realizada)

Ruta pública: `GET /health`, 1 VU, 12 iteraciones, pausa de 1 s tras cada
respuesta. Se midió únicamente el tiempo HTTP reportado por k6; no hay
desglose de red, arranque en frío, CPU o tiempo de inferencia.

| Métrica | Valor observado |
| --- | ---: |
| Solicitudes / HTTP 200 | 12 / 12 |
| Errores HTTP k6 | 0 % |
| Latencia media / mediana (p50) | 217.13 / 225.36 ms |
| Latencia p95 / p99 | 283.02 / 284.25 ms |
| Latencia mínima / máxima | 168.10 / 284.56 ms |
| Tasa observada (incluye pausa) | 0.817 solicitudes/s |

**Evidencia:** [`k6-baseline-health.json`](evidencias/k6-baseline-health.json).
No hay umbral previo aprobado: esta tabla establece una referencia, no una
afirmación de que p95 o p99 cumplen un SLA.

## 3. Carga y rendimiento (rutas públicas y autenticadas)

Ruta `GET /health`, etapas de 20 s a 1, 3 y 5 VU, seguidas de 10 s de descenso
a cero; una pausa de 1 s por iteración. El ritmo agregado es deliberadamente
moderado para la primera corrida contra un servicio compartido.

| Métrica | Valor observado |
| --- | ---: |
| Solicitudes / HTTP 200 | 127 / 127 |
| Errores HTTP k6 | 0 % |
| Latencia media / mediana (p50) | 196.58 / 179.65 ms |
| Latencia p95 / p99 | 250.39 / 296.87 ms |
| Latencia mínima / máxima | 163.10 / 479.04 ms |
| Tasa observada (incluye pausas y rampas) | 1.787 solicitudes/s |

**Evidencia:** [`k6-load-health.json`](evidencias/k6-load-health.json).
Estas cifras agregan todas las etapas; **no son latencias por tramo**. Para
comparar 1, 3 y 5 VU individualmente hará falta guardar series temporales en
una nueva corrida. No se ejecutó estrés más allá de 5 VU, ni se determina el
punto de saturación. `/health` puede permanecer rápido aunque falle la
inferencia: no extrapolar este resultado a toda la aplicación.

### Historial, detalle y previsualización con cuenta A (27 de noviembre)

La imagen utilizada es un **JPEG de prueba de 176 × 208 píxeles** (5 514 bytes)
aportado por el usuario; los scripts envían `image/jpeg` y los bytes originales,
no una conversión PNG. Las pruebas de `preview` hacen inferencia pero no crean
registros. Las de lectura consultaron únicamente datos propios de A.

| Ruta y escenario | Solicitudes correctas | VU máximos | p50 | p95 | p99 | Evidencia |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `GET /analyses?limit=5`, línea base | 12/12 | 1 | 744 ms | 942 ms | 1 039 ms | [JSON](evidencias/k6-auth-history.json) |
| `GET /analyses/{id}`, línea base | 12/12 | 1 | 741 ms | 1 469 ms | 2 080 ms | [JSON](evidencias/k6-auth-detail.json) |
| `POST /analyses/preview`, línea base | 3/3 | 1 | 2 585 ms | 3 084 ms | 3 128 ms | [JSON](evidencias/k6-auth-preview.json) |
| Historial, carga 1→3→5 VU | 86/86 | 5 | 745 ms | 998 ms | 1 024 ms | [JSON](evidencias/k6-load-history.json) |
| Preview, carga 1→2 VU | 14/14 | 2 | 2 081 ms | 3 137 ms | 3 286 ms | [JSON](evidencias/k6-load-preview.json) |

La carga de historial empleó 20 s en 1, 3 y 5 VU y 10 s de descenso; `preview`
empleó 15 s a 1 VU, 20 s hasta 2 VU y 5 s de descenso. Se esperó 1 s al final
de cada iteración. Todas las latencias de esta tabla están agregadas por
escenario, **no separadas por tramo**. Con 3 previsualizaciones el p99 es una
interpolación de una muestra muy pequeña: no tomarlo como estimación de
rendimiento poblacional. No se midió saturación, estrés sostenido, rendimiento
de Storage ni métricas de CPU/memoria de Render.

### Continuación reproducible con cuenta de prueba

Se requiere `TEST_TOKEN_A` como variable de entorno local; no copiarlo al
comando ni a la documentación. Para previsualizar se necesita además una
**imagen MRI de prueba autorizada** en formato PNG o JPEG mediante `TEST_IMAGE`.
Estos modos no guardan resultados y ya fueron ejecutados en esta etapa:

```powershell
# Definir TEST_TOKEN_A de forma privada en el proceso antes de ejecutar.
k6 run -e MODE=authenticated docs/pruebas-etapa-1/render.k6.js
# Definir TEST_IMAGE con la ruta local de una imagen de prueba PNG o JPEG.
k6 run -e MODE=preview docs/pruebas-etapa-1/render.k6.js
k6 run -e MODE=detail docs/pruebas-etapa-1/render.k6.js # requiere TEST_ANALYSIS_ID_A
k6 run -e MODE=auth-load docs/pruebas-etapa-1/render.k6.js
k6 run -e MODE=preview-load docs/pruebas-etapa-1/render.k6.js
```

`authenticated` y `detail` realizan 12 solicitudes/1 VU; `preview` limita la
inferencia a 3 solicitudes/1 VU. Usar `--summary-export` y un nombre nuevo para
guardar futuras corridas. Solo después de revisar métricas de Render conviene
definir cargas mayores de inferencia.

## 4. Recuperación (verificación posterior a carga realizada; fallos pendientes)

Inmediatamente después del tramo de carga se repitió la línea base pública:

| Métrica tras retirar la carga | Resultado |
| --- | ---: |
| Solicitudes / HTTP 200 | 12 / 12 |
| Errores | 0 % |
| Media / p50 | 216.93 / 227.69 ms |
| p95 / p99 | 243.70 / 257.12 ms |
| Mínima / máxima | 167.37 / 260.48 ms |

**Evidencia:** [`k6-post-load-health.json`](evidencias/k6-post-load-health.json).
El servicio respondió después de retirar la carga baja, con media muy cercana
a la medición inicial. **No hubo caída inducida ni se midió tiempo de
recuperación de una indisponibilidad**. No se han simulado fallos de Supabase,
Render o Storage en producción.

Al terminar también la carga autenticada y las 14 previsualizaciones se
repitieron 12 solicitudes públicas: **12/12 HTTP 200**, media 226.72 ms,
p50 205.97 ms, p95 344.00 ms y p99 435.19 ms
([JSON](evidencias/k6-post-auth-load-health.json)). La muestra no permite
atribuir la diferencia con la primera línea base a la carga o a la red.

Se ejecutaron aparte **71 pruebas locales existentes** de autenticación,
verificación JWT/JWKS, idempotencia, preview/guardado y Storage con dobles de
prueba (`test_auth.py`, `test_security.py`, `test_idempotency.py`,
`test_preview_save.py`, `test_image_storage.py`): 71 pasaron, 1 advertencia.
Esas pruebas demuestran comportamiento de código, no recuperación del servicio
desplegado.

**Ejecutado en Render:** el caso remoto de
`test_render.py::test_replay_after_lost_response_is_idempotent` hace un
`preview`, guarda una vez, **ignora la respuesta como simulación de pérdida**,
reenvía la misma petición y verifica HTTP 200/mismo ID sin duplicar. **1 prueba
pasada en 8.71 s**; se creó una sola fila de prueba en la cuenta A. No
interrumpe realmente el transporte ni prueba una caída del servidor.

## 5. Seguridad y control de acceso (dos cuentas + ZAP pasivo)

Ejecución remota:

```powershell
.\back\.venv\Scripts\python.exe -m pytest docs/pruebas-etapa-1/test_render.py -q -rs
```

**Resultado con ambas cuentas:** `8 passed, 1 skipped in 6.46s`. `/health`
respondió 200; sin token `/auth/me`, listado, detalle, descarga de imagen y
`POST /analyses/preview` respondieron 401; un token malformado respondió 401
sin repetirse en el cuerpo. A pudo consultar su propio detalle **y descargar
su imagen** (200); B recibió 404 para ambas rutas, y el ID de A no apareció
en la página de historial de B. El único caso omitido en esa corrida fue el
guardado, ejecutado de forma separada en la sección 4. El resultado descarta
este intento de acceso cruzado; **no es una auditoría completa de permisos**.
Transcripción saneada de resultados:
[`pytest-resumen.txt`](evidencias/pytest-resumen.txt).

Para repetir: cuentas diferentes en el Supabase que autentica Render,
access tokens vigentes, el ID de un análisis de A con `has_image=true` y una
imagen MRI PNG o JPEG autorizada (`NERILUM_TEST_IMAGE`/`TEST_IMAGE`). Los JWT
caducan: renovarlos antes de repetir. `TEST_TOKEN_A` en k6 y
`NERILUM_TEST_TOKEN_A` en pytest son el **mismo token** con distintos nombres
de variable. No enviar correos, contraseñas, JWT ni imágenes por el chat.

En PowerShell, una vez obtenidos los dos **access tokens de Supabase Auth**,
pueden introducirse sin escribirlos en el historial de comandos:

```powershell
$env:NERILUM_TEST_TOKEN_A = [System.Net.NetworkCredential]::new('', (Read-Host 'JWT cuenta A' -AsSecureString)).Password
$env:NERILUM_TEST_TOKEN_B = [System.Net.NetworkCredential]::new('', (Read-Host 'JWT cuenta B' -AsSecureString)).Password
$env:TEST_TOKEN_A = $env:NERILUM_TEST_TOKEN_A
$env:NERILUM_TEST_ANALYSIS_ID_A = 'ID_DE_UN_ANALISIS_DE_PRUEBA_DE_A_CON_IMAGEN'
```

El ID debe corresponder a la cuenta A, no a B; no hace falta la clave privada
`service_role` ni acceso SQL para comprobar el aislamiento HTTP. Mantener esa
sesión de PowerShell privada y eliminar las variables o cerrarla al terminar.

Si las pruebas las ejecuta el agente desde **otra sesión de PowerShell**, las
variables anteriores no se comparten entre procesos independientes. Para
facilitarle los tokens sin enviarlos por chat, abrir PowerShell **con la misma
cuenta de Windows que ejecuta las pruebas** y almacenar cada access token en un
archivo cifrado por DPAPI fuera del repositorio:

Si aún no se tienen los access tokens, el asistente
[`preparar-cuentas.ps1`](preparar-cuentas.ps1) permite obtenerlos localmente
iniciando sesión con ambas cuentas de prueba. Pide la URL y la clave
`sb_publishable_` del **mismo proyecto Supabase que usa Render**, además del
correo y contraseña de cada cuenta (las contraseñas se introducen sin eco). No
registra esos datos: solo guarda los tokens cifrados por Windows en el
directorio temporal del usuario. Desde la raíz:

```powershell
& '.\docs\pruebas-etapa-1\preparar-cuentas.ps1'
```

Quien ya tenga los access tokens puede cifrarlos manualmente sin ejecutar el
asistente:

```powershell
$dir = "$env:LOCALAPPDATA\Temp\opencode"
Test-Path -LiteralPath $dir  # debe devolver True
(Read-Host 'Access token Supabase de la cuenta A' -AsSecureString) |
  ConvertFrom-SecureString | Set-Content -LiteralPath "$dir\nerilum-token-a.dpapi"
(Read-Host 'Access token Supabase de la cuenta B' -AsSecureString) |
  ConvertFrom-SecureString | Set-Content -LiteralPath "$dir\nerilum-token-b.dpapi"
```

Los archivos DPAPI solo son descifrables por esa cuenta de Windows; **no son
contraseñas** y los access tokens caducan. Avisar al agente únicamente de que
ambos archivos están listos; no compartir su contenido ni pegarlos en Git.
Una vez finalizadas las pruebas, eliminarlos. El agente leerá esos archivos
solo para iniciar los procesos de prueba con los tokens en memoria. Además,
indicar por chat la ruta de una **imagen de prueba no sensible** y el ID de un
análisis de prueba de A con `has_image=true`; esos dos datos no son credenciales.

### OWASP ZAP: análisis pasivo anónimo realizado

ZAP 2.17.0 (ZIP oficial portable) se instaló en
`C:\Users\joshu\AppData\Local\Programs\ZAP_2.17.0`; checksum SHA-256 del ZIP:
`94c8f767b1c2e94f0db66b3ae56514d5e3f5a728ee1b6c798e0c8fe2d61fbff0`,
idéntico al publicado en la [versión oficial](https://github.com/zaproxy/zaproxy/releases/tag/v2.17.0).
Se ejecutó `zap.bat -version` **desde el directorio instalado** y respondió
`2.17.0`. El ZIP no necesita Docker; el motor Docker Desktop permanecía apagado.

Se ejecutó el [plan reproducible](zap-publico.yaml) con **tres peticiones GET
anónimas** a `/docs`, `/openapi.json` y `/api/v1/health`, espera de análisis
pasivo y generación de [informe JSON](evidencias/zap-public.json). ZAP terminó
con `Automation plan succeeded!`. El plan no contiene spider ni escaneo activo
ni incluye tokens o datos privados. Para repetirlo desde la carpeta donde está
instalado ZAP, con `ZAP_REPORT_DIR` apuntando a una carpeta local absoluta:

```powershell
$env:ZAP_REPORT_DIR = 'C:/Users/joshu/Documents/Nerilum-TCSM/docs/pruebas-etapa-1/evidencias'
& '.\zap.bat' -cmd -autorun 'C:/Users/joshu/Documents/Nerilum-TCSM/docs/pruebas-etapa-1/zap-publico.yaml'
```

El informe agrupa **8 tipos de alertas**: 3 de riesgo medio, 3 bajo y 2
informativos. Son *detecciones automáticas*, **no vulnerabilidades explotadas**:

| Riesgo ZAP | Observación | Rutas señaladas | Revisión inicial |
| --- | --- | --- | --- |
| Medio | Falta Content-Security-Policy | `/docs` | Afecta al HTML de Swagger; definir política compatible con sus recursos antes de introducirla. |
| Medio | Falta protección anti-clickjacking | `/docs` | Revisar `frame-ancestors`/cabecera equivalente para Swagger. |
| Medio | Recursos externos sin Subresource Integrity | `/docs` | Swagger carga dependencias externas; revisar cómo se sirven o fijan esos recursos. |
| Bajo | Inclusión de JavaScript de otro dominio | `/docs` | Relacionado con el uso de recursos externos por Swagger. |
| Bajo | Falta Strict-Transport-Security | Las 3 rutas | Verificar configuración HTTPS en Render/proxy antes de modificar cabeceras. |
| Bajo | Falta X-Content-Type-Options | Las 3 rutas | Confirmar cabeceras recibidas y añadir `nosniff` si corresponde. |
| Informativo | Aplicación web moderna | `/docs` | Dato informativo, no falla de seguridad. |
| Informativo | Revisar directivas Cache-Control | Las 3 rutas | Verificar por ruta: documentación, esquema y salud tienen necesidades distintas. |

ZAP también registró errores de **su propio comprobador de actualizaciones**
al contactar `cfu.zaproxy.org`; no confundirlos con errores HTTP de Render.
El informe se limita a tres endpoints públicos y no comprueba permisos entre
cuentas (eso se verificó con pytest). Un escaneo activo o autenticado requerirá
un alcance restringido y revisar que sus reportes no incluyan JWT ni imágenes.

## 6. Próximos pasos y límites de la etapa

1. Guardar series temporales de k6 por **tramo**; los resúmenes JSON actuales
   solo contienen percentiles agregados del escenario completo. Aumentar
   intensidad solo con métricas de Render visibles.
2. Obtener CPU/memoria/reinicios en Render y correlacionarlos con k6; las
   mediciones actuales dependen también de la red del equipo que genera carga.
3. Revisar con los responsables las cabeceras observadas por ZAP y confirmar
   cada alerta aplicable antes de implementar cambios; planear, en su caso,
   análisis activo acotado sin incluir tokens en el informe.
4. Medir recuperación **ante una indisponibilidad real** en una ventana
   definida; por ahora solo se comprobó continuidad tras cargas moderadas y
   reintento idempotente.
5. Establecer objetivos de p95, errores y concurrencia después de esta
   observación inicial; no inferir un umbral aprobado de estas muestras.
6. Al terminar de usar los tokens, eliminar los dos archivos `.dpapi` de la
   carpeta temporal de trabajo del usuario.

**Etapa posterior separada:** validación del artefacto ONNX real, integración
PostgreSQL con `DATABASE_URL_TEST` y recorrido web/CORS desde Vercel. Este
documento no atribuye resultados a esas tres áreas.
