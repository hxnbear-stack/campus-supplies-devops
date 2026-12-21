import unittest
from pathlib import Path

from selenium import webdriver
from selenium.webdriver.support.ui import WebDriverWait


class Workflow(unittest.TestCase):
    def test_reserve_and_reload(self):
        driver = webdriver.Remote(
            command_executor="http://browser:4444",
            options=webdriver.ChromeOptions(),
        )
        self.addCleanup(driver.quit)
        wait = WebDriverWait(driver, 15)
        results = Path("results")

        def by(element_id):
            return driver.find_element("id", element_id)

        try:
            capabilities = driver.capabilities
            chrome = capabilities.get("chrome", {})
            print(f"WebDriver browser {capabilities.get('browserName')} "
                  f"{capabilities.get('browserVersion')}, platform {capabilities.get('platformName')}")
            print(f"ChromeDriver {chrome.get('chromedriverVersion', 'unreported')}")
            driver.get("http://web:8080/")
            wait.until(lambda _: by("buy").is_enabled())
            self.assertEqual(by("item").text, "Notebook · Rs 150")
            print("PASS item and expected price displayed")
            by("buy").click()
            wait.until(lambda _: by("status").text.startswith("Reserved #"))
            confirmation = by("status").text
            expected = confirmation.split()[1] + " Notebook"
            wait.until(lambda _: expected in by("history").text)
            print(f"PASS reservation confirmed and listed ({confirmation})")
            driver.refresh()
            wait.until(lambda _: expected in by("history").text)
            print("PASS reservation still listed after page reload")
            self.assertTrue(driver.save_screenshot(str(results / "success-after-reload.png")))
        except Exception:
            try:
                if driver.save_screenshot(str(results / "failure.png")):
                    print("Saved failure.png from the browser session")
            except Exception as screenshot_error:
                print(f"Unable to save failure screenshot: {screenshot_error}")
            raise
