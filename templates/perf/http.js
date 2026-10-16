// k6 load scenario for __MODULE__ / __SCENARIO__ — run it with: bash ai-sdlc/bin/sdlc perf run __MODULE__ __SCENARIO__
// BASE_URL, WARMUP and STEADY come from `sdlc perf run`. Never write a host here: the run refuses hosts outside SDLC_PERF_HOSTS.
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE = __ENV.BASE_URL;
const WARMUP = __ENV.WARMUP || '10s';
const STEADY = __ENV.STEADY || '30s';

export const options = {
  scenarios: {
    // Warm-up fills caches, JIT and connection pools; only the steady scenario's numbers are reported.
    warmup: { executor: 'constant-vus', vus: 5, duration: WARMUP, gracefulStop: '0s' },
    steady: { executor: 'constant-vus', vus: 10, duration: STEADY, startTime: WARMUP },
    // "Can it hold N req/s?" ⇒ use { executor: 'constant-arrival-rate', rate: N, timeUnit: '1s', preAllocatedVUs: 50, duration: STEADY, startTime: WARMUP }
  },
  thresholds: {
    // These entries make k6 report the steady state apart from the warm-up. Add the target from __MODULE__.md to the same arrays,
    // e.g. 'http_req_duration{scenario:steady}': ['max>=0', 'p(95)<300'] — only a target the user set, never a guess.
    'http_req_duration{scenario:steady}': ['max>=0'],
    'http_reqs{scenario:steady}': ['count>=0'],
    'http_req_failed{scenario:steady}': ['rate<0.01'],
  },
};

// setup() runs once: log in a test user from env (PERF_USER / PERF_PASS that the user exports), seed lookups, etc.
export function setup() {
  return {};
}

export default function () {
  const res = http.get(`${BASE}/<path>`);   // the request this scenario is about; POST: http.post(url, JSON.stringify(body), { headers: { 'Content-Type': 'application/json' } })
  check(res, { 'status is 2xx': (r) => r.status >= 200 && r.status < 300 });
  sleep(1);                                  // think time; remove it for a pure throughput test
}
