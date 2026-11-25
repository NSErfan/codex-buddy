const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

function node(tag) {
  const listeners = {};
  const classes = new Set();
  return {
    tag, children: [], attributes: {}, textContent: "", value: "", hidden: false,
    classList: { toggle(name, enabled) { if (enabled) classes.add(name); else classes.delete(name); }, contains: (name) => classes.has(name) },
    setAttribute(name, value) { this.attributes[name] = value; },
    append(...children) { this.children.push(...children); },
    replaceChildren(...children) { this.children = children; },
    get childElementCount() { return this.children.length; },
    addEventListener(name, callback) { listeners[name] = callback; },
    dispatch(name, event = {}) { return listeners[name]?.({ preventDefault() {}, stopPropagation() {}, ...event }); },
    getBoundingClientRect() { return { top: 0, bottom: 100, width: 100, height: 100 }; },
    closest() { return this.host || this; },
    focus() {}, showModal() { this.open = true; }, close() { this.open = false; }
  };
}

function fixture(callTool = async () => ({})) {
  const document = { createElement: node, hidden: false };
  const context = vm.createContext({ document, URL, Date, setTimeout: () => 1, clearTimeout() {}, setInterval: () => 1 });
  const source = fs.readFileSync(path.join(__dirname, "../../Sources/CodexBuddyPlugin/Resources/WorkLinks.js"), "utf8");
  vm.runInContext(source + "\nglobalThis.WorkLinks = WorkLinks;", context);
  const dialog = node("dialog");
  const results = node("div");
  const threads = [{ id: "one", title: "First chat", work: {} }, { id: "two", title: "Second chat", work: {} }];
  const links = new context.WorkLinks({ callTool, dialog, results, icon: () => node("svg"), threads: () => threads, selected: () => "one" });
  return { links, threads, dialog };
}

function descendants(root) { return [root, ...root.children.flatMap(descendants)]; }
function find(root, className) { return descendants(root).find((item) => item.className === className); }

test("linked work shows safe links, provenance, status, errors and stale metadata", () => {
  const { links, threads } = fixture();
  threads[0].work = { updatedAt: 1, jira: [{ key: "IOS-1", url: "https://example.com/IOS-1", title: "A title", status: "In progress", assignee: "A person", source: "title", error: "Metadata unavailable" }], pullRequests: [{ key: "#5", url: "javascript:alert(1)", statusCategory: "merged" }] };
  const slot = links.slot(threads[0]);
  const lines = descendants(slot).filter((item) => item.className?.startsWith("work-line "));
  assert.equal(lines.length, 2);
  assert.equal(find(lines[0], "work-link").tag, "a");
  assert.match(find(lines[0], "work-link").attributes["aria-label"], /Jira, IOS-1, A title, In progress, Assigned to A person, Refresh unavailable, Stale/);
  assert.match(lines[0].title, /Source: Chat title.*Updated:.*Metadata unavailable/);
  assert.ok(descendants(find(lines[0], "work-assignee")).some((item) => item.textContent === "A person"));
  assert.equal(find(lines[0], "work-stale").textContent, "Stale");
  assert.equal(find(lines[1], "work-link").tag, "span");
  assert.equal(find(lines[1], "work-status work-status-merged").textContent, "merged");
});

test("unavailable work retains its accessible identifier and error state", () => {
  const { links, threads } = fixture();
  threads[0].work = { jira: [{ key: "IOS-2", url: "https://example.com/IOS-2", error: "Not found" }] };
  const slot = links.slot(threads[0], true);
  assert.equal(find(slot, "work-link").attributes["aria-label"], "Jira, IOS-2, Unavailable");
  assert.equal(find(slot, "work-item-error").textContent, "Unavailable");
});

test("Jira and pull requests occupy separate labeled groups in rows and details", () => {
  const { links, threads } = fixture();
  threads[0].work = {
    jira: [{ key: "IOS-1", url: "https://example.com/IOS-1", title: "Issue title", status: "In progress", assignee: "A person" }],
    pullRequests: [{ key: "project#5", url: "https://example.com/pull/5", title: "Change title", status: "Open" }]
  };
  for (const detail of [false, true]) {
    const slot = links.slot(threads[0], detail);
    const jira = find(slot, "work-group work-group-jira");
    const pullRequest = find(slot, "work-group work-group-pullRequest");
    assert.equal(jira.attributes["aria-label"], "Jira");
    assert.equal(pullRequest.attributes["aria-label"], "Pull request");
    assert.equal(find(jira, "work-group-label").textContent, "Jira");
    assert.equal(find(pullRequest, "work-group-label").textContent, "GitHub");
    assert.ok(descendants(find(jira, "work-assignee")).some((item) => item.textContent === "A person"));
    assert.equal(descendants(jira).filter((item) => item.className === "work-symbol work-symbol-jira").length, 1);
    assert.equal(descendants(pullRequest).filter((item) => item.className === "work-symbol work-symbol-pullRequest").length, 1);
    assert.equal(find(jira, "work-status work-status-unknown").textContent, "In progress");
    assert.equal(find(pullRequest, "work-link").tag, "a");
  }
});

test("missing links stay out of rows but are identified in details; hidden work stays hidden", () => {
  const { links, threads } = fixture();
  threads[0].work = { jira: [{ key: "IOS-1", url: "https://example.com/IOS-1" }] };
  let slot = links.slot(threads[0]);
  assert.equal(find(slot, "work-group work-group-pullRequest"), undefined);
  slot = links.slot(threads[0], true);
  assert.equal(find(find(slot, "work-group work-group-pullRequest"), "work-hint").textContent, "Pull request not linked");
  threads[0].work.pullRequestMode = "none";
  slot = links.slot(threads[0], true);
  assert.equal(find(slot, "work-group work-group-pullRequest"), undefined);
});

test("row edit action is independent and captures its chat", () => {
  const { links, threads, dialog } = fixture();
  const slot = links.slot(threads[0]);
  let stopped = false;
  find(slot, "icon-button work-edit").dispatch("click", { stopPropagation() { stopped = true; } });
  assert.equal(stopped, true);
  assert.equal(dialog.open, true);
  assert.equal(links.editing.id, "one");
  assert.equal(find(slot, "icon-button work-edit").attributes["aria-label"], "Edit linked work for First chat");
});

test("save retains the dialog target, preserves modes and shows errors", async () => {
  const calls = [];
  const { links, threads, dialog } = fixture(async (name, args) => { calls.push({ name, args }); throw new Error("Could not save"); });
  threads[0].work = { jiraMode: "manual", jiraValue: "IOS-1", pullRequestMode: "none" };
  links.showDialog(threads[0]);
  links.selected = () => "two";
  const form = find(dialog, "work-form");
  await form.dispatch("submit");
  assert.equal(calls[0].args.threadID, "one");
  assert.equal(calls[0].args.jiraValue, "IOS-1");
  assert.equal(calls[0].args.pullRequestMode, "none");
  assert.equal(find(dialog, "work-dialog-error").textContent, "Could not save");
  assert.equal(dialog.open, true);
});

test("hidden work suppresses suggestions until its mode changes", () => {
  const { links, threads, dialog } = fixture();
  threads[0].work = { jiraMode: "none", suggestions: [{ kind: "jira", key: "IOS-1", url: "https://example.com/IOS-1" }] };
  links.showDialog(threads[0]);
  const suggestionList = find(dialog, "work-suggestions");
  assert.equal(suggestionList.hidden, true);
  const mode = find(dialog, "work-mode");
  mode.value = "automatic"; mode.dispatch("change");
  assert.equal(suggestionList.hidden, false);
  find(dialog, "work-suggestion").dispatch("click");
  assert.equal(mode.value, "manual");
  assert.equal(find(dialog, "work-input").value, "https://example.com/IOS-1");
});

