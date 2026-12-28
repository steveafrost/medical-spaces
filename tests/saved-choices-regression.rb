#!/usr/bin/env ruby
# Saved-choice / Demo regression check for Medical Spaces.
# Requires Ruby selenium-webdriver, Firefox, and python3.
# Run: ruby tests/saved-choices-regression.rb
# Optional: BASE_URL=http://127.0.0.1:4173 ruby tests/saved-choices-regression.rb

require "json"
require "net/http"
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
options.add_argument("--height=900")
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

def wait_until(timeout = 8)
  deadline = Time.now + timeout
  until yield
    raise "Timed out waiting for condition" if Time.now > deadline
    sleep 0.1
  end
end

def wait_fresh(driver)
  wait_until do
    driver.execute_script("return document.readyState === 'complete' && !!document.getElementById('input') && !!document.getElementById('output')")
  end
  sleep 0.4
end

def review_state(driver)
  JSON.parse(driver.execute_script(<<~'JS'))
    const dialog = document.getElementById('review');
    const row = document.querySelector('#rows .row');
    return JSON.stringify({
      open: dialog.open,
      title: document.getElementById('stepTitle').textContent,
      position: document.getElementById('position').textContent,
      status: document.getElementById('status').textContent,
      word: row ? row.querySelector('b').textContent : null,
      tag: row ? row.querySelector('small').textContent : null,
      buttons: row ? [...row.querySelectorAll('button')].map(button => button.textContent) : [],
      output: document.getElementById('output').value
    });
  JS
end

def set_learning(driver, on)
  local_hidden = driver.execute_script("return document.getElementById('local').hidden")
  driver.find_element(id: "prefsButton").click if local_hidden
  checkbox = driver.find_element(id: "learn")
  checkbox.click if checkbox.selected? != on
  sleep 0.25
  driver.find_element(id: "prefsButton").click unless driver.execute_script("return document.getElementById('local').hidden")
  wait_until { driver.execute_script("return document.getElementById('local').hidden") }
end

def read_profile(driver)
  JSON.parse(driver.execute_script("return localStorage.getItem('medicalspaces.review.v1') || 'null'"))
end

def demo(driver, expect_review:)
  driver.find_element(id: "demo").click
  begin
    driver.switch_to.alert.accept
  rescue Selenium::WebDriver::Error::NoSuchAlertError
  end
  wait_until { driver.execute_script("return document.getElementById('input').value.length > 0") }
  driver.find_element(id: "run").click
  if expect_review
    wait_until { driver.execute_script("return document.getElementById('review').open") }
  else
    wait_until { driver.execute_script("return document.getElementById('output').value.length > 0") }
  end
  sleep 0.35
end

def collect_queue(driver)
  words = []
  20.times do
    current = review_state(driver)
    break unless current["open"] && current["word"]
    words << current["word"]
    next_button = driver.find_element(id: "next")
    break if next_button.attribute("disabled") || !next_button.displayed?
    next_button.click
    sleep 0.16
  end
  words
end

def close_review(driver)
  if driver.execute_script("return document.getElementById('review').open")
    driver.find_element(id: "skipReview").click
    wait_until { !driver.execute_script("return document.getElementById('review').open") }
  end
end

def choose_unreviewed_reading(driver, current)
  buttons = driver.find_elements(css: "#rows .row button")
  choice = buttons.each_with_index.find { |button, i| i.positive? && !current["output"].include?(button.text) }&.first || buttons[1] || buttons[0]
  [choice.text, (1...buttons.length).map { |i| buttons[i].text }.sort, choice]
end

