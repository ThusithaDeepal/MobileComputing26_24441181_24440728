FROM python:3.11-slim

WORKDIR /srv
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Models: use local copies if present (edge build on the laptop), otherwise
# download them during the build (cloud build from GitHub, where the .tflite
# files are not committed).
COPY scripts/download_models.py ./scripts/
COPY models ./models
RUN python scripts/download_models.py --out /srv/models

COPY app ./app

ENV SERVER_ROLE=edge NUM_THREADS=4 PORT=8000
EXPOSE 8000

# PORT is set by cloud hosts such as Render/Railway
CMD ["sh", "-c", "uvicorn app.main:app --host 0.0.0.0 --port ${PORT}"]
