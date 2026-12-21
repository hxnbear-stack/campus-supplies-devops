FROM python:3.13.7-slim-bookworm
WORKDIR /srv
COPY app/server.py .
RUN python -m py_compile server.py && mkdir /data && chown 10001:10001 /data
ENV ROLE=catalog BIND=0.0.0.0 DATABASE=/data/lab.db PYTHONDONTWRITEBYTECODE=1
USER 10001:10001
EXPOSE 8080
CMD ["python","server.py"]
