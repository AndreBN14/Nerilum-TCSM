# Pruebas de etapa 3 — rendimiento, capacidad, recuperación y seguridad

**Fecha:** 2026-11-27  
**Rama:** `Nerilum-Pruebas` (HEAD `47fdcf9`)  
**Alcance:** etapa 3 de la planificación de pruebas. Un único informe, sin pruebas en Render. ZAP activo ejecutado únicamente contra el staging local.  
**Autorización del usuario:** no se ejecutó nada contra Render, no se consultó la API de Render ni se solicitó su API key. Sí se autorizaron cambios de código, la generación de este único informe y, con la instrucción «sigue», el escaneo activo de ZAP contra el staging local.

---

## 1. Objetivo y entorno

Complementar las etapas 1 y 2 con evidencia local de:

- rendimiento HTTP (`/api/v1/analyses` y `/api/v1/analyses/preview`);
- capacidad/consumo de CPU y memoria;
- estabilidad en soak corto;
- recuperación ante fallo de PostgreSQL, inferencia, storage y reinicio;
- seguridad HTTP y control de acceso;
- endurecimiento del backend.

El staging local construido para esta etapa usa:

| Componente | Sustituto local | Nota |
|---|---|---|
| PostgreSQL | `postgres:17-alpine` en `127.0.0.1:55433` | Contenedor `nerilum-stage-postgres` |
| Supabase Auth | JWKS ES256 propio en `127.0.0.1:9100` | Tokens firmados localmente, nunca impresos |
| Storage | Directorio temporal local | Mismo contrato `put/get/close` que Supabase |
| Modelo | `back/app/models/best.onnx` real | SHA-256 `d010fc9a…dc536` |
| API | `uvicorn` en `127.0.0.1:8010` | `model_ready=true` |

El staging se levanta con:

```powershell
& back\.venv\Scripts\python.exe docs\pruebas-etapa-3\staging\orchestrator.py start
```

y se detiene con:

```powershell
& back\.venv\Scripts\python.exe docs\pruebas-etapa-3\staging\orchestrator.py stop
```

**No se usaron credenciales reales ni el proyecto de producción de Supabase.** El bucket real sigue sin confirmar.

---

## 2. Limitaciones declaradas

1. **Render no intervenido**: no hay métricas reales de CPU, memoria, reinicios ni cold start de Render. El reinicio local de 12,93 s es solo un sustituto.
2. **ZAP activo acotado**: ejecutado solo contra staging local, con policy Low/Low y endpoints GET permitidos. No se escaneó Render ni se incluyeron rutas POST de escritura.
3. **Supabase real no validado**: el proyecto configurado en el MCP no coincide con el proyecto de producción `pnnahrstkwpglnxjgyyd`; no se verificó la privacidad real del bucket ni las URLs públicas.
4. **Tokens caducados**: los tokens DPAPI de etapas anteriores caducaron. El staging local usa un JWKS propio para no depender de ellos.
5. **Concurrencia local**: el equipo de pruebas no tiene las restricciones de 0,1 CPU / 512 MB del plan gratuito de Render. Los valores absolutos no son extrapolables; las tendencias sí.

---

## 3. Cambios de código aplicados

Se implementaron y probaron los siguientes endurecimientos:

