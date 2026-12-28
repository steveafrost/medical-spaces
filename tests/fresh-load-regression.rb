#!/usr/bin/env ruby
# Fresh-load / restore regression check for Medical Spaces.
# Requires Ruby selenium-webdriver, Firefox, and python3.
# Run: ruby tests/fresh-load-regression.rb
# Optional: BASE_URL=http://127.0.0.1:4173 ruby tests/fresh-load-regression.rb

require "json"
require "net/http"
require "pathname"
require "selenium-webdriver"
require "socket"
require "timeout"
require "uri"

ROOT = File.expand_path("..", __dir__)
BASE_URL = ENV.fetch("BASE_URL", "")

def free_port
  server = TCPServer.new("127.0.0.1", 0)
  port = server.addr[1]
  server.close
  port
end

def wait_for_server(base)
  Timeout.timeout(10) do
    loop do
      begin
        response = Net::HTTP.get_response(URI(base + "/"))
        return if response.is_a?(Net::HTTPSuccess)
      rescue StandardError
        # Server is still starting.
      end
      sleep 0.1
    end
  end
end

server_pid = nil
base = BASE_URL
if base.empty?
  port = free_port
  server_pid = Process.spawn("python3", "-m", "http.server", port.to_s, "--bind", "127.0.0.1",
                             chdir: ROOT, out: File::NULL, err: File::NULL)
  at_exit do
    if server_pid
      Process.kill("TERM", server_pid) rescue nil
      Process.wait(server_pid) rescue nil
    end
  end
  base = "http://127.0.0.1:#{port}"
  wait_for_server(base)
end

options = Selenium::WebDriver::Firefox::Options.new
options.add_argument("--headless")
options.add_argument("--width=1200")
options.add_argument("--height=800")
driver = Selenium::WebDriver.for(:firefox, options: options)
failures = []

def check(name, condition, detail, failures)
  if condition
    puts "PASS #{name}"
  else
    failures << name
    puts "FAIL #{name}: #{detail}"
  end
end

def state(driver)
  JSON.parse(driver.execute_script(<<~'JS'))
    const input = document.getElementById('input');
    const output = document.getElementById('output');
    return JSON.stringify({
      input: input.value.length,
      output: output.value.length,
      reviewOpen: document.getElementById('review').open,
      status: document.getElementById('status').textContent,
      title: document.getElementById('stepTitle').textContent
    });
  JS
end

def wait_until(timeout = 5)
  deadline = Time.now + timeout
  until yield
    raise "Timed out waiting for condition" if Time.now > deadline
    sleep 0.1
  end
end

def wait_for_run(driver)
  wait_until { state(driver)["output"] > 0 }
end

def skip_if_review_open(driver)
  if driver.execute_script("return document.getElementById('review').open")
    driver.find_element(id: "skipReview").click
    wait_until { !driver.execute_script("return document.getElementById('review').open") }
  end
end

def wait_for_fresh(driver, base)
  wait_until do
    driver.execute_script("return document.readyState === 'complete' && !!document.getElementById('input') && !!document.getElementById('output')")
  end
  # Let deferred browser form/history restoration settle before inspecting.
  sleep 0.9
end

def assert_blank(driver, label, failures)
  current = state(driver)
  blank = current["input"].zero? && current["output"].zero? && !current["reviewOpen"] && current["status"].empty?
  check("#{label}: panes clear and no stale review", blank, current.to_json, failures)
end

begin
  # Fresh load is visibly empty.
  driver.navigate.to(base + "/")
  wait_for_fresh(driver, base)
  assert_blank(driver, "fresh load", failures)

  # Typing remains normally editable in-session; Format populates preview.
  input = driver.find_element(id: "input")
  input.send_keys("Patientpresentsforfollowup.")
  check("in-session editing preserved", input.attribute("value") == "Patientpresentsforfollowup.",
        input.attribute("value").inspect, failures)
  driver.find_element(id: "run").click
  wait_for_run(driver)
  skip_if_review_open(driver)
  check("Format populates preview", state(driver)["output"] > 0, state(driver).to_json, failures)

  # Reload after typed input and formatted preview clears both panes.
  driver.navigate.refresh
  wait_for_fresh(driver, base)
  assert_blank(driver, "reload after typing/formatting", failures)

  # Explicit Demo still works, then reload clears both panes.
  driver.find_element(id: "demo").click
  wait_until { state(driver)["input"] > 0 }
  driver.find_element(id: "run").click
  wait_for_run(driver)
  skip_if_review_open(driver)
  check("Demo works", state(driver)["output"] > 0, state(driver).to_json, failures)
  driver.navigate.refresh
  wait_for_fresh(driver, base)
  assert_blank(driver, "reload after Demo", failures)

  # Back/forward restoration returns to clear panes.
  driver.navigate.to(base + "/")
  wait_for_fresh(driver, base)
  driver.find_element(id: "input").send_keys("Patientpresentsfordischarge.")
  driver.find_element(id: "run").click
  wait_for_run(driver)
  skip_if_review_open(driver)
  driver.navigate.to(base + "/sources.html")
  wait_until { driver.current_url.end_with?("/sources.html") }
  driver.navigate.back
  wait_for_fresh(driver, base)
  assert_blank(driver, "back restoration", failures)
  driver.navigate.forward
  wait_until { driver.current_url.end_with?("/sources.html") }
  driver.navigate.back
  wait_for_fresh(driver, base)
  assert_blank(driver, "repeated back restoration", failures)

  # Reload while review is open leaves no stale modal or panes.
  driver.navigate.to(base + "/")
  wait_for_fresh(driver, base)
  driver.find_element(id: "input").send_keys("Patientpresentsforfollowup.")
  driver.find_element(id: "run").click
  wait_until { driver.execute_script("return document.getElementById('review').open") }
  check("Review opens in-session", state(driver)["title"] == "Review", state(driver).to_json, failures)
  driver.navigate.refresh
  wait_for_fresh(driver, base)
  assert_blank(driver, "reload with open Review", failures)

  # Unrelated browser storage is not cleared by the fresh-load reset.
  driver.execute_script("localStorage.setItem('medical-spaces-regression-preserve', 'keep')")
  driver.navigate.refresh
  wait_for_fresh(driver, base)
  preserved = driver.execute_script("return localStorage.getItem('medical-spaces-regression-preserve')")
  check("unrelated storage preserved", preserved == "keep", preserved.inspect, failures)
  driver.execute_script("localStorage.removeItem('medical-spaces-regression-preserve')")
ensure
  driver.quit
end

if failures.empty?
  puts "ALL PASS"
else
  puts "#{failures.length} FAILED: #{failures.join(', ')}"
  exit 1
end
