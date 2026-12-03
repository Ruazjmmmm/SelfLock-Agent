import hmac
import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


def generate_reply(messages):
    request = Request(
        "https://api.openai.com/v1/responses",
        headers={
            "Authorization": "Bearer " + os.environ["OPENAI_API_KEY"],
            "Content-Type": "application/json",
        },
        data=json.dumps({
            "model": os.getenv("OPENAI_MODEL", "gpt-4.1-mini"),
            "store": False,
            "instructions": (
                "你是 SelfLock 专注助手。用中文简短回答。只有最后一条用户消息明确"
                "要求屏蔽抖音时，才返回 suggest_lock，否则返回 none。"
                "suggest_lock 只会让 iPhone 打开确认框。不要声称已屏蔽或已解除。"
            ),
            "input": messages,
            "max_output_tokens": 400,
            "text": {"format": {
                "type": "json_schema",
                "name": "selflock_reply",
                "strict": True,
                "schema": {
                    "type": "object",
                    "properties": {
                        "reply": {"type": "string"},
                        "action": {"type": "string", "enum": ["none", "suggest_lock"]},
                    },
                    "required": ["reply", "action"],
                    "additionalProperties": False,
                },
            }},
        }).encode(),
    )
    with urlopen(request, timeout=20) as response:
        result = json.load(response)
    for item in result.get("output", []):
        for part in item.get("content", []):
            if part.get("type") == "output_text":
                return json.loads(part["text"])
    return {"reply": "暂时无法回答这条消息。", "action": "none"}


def valid_messages(messages):
    return (
        isinstance(messages, list)
        and 1 <= len(messages) <= 7
        and all(
            isinstance(message, dict)
            and set(message) == {"role", "content"}
            and message["role"] in ("user", "assistant")
            and isinstance(message["content"], str)
            and 1 <= len(message["content"]) <= 6000
            for message in messages
        )
        and messages[-1]["role"] == "user"
    )


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(10)

    def respond(self, status, value):
        body = json.dumps(value, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self.respond(200, {"status": "ok"})
        else:
            self.respond(404, {"error": "not_found"})

    def do_POST(self):
        if self.path != "/chat":
            self.respond(404, {"error": "not_found"})
            return
        if not hmac.compare_digest(
            self.headers.get("Authorization", "").encode(),
            ("Bearer " + os.environ["SELFLOCK_TOKEN"]).encode(),
        ):
            self.respond(401, {"error": "unauthorized"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 65536:
                self.respond(413, {"error": "invalid_size"})
                return
            payload = json.loads(self.rfile.read(length))
            messages = payload.get("messages") if isinstance(payload, dict) else None
            if not valid_messages(messages):
                raise ValueError("invalid messages")
        except (ValueError, TimeoutError):
            self.respond(400, {"error": "invalid_payload"})
            return
        try:
            result = generate_reply(messages)
        except (HTTPError, URLError, TimeoutError, ValueError):
            self.respond(502, {"error": "upstream_unavailable"})
            return
        self.respond(200, result)


if __name__ == "__main__":
    for name in ("SELFLOCK_TOKEN", "OPENAI_API_KEY"):
        if not os.environ.get(name):
            raise SystemExit(f"Set {name} in the server environment.")
    if len(os.environ["SELFLOCK_TOKEN"]) < 32:
        raise SystemExit("SELFLOCK_TOKEN must be at least 32 characters.")
    with HTTPServer(("127.0.0.1", 8080), Handler) as server:
        server.serve_forever()
