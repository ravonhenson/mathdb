# Small image for linux/arm64 (Graviton): math is read by Gemini over the network, so
# there's no model here. (TexTeller stays available locally: uv sync --extra model.)
FROM python:3.12-slim AS build
COPY --from=ghcr.io/astral-sh/uv:0.9 /uv /usr/local/bin/uv
ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy UV_PYTHON_DOWNLOADS=never
# quickjs (the KaTeX check) has no arm64 wheel; build it here, not in the runtime image.
RUN apt-get update && apt-get install -y --no-install-recommends gcc libc6-dev && rm -rf /var/lib/apt/lists/*
WORKDIR /srv
COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-dev --no-install-project

FROM python:3.12-slim
# On Lambda, the Web Adapter runs uvicorn as is and turns invocations into HTTP requests.
# Elsewhere (docker run, ECS) the extension does nothing.
COPY --from=public.ecr.aws/awsguru/aws-lambda-adapter:0.9.1 /lambda-adapter /opt/extensions/lambda-adapter
ENV AWS_LWA_PORT=8000 AWS_LWA_READINESS_CHECK_PATH=/healthz
RUN useradd --system --uid 10001 --home /srv mathdb
ENV PATH=/srv/.venv/bin:$PATH PYTHONUNBUFFERED=1 MATHDB_ENV=prod
WORKDIR /srv
COPY --from=build /srv/.venv /srv/.venv
COPY app ./app
USER mathdb
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--factory", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
