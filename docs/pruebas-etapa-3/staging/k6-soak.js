import http from "k6/http";
import { check, sleep } from "k6";

const BASE = __ENV.BASE_URL || "http://127.0.0.1:8010/api/v1";
const TOKEN = __ENV.TOKEN;
const IMAGE = open("./fixtures/mri.jpg", "b");

export const options = {
  scenarios: {
    soak: {
      executor: "constant-vus",
      vus: 5,
      duration: "3m",
    },
  },
  thresholds: {
    http_req_failed: ["rate<0.01"],
    http_req_duration: ["p(95)<3000"],
  },
  summaryTrendStats: ["avg", "min", "med", "p(90)", "p(95)", "p(99)", "max"],
};

export function setup() {
  const health = http.get(`${BASE}/health`);
  if (health.status !== 200 || health.json("model_ready") !== true) {
    throw new Error(`Staging no listo: ${health.status}`);
  }
  if (!TOKEN) {
    throw new Error("Falta TOKEN");
  }
}

export default function () {
  const list = http.get(`${BASE}/analyses?limit=20`, {
    headers: { Authorization: `Bearer ${TOKEN}` },
    tags: { endpoint: "list" },
  });
  check(list, { "list 200": (r) => r.status === 200 });

  const preview = http.post(
    `${BASE}/analyses/preview`,
    { file: http.file(IMAGE, "mri.jpg", "image/jpeg") },
    {
      headers: { Authorization: `Bearer ${TOKEN}` },
      tags: { endpoint: "preview" },
    },
  );
  check(preview, { "preview 200": (r) => r.status === 200 });
  sleep(0.2);
}
