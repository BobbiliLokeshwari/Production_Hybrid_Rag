# Document Assistant: one image with the built web UI and the Python server.

# ---- Stage 1: build the web UI
FROM node:22-slim AS web
WORKDIR /web
COPY web/package.json web/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY web/ ./
RUN npm run build

# ---- Stage 2: the app
FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DEFAULT_TIMEOUT=120 \
    PIP_RETRIES=10 \
    KB_DATA_DIR=/data \
    KB_REQUIRE_LOGIN=1
WORKDIR /app

# Python packages. If wheels/ holds pre-downloaded packages (see deploy/README.md, for slow networks),
# install only from there; otherwise download from PyPI as usual (GitHub Actions does this).
COPY requirements.txt requirements-server.txt ./
RUN --mount=type=bind,source=wheels,target=/wheels \
    if ls /wheels/*.whl >/dev/null 2>&1; then \
      pip install --no-index --find-links /wheels -r requirements.txt -r requirements-server.txt; \
    else \
      pip install -r requirements.txt -r requirements-server.txt; \
    fi

COPY config.py main.py ./
COPY core/ core/
COPY rag/ rag/
COPY server/ server/
COPY --from=web /web/dist ./web/dist

RUN useradd --system --uid 1000 app && mkdir -p /data && chown app /data
USER app
VOLUME /data
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz')"
CMD ["python", "-m", "uvicorn", "server.app:app", "--host", "0.0.0.0", "--port", "8000"]
