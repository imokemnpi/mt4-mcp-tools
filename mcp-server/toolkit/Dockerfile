FROM python:3.12-slim
WORKDIR /adapter
COPY proxy.py .
USER 65534:65534
ENTRYPOINT ["python", "-u", "/adapter/proxy.py"]
