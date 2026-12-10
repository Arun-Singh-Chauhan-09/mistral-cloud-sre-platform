// Two tenants share one model backend:
//   acme  - steady 1 request/s, well inside its quota
//   noisy - bursts to 5 requests/s, far above its 30 req/min quota
// Success criteria (thresholds): acme stays above 99% success and its p95
// time-to-first-token stays under 2s while noisy is being rate limited.
import http from 'k6/http';
import { check } from 'k6';

const API = __ENV.API || 'http://localhost:8080';

const body = JSON.stringify({
  messages: [{ role: 'user', content: 'Give one fact about Paris in one sentence.' }],
  max_tokens: 32,
});

function call(key, tenant) {
  return http.post(`${API}/v1/chat/completions`, body, {
    headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' },
    tags: { tenant },
    timeout: '60s',
  });
}

export const options = {
  scenarios: {
    acme: {
      executor: 'constant-arrival-rate',
      rate: 1, timeUnit: '1s', duration: '5m',
      preAllocatedVUs: 10, exec: 'acme',
    },
    noisy: {
      executor: 'ramping-arrival-rate',
      startRate: 0, timeUnit: '1s', preAllocatedVUs: 20,
      stages: [
        { target: 5, duration: '1m' },
        { target: 5, duration: '3m' },
        { target: 0, duration: '1m' },
      ],
      exec: 'noisy',
    },
  },
  thresholds: {
    'checks{tenant:acme}': ['rate>0.99'],
    'http_req_waiting{tenant:acme}': ['p(95)<2000'],
  },
};

export function acme() {
  const r = call(__ENV.ACME_KEY, 'acme');
  check(r, { 'acme 200': (res) => res.status === 200 }, { tenant: 'acme' });
}

export function noisy() {
  const r = call(__ENV.NOISY_KEY, 'noisy');
  check(r, {
    'noisy 200 or 429': (res) => res.status === 200 || res.status === 429,
    'noisy 429 has Retry-After': (res) => res.status !== 429 || !!res.headers['Retry-After'],
  }, { tenant: 'noisy' });
}
