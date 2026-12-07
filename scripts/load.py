#!/usr/bin/env python3
"""Exercise the sentiment Service from a bounded Kubernetes Job."""
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection
import json
import os
import time
from urllib.parse import urlencode

HOST = "sentiment.sentiment.svc.cluster.local"
DURATION = int(os.environ.get("DURATION_SECONDS", "150"))
WORKERS = int(os.environ.get("WORKERS", "16"))
SAMPLES = (
    "excellent quality and fast delivery " * 48,
    "very poor quality, would not recommend " * 45,
    "the application is written in java " * 52,
)


def exercise(worker, deadline):
    counts = Counter()
    served_by = Counter()
    connection = HTTPConnection(HOST, timeout=4)
    urls = ["/api/sentiment?" + urlencode({"text": s}) for s in SAMPLES]
    index = worker
    try:
        while time.monotonic() < deadline:
            try:
                connection.request("GET", urls[index % len(urls)])
                response = connection.getresponse()
                body = response.read()
                counts[str(response.status)] += 1
                if response.status == 200:
                    label = json.loads(body)["sentiment"]
                    if label not in {"neutral", "negative", "positive"}:
                        raise ValueError(f"unexpected label {label!r}")
                    served_by[response.getheader("X-Served-By", "unknown")] += 1
            except (OSError, ValueError, KeyError) as failure:
                counts[type(failure).__name__] += 1
                connection.close()
                time.sleep(0.1)
            index += 1
            if (index - worker) % 32 == 0:
                connection.close()
    finally:
        connection.close()
    return counts, served_by


def main():
    if not (1 <= WORKERS <= 64 and 15 <= DURATION <= 300):
        raise SystemExit("Use 1–64 workers and 15–300 seconds")
    status_totals, replicas = Counter(), Counter()
    deadline = time.monotonic() + DURATION
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        for statuses, pods in pool.map(exercise, range(WORKERS), [deadline] * WORKERS):
            status_totals.update(statuses)
            replicas.update(pods)
    print(json.dumps({"duration_seconds": DURATION, "status": status_totals, "served_by": replicas}, indent=2))
    if status_totals.get("200", 0) <= 0 or status_totals["200"] / status_totals.total() < 0.99:
        raise SystemExit("The load run requires at least 99% HTTP 200")


if __name__ == "__main__":
    main()
