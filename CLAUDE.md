# Claude Code — Project Instructions

## Code execution

**Always execute code inside the Lambda MicroVM — never run user code locally.**

Use the `/exec` endpoint on the running MicroVM for all code execution tasks (installing packages, running scripts, reading files, etc.).

### Workflow

1. **Read `config.md`** for the image ARN and execution role ARN.
2. **Launch a MicroVM** if none is already running:
   ```
   aws lambda-microvms run-microvm \
     --image-identifier <image-arn-from-config.md> \
     --execution-role-arn <exec-role-from-config.md> \
     --ingress-network-connectors "arn:aws:lambda:us-east-1:aws:network-connector:aws-network-connector:ALL_INGRESS" \
     --egress-network-connectors "arn:aws:lambda:us-east-1:aws:network-connector:aws-network-connector:INTERNET_EGRESS" \
     --region us-east-1
   ```
3. **Generate an auth token** (max 60 min, port 8080):
   ```
   aws lambda-microvms create-microvm-auth-token \
     --microvm-identifier <microvm-id> \
     --expiration-in-minutes 60 \
     --allowed-ports '[{"port":8080}]' \
     --region us-east-1
   ```
4. **POST to `/exec`** — no port in the URL; the proxy routes internally:
   ```
   curl -s -X POST "https://<endpoint>/exec" \
     -H "X-aws-proxy-auth: <token>" \
     -H "Content-Type: application/json" \
     -d '{"command": "<shell command>"}'
   ```
   The server runs commands in `/workspace` by default (see `server.py`).

### Passing multi-line scripts

Use base64 to avoid shell quoting issues:
```bash
B64=$(base64 -i /tmp/script.py | tr -d '\n')
CMD="echo ${B64} | base64 -d > /workspace/script.py && python3 /workspace/script.py"
```

### Key facts

- The MicroVM endpoint has **no port number** in the URL — use `https://<endpoint>/exec`, not `https://<endpoint>:8080/exec`.
- Auth tokens are **short-lived** (max 60 min). Refresh before expiry for long sessions.
- `/workspace` **persists across suspend/resume** — installed packages and written files survive.
- Use `suspend-microvm` / `resume-microvm` to pause/restore state; use `terminate-microvm` when done.

## Security

- **Never hardcode auth tokens or endpoints** in committed files. Tokens are ephemeral — generate them fresh each session.
- `shell_runner.py` is in `.gitignore` — keep local scripts with tokens out of version control.
- The execution role ARN and image ARN in `config.md` are not secrets, but avoid committing active auth tokens anywhere.

## AWS MCP plugin

This project requires the `aws-core` MCP server (provides `aws___call_aws` and related tools). Verify it is connected before starting:
```
claude mcp list
```
Expected: `plugin:aws-core:aws-mcp ... ✓ Connected`
