import http from "k6/http";
import { check, sleep } from "k6";

const BASE = __ENV.BASE_URL || "http://127.0.0.1:8010/api/v1";
const TOKEN = __ENV.TOKEN;
const IMAGE = open("./fixtures/mri.jpg", "b");

export const options = {
  scenarios: {
    preview: {
      executor: "ramping-vus",
      startVUs: 1,
      stages: [
        { duration: "20s", target: 5 },
        { duration: "40s", target: 20 },
        { duration: "20s", target: 20 },
        { duration: "10s", target: 0 },
      ],
    },
  },
  thresholds: {
    http_req_failed: ["rate<0.05"],
    http_req_duration: ["p(95)<3000", "p(99)<6000"],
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
  const response = http.post(
    `${BASE}/analyses/preview`,
    { file: http.file(IMAGE, "mri.jpg", "image/jpeg") },
    {
      headers: { Authorization: `Bearer ${TOKEN}` },
      tags: { endpoint: "preview" },
    },
  );
  check(response, {
    "preview 200": (r) => r.status === 200,
    "preview proof": (r) => typeof r.json("save_proof") === "string",
    "preview cache private": (r) =>
      r.headers["Cache-Control"] === "private, no-store",
  });
  sleep(0.2);
}
