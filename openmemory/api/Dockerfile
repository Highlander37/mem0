FROM python:3.12-slim

ARG GIT_REV=unknown
LABEL org.opencontainers.image.name="mem0/openmemory-mcp"
LABEL org.opencontainers.image.version=${GIT_REV}

WORKDIR /usr/src/openmemory

COPY requirements.txt .
RUN pip install -r requirements.txt

COPY config.json .
COPY . .

ENV OPENMEMORY_GIT_REV=${GIT_REV}

EXPOSE 8765
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8765"]