begin
  driver.navigate.to(base + "/")
  wait_fresh(driver)
  driver.execute_script("localStorage.clear(); localStorage.setItem('medical-spaces-regression-keep', 'keep');")
  driver.navigate.refresh
  wait_fresh(driver)

  set_learning(driver, true)
  demo(driver, expect_review: true)
  initial = review_state(driver)
  check("demo opens unsaved review", initial["open"] && initial["position"] == "1 of 8", initial.to_json, failures)

  saved = []
  2.times do
    before = review_state(driver)
    word = before["word"]
    choice_text, option_texts, choice = choose_unreviewed_reading(driver, before)
    choice.click
    sleep 0.4
    saved << { "word" => word, "choice" => choice_text, "options" => option_texts }
  end
  profile = read_profile(driver)
  check("two choices persist in preferences", profile.is_a?(Hash) && profile["enabled"] == true && profile["rows"].length == 2,
        profile && { "enabled" => profile["enabled"], "rows" => profile["rows"].length }.to_json, failures)
  close_review(driver)
  saved.each do |entry|
    check("saved choice appears in first preview: #{entry['word'][0, 18]}", review_state(driver)["output"].include?(entry["choice"]),
          entry["choice"], failures)
  end

  # Rerun Demo: saved choices must apply and leave only unsaved words in the queue.
  demo(driver, expect_review: true)
  rerun = review_state(driver)
  check("rerun reduces review queue to unsaved words", rerun["open"] && rerun["position"] == "1 of 6",
        { "position" => rerun["position"], "status" => rerun["status"] }.to_json, failures)
  queue = collect_queue(driver)
  missing_saved = saved.select { |entry| queue.include?(entry["word"]) }
  check("rerun does not prompt saved words", missing_saved.empty?, { "queue" => queue, "saved" => saved.map { |e| e["word"] } }.to_json, failures)
  saved.each do |entry|
    check("rerun applies saved choice: #{entry['word'][0, 18]}", rerun["output"].include?(entry["choice"]), entry["choice"], failures)
  end
  close_review(driver)

  # Unsaved words still prompt and can be saved.
  demo(driver, expect_review: true)
  before_third = review_state(driver)
  third_word = before_third["word"]
  choice_text, option_texts, choice = choose_unreviewed_reading(driver, before_third)
  choice.click
  sleep 0.4
  saved << { "word" => third_word, "choice" => choice_text, "options" => option_texts }
  close_review(driver)
  check("third unsaved word saved", read_profile(driver)["rows"].length == 3, read_profile(driver)["rows"].length, failures)

  demo(driver, expect_review: true)
  third_rerun = review_state(driver)
  third_queue = collect_queue(driver)
  check("new saved word reduces queue to five", third_rerun["position"] == "1 of 5" && third_queue.length == 5,
        { "position" => third_rerun["position"], "queue" => third_queue.length }.to_json, failures)
  check("all three saved choices absent from queue", saved.none? { |entry| third_queue.include?(entry["word"]) },
        { "queue" => third_queue, "saved" => saved.map { |e| e["word"] } }.to_json, failures)
  close_review(driver)

  # Reload preserves preferences, applies them, and leaves panes blank until Demo.
  driver.navigate.refresh
  wait_fresh(driver)
  after_reload = review_state(driver)
  check("reload leaves panes blank", after_reload["output"].empty? && driver.execute_script("return document.getElementById('input').value.length") == 0,
        after_reload["output"].length.to_s, failures)
  check("reload keeps learning and choices", driver.execute_script("return document.getElementById('learn').checked") == true &&
        read_profile(driver)["rows"].length == 3, read_profile(driver)["rows"].length.to_s, failures)
  demo(driver, expect_review: true)
  reload_rerun = review_state(driver)
  reload_queue = collect_queue(driver)
  check("reload rerun uses saved choices without prompting", reload_rerun["position"] == "1 of 5" &&
        saved.none? { |entry| reload_queue.include?(entry["word"]) } &&
        saved.all? { |entry| reload_rerun["output"].include?(entry["choice"]) },
        { "position" => reload_rerun["position"], "queue" => reload_queue.length }.to_json, failures)
  close_review(driver)

  # Edited profile: change one saved vote to another candidate; reloaded run must use the new choice without prompting.
  edited = saved.first
  alternative = edited["options"].find { |option| option != edited["choice"] }
  edit_result = driver.execute_async_script(<<~'JS', edited["word"], edited["options"], alternative)
    const word = arguments[0], options = arguments[1], alternative = arguments[2], done = arguments[arguments.length - 1];
    (async () => {
      const profile = JSON.parse(localStorage.getItem('medicalspaces.review.v1'));
      const choices = [word, ...options];
      const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(JSON.stringify([profile.salt, ...choices])));
      const key = [...new Uint8Array(digest)].map(b => b.toString(16).padStart(2, '0')).join('');
      const row = profile.rows.find(r => r[0] === key);
      if (!row) return done({ found: false, rows: profile.rows.length });
      const votes = choices.map(() => 0);
      votes[choices.indexOf(alternative)] = 1;
      row.splice(1, row.length - 1, ...votes);
      profile.enabled = true;
      localStorage.setItem('medicalspaces.review.v1', JSON.stringify(profile));
      done({ found: true, rows: profile.rows.length, choices: choices.length });
    })().catch(error => done({ error: String(error) }));
  JS
  check("profile choice edited", edit_result["found"] == true, edit_result.to_json, failures)
  driver.navigate.refresh
  wait_fresh(driver)
  demo(driver, expect_review: true)
  edited_rerun = review_state(driver)
  edited_queue = collect_queue(driver)
  check("edited choice applies without prompting", edited_rerun["position"] == "1 of 5" &&
        !edited_queue.include?(edited["word"]) && edited_rerun["output"].include?(alternative) &&
        !edited_rerun["output"].include?(edited["choice"]),
        { "position" => edited_rerun["position"], "output_head" => edited_rerun["output"][0, 120] }.to_json, failures)
  close_review(driver)

  # Removed choices via Preferences -> Reset learning: learning off and all words prompt again.
  driver.find_element(id: "prefsButton").click
  driver.find_element(id: "erasePrefs").click
  driver.switch_to.alert.accept
  wait_until { driver.execute_script("return localStorage.getItem('medicalspaces.review.v1') === null") }
  driver.find_element(id: "prefsButton").click unless driver.execute_script("return document.getElementById('local').hidden")
  check("reset learning removes choices", read_profile(driver).nil? && !driver.execute_script("return document.getElementById('learn').checked"),
        read_profile(driver).inspect, failures)
  demo(driver, expect_review: true)
  removed_rerun = review_state(driver)
  removed_queue = collect_queue(driver)
  check("removed choices prompt again", removed_rerun["position"] == "1 of 8" && removed_queue.length == 8 &&
        saved.all? { |entry| removed_queue.include?(entry["word"]) },
        { "position" => removed_rerun["position"], "queue" => removed_queue.length }.to_json, failures)
  close_review(driver)

  preserved = driver.execute_script("return localStorage.getItem('medical-spaces-regression-keep')")
  check("unrelated storage preserved", preserved == "keep", preserved.inspect, failures)
  driver.execute_script("localStorage.removeItem('medical-spaces-regression-keep')")
ensure
  driver.quit
end

if failures.empty?
  puts "ALL PASS"
else
  puts "#{failures.length} FAILED: #{failures.join(', ')}"
  exit 1
end