| Cambio | Archivos | Comportamiento |
|---|---|---|
| Toggle de documentación | `back/app/core/config.py`, `back/app/main.py` | `/docs`, `/redoc` y `/openapi.json` desactivados por defecto con `APP_ENV=production`; se pueden forzar con `DOCS_ENABLED=true`. |
| Cabeceras de seguridad | `back/app/core/security_headers.py` | `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, HSTS solo sobre HTTPS y CSP para documentación. |
| Caché sensible | `back/app/core/security_headers.py` | `/api/v1/analyses*` y `/api/v1/auth/me` → `private, no-store`; `/health` → `no-store`. |
| Rate limit opcional | `back/app/core/rate_limit.py` | Límite en memoria por token o IP, desactivado por defecto. |
| PostgreSQL caído | `back/app/core/errors.py` | `OperationalError`/`InterfaceError` → `503 service_unavailable` con `Retry-After`. |
| Configuración de ejemplo | `back/.env.example` | Nuevas variables `DOCS_ENABLED`, `RATE_LIMIT_ENABLED`, `RATE_LIMIT_REQUESTS`, `RATE_LIMIT_WINDOW_SECONDS`. |
| Pruebas | `back/tests/test_hardening.py`, `back/tests/test_openapi_security.py` | Cobertura de cabeceras, docs, caché, rate limit y 503 de PostgreSQL. |

---

## 4. Suite automatizada

```powershell
$env:DATABASE_URL_TEST = "postgresql://postgres:nerilum_stage_local@127.0.0.1:55433/nerilum_stage?connect_timeout=3"
& back\.venv\Scripts\python.exe -m pytest back\tests -q
```

Resultado: **249 passed**, 1 aviso de deprecación de `starlette.testclient` (no funcional).  
Evidencia: `docs/pruebas-etapa-3/evidencias/pytest.txt`.

Además, todos los scripts de staging se compilaron con `python -m py_compile` sin errores.

---

## 5. Prueba funcional del staging

Script: `staging/smoke.py`.  
Evidencia: `evidencias/smoke.json`.

| Comprobación | Resultado |
|---|---|
| `/health` con modelo real | 200, `model_ready=true` |
| Historial A / B | 31 / 5 registros |
| Imagen de A | 200, 5 514 bytes, `image/jpeg`, `private, no-store` |
| B intenta leer imagen/detalle de A | 404 / 404 |
| Preview con imagen real | 200 |
| Guardado con imagen | 201, `has_image=true` |
| Imagen del análisis guardado | 200, 5 514 bytes |
| Caché de respuestas sensibles | `private, no-store` |

Conclusión: el staging reproduce correctamente el contrato y el aislamiento por cuenta.

---

## 6. Rendimiento HTTP

### 6.1 Historial (`GET /api/v1/analyses`)

Script: `staging/k6-list.js`.  
Evidencia: `evidencias/k6-list.json`.

- Rampa de 1 a 50 VUs durante 80 s.
- 5 943 solicitudes, 0 errores HTTP.
- Throughput: **74,21 req/s**.
- Latencia: avg 276,5 ms, med 288,4 ms, p90 475,7 ms, **p95 521,3 ms**, p99 600,2 ms, max 807,5 ms.
- Umbral declarado `p95<500 ms`: **no alcanzado** (521 ms).
- Todas las comprobaciones funcionales pasaron (17 826/17 826).

Interpretación: el endpoint responde sin errores, pero el p95 se degrada al acercarse a 50 VUs. El repositorio PostgreSQL abre una conexión nueva por operación, por lo que no hay pool ni reutilización.

### 6.2 Preview (`POST /api/v1/analyses/preview`)

Script: `staging/k6-preview.js`.  
Evidencia: `evidencias/k6-preview.json`.

- Rampa de 1 a 20 VUs durante 90 s.
- 4 542 solicitudes, 0 errores HTTP.
- Throughput: **50,38 req/s**.
- Latencia: avg 27,4 ms, med 24,3 ms, **p95 53,8 ms**, p99 81,2 ms, max 148,3 ms.
- Umbrales `p95<3000 ms` y `p99<6000 ms`: cumplidos.
- Todas las comprobaciones pasaron (13 623/13 623).

Interpretación: la inferencia ONNX real es estable y rápida en el equipo local; el cuello está en la capa de historial/DB, no en el modelo.

---

## 7. Capacidad, CPU y memoria

Script: `staging/bench.py`.  
Evidencia: `evidencias/bench.json`.  
La CPU se expresa como porcentaje de un núcleo; valores >100 indican uso multi-core.

| Escenario | Concurrencia | Solicitudes | RPS | p95 (ms) | CPU (% núcleo) | RSS (MiB) | Privada (MiB) |
|---|---:|---:|---:|---:|---:|---:|---:|
| `list` | 1 | 30 | 33,3 | 47,3 | 45,1 | 41,7 | 406,8 |
| `list` | 10 | 100 | 77,5 | 183,5 | 175,7 | 91,2 | 407,7 |
| `list` | 50 | 300 | 80,2 | 853,6 | 200,9 | 116,2 | 422,4 |
| `preview` | 1 | 30 | 100,9 | 12,0 | 488,8 | 118,8 | 424,8 |
| `preview` | 10 | 100 | 164,6 | 73,7 | 553,1 | 129,6 | 425,3 |
| `image` | 10 | 100 | 105,7 | 118,7 | 242,8 | 129,7 | 425,4 |

Hallazgos:

- `list` pasa de p95 47 ms a 853 ms al subir de 1 a 50 hilos concurrentes.
- La memoria privada alcanza ~425 MiB, cerca del límite de 512 MB del plan gratuito de Render. En Render podría ser peor por el arranque y la concurrencia real.
- El modelo usa multiple cores (hasta ~553% de un núcleo); con 0,1 CPU en Render, el throughput será mucho menor.
- El proceso mantiene entre 43 y 48 hilos bajo carga.

---

## 8. Soak corto

Scripts: `staging/k6-soak.js` y `staging/soak.py`.  
Evidencia: `evidencias/soak.json` y `evidencias/k6-soak-summary.json`.

- Duración real: 201,6 s (3 min de carga + cierre).
- 5 VUs constantes, mezcla de `list` + `preview`.
- 6 159 solicitudes, 34,16 req/s.
- Errores: 8/6 159 (**0,13%**), sin patrón reproducible en los logs de la API.
- Latencia: avg 45,5 ms, med 39,3 ms, p95 99,2 ms, p99 185,9 ms, max 1 044,7 ms.
- Memoria RSS: 59,1–96,5 MiB; privada: 326,7–342,8 MiB; hilos estables en 17 tras el arranque.
- No se observó tendencia de crecimiento sostenido de memoria durante los 9 muestreos.

Conclusión: no hay fuga evidente en 3 minutos, pero los 8 fallos aislados merecen monitorización con métricas de Render antes de producción.

---

## 9. Recuperación y fallos controlados

Script: `staging/recovery.py`.  
Evidencia: `evidencias/recovery.json`.

| Fallo inducido | Resultado | Recuperación |
|---|---|---|
| `docker pause` en PostgreSQL | `GET /analyses` → **503** en 3 008 ms, `Retry-After: 5`, código `service_unavailable` | Tras `unpause`, 200 |
| Salud durante el fallo de DB | `/health` → **200**, `model_ready=true` | Sin cambio: el health no detecta DB |
| Bandera `inference.fail` | Preview → **503 `model_unavailable`** | Tras retirar bandera, 200 |
| Bandera `storage.fail` | Imagen → **503 `storage_unavailable`** | Tras retirar bandera, 200 |
| Guardado dos veces con el mismo comprobante | 201 → 200, mismo ID, incremento total = 1 | Idempotencia correcta |
| Reinicio completo del stack local | `orchestrator.py restart` → 0, **12,93 s** | Health 200, modelo listo, listado 200 |

Hallazgo importante: `/health` sigue siendo solo un *liveness* del modelo. No refleja PostgreSQL ni Storage. Debe añadirse un endpoint `/ready` o ampliarse `/health` antes de usarlo como señal única de despliegue.

---

## 10. Seguridad HTTP

### 10.1 Comprobaciones pasivas/manuales

Script: `staging/security_checks.py`.  
Evidencia: `evidencias/security.json`.

| Comprobación | Resultado |
|---|---|
| `X-Content-Type-Options` | `nosniff` |
| `X-Frame-Options` | `DENY` |
| `Referrer-Policy` | `no-referrer` |
| `Cache-Control` en `/health` | `no-store` |
| HSTS sobre HTTP | ausente (correcto) |
| HSTS con `X-Forwarded-Proto: https` | `max-age=31536000` |
| `/docs` y `/openapi.json` en staging | 200, CSP presente, `no-store` |
| Sin token | 401, cabeceras de seguridad presentes |
| Token manipulado / caducado / audiencia incorrecta / emisor incorrecto / `kid` desconocido | 401 en todos los casos |
| Imagen no válida | 415 `unsupported_media_type` |
| CORS origen permitido / desconocido | 200 / 400 |

### 10.2 Rate limit en vivo

Script: `staging/rate_limit_live.py`.  
Evidencia: `evidencias/rate-limit.json`.  
Se reinició el staging con límite de 5 solicitudes por token en 60 s.

| Solicitudes con token A | Estados |
|---|---|
| 1–5 | 200 |
| 6–7 | 429 |

- `429` con `Retry-After: 59`, `RateLimit-Limit: 5`, `RateLimit-Remaining: 0`.
- `/health` exento: 200.
- Token B no afectado: 200.
- Tras la prueba se reinició el staging sin `RATE_LIMIT_ENABLED`, quedando desactivado por defecto.

### 10.3 OWASP ZAP: escaneo activo en staging local

Plan: `zap-activo.yaml`. Evidencia: `evidencias/zap-activo.json`.

Se usó ZAP 2.17.0 desde `C:\Users\joshu\AppData\Local\Programs\ZAP_2.17.0`, con token local inyectado solo mediante `ZAP_AUTH_HEADER_VALUE` (nunca impreso ni guardado en el plan):

```powershell
$env:ZAP_REPORT_DIR = 'C:/Users/joshu/Documents/Nerilum-TCSM/docs/pruebas-etapa-3/evidencias'
$env:ZAP_AUTH_HEADER_SITE = '127.0.0.1'
$env:ZAP_AUTH_HEADER_VALUE = 'Bearer ' + (Get-Content "$env:TEMP\nerilum-stage\token-a.txt" -Raw).Trim()
& '.\zap.bat' -cmd -autorun 'C:/Users/joshu/Documents/Nerilum-TCSM/docs/pruebas-etapa-3/zap-activo.yaml'
```

- Alcance: `/docs`, `/openapi.json`, `/api/v1/health`, `/api/v1/auth/me` y `GET /api/v1/analyses?limit=1`.
- Excluidos: `/analyses/preview`, `/analyses/save`, `/analyses/save-with-image` y `/analyses/*/image`.
- Policy `Low/Low`, 2 hilos, retardo 10 ms, límite de 8 min por escaneo y 2 min por regla.
- Resultado: `Automation plan succeeded!`, duración real **1 min 57 s**.
- El informe JSON fue revisado: **el token no aparece en el reporte**.

| Riesgo | Alerta | Confianza | Ruta | Interpretación |
|---|---|---:|---|---|
| Medio | `CSP: script-src unsafe-inline` | Alta | `/docs` | Swagger UI requiere estilos/scripts en línea; solo afecta a documentación local. |
| Medio | `CSP: style-src unsafe-inline` | Alta | `/docs` | Misma causa que la anterior. |
| Medio | `Sub Resource Integrity Attribute Missing` | Alta | `/docs` | Swagger carga recursos desde CDN; mitigable sirviendo los assets localmente. |
| Bajo | `Cross-Domain JavaScript Source File Inclusion` | Media | `/docs` | Relacionado con el CDN de Swagger. |
| Informativo | `Modern Web Application` | Media | `/docs` | Informativo. |

No aparecieron alertas en `/api/v1/health`, `/api/v1/auth/me` ni `/api/v1/analyses`. Las cinco alertas se concentran en `/docs`, que además está desactivado por defecto en producción. Las alertas pasivas de la etapa 1 se mantienen como referencia histórica.

---

## 11. Hallazgos y recomendaciones

| Prioridad | Hallazgo | Acción recomendada |
|---|---|---|
| Alta | No hay pool de conexiones PostgreSQL; p95 de `list` llega a 853 ms con 50 hilos. | Añadir `psycopg_pool` con tamaño acotado y reutilización. |
| Alta | Memoria privada ~425 MiB en bench, cerca del límite de 512 MB de Render Free. | Ajustar hilos de ONNX/PIL, medir en Render antes de activar concurrencia y considerar plan superior. |
| Alta | `/health` no detecta PostgreSQL ni Storage. | Crear `/ready` que compruebe DB y Storage; mantener `/health` como liveness. |
| Media | Rate limit en memoria no sirve para múltiples instancias. | Si se habilita, usar almacén compartido (Redis/Supabase) o limitar a una instancia. |
| Media | CI descarga el ONNX desde `main` sin fijar commit ni verificar SHA-256. | Fijar commit del artefacto y validar `d010fc9a…dc536` en CI. |
| Media | No hay métricas reales de Render. | Autorizar lectura de métricas o ejecutar una prueba controlada en Render. |
| Media | El ZAP activo local solo encontró alertas en `/docs` por CSP/CDN de Swagger. | Si se expone documentación, servir assets localmente con SRI; en producción mantener `DOCS_ENABLED=false`. |
| Baja | Proyecto/bucket real de Supabase sin confirmar. | Confirmar proyecto `pnnahrstkwpglnxjgyyd`, bucket y política de acceso antes de producción. |

---

## 12. Conclusión

El backend responde correctamente con el modelo ONNX real, PostgreSQL local y storage local. La suite completa pasa (249 pruebas), la recuperación funciona, no hay evidencia de fuga de memoria en el soak corto y el ZAP activo local terminó sin alertas de severidad alta/crítica.

No se detectaron bloqueos funcionales, pero sí dos riesgos de capacidad claros para el plan gratuito de Render: **ausencia de pool PostgreSQL** y **memoria privada cercana a 512 MB**. Además, `/health` no debe usarse como única señal de disponibilidad.

Antes de producción se recomienda, como mínimo: pool de PostgreSQL, endpoint `/ready`, fijar el artefacto ONNX por commit/SHA y validar el comportamiento real de Render con autorización explícita.

---

## 13. Evidencias

| Archivo | Contenido |
|---|---|
| `evidencias/pytest.txt` | 249 pruebas backend con PostgreSQL local |
| `evidencias/smoke.json` | Contrato funcional y aislamiento A/B |
| `evidencias/k6-list.json` | Carga de historial hasta 50 VUs |
| `evidencias/k6-preview.json` | Carga de preview hasta 20 VUs |
| `evidencias/bench.json` | Latencia, RPS, CPU y memoria por escenario |
| `evidencias/soak.json` | Soak de 3 minutos con muestreo de memoria |
| `evidencias/k6-soak-summary.json` | Resumen k6 del soak |
| `evidencias/security.json` | Cabeceras, tokens, CORS y validación de imagen |
| `evidencias/rate-limit.json` | 429, `Retry-After` y aislamiento por token |
| `zap-activo.yaml` | Plan reproducible de escaneo activo contra staging local |
| `evidencias/zap-activo.json` | Informe ZAP activo; 5 alertas, todas en `/docs` |

Los tokens emitidos por el staging se guardan en `%TEMP%\nerilum-stage\token-a.txt` y `token-b.txt`; nunca se imprimen en logs ni se incluyen en este informe.
