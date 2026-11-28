// Línea base y carga acotada del backend de Render. No guarda análisis.
// Ejemplo: k6 run -e MODE=baseline docs/pruebas-etapa-1/render.k6.js
import http from 'k6/http';
import { check, sleep } from 'k6';

const base = (__ENV.BASE_URL || 'https://nerilum-tcsm.onrender.com/api/v1').replace(/\/$/, '');
const mode = __ENV.MODE || 'baseline';
if (base !== 'https://nerilum-tcsm.onrender.com/api/v1') {
  throw new Error('La etapa 1 solo permite la API de Render acordada.');
}
if (!['baseline', 'load', 'authenticated', 'auth-load', 'detail', 'preview', 'preview-load'].includes(mode)) {
  throw new Error('MODE debe ser baseline, load, authenticated, auth-load, detail, preview o preview-load.');
}
if (['authenticated', 'auth-load', 'detail', 'preview', 'preview-load'].includes(mode) && !__ENV.TEST_TOKEN_A) {
  throw new Error('Se requiere TEST_TOKEN_A (JWT de cuenta de prueba).');
}
if (['preview', 'preview-load'].includes(mode) && !__ENV.TEST_IMAGE) {
  throw new Error('Se requiere TEST_IMAGE con una imagen MRI PNG/JPEG de prueba autorizada.');
}
if (mode === 'detail' && !/^an_[a-z0-9]+$/.test(__ENV.TEST_ANALYSIS_ID_A || '')) {
  throw new Error('Se requiere TEST_ANALYSIS_ID_A válido de la cuenta A.');
}

const previewMode = ['preview', 'preview-load'].includes(mode);
const image = previewMode ? open(__ENV.TEST_IMAGE, 'b') : null;
const jpeg = previewMode && /\.jpe?g$/i.test(__ENV.TEST_IMAGE);
const filename = jpeg ? 'test-mri.jpg' : 'test-mri.png';
const mime = jpeg ? 'image/jpeg' : 'image/png';
export const options = {
  summaryTrendStats: ['avg', 'min', 'med', 'max', 'p(90)', 'p(95)', 'p(99)'],
  scenarios: ['load', 'auth-load', 'preview-load'].includes(mode)
    ? {
        controlled_load: {
          executor: 'ramping-vus', startVUs: 1,
          stages: mode === 'preview-load' ? [
            { duration: '15s', target: 1 },
            { duration: '20s', target: 2 },
            { duration: '5s', target: 0 },
          ] : [
            { duration: '20s', target: 1 },
            { duration: '20s', target: 3 },
            { duration: '20s', target: 5 },
            { duration: '10s', target: 0 },
          ],
          gracefulRampDown: '5s',
        },
      }
    : {
        measurements: {
          executor: 'shared-iterations', vus: 1,
          iterations: previewMode ? 3 : 12,
          maxDuration: previewMode ? '3m' : '2m',
        },
      },
};

export default function () {
  let response;
  let expected;
  let label;
  if (previewMode) {
    label = 'preview';
    response = http.post(`${base}/analyses/preview`,
      { file: http.file(image, filename, mime) },
      { headers: { Authorization: `Bearer ${__ENV.TEST_TOKEN_A}` }, tags: { name: label }, timeout: '45s' });
    expected = 200;
  } else if (mode === 'detail') {
    label = 'detail';
    response = http.get(`${base}/analyses/${__ENV.TEST_ANALYSIS_ID_A}`,
      { headers: { Authorization: `Bearer ${__ENV.TEST_TOKEN_A}` }, tags: { name: label }, timeout: '30s' });
    expected = 200;
  } else if (['authenticated', 'auth-load'].includes(mode)) {
    label = 'history';
    response = http.get(`${base}/analyses?limit=5`,
      { headers: { Authorization: `Bearer ${__ENV.TEST_TOKEN_A}` }, tags: { name: label }, timeout: '30s' });
    expected = 200;
  } else {
    label = 'health';
    response = http.get(`${base}/health`, { tags: { name: label }, timeout: '30s' });
    expected = 200;
  }
  check(response, { [`${label}: HTTP ${expected}`]: (r) => r.status === expected });
  sleep(1); // Límite intencionado: evita un bucle de solicitudes sin pausa.
}
