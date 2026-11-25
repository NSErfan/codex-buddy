const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

function deferred() {
  let resolve, reject;
  const promise = new Promise((accept, fail) => { resolve = accept; reject = fail; });
  return { promise, resolve, reject };
}

function element() {
  const classes = new Set();
  const listeners = {};
  const container = { classList: { toggle(name, active) { if (active) classes.add(name); else classes.delete(name); } } };
  return {
    dataset: {}, attributes: {}, children: [], value: "", hidden: false, focused: false,
    classList: { toggle(name, active) { if (active) classes.add(name); else classes.delete(name); }, contains(name) { return classes.has(name); }, add() {}, remove() {} },
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
    setAttribute(name, value) { this.attributes[name] = value; },
    addEventListener(name, callback) { listeners[name] = callback; },
    click() { return listeners.click?.({ target: this }); },
    focus() { this.focused = true; },
    get childElementCount() { return this.children.length; },
    closest(selector) { return selector === ".thread-container" ? container : { scrollTop: 0 }; },
    querySelector() { return null; }, querySelectorAll() { return []; }, contains() { return false; }
  };
}

function fixture() {
  const elements = new Map();
  const document = {
    hidden: false, documentElement: { style: { setProperty() {} } },
    getElementById(id) { if (!elements.has(id)) elements.set(id, element()); return elements.get(id); },
    createElement: element, createElementNS: element, createTextNode: element,
    querySelectorAll() { return []; }, addEventListener() {}
  };
  const initialize = deferred();
  const calls = [];
  const intervals = [];
  const renders = { results: 0, details: [] };
  const window = { addEventListener() {}, matchMedia: () => ({ matches: false, addEventListener() {} }), parent: {} };
  const context = vm.createContext({ document, window, Intl, Date, setTimeout, clearTimeout, CSS: { escape: (value) => value },
    setInterval(callback, delay) { intervals.push({ callback, delay }); },
    initialize, calls, renders, send(name, arguments_) { const response = deferred(); calls.push({ name, arguments_, ...response }); return response.promise; } });
  const source = fs.readFileSync(path.join(__dirname, "../../Sources/CodexBuddyPlugin/Resources/library.js"), "utf8").replace(/\nstart\(\);\s*$/, "\n");
  vm.runInContext(source + `
    request = () => initialize.promise;
    notify = () => {};
    callTool = send;
    createChoiceMenus = () => {};
    renderFilters = () => {};
    renderResults = () => { renders.results++; };
    renderDetails = () => { renders.details.push({ selected: state.selected, details: state.details, error: state.detailError }); };
    restorePreferences = () => {};
    bindEvents = () => {};
    globalThis.ui = { start, state, search, selectThread, setFilter, updateStatus, threadSection, threadRow, focusSelectedThread };
  `, context);
  return { ui: context.ui, initialize, calls, elements, intervals, renders };
}

const flush = () => new Promise((resolve) => setImmediate(resolve));
const thread = (id) => ({ id, title: id, updatedAt: 1 });
const results = (...threads) => ({ sections: [{ results: threads }], count: threads.length });

test("startup requests status and results after initialization without waiting for details", async () => {
  const { ui, initialize, calls, elements, intervals } = fixture();
  const started = ui.start();
  assert.equal(calls.length, 0);
  initialize.resolve({ hostContext: {} });
  await started;
  assert.deepEqual(calls.map((call) => call.name), ["buddy_status", "buddy_search"]);
  assert.equal(elements.get("search").focused, true);
  assert.deepEqual(intervals.map((interval) => interval.delay), [3000, 60000]);
  calls[1].resolve(results(thread("one")));
  await flush();
  assert.equal(calls[2].name, "buddy_details");
  calls[2].resolve({ messages: [] });
  await flush();
  calls[0].resolve({ tags: [{ id: "tag" }], collections: [] });
  await flush();
  assert.equal(ui.state.status.tags[0].id, "tag");
});

test("selecting a chat changes row selection without rebuilding results and ignores stale details", async () => {
  const { ui, calls, elements, renders } = fixture();
  const first = element(), second = element();
  first.dataset.threadId = "one";
  second.dataset.threadId = "two";
  first.attributes["aria-current"] = "true";
  elements.get("results").querySelector = (selector) => selector.includes("aria-current")
    ? [first, second].find((row) => row.attributes["aria-current"] === "true")
    : [first, second].find((row) => selector.includes(`"${row.dataset.threadId}"`));
  ui.state.sections = [{ results: [thread("one"), thread("two")] }];
  ui.state.selected = "one";
  const old = ui.selectThread("one");
  const next = ui.selectThread("two");
  assert.equal(renders.results, 0);
  assert.equal(first.attributes["aria-current"], "false");
  assert.equal(second.attributes["aria-current"], "true");
  calls[1].resolve({ messages: [{ text: "new" }] });
  await next;
  calls[0].resolve({ messages: [{ text: "old" }] });
  await old;
  assert.equal(ui.state.details.messages[0].text, "new");
});

test("changing filters clears previous details while the new search is pending", async () => {
  const { ui, calls, renders } = fixture();
  ui.state.sections = [{ results: [thread("one")] }];
  ui.state.selected = "one";
  const pending = ui.selectThread("one");
  ui.setFilter("archived");
  assert.equal(ui.state.selected, null);
  assert.equal(ui.state.details, null);
  assert.equal(renders.details.at(-1).selected, null);
  calls[0].resolve({ messages: [{ text: "stale" }] });
  await pending;
  assert.equal(ui.state.details, null);
  calls[1].resolve(results());
  await flush();
});

