# Backend image for Cloud Run. Build it with ..\deploy.ps1, which copies the
# vision weights into weights/ first; see DEPLOY.md.
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    YOLO_CONFIG_DIR=/tmp/ultralytics

# OpenCV, which ultralytics pulls in, needs these shared libraries.
RUN apt-get update \
    && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# CPU-only torch first, so ultralytics does not pull the CUDA build (GBs).
RUN pip install --index-url https://download.pytorch.org/whl/cpu \
    torch==2.14.1 torchvision==0.29.1
COPY requirements.txt .
RUN pip install -r requirements.txt

COPY . .
RUN test -f weights/detector.pt && test -f weights/classifier.pt \
    || (echo "weights/detector.pt and weights/classifier.pt are missing: deploy with deploy.ps1" && exit 1)

ENV DETECTOR_WEIGHTS=/app/weights/detector.pt \
    CLS_WEIGHTS=/app/weights/classifier.pt \
    PRELOAD_MODELS=1

EXPOSE 8080
CMD ["sh", "-c", "exec uvicorn main:app --host 0.0.0.0 --port ${PORT:-8080}"]
