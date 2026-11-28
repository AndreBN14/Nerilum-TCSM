# Etapa 2 — ONNX real, PostgreSQL aislado y web/CORS

**Fecha:** 27 de noviembre de 2026 · **rama:** `Nerilum-Pruebas`  
**Punta al iniciar:** `47fdcf9` (más los cambios locales de esta etapa).  
**Relación con la etapa anterior:** informe independiente de
[`../pruebas-etapa-1/README.md`](../pruebas-etapa-1/README.md).

## 1. Resumen y herramientas

| Área | Herramientas/entorno | Resultado comprobado |
| --- | --- | --- |
| Inferencia real | Python 3.14, pytest, ONNX Runtime y modelo YOLOv5-cls v1.0 | **14/14 pruebas pasadas** en `back/tests/test_inference.py`; las 6 que antes se omitían se ejecutaron. |
| Integración PostgreSQL | Docker Desktop 29.7.2, `postgres:17-alpine`, psycopg 3, pytest | **28/28 pruebas pasadas** (20 originales y 8 casos nuevos). Contenedor eliminado al terminar. |
| Backend completo | pytest, ONNX descargado, `DATABASE_URL_TEST` temporal | **239 passed, 1 warning** en 36.59 s; sin omisiones. |
| Web y CORS | httpx, pytest, Chrome headless, Vercel y Render | **5/5 pruebas HTTP públicas pasadas**, login visible en captura, preflight y respuestas autenticadas correctas. Interacción de login en navegador: pendiente. |

No se estableció un SLA ni se realizaron pruebas de precisión diagnóstica del
modelo. Los casos ONNX prueban carga, coherencia de clases/preprocesado/salidas;
no demuestran sensibilidad clínica ni generalización a estudios nuevos.

## 2. Inferencia ONNX con artefacto real

### Procedencia e integridad

El script [`back/scripts/download_model.py`](../../back/scripts/download_model.py)
descargó `best.onnx` desde un **commit fijo** del repositorio público
`carlos-cas3/G1-TCSM-APP_MOVIL`:

```text
Commit: 9b4f7e0f77ed22d9421d38e63647ac57946cb117
Ruta: 02_robust_cv_pipeline/Yolo_5_CV/weights/final/best.onnx
SHA-256 descargado: d010fc9a2149051113cc1999073a8b7e2d4ec391aba7e000d01f25ddd95dc536
Tamaño: 4 889 520 bytes
Archivo local: back/app/models/best.onnx (ignorado por Git)
```

La referencia a un commit fijo permite recuperar **esa versión del archivo**;
se calculó el hash local, pero no existe un checksum firmado independiente
publicado en este repositorio con el cual compararlo. `model_card.json` en la
misma carpeta declara `yolov5-cls`, versión `v1.0`, tarea `classify` y las cuatro
clases esperadas. `best.pt` presente en la carpeta es un artefacto diferente;
no sustituye al `.onnx`.

### Ejecución

Desde `back/`:

```powershell
.\.venv\Scripts\python.exe -m pytest tests/test_inference.py -q -rs --disable-warnings
```

**Resultado:** `14 passed in 2.69s`. Incluye seis comprobaciones condicionadas
a la presencia del modelo: carga y tarjeta, clases, salida normalizada sin
segundo softmax, y argmax; ya no se omitieron. La suite backend completa, con
PostgreSQL disponible al mismo tiempo, finalizó con `239 passed, 1 warning
in 36.59s`. La advertencia de dependencias no fue un fallo de prueba.

## 3. Integración PostgreSQL sin base de producción

No existía una base de pruebas. Se inició **Docker Desktop** y se creó una base
temporal `nerilum_phase2` en un contenedor `postgres:17-alpine`, con puerto
publicado **solo en `127.0.0.1:55432`**. `DATABASE_URL_TEST` se definió solo
en el proceso de pytest, no en el repositorio; `DATABASE_URL` del backend de
Render **no se utilizó**. Se crearon los roles `anon` y `authenticated` locales
para comprobar sus permisos. La fixture existente crea un esquema
`nerilum_test_<UUID>` para cada caso y lo elimina al finalizar.

| Grupo | Casos | Resultado |
| --- | ---: | --- |
| Integración existente: persistencia, paginación, RLS, precisión, migraciones `003`/`004`, idempotencia y concurrencia | 20 | 20 pasados tras corregir una aserción de precisión. |
| Nuevo: inicialización `001` repetible e índice; migración `002` válida e inválida con conservación de datos | 3 | 3 pasados. |
| Nuevo: migración `005` aditiva/repetible, guard de esquema, tres variantes inválidas de metadatos y roundtrip/paths/aislamiento | 5 | 5 pasados. |

**Resultado final:** `28 passed in 8.63s`. La primera corrida de los 20 casos
mostró **19 passed, 1 failed**: la prueba de `003` suponía que leer un `REAL`
desde PostgreSQL siempre expondría el error float32, pero su representación
decimal corta podía coincidir con `0.9274`. Se corrigió **la prueba**, no los
datos de la aplicación: ahora consulta
`probability::double precision` para observar el valor realmente almacenado
antes de comprobar que `003` restaura la precisión. Después pasó 20/20.

Pruebas añadidas en
[`back/tests/test_analyses_repo_pg.py`](../../back/tests/test_analyses_repo_pg.py):

