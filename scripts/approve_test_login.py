"""Approve a single login in the isolated CI server using its browser UI."""
import os
import sys
import time
from urllib.parse import urlsplit
from selenium import webdriver
from selenium.webdriver.common.by import By
from selenium.webdriver.support.ui import WebDriverWait

url = sys.argv[1]
assert urlsplit(url).netloc == "localhost:8443"
options = webdriver.ChromeOptions()
options.add_argument("--headless=new")
options.add_argument("--no-sandbox")
options.add_argument("--disable-dev-shm-usage")
options.add_argument("--lang=en-US")
options.accept_insecure_certs = True
with webdriver.Chrome(options=options) as browser:
    browser.get(url)
    deadline = time.monotonic() + 70
    while time.monotonic() < deadline:
        passwords = browser.find_elements(By.CSS_SELECTOR, "input[type=password]")
        if any(element.is_displayed() for element in passwords):
            user = next(element for element in browser.find_elements(By.CSS_SELECTOR, "input[name=user], input[autocomplete=username]") if element.is_displayed())
            user.clear()
            user.send_keys("tester")
            secret = next(element for element in passwords if element.is_displayed())
            secret.send_keys(os.environ["NC_TEST_PASSWORD"])
            secret.send_keys("\ue007")
            time.sleep(2)
            continue
        buttons = browser.find_elements(By.CSS_SELECTOR, "input[type=submit],button[type=submit]")
        active = [b for b in buttons if b.is_displayed() and b.is_enabled()]
        if active:
            grant = "grant" in ((active[0].get_attribute("value") or "") + active[0].text).lower()
            active[0].click()
            if grant:
                WebDriverWait(browser, 30).until(
                    lambda page: any(heading.text == "Account connected"
                                     for heading in page.find_elements(By.CSS_SELECTOR, ".picker-window h2"))
                )
                break
        time.sleep(0.7)
    else:
        raise RuntimeError("The test login did not reach the Nextcloud grant form")
