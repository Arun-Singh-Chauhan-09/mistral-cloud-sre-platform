"""Gateway configuration, loaded once from environment variables."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass, field


def hash_key(raw_key: str) -> str:
    """API keys are stored and compared as SHA-256 hashes, never in plain text."""
    return hashlib.sha256(raw_key.encode("utf-8")).hexdigest()


@dataclass(frozen=True)
class Tenant:
    name: str
    tokens_per_minute: int
    requests_per_minute: int


@dataclass(frozen=True)
class Settings:
    backend_url: str
    request_timeout_s: float
    max_body_bytes: int
    # key = sha256(api key) -> tenant
    tenants: dict[str, Tenant] = field(default_factory=dict)

    @classmethod
    def from_env(cls) -> "Settings":
        # TENANTS_JSON comes from a Kubernetes Secret (Sealed Secret in git).
        # Format: {"<sha256-of-key>": {"name": "acme", "tpm": 20000, "rpm": 60}}
        raw = os.environ.get("TENANTS_JSON", "{}")
        parsed = json.loads(raw)
        tenants = {
            key_hash: Tenant(
                name=cfg["name"],
                tokens_per_minute=int(cfg.get("tpm", 10000)),
                requests_per_minute=int(cfg.get("rpm", 60)),
            )
            for key_hash, cfg in parsed.items()
        }
        return cls(
            backend_url=os.environ.get("BACKEND_URL", "http://model-backend:8080").rstrip("/"),
            request_timeout_s=float(os.environ.get("REQUEST_TIMEOUT_S", "120")),
            max_body_bytes=int(os.environ.get("MAX_BODY_BYTES", str(64 * 1024))),
            tenants=tenants,
        )
