FROM python:3.13-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt .
RUN apt-get update && apt-get install -y --no-install-recommends blender ca-certificates && rm -rf /var/lib/apt/lists/*
RUN pip install --no-cache-dir -r requirements.txt && useradd --system --uid 10001 memowe && mkdir /data && chown memowe /data
COPY . .
USER memowe
CMD ["uvicorn","memowe.asgi:application","--host","0.0.0.0","--port","8000","--workers","1"]
