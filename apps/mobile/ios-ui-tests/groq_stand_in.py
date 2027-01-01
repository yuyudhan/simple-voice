# FilePath: apps/mobile/ios-ui-tests/groq_stand_in.py
"""Answers the three Groq calls the app makes, so the simulator needs no real key: any key is
valid and every recording says the same thing. With `--refuse` it turns every recording down, as
Groq does a wrong key. The workflow points only its own build here."""

import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SAID = "hello from the simulator"
REFUSES = "--refuse" in sys.argv[1:]


class Groq(BaseHTTPRequestHandler):
    def answer(self, body, status=200):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.answer({"object": "list", "data": []})

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if REFUSES:
            self.answer({"error": {"message": "Invalid API Key", "code": "invalid_api_key"}}, 401)
        elif self.path.endswith("/audio/transcriptions"):
            self.answer({"text": SAID, "language": "english", "duration": 2, "segments": []})
        else:
            self.answer({"choices": [{"message": {"role": "assistant", "content": SAID}}]})


ThreadingHTTPServer(("127.0.0.1", 8787), Groq).serve_forever()
