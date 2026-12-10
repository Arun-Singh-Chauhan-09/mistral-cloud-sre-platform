"""Per-tenant token-bucket rate limiting.

Two buckets per tenant:
  * requests per minute  - charged 1 before the request is forwarded
  * tokens per minute    - checked before forwarding, charged with the real
                           usage after the backend answers (may go negative,
                           which blocks the tenant until it refills)

State is in-process. With N gateway replicas the effective limit is N x the
configured limit; docs/adr/003-in-memory-rate-limits.md explains why that is
acceptable for this project and what we would change in production (Redis).
"""

from __future__ import annotations

import threading
import time
from dataclasses import dataclass


@dataclass
class Bucket:
    capacity: float
    refill_per_s: float
    level: float
    updated: float

    def _refill(self, now: float) -> None:
        elapsed = max(0.0, now - self.updated)
        self.level = min(self.capacity, self.level + elapsed * self.refill_per_s)
        self.updated = now


class TenantLimiter:
    def __init__(self, clock=time.monotonic) -> None:
        self._clock = clock
        self._lock = threading.Lock()
        self._buckets: dict[tuple[str, str], Bucket] = {}

    def _bucket(self, tenant: str, kind: str, per_minute: int) -> Bucket:
        key = (tenant, kind)
        bucket = self._buckets.get(key)
        if bucket is None:
            now = self._clock()
            bucket = Bucket(
                capacity=float(per_minute),
                refill_per_s=per_minute / 60.0,
                level=float(per_minute),
                updated=now,
            )
            self._buckets[key] = bucket
        return bucket

    def try_acquire(self, tenant: str, rpm: int, tpm: int) -> tuple[bool, float]:
        """Return (allowed, retry_after_seconds)."""
        with self._lock:
            now = self._clock()
            req = self._bucket(tenant, "req", rpm)
            tok = self._bucket(tenant, "tok", tpm)
            req._refill(now)
            tok._refill(now)

            if req.level < 1.0:
                return False, (1.0 - req.level) / req.refill_per_s
            if tok.level <= 0.0:
                return False, (1.0 - tok.level) / tok.refill_per_s

            req.level -= 1.0
            return True, 0.0

    def charge_tokens(self, tenant: str, tpm: int, tokens: int) -> None:
        with self._lock:
            tok = self._bucket(tenant, "tok", tpm)
            tok._refill(self._clock())
            tok.level -= tokens
