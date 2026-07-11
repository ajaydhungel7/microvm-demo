from flask import Flask, request, jsonify
import subprocess

app = Flask(__name__)

@app.route("/health")
def health():
    return jsonify({"status": "ok"})

@app.route("/exec", methods=["POST"])
def exec_cmd():
    result = subprocess.run(
        request.json["command"], shell=True, cwd="/workspace",
        capture_output=True, text=True, timeout=120
    )
    return jsonify({"stdout": result.stdout, "stderr": result.stderr, "returncode": result.returncode})

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)