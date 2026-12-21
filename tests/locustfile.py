"""Read-only traffic through the web Service. No production data required."""
from locust import HttpUser, task, between


class CampusReader(HttpUser):
    wait_time = between(0.01, 0.05)

    @task(4)
    def item(self):
        with self.client.get('/item', catch_response=True, timeout=6) as response:
            if response.status_code != 200 or 'Notebook' not in response.text:
                response.failure('Catalog item unavailable')

    @task
    def history(self):
        with self.client.get('/orders', catch_response=True, timeout=6) as response:
            if response.status_code != 200 or not response.text.startswith('['):
                response.failure('Order history unavailable')
