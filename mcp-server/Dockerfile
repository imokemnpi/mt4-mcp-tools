FROM python:3.12-slim

WORKDIR /app
COPY pyproject.toml ./
COPY src/fx_analyzer_mcp ./src/fx_analyzer_mcp
RUN pip install --no-cache-dir .

ENV PYTHONUNBUFFERED=1
