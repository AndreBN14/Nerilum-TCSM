import http from "k6/http";
import { check, sleep } from "k6";

const BASE = __ENV.BASE_URL || "http://127.0.0.1:8010/api/v1";
const TOKEN = __ENV.TOKEN;

export const options = {
  scenarios: {
    history: {
      executor: "ramping-vus",
      startVUs: 1,
      stages: [
        { duration: "20s", target: 10 },
        { duration: "30s", target: 50 },
        { duration: "20s", target: 50 },
        { duration: "10s", target: 0 },
      ],
    },
  },
  thresholds: {
    http_req_failed: ["rate<0.01"],
    http_req_duration: ["p(95)<500", "p(99)<1000"],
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
  const response = http.get(`${BASE}/analyses?limit=20`, {
    headers: { Authorization: `Bearer ${TOKEN}` },
    tags: { endpoint: "list" },
  });
  check(response, {
    "list 200": (r) => r.status === 200,
    "list cache private": (r) => r.headers["Cache-Control"] === "private, no-store",
    "list has items": (r) => r.json("items") !== null,
  });
  sleep(0.1);
}
