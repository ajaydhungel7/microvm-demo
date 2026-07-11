# MicroVM Demo Prompts

### 1. Launch
```
Using the resources in config.md, launch a MicroVM from that image.
Attach ALL_INGRESS as the ingress network connector and INTERNET_EGRESS as
the egress connector. Give me the MicroVM ID and endpoint when it's running.
```

### 2. Use it
```
Generate an auth token for that MicroVM (expiration-in-minutes 60,
allowed-ports port=8080), then curl POST to https://<endpoint>/exec with
the X-aws-proxy-auth header — no port number in the URL, the proxy routes
it internally. Install numpy, then run a Python script that computes the
first 15 Fibonacci numbers and saves them to /workspace/fib.txt. Show the
stdout and read back the file to confirm it was written.
```

### 3. Suspend
```
Suspend that MicroVM.
```

### 4. Resume + prove state
```
Resume that MicroVM. Generate a fresh auth token and curl /exec to confirm
numpy is still installed, then read back fib.txt to confirm it's still there.
```

### 5. Terminate
```
Terminate that MicroVM.
```