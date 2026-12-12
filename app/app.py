"""CloudWatch Profiles demo app (Python). Standard library only.

GET /api/report : CPU-bound work. The mode file switches between a slow and a fast version.
GET /api/wait   : waits 50-200 ms (I/O wait; on-CPU profilers do not see it).
GET /health     : health check.
"""
import os
import random
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("PORT", "8081"))
MODE_FILE = os.environ.get("MODE_FILE", "/opt/profiles-demo/python/mode")


def is_slow_mode():
    try:
        with open(MODE_FILE) as f:
            return f.read().strip() == "slow"
    except OSError:
        return False


def generate_orders(n):
    return [(f"order-{i}", f"customer-{random.randrange(2000)}", random.randrange(1, 10000)) for i in range(n)]


def unique_customers_slow(orders):
    # Deliberately slow: membership test on a list is O(n), so the loop is O(n^2).
    seen = []
    for _, customer, _ in orders:
        if customer not in seen:
            seen.append(customer)
    return seen


def unique_customers_fast(orders):
    return list(dict.fromkeys(customer for _, customer, _ in orders))


def build_report(slow):
    orders = generate_orders(4000)
    customers = unique_customers_slow(orders) if slow else unique_customers_fast(orders)
    total = sum(amount for _, _, amount in orders)
    return f"customers={len(customers)} total={total}\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/api/report"):
            body = build_report(is_slow_mode())
        elif self.path.startswith("/api/wait"):
            time.sleep(random.uniform(0.05, 0.2))
            body = "waited\n"
        elif self.path.startswith("/health"):
            body = "ok\n"
        else:
            self.send_error(404)
            return
        data = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
