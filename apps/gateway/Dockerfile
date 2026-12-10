# syntax=docker/dockerfile:1.7
#
# Base image history: the first version used gcr.io/distroless/python3-debian12.
# Trivy in CI failed the build with 48 fixable HIGH CVEs (glibc, expat, krb5,
# libpython3.11): the distroless Python image lagged behind Debian security
# updates. Now: python slim + OS patches applied at build time, pip removed
# from the runtime, non-root user, read-only root filesystem (set in the chart).
# Trivy still gates every build on fixable HIGH/CRITICAL findings.

FROM python:3.12-slim AS build
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /src
RUN python -m venv /venv
COPY requirements.txt .
RUN /venv/bin/pip install -r requirements.txt \
 && /venv/bin/pip uninstall -y pip
COPY app ./app

FROM python:3.12-slim
# hadolint ignore=DL3005
RUN apt-get update \
 && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/* \
 && python -m pip uninstall -y pip \
 && useradd --uid 65532 --no-create-home --shell /usr/sbin/nologin app
WORKDIR /srv
COPY --from=build /venv /venv
COPY --from=build /src/app ./app
ENV PATH=/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1
USER 65532:65532
EXPOSE 8000
ENTRYPOINT ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
