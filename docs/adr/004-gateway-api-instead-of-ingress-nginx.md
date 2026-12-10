# ADR 004: Gateway API (Cilium) instead of ingress-nginx

**Status:** accepted

## Context

Kubernetes SIG Network announced the retirement of the community ingress-nginx controller, with maintenance ending in March 2026. Starting a new platform on it would mean a migration project on day one. The cluster already runs Cilium as CNI, which ships a Gateway API implementation based on Envoy.

## Decision

Use Gateway API (`Gateway` + `HTTPRoute`) served by Cilium. On kind the Envoy listener runs on the host network (port 8080). On AWS it would sit behind an NLB Service.

## Consequences

- (+) One fewer component to operate and patch. L7 traffic shows up in Hubble.
- (+) Gateway API is the upstream direction: role-oriented (platform owns the `Gateway`, app teams own `HTTPRoute`s).
- (-) TLS is not set up in the lab. On AWS: cert-manager with a `Gateway` listener on 443, or TLS ending at an NLB with ACM.
