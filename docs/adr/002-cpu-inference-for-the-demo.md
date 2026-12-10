# ADR 002: CPU inference with llama.cpp for the demo

**Status:** accepted

## Context

The platform's reliability mechanics (probes, rollouts, SLOs, rate limiting, node loss) are the point of the project, not model quality. GPUs cost several euros per hour and do not run on a laptop.

## Decision

Serve `Qwen2.5-0.5B-Instruct` (Q4_K_M GGUF, ~400 MB) with the llama.cpp server on CPU:

- OpenAI-compatible `/v1/chat/completions`, so the gateway and clients are the same as with vLLM
- native Prometheus metrics (`--metrics`): queue depth, tokens/s, KV-cache use
- `--parallel 4` slots, which behave like batching slots on a GPU server

## What changes on GPUs

| Here | On a GPU fleet |
|---|---|
| llama.cpp CPU image | vLLM / TensorRT-LLM CUDA image |
| `resources.requests.cpu` | `resources.limits["nvidia.com/gpu"]: 1` + NVIDIA device plugin / GPU operator |
| CPU worker pool | `gpu` pool in Terraform (`gpu_worker_count`, tainted `nvidia.com/gpu`) |
| model downloaded to `emptyDir` | weights pre-staged on node-local NVMe or baked into an image; start-up time matters a lot more at 70B+ |
| `llamacpp:requests_deferred` | `vllm:num_requests_waiting`, GPU utilisation from DCGM exporter |
