# Egress allowlist proxy for container pods (see isolation/egress-proxy.py).
FROM python:3.13-alpine@sha256:758d04216452bb905dc25d2c34792b88c111eb4306b754a4cabb655293fca8a5
COPY egress-proxy.py /usr/local/bin/egress-proxy.py
USER 65534:65534
ENTRYPOINT ["python3", "-I", "/usr/local/bin/egress-proxy.py"]