test("an older polling response cannot overwrite a saved override", async () => {
  let resolvePoll;
  const { links, threads } = fixture((name) => name === "buddy_work"
    ? new Promise((resolve) => { resolvePoll = resolve; })
    : Promise.resolve({ work: { jiraMode: "manual", jiraValue: "IOS-9", jira: [] } }));
  links.slot(threads[0]);
  const polling = links.refreshVisible();
  links.showDialog(threads[0]);
  const form = find(links.dialog, "work-form");
  const mode = find(links.dialog, "work-mode");
  mode.value = "manual";
  find(links.dialog, "work-input").value = "IOS-9";
  await form.dispatch("submit");
  resolvePoll({ work: { one: { jiraMode: "automatic", jira: [] } } });
  await polling;
  assert.equal(threads[0].work.jiraMode, "manual");
  assert.equal(threads[0].work.jiraValue, "IOS-9");
});

test("the periodic check requests stale or failed work but leaves fresh snapshots alone", async () => {
  const calls = [];
  const now = Date.now();
  const { links, threads } = fixture(async (name, args) => { calls.push(args); return { work: {} }; });
  threads[0].work = { updatedAt: now / 1000 - 600 };
  threads[1].work = { updatedAt: now / 1000 - 10 };
  links.slot(threads[0]); links.slot(threads[1]);
  links.requested.add("one"); links.requested.add("two");
  links.lastAttempt.set("one", now - 61000); links.lastAttempt.set("two", now - 61000);
  await links.refreshVisible(true);
  assert.deepEqual(Array.from(calls[0].threadIDs), ["one"]);
  calls.length = 0;
  threads[1].work.error = "Failed to refresh";
  await links.refreshVisible(true);
  assert.deepEqual(Array.from(calls[0].threadIDs), ["two"]);
});

test("hidden row containers are skipped and the visible detail chat leads the batch", async () => {
  const calls = [];
  const { links, threads } = fixture(async (name, args) => { calls.push(args); return { work: {} }; });
  for (let index = 3; index <= 16; index++) threads.push({ id: String(index), title: String(index), work: {} });
  for (const thread of threads) links.slot(thread);
  const hidden = links.slots.get("one")[0].node;
  hidden.host = { getBoundingClientRect: () => ({ top: 0, bottom: 0, width: 0, height: 0 }) };
  links.selected = () => "16";
  links.slot(threads.at(-1), true);
  await links.refreshVisible();
  assert.equal(calls[0].threadIDs.length, 12);
  assert.equal(calls[0].threadIDs[0], "16");
  assert.equal(calls[0].threadIDs.includes("one"), false);
});

test("explicit refresh forces visible work and keeps compact pull request identity accessible", async () => {
  const calls = [];
  const { links, threads } = fixture(async (name, args) => { calls.push(args); return { work: {} }; });
  threads[0].work = { pullRequests: [{ key: "example-org/example-repo#42", title: "Update sample settings", url: "https://github.com/example-org/example-repo/pull/42", error: "Rate limited", updatedAt: 1 }] };
  const slot = links.slot(threads[0]);
  const link = find(slot, "work-link");
  assert.equal(find(link, "work-key").textContent, "#42");
  assert.match(link.attributes["aria-label"], /example-org\/example-repo#42.*Update sample settings/);
  assert.match(link.title, /example-org\/example-repo#42.*github\.com/);
  assert.equal(find(slot, "work-item-error").textContent, "Refresh unavailable");
  links.refresh();
  await links.refreshVisible();
  assert.equal(calls[0].refresh, true);
});

test("a search that began before a save cannot restore its older work snapshot", () => {
  const { links } = fixture();
  const before = new Map(links.versions);
  links.versions.set("one", 2);
  links.update("one", { jiraMode: "manual", jiraValue: "IOS-9" });
  const incoming = [{ id: "one", work: { jiraMode: "automatic" } }];
  links.reconcileSearch(incoming, before);
  assert.equal(incoming[0].work.jiraValue, "IOS-9");
  links.update("one", { jiraMode: "automatic" }, 0);
  assert.equal(links.snapshots.get("one").jiraValue, "IOS-9");
});
