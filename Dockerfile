# fortigate-threatfeeds: merged threat-feed IP block list for FortiGate, served over HTTP.
FROM python:3.13-alpine

LABEL org.opencontainers.image.title="fortigate-threatfeeds" \
      org.opencontainers.image.description="Public IP threat feeds merged into one FortiGate External Block List" \
      org.opencontainers.image.source="https://github.com/Benjamin-Italiaander/fortigate-threatfeeds" \
      org.opencontainers.image.licenses="MIT"

RUN apk add --no-cache tzdata

COPY fortigate-threatfeeds /usr/local/bin/fortigate-threatfeeds

# Everything the container writes goes to /data, which compose bind-mounts to the host.
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    FGTF_CONFIG=/config/config.json \
    FGTF_OUTPUT_DIR=/data/output \
    FGTF_CACHE_DIR=/data/cache \
    FGTF_LOG_FILE=/data/logs/fortigate-threatfeeds.log \
    FGTF_BIND=0.0.0.0 \
    FGTF_PORT=8080

EXPOSE 8080

HEALTHCHECK --interval=60s --timeout=5s --start-period=20s --retries=3 \
    CMD python3 -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/healthz', timeout=4)"

# Starts as root only to hand /data to PUID:PGID, then drops privileges.
ENTRYPOINT ["python3", "-I", "/usr/local/bin/fortigate-threatfeeds"]
CMD ["run"]
