"""Exercise the running Compose stack from inside the web container."""
import json
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


def fetch(service, path, method="GET"):
    request = Request(f"http://{service}:8080{path}", method=method)
    with urlopen(request, timeout=6) as response:
        return response.read()


def wait_ready(service):
    for _ in range(30):
        try:
            fetch(service, "/ready")
            return
        except (URLError, TimeoutError):
            time.sleep(1)
    raise RuntimeError(f"{service} did not become ready")


def exercise():
    for service in ("db", "catalog", "orders", "web"):
        wait_ready(service)
        print(f"PASS {service} readiness")
    assert b"Campus supplies" in fetch("web", "/")
    item = json.loads(fetch("web", "/item"))
    assert item["name"] == "Notebook" and item["price"] == 150
    assert json.loads(fetch("web", "/orders")) == []
    assert json.loads(fetch("web", "/orders", "POST")) == {"id": 1}
    check_history()
    assert b"lab_requests_total" in fetch("web", "/metrics")
    print("PASS Compose page, item, reservation, history and metrics")


def check_history():
    assert json.loads(fetch("web", "/orders")) == [{"id": 1, "name": "Notebook"}]


def check_outage():
    try:
        fetch("web", "/ready")
    except HTTPError as error:
        assert error.code == 503, error.code
        print("PASS web readiness returned HTTP 503 with DB container stopped")
    else:
        raise AssertionError("Expected HTTP 503 with DB container stopped")


def check_recovery():
    wait_ready("web")
    check_history()
    print("PASS reservation persisted after restarting the same DB container")


if __name__ == "__main__":
    {"workflow": exercise, "outage": check_outage, "recovery": check_recovery}[sys.argv[1]]()