- `001`: arrancar y repetir `ensure_schema()` sin perder registros ni índice.
- `002`: transformar dueños UUID almacenados como TEXT, conservar historia y
  RLS; si hay un dueño no UUID, abortar sin modificar fila ni tipo.
- `005`: recuperar las tres columnas tras simular esquema anterior, exigir
  migración antes de habilitar imagen y repetirla sin duplicar constraints.
- `005`: rechazar metadatos incompletos, SHA-256 inválido y MIME no permitido.
- Verificar `has_image`, `get_by_account`, lista, `list_image_paths` y aislamiento
  por cuenta con una fila histórica sin imagen y otra con original.

**Reproducción desde una base dedicada** (ejemplo local; contraseña únicamente
de este contenedor efímero, nunca credenciales de Render/Supabase):

```powershell
docker run -d --rm --name nerilum-phase2-postgres -e POSTGRES_DB=nerilum_phase2 -e POSTGRES_PASSWORD=nerilum_phase2_local_only -p 127.0.0.1:55432:5432 postgres:17-alpine
docker exec nerilum-phase2-postgres pg_isready -U postgres -d nerilum_phase2
docker exec nerilum-phase2-postgres psql -U postgres -d nerilum_phase2 -c 'CREATE ROLE anon; CREATE ROLE authenticated;'
$env:DATABASE_URL_TEST = 'postgresql://postgres:nerilum_phase2_local_only@127.0.0.1:55432/nerilum_phase2'
& '.\back\.venv\Scripts\python.exe' -m pytest back/tests/test_analyses_repo_pg.py -q
Remove-Item Env:DATABASE_URL_TEST
docker stop nerilum-phase2-postgres
```

Al terminar se comprobó **0 esquemas** `nerilum_test_%` restantes y se detuvo
el contenedor `--rm`: sus datos temporales se eliminaron. Estos casos ejercitan
el repositorio PostgreSQL, **no la base de producción de Supabase**.

## 4. Portal web y CORS desde Vercel

| Comprobación | Resultado |
| --- | --- |
| `GET https://nerilum-tcsm-frontend.vercel.app/` | HTTP 200, HTML servido. |
| `GET /api/v1/health` en Render | HTTP 200. |
| `OPTIONS /api/v1/analyses` (GET + Authorization) | 200, `Access-Control-Allow-Origin` igual al dominio Vercel. |
| `OPTIONS /api/v1/analyses/preview` (POST + Authorization, Content-Type) | 200, método y cabeceras permitidos. |
| `OPTIONS /api/v1/analyses/save-with-image` (POST + Authorization, Content-Type) | 200, método y cabeceras permitidos. |
| Preflight desde `https://untrusted.example` | 400 sin `Access-Control-Allow-Origin`. |
| GET autenticado de historial/detalle propio con header `Origin` de Vercel | 200 con `Access-Control-Allow-Origin` correcto. |
| GET del detalle de A con JWT de B y `Origin` de Vercel | 404 con `Access-Control-Allow-Origin` correcto. |

Las cinco comprobaciones automatizadas sin cuentas están en
[`test_web_cors.py`](test_web_cors.py):

```powershell
& '.\back\.venv\Scripts\python.exe' -m pytest docs/pruebas-etapa-2/test_web_cors.py -q -rs
```

**Resultado:** `5 passed in 4.14s`. La primera petición OPTIONS aislada desde
PowerShell agotó un timeout de 30 s; la repetición con httpx respondió 200 y
la suite completa pasó. Una captura de Chrome **sin sesión** confirma que el
login Flutter del despliegue se representa:

![Login del portal servido por Vercel](evidencias/vercel-login.png)

**Alcance importante:** estas pruebas verifican el contrato CORS y la carga
visual de la pantalla de acceso. No ejecutaron un login interactivo en el
navegador ni el recorrido UI autenticado historial → detalle → PDF; tampoco
verifican las variables compiladas de la versión publicada en el panel de
Vercel. Las respuestas HTTP autenticadas con `Origin` son una comprobación
del backend, **no equivalen a una prueba E2E del navegador**.

## 5. Pendientes y conclusiones

1. Probar en navegador con dos cuentas de prueba el login, historial, detalle,
   descarga de imagen y PDF; conservar capturas anonimizadas y errores de red
   pertinentes. Renovar los JWT efímeros antes de empezar si han vencido.
2. Confirmar el commit y `API_BASE_URL` del build de Vercel desde su panel;
   la respuesta 200 y la pantalla de login no prueban por sí solas el código
   exacto compilado.
3. Para evaluación del modelo, trabajar con dataset/versiones verificadas y
   métricas por clase: las pruebas ONNX actuales verifican **funcionamiento**,
   no rendimiento clínico.
4. Si se necesita demostrar PostgreSQL *alojado*, ejecutar la suite en una
   base de staging independiente con permiso `CREATE/DROP SCHEMA`. Nunca usar
   el DSN de producción en `DATABASE_URL_TEST`.

**Conclusión de esta corrida:** 239 pruebas backend completas (incluidos ONNX
y PostgreSQL), cinco comprobaciones HTTP web/CORS y `flutter analyze` sin
observaciones; `flutter test --no-pub --concurrency=1` finalizó con **72 pruebas
pasadas**. No se detectó fallo reproducible en las rutas ensayadas. La
verificación visual autenticada del portal sigue pendiente.