test("status failure is shown and a later status poll updates the status", async () => {
  const { ui, initialize, calls, elements, intervals } = fixture();
  const started = ui.start();
  initialize.resolve({});
  await started;
  calls[1].resolve(results());
  await flush();
  calls[0].reject(new Error("Status unavailable"));
  await flush();
  assert.equal(elements.get("notice").textContent, "Status unavailable");
  assert.equal(elements.get("notice").hidden, false);
  intervals[0].callback();
  calls[2].resolve({ tags: [], collections: [], threadCount: 1 });
  await flush();
  assert.equal(ui.state.status.threadCount, 1);
});

test("a failed search reports an error and a successful retry clears it", async () => {
  const { ui, calls, elements } = fixture();
  const failed = ui.search();
  calls[0].reject(new Error("Search unavailable"));
  await failed;
  assert.equal(elements.get("notice").textContent, "Search unavailable");
  assert.equal(elements.get("notice").hidden, false);
  const retry = ui.search();
  calls[1].resolve(results());
  await retry;
  assert.equal(elements.get("notice").hidden, true);
});

test("a late status response updates labels on loaded details and older status cannot overwrite newer status", async () => {
  const { ui, calls, renders } = fixture();
  ui.state.details = { messages: [] };
  const older = ui.updateStatus();
  const newer = ui.updateStatus();
  calls[1].resolve({ tags: [{ id: "new" }], collections: [] });
  await newer;
  calls[0].resolve({ tags: [{ id: "old" }], collections: [] });
  await older;
  assert.equal(ui.state.status.tags[0].id, "new");
  assert.equal(renders.details.length, 1);
});

test("collapsed groups build their current rows on first expansion", () => {
  const { ui } = fixture();
  ui.state.collapsedGroups.add("group");
  ui.state.selected = "one";
  const section = { id: "group", title: "Group", results: [thread("one"), thread("two")] };
  const group = ui.threadSection(section, 0);
  const toggle = group.children[0].children[0].children[0];
  const rows = group.children[1];
  assert.equal(rows.hidden, true);
  assert.equal(rows.children.length, 0);
  assert.equal(toggle.attributes["aria-expanded"], "false");
  ui.state.selected = "two";
  toggle.click();
  assert.equal(rows.hidden, false);
  assert.equal(rows.children.length, 2);
  assert.equal(rows.children[1].children[0].attributes["aria-current"], "true");
  assert.equal(toggle.attributes["aria-expanded"], "true");
  toggle.click();
  toggle.click();
  assert.equal(rows.children.length, 2);
  ui.state.collapsedGroups.add("group");
  const updated = ui.threadSection({ ...section, results: [thread("new")] }, 0);
  updated.children[0].children[0].children[0].click();
  assert.equal(updated.children[1].children[0].children[0].dataset.threadId, "new");
});

test("selection focus falls back to the collapsed group before its rows are built", () => {
  const { ui, elements } = fixture();
  const toggle = element();
  ui.state.sections = [{ id: "group", title: "Group", results: [thread("one")] }];
  ui.state.selected = "one";
  elements.get("results").querySelector = (selector) => selector === '[aria-controls="result-section-rows-0"]' ? toggle : null;
  ui.focusSelectedThread();
  assert.equal(toggle.focused, true);
});

test("row dates and times use the same locale formatting in regular and day groups", () => {
  const { ui } = fixture();
  const timestamp = 1700000000;
  const date = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric" }).format(new Date(timestamp * 1000));
  const time = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" }).format(new Date(timestamp * 1000));
  for (const grouping of ["none", "day"]) {
    ui.state.grouping = grouping;
    const row = ui.threadRow({ id: "one", title: "Chat", updatedAt: timestamp });
    const dateNode = row.children[0].children[0].children[1];
    assert.equal(dateNode.textContent, grouping === "day" ? time : date);
    assert.equal(dateNode.title, `Last updated: ${date}, ${time}`);
  }
});

test("refresh and regrouping retain selected IDs still in the results without selecting new chats", async () => {
  const { ui, calls } = fixture();
  ui.state.completedSearch = JSON.stringify({ query: "", mode: "smart", filter: "all", grouping: "none", sort: "automatic", direction: "descending" });
  ui.state.selectedThreadIDs = new Set(["one", "two"]);
  ui.state.grouping = "folder";
  const pending = ui.search();
  calls[0].resolve(results(thread("two"), thread("three")));
  await flush();
  calls[1].resolve({ messages: [] });
  await pending;
  assert.deepEqual([...ui.state.selectedThreadIDs], ["two"]);
});

test("search and filter scope changes clear bulk selection before results arrive", async () => {
  for (const change of ["query", "mode", "filter"]) {
    const { ui, calls, elements } = fixture();
    ui.state.completedSearch = JSON.stringify({ query: "", mode: "smart", filter: "all", grouping: "none", sort: "automatic", direction: "descending" });
    ui.state.selectedThreadIDs.add("one");
    if (change === "query") elements.get("search").value = "new";
    else ui.state[change] = change === "mode" ? "keyword" : "archived";
    const pending = ui.search();
    assert.equal(ui.state.selectedThreadIDs.size, 0);
    calls[0].resolve(results());
    await pending;
  }
});
