FROM public.ecr.aws/lambda/microvms:al2023-minimal
RUN dnf install -y python3 python3-pip && dnf clean all
RUN pip install flask
WORKDIR /app
COPY server.py .
RUN mkdir -p /workspace
EXPOSE 8080
CMD ["python3", "/app/server.py"]