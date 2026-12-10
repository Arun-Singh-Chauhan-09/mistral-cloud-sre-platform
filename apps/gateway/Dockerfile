# syntax=docker/dockerfile:1.7
# Multi-stage build: dependencies are installed in a full image, then only the
# virtualenv and app code are copied into a distroless runtime (no shell, no
# package manager, runs as non-root uid 65532).

# Build stage Python must match the distroless runtime (Debian 12 = Python 3.11),
# otherwise compiled wheels (uvloop, httptools) will not import at runtime.
FROM python:3.11-slim AS build
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /src
RUN python -m venv /venv
COPY requirements.txt .
RUN /venv/bin/pip install -r requirements.txt
COPY app ./app

FROM gcr.io/distroless/python3-debian12:nonroot
WORKDIR /srv
COPY --from=build /venv /venv
COPY --from=build /src/app ./app
ENV PYTHONPATH=/venv/lib/python3.11/site-packages \
    PYTHONUNBUFFERED=1
USER 65532:65532
EXPOSE 8000
ENTRYPOINT ["python3", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
