# FilePath: apps/mobile/ios-ui-tests/groq_stand_in.py
"""Answers the three Groq calls the app makes, so the simulator needs no real key: any key is
valid and every recording says the same thing. The workflow points only its own build here."""

import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SAID = "hello from the simulator"


class Groq(BaseHTTPRequestHandler):
    def answer(self, body):
        data = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.answer({"object": "list", "data": []})

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path.endswith("/audio/transcriptions"):
            self.answer({"text": SAID, "language": "english", "duration": 2, "segments": []})
        else:
            self.answer({"choices": [{"message": {"role": "assistant", "content": SAID}}]})


ThreadingHTTPServer(("127.0.0.1", 8787), Groq).serve_forever()
