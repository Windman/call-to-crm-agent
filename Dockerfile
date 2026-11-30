# API (FastAPI + agent) в контейнере. UI сюда не входит — он запускается отдельно.
FROM python:3.14-slim

# uv берём готовым бинарником из официального образа (как COPY --from в multi-stage .NET).
COPY --from=ghcr.io/astral-sh/uv:0.13 /uv /uvx /bin/

WORKDIR /app
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy

# 1) Сначала только зависимости: этот слой кэшируется, пока не меняются pyproject.toml / uv.lock
#    (тот же приём, что COPY *.csproj + dotnet restore перед COPY . .).
COPY pyproject.toml uv.lock ./
RUN uv sync --locked --no-dev --no-install-project

# 2) Потом код. README.md нужен сборке пакета (он указан в pyproject.toml).
COPY README.md ./
COPY src ./src
RUN uv sync --locked --no-dev

# Контейнер работает в UTC — «сегодня» для агента берётся из BUSINESS_TIMEZONE (по умолчанию Asia/Tbilisi).
EXPOSE 8000
CMD ["uv", "run", "--no-sync", "fastapi", "run", "src/call_to_crm_agent/api.py", "--host", "0.0.0.0", "--port", "8000"]
