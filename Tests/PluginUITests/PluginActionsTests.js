const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

function element(tag, focusState) {
  const classes = new Set();
  const listeners = {};
  return {
    tag, children: [], attributes: {}, dataset: {}, textContent: "", open: false,
    classList: { toggle(name, enabled) { if (enabled) classes.add(name); else classes.delete(name); }, contains(name) { return classes.has(name); }, remove(name) { classes.delete(name); } },
    append(...children) { for (const child of children) { child.parent = this; this.children.push(child); } },
    replaceChildren(...children) { this.children = []; this.append(...children); },
    contains(node) { return node === this || this.children.some((child) => child.contains(node)); },
    querySelectorAll(selector) {
      return this.children.flatMap((child) => [child, ...child.querySelectorAll("*")])
        .filter((child) => selector === "*" || child.className?.split(" ").includes(selector.slice(1)));
    },
    querySelector(selector) {
      const match = selector.match(/^\[data-thread-id="(.*)"\]$/);
      if (match) return this.querySelectorAll("*").find((child) => child.dataset.threadId === match[1]);
      return this.querySelectorAll(selector)[0];
    },
    closest(selector) {
      const matches = selector.split(",").some((part) => {
        const candidate = part.trim();
        return candidate.startsWith(".") ? this.className?.split(" ").includes(candidate.slice(1)) : this.tag === candidate;
      });
      return matches ? this : this.parent?.closest(selector);
    },
    setAttribute(name, value) { this.attributes[name] = value; },
    addEventListener(name, callback) { listeners[name] = callback; },
    click(options = {}) {
      if (this.disabled) return;
      const event = { target: this, ...options, defaultPrevented: false, preventDefault() { this.defaultPrevented = true; } };
      if (this.type !== "checkbox") return listeners.click?.(event);
      const previous = !!this.checked;
      this.checked = !previous;
      const result = listeners.click?.(event);
      if (event.defaultPrevented) this.checked = previous;
      else listeners.change?.({ target: this });
      return result;
    },
    change(checked) { if (!this.disabled) { this.checked = checked; return listeners.change?.({ target: this }); } },
    dispatch(name, event) { return listeners[name]?.(event); },
    focus() { focusState.focused = this; },
    scrollIntoView() {},
    showModal() { this.open = true; },
    close() { this.open = false; },
    get childElementCount() { return this.children.length; }
  };
}

function fixture(failure = null, { mobile = false, preferences = null } = {}) {
  const elements = new Map();
  const focusState = {};
  const createElement = (tag) => element(tag, focusState);
  const document = {
    getElementById(id) { if (!elements.has(id)) elements.set(id, createElement("div")); return elements.get(id); },
    createElement,
    createElementNS(namespace, tag) { const node = createElement(tag); node.namespaceURI = namespace; return node; },
    createTextNode(text) { const node = createElement("text"); node.textContent = text; return node; },
    querySelectorAll() { return []; },
    addEventListener() {}
  };
  document.getElementById("search").value = "";
  const calls = [];
  const media = { matches: mobile, addEventListener(name, callback) { if (name === "change") this.onChange = callback; } };
  const storage = new Map(preferences ? [["codex-buddy:preferences", JSON.stringify(preferences)]] : []);
  const localStorage = { getItem: (key) => storage.get(key) ?? null, setItem: (key, value) => storage.set(key, value) };
  const context = vm.createContext({ document, window: { addEventListener() {}, matchMedia: () => media, parent: {} }, localStorage, CSS: { escape: (value) => value }, Intl, Date, setTimeout, clearTimeout,
    send: async (name, arguments_, timeoutMs) => { calls.push({ name, arguments_, timeoutMs }); if (typeof failure === "function") return failure(name, arguments_); if (failure) throw new Error(failure); } });
  const source = fs.readFileSync(path.join(__dirname, "../../Sources/CodexBuddyPlugin/Resources/library.js"), "utf8")
    .replace(/\nstart\(\);\s*$/, "\n");
  vm.runInContext(source + `
    const originalSearch = search;
    const navigation = [];
    callTool = send;
    updateStatus = async () => {};
    search = async () => {};
    loadDetails = async () => {};
    selectThread = (id, preview) => { navigation.push({ kind: "select", id, preview }); state.selected = id; };
    openThread = (id) => navigation.push({ kind: "open", id });
    bindEvents();
    globalThis.actions = { state, threadRow, threadSection, renderDetails, showChatActions, chooseChatAction, changeChat,
      setSelectionMode, selectThreads, showBulkActions, chooseBulkAction, searchParameters, renderResults, updateBulkControls,
      originalSearch, navigation, handleKey, createChoiceMenus, restorePreferences, updateSidebar };
  `, context);
  const thread = { id: "chat-1", title: "Example chat", createdAt: 1, updatedAt: 2, updatedDateLabel: "Today", archived: false };
  context.actions.state.completedSearch = JSON.stringify(context.actions.searchParameters());
  return { actions: context.actions, calls, elements, focusState, thread, media, storage };
}

test("desktop sidebar toggle persists its state and restores it on reopening", () => {
  const { actions, elements, storage } = fixture();
  actions.createChoiceMenus();
  actions.restorePreferences();
  actions.updateSidebar();
  const app = elements.get("app");
  const toggle = elements.get("sidebar-toggle");
  const previewToggle = elements.get("preview-sidebar-toggle");
  assert.equal(toggle.attributes["aria-expanded"], "true");
  assert.equal(toggle.attributes["aria-label"], "Hide library filters");
  toggle.click();
  assert.equal(app.classList.contains("sidebar-collapsed"), true);
  assert.equal(toggle.attributes["aria-expanded"], "false");
  assert.equal(toggle.attributes["aria-label"], "Show library filters");
  assert.equal(previewToggle.attributes["aria-expanded"], "false");
  const preferences = JSON.parse(storage.get("codex-buddy:preferences"));
  assert.equal(preferences.sidebarCollapsed, true);

  const reopened = fixture(null, { preferences });
  reopened.actions.createChoiceMenus();
  reopened.actions.restorePreferences();
  reopened.actions.updateSidebar();
  assert.equal(reopened.elements.get("app").classList.contains("sidebar-collapsed"), true);
  assert.equal(reopened.elements.get("sidebar-toggle").attributes["aria-expanded"], "false");
  reopened.elements.get("preview-sidebar-toggle").click();
  assert.equal(reopened.elements.get("app").classList.contains("sidebar-collapsed"), false);
  assert.equal(reopened.elements.get("sidebar-toggle").attributes["aria-expanded"], "true");
  assert.equal(JSON.parse(reopened.storage.get("codex-buddy:preferences")).sidebarCollapsed, false);
});

test("mobile sidebar overlay closes on backdrop and breakpoint changes without changing the desktop preference", () => {
  const { actions, elements, media, storage } = fixture(null, { mobile: true, preferences: { sidebarCollapsed: true } });
  actions.createChoiceMenus();
  actions.restorePreferences();
  actions.updateSidebar();
  const app = elements.get("app");
  const toggle = elements.get("sidebar-toggle");
  const library = elements.get("library");
  assert.equal(toggle.attributes["aria-expanded"], "false");
  toggle.click();
  assert.equal(app.classList.contains("filters-visible"), true);
  assert.equal(toggle.attributes["aria-expanded"], "true");
  assert.equal(library.inert, true);
  elements.get("sidebar-backdrop").click();
  assert.equal(app.classList.contains("filters-visible"), false);
  assert.equal(library.inert, false);
  toggle.click();
  media.matches = false;
  media.onChange({ matches: false });
  assert.equal(app.classList.contains("filters-visible"), false);
  assert.equal(library.inert, false);
  assert.equal(app.classList.contains("sidebar-collapsed"), true);
  assert.equal(toggle.attributes["aria-expanded"], "false");
  assert.equal(JSON.parse(storage.get("codex-buddy:preferences")).sidebarCollapsed, true);
  media.matches = true;
  media.onChange({ matches: true });
  assert.equal(app.classList.contains("filters-visible"), false);
  assert.equal(toggle.attributes["aria-expanded"], "false");
});

test("the Codex Buddy logo closes the sidebar and returns focus to its toggle", () => {
  for (const mobile of [false, true]) {
    const { actions, elements, focusState } = fixture(null, { mobile });
    actions.updateSidebar();
    if (mobile) elements.get("sidebar-toggle").click();
    elements.get("brand-toggle").click();
    assert.equal(elements.get("sidebar-toggle").attributes["aria-expanded"], "false");
    assert.equal(focusState.focused, elements.get("sidebar-toggle"));
    assert.equal(elements.get("app").classList.contains(mobile ? "filters-visible" : "sidebar-collapsed"), !mobile);
  }
});

test("each chat row exposes a separate accessible actions button", () => {
  const { actions, thread } = fixture();
  const row = actions.threadRow(thread);
  assert.equal(row.children[0].tag, "button");
  assert.equal(row.children[1].tag, "button");
  assert.equal(row.children[1].attributes["aria-label"], "Actions for Example chat");
});

test("model and effort appear in both the chat row and its preview header", () => {
  const { actions, elements, thread } = fixture();
  thread.modelName = "GPT-6.1 Terra";
  thread.reasoningEffortName = "Extra high";
  actions.state.sections = [{ results: [thread] }];
  actions.state.selected = thread.id;
  const row = actions.threadRow(thread);
  actions.renderDetails();
  for (const container of [row, elements.get("detail")]) {
    const metadata = container.querySelectorAll(".thread-meta-item");
    assert.deepEqual(metadata.map((item) => item.title), ["Model: GPT-6.1 Terra", "Reasoning effort: Extra high"]);
  }
});

test("archive and delete require confirmation and retain the selected target", async () => {
  const { actions, calls, elements, thread } = fixture();
  for (const action of ["archive", "delete"]) {
    actions.threadRow(thread).children[1].click();
    elements.get(action === "archive" ? "chat-archive" : "chat-delete").click();
    assert.equal(elements.get("chat-confirm-dialog").open, true);
    assert.match(elements.get("chat-confirm-description").textContent, /spawned/);
    assert.equal(calls.length, action === "archive" ? 0 : 1);
    actions.state.selected = "another-chat";
    await elements.get("chat-confirm-action").click();
    const call = calls.at(-1);
    assert.equal(call.arguments_.threadID, thread.id);
    assert.equal(call.timeoutMs, 60000);
    assert.equal(call.name, action === "archive" ? "buddy_set_archived" : "buddy_delete_chat");
    assert.equal(elements.get("chat-confirm-dialog").open, false);
  }
});

test("cancelling the delete confirmation never calls the server", () => {
  const { actions, calls, elements, thread } = fixture();
  actions.showChatActions(thread);
  elements.get("chat-delete").click();
  elements.get("chat-confirm-cancel").click();
  assert.equal(elements.get("chat-confirm-dialog").open, false);
  assert.equal(calls.length, 0);
});

test("archived chats offer restore", async () => {
  const { actions, calls, elements, thread } = fixture();
  thread.archived = true;
  actions.showChatActions(thread);
  assert.equal(elements.get("chat-archive-label").textContent, "Restore chat");
  elements.get("chat-archive").click();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(calls[0].name, "buddy_set_archived");
  assert.equal(calls[0].arguments_.archived, false);
});

test("a failed action displays its error in a dialog", async () => {
  const { actions, calls, elements, thread } = fixture("Codex is still using this chat.");
  actions.showChatActions(thread);
  elements.get("chat-delete").click();
  await elements.get("chat-confirm-action").click();
  assert.equal(calls.length, 1);
  assert.equal(elements.get("chat-error-dialog").open, true);
  assert.equal(elements.get("chat-error-name").textContent, "Example chat");
  assert.equal(elements.get("chat-error-message").textContent, "Codex is still using this chat.");
  elements.get("chat-error-close").click();
  assert.equal(elements.get("chat-error-dialog").open, false);
});

function bulkFixture(failure) {
  const setup = fixture(failure);
  const threads = [setup.thread, { ...setup.thread, id: "chat-2", title: "Second chat" },
    { ...setup.thread, id: "chat-3", title: "Archived chat", archived: true }];
  setup.actions.state.sections = [{ id: "group", title: "Project", results: threads }];
  setup.actions.setSelectionMode(true);
  return { ...setup, threads };
}

function selectedIDs(actions) {
  return [...actions.state.selectedThreadIDs].sort();
}

function visibleRow(elements, id) {
  return elements.get("results").querySelectorAll(".thread").find((row) => row.dataset.threadId === id);
}

function visibleCheckbox(elements, id) {
  return elements.get("results").querySelectorAll(".thread-checkbox").find((checkbox) => checkbox.dataset.selectionId === id);
}

test("plain preview anchors the row, and Command-click toggles selection without selecting the preview", () => {
  const { actions, elements, threads } = bulkFixture();
  actions.setSelectionMode(false);
  visibleRow(elements, threads[0].id).click();
  assert.equal(actions.state.selectionAnchor, "chat-1");
  assert.deepEqual(Array.from(actions.navigation, ({ kind, id, preview }) => [kind, id, preview]), [["select", "chat-1", true]]);

  visibleRow(elements, threads[1].id).click({ metaKey: true });
  assert.equal(actions.state.selectionMode, true);
  assert.deepEqual(selectedIDs(actions), ["chat-2"]);
  assert.equal(actions.state.selectionAnchor, "chat-2");
  assert.equal(actions.state.selected, "chat-1");
  assert.equal(actions.navigation.length, 1);
  visibleRow(elements, threads[1].id).click({ metaKey: true });
  assert.deepEqual(selectedIDs(actions), []);
  assert.equal(actions.state.selectionAnchor, "chat-2");
});

test("Shift selects visible rows across groups and retains its anchor; Command-Shift adds a range", () => {
  const { actions, elements, thread } = fixture();
  const threads = Array.from({ length: 6 }, (_, index) => ({ ...thread, id: `chat-${index + 1}` }));
  actions.state.sections = [
    { id: "first", title: "First", results: threads.slice(0, 2) },
    { id: "collapsed", title: "Collapsed", results: threads.slice(2, 4) },
    { id: "last", title: "Last", results: threads.slice(4) }
  ];
  actions.state.collapsedGroups.add("collapsed");
  actions.renderResults();
  visibleRow(elements, "chat-2").click();
  visibleRow(elements, "chat-6").click({ shiftKey: true });
  assert.deepEqual(selectedIDs(actions), ["chat-2", "chat-5", "chat-6"]);
  assert.equal(actions.state.selectionAnchor, "chat-2");
  visibleRow(elements, "chat-5").click({ shiftKey: true });
  assert.deepEqual(selectedIDs(actions), ["chat-2", "chat-5"]);
  assert.equal(actions.state.selectionAnchor, "chat-2");
  visibleRow(elements, "chat-1").click({ metaKey: true });
  visibleRow(elements, "chat-6").click({ metaKey: true, shiftKey: true });
  assert.deepEqual(selectedIDs(actions), ["chat-1", "chat-2", "chat-5", "chat-6"]);
  assert.equal(actions.state.selectionAnchor, "chat-1");
  assert.equal(actions.navigation.length, 1);
});

test("Shift with no visible anchor selects only the clicked chat", () => {
  const { actions, elements, threads } = bulkFixture();
  actions.selectThreads(threads, true);
  actions.state.selectionAnchor = null;
  visibleRow(elements, "chat-2").click({ shiftKey: true });
  assert.deepEqual(selectedIDs(actions), ["chat-2"]);
  actions.state.sections = [
    { id: "hidden", title: "Hidden", results: [threads[0]] },
    { id: "visible", title: "Visible", results: threads.slice(1) }
  ];
  actions.state.collapsedGroups.add("hidden");
  actions.state.selectionAnchor = "chat-1";
  actions.renderResults();
  visibleRow(elements, "chat-3").click({ shiftKey: true });
  assert.deepEqual(selectedIDs(actions), ["chat-3"]);
});

test("plain row and checkbox selection set the anchor and Shift-checkbox selects a range", () => {
  const { actions, elements } = bulkFixture();
  visibleRow(elements, "chat-1").click();
  assert.deepEqual(selectedIDs(actions), ["chat-1"]);
  assert.equal(actions.state.selectionAnchor, "chat-1");
  visibleRow(elements, "chat-1").click();
  assert.deepEqual(selectedIDs(actions), []);
  visibleCheckbox(elements, "chat-2").click();
  assert.equal(actions.state.selectionAnchor, "chat-2");
  visibleCheckbox(elements, "chat-3").click({ shiftKey: true });
  assert.deepEqual(selectedIDs(actions), ["chat-2", "chat-3"]);
  assert.equal(actions.state.selectionAnchor, "chat-2");
  assert.equal(visibleCheckbox(elements, "chat-2").checked, true);
  assert.equal(visibleCheckbox(elements, "chat-3").checked, true);
  assert.equal(actions.navigation.length, 0);
});

test("modified double-clicks do not open a chat", () => {
  const { actions, elements } = bulkFixture();
  const row = visibleRow(elements, "chat-1");
  for (const modifiers of [{ metaKey: true }, { shiftKey: true }, { metaKey: true, shiftKey: true }]) {
    row.dispatch("dblclick", { target: row, ...modifiers });
  }
  assert.equal(actions.navigation.length, 0);
  actions.setSelectionMode(false);
  row.dispatch("dblclick", { target: row });
  assert.equal(actions.navigation[0].kind, "open");
  assert.equal(actions.navigation[0].id, "chat-1");
});

test("clicks on row body text use the same selection behavior", () => {
  const { actions, elements } = bulkFixture();
  actions.setSelectionMode(false);
  const row = visibleRow(elements, "chat-1");
  const container = row.parent;
  const body = container.children.find((child) => child.className === "thread-body");
  container.dispatch("click", { target: body, metaKey: true });
  assert.equal(actions.state.selectionMode, true);
  assert.deepEqual(selectedIDs(actions), ["chat-1"]);
  container.dispatch("dblclick", { target: body, metaKey: true });
  assert.equal(actions.navigation.length, 0);
});

test("clicking a checkbox keeps keyboard focus on that checkbox", () => {
  const { actions, elements, focusState } = bulkFixture();
  const checkbox = visibleCheckbox(elements, "chat-2");
  checkbox.focus();
  checkbox.click();
  assert.ok(focusState.focused === checkbox);
  assert.deepEqual(selectedIDs(actions), ["chat-2"]);
});

test("row aria-pressed tracks selection and is removed when selection mode ends", () => {
  const { actions, elements } = bulkFixture();
  assert.equal(visibleRow(elements, "chat-2").attributes["aria-pressed"], "false");
  visibleCheckbox(elements, "chat-2").click();
  assert.equal(visibleRow(elements, "chat-2").attributes["aria-pressed"], "true");
  visibleRow(elements, "chat-2").click();
  assert.equal(visibleRow(elements, "chat-2").attributes["aria-pressed"], "false");
  actions.setSelectionMode(false);
  assert.equal(visibleRow(elements, "chat-2").attributes["aria-pressed"], undefined);
});

test("Escape exits selection after Command-clicking from a visible preview", () => {
  const { actions, elements } = bulkFixture();
  actions.setSelectionMode(false);
  visibleRow(elements, "chat-1").click();
  elements.get("app").classList.toggle("preview-visible", true);
  visibleRow(elements, "chat-2").click({ metaKey: true });
  assert.equal(elements.get("app").classList.contains("preview-visible"), false);
  assert.equal(actions.state.selectionMode, true);
  actions.handleKey({ target: visibleRow(elements, "chat-2"), key: "Escape", preventDefault() {} });
  assert.equal(actions.state.selectionMode, false);
  assert.deepEqual(selectedIDs(actions), []);
});

test("keyboard actions use the focused row after Command-click, rather than the preview", () => {
  for (const key of ["Enter", "MetaEnter", "ArrowDown"]) {
    const { actions, elements } = bulkFixture();
    actions.setSelectionMode(false);
    visibleRow(elements, "chat-1").click();
    visibleRow(elements, "chat-2").click({ metaKey: true });
    const target = visibleRow(elements, "chat-2");
    let prevented = false;
    actions.handleKey({ target, key: key === "MetaEnter" ? "Enter" : key, metaKey: key === "MetaEnter", preventDefault() { prevented = true; } });
    assert.equal(prevented, true);
    if (key === "Enter") {
      assert.deepEqual(selectedIDs(actions), []);
      assert.equal(actions.navigation.length, 1);
    } else if (key === "MetaEnter") {
      assert.equal(actions.navigation.at(-1).kind, "open");
      assert.equal(actions.navigation.at(-1).id, "chat-2");
    } else {
      assert.equal(actions.navigation.at(-1).kind, "select");
      assert.equal(actions.navigation.at(-1).id, "chat-3");
    }
  }
});

test("Command-Enter opens the chat whose checkbox has focus", () => {
  const { actions, elements } = bulkFixture();
  actions.state.selected = "chat-1";
  const checkbox = visibleCheckbox(elements, "chat-2");
  actions.handleKey({ target: checkbox, key: "Enter", metaKey: true, preventDefault() {} });
  assert.equal(actions.navigation.at(-1).kind, "open");
  assert.equal(actions.navigation.at(-1).id, "chat-2");
});

test("a plain click still previews a visible stale result", () => {
  const { actions, elements } = bulkFixture();
  actions.setSelectionMode(false);
  elements.get("search").value = "new query";
  visibleRow(elements, "chat-2").click();
  assert.equal(actions.navigation.at(-1).kind, "select");
  assert.equal(actions.navigation.at(-1).id, "chat-2");
  assert.equal(actions.navigation.at(-1).preview, true);
  assert.equal(actions.state.selectionAnchor, "chat-2");
  assert.equal(actions.state.selectionMode, false);
});

test("pending actions and stale results reject modified selection", () => {
  for (const stale of [false, true]) {
    const { actions, elements } = bulkFixture();
    actions.setSelectionMode(false);
    if (stale) elements.get("search").value = "new query";
    else actions.state.actionPending = true;
    const anchor = actions.state.selectionAnchor;
    visibleRow(elements, "chat-1").click({ metaKey: true });
    visibleRow(elements, "chat-2").click({ shiftKey: true });
    assert.deepEqual(selectedIDs(actions), []);
    assert.equal(actions.state.selectionAnchor, anchor);
    assert.equal(actions.state.selectionMode, false);
    assert.equal(actions.navigation.length, 0);
  }
});

test("clearing selection, leaving selection mode, and refreshing missing results clear the anchor", async () => {
  const { actions, elements, threads } = bulkFixture((name) => {
    if (name === "buddy_search") return { sections: [{ id: "group", title: "Project", results: threads.slice(1) }], count: 2 };
  });
  visibleRow(elements, "chat-1").click();
  assert.equal(actions.state.selectionAnchor, "chat-1");
  elements.get("selection-clear").click();
  assert.equal(actions.state.selectionAnchor, null);
  visibleRow(elements, "chat-1").click();
  assert.equal(actions.state.selectionAnchor, "chat-1");
  actions.setSelectionMode(false);
  assert.equal(actions.state.selectionAnchor, null);
  visibleRow(elements, "chat-1").click();
  assert.equal(actions.state.selectionAnchor, "chat-1");
  await actions.originalSearch();
  assert.equal(actions.state.selectionAnchor, null);
});

test("checkbox selection is separate from the preview and select-all is indeterminate", () => {
  const { actions, elements, threads } = bulkFixture();
  actions.state.selected = threads[1].id;
  const checkbox = elements.get("results").querySelectorAll(".thread-checkbox")[0];
  checkbox.click();
  assert.equal(actions.state.selected, threads[1].id);
  assert.equal(elements.get("selection-count").textContent, "1 selected");
  assert.equal(elements.get("select-all").indeterminate, true);
  assert.equal(elements.get("bulk-actions").disabled, false);
  elements.get("selection-clear").click();
  assert.equal(checkbox.checked, false);
  assert.equal(elements.get("select-all").indeterminate, false);
  assert.equal(elements.get("bulk-actions").disabled, true);
});

test("select all and group selection include collapsed rows without building them", () => {
  const { actions, elements, threads } = bulkFixture();
  actions.state.collapsedGroups.add("group");
  actions.renderResults();
  assert.equal(elements.get("results").querySelectorAll(".thread-checkbox").length, 0);
  elements.get("select-all").change(true);
  assert.equal(actions.state.selectedThreadIDs.size, 3);
  const group = elements.get("results").querySelectorAll(".group-checkbox")[0];
  assert.equal(group.checked, true);
  group.change(false);
  assert.equal(actions.state.selectedThreadIDs.size, 0);
  group.change(true);
  const section = elements.get("results").children[0];
  section.children[0].children[0].children[0].click();
  const rows = elements.get("results").querySelectorAll(".thread-checkbox");
  assert.equal(rows.length, threads.length);
  assert.ok(rows.every((row) => row.checked));
});

test("archive and restore act only on eligible chats in a mixed selection", async () => {
  for (const action of ["archive", "restore"]) {
    const { actions, elements, calls, threads } = bulkFixture();
    actions.selectThreads(threads, true);
    actions.showBulkActions();
    assert.equal(elements.get("bulk-archive").textContent, "Archive 2 chats…");
    assert.equal(elements.get("bulk-restore").textContent, "Restore 1 chat");
    actions.chooseBulkAction(action);
    if (action === "archive") {
      assert.equal(calls.length, 0);
      assert.equal(elements.get("chat-confirm-title").textContent, "Archive 2 chats?");
      await elements.get("chat-confirm-action").click();
    } else await new Promise((resolve) => setImmediate(resolve));
    assert.deepEqual(calls.map((call) => call.arguments_.threadID), action === "archive" ? ["chat-1", "chat-2"] : ["chat-3"]);
    assert.ok(calls.every((call) => call.arguments_.archived === (action === "archive")));
    assert.equal(actions.state.selectedThreadIDs.size, action === "archive" ? 1 : 2);
  }
});

test("bulk delete confirmation captures exact targets and cancellation changes nothing", async () => {
  const { actions, elements, calls, threads } = bulkFixture();
  actions.selectThreads(threads.slice(0, 2), true);
  actions.showBulkActions();
  actions.chooseBulkAction("delete");
  assert.equal(elements.get("chat-confirm-title").textContent, "Delete 2 chats permanently?");
  elements.get("chat-confirm-cancel").click();
  assert.equal(calls.length, 0);
  actions.showBulkActions();
  actions.chooseBulkAction("delete");
  actions.state.selectedThreadIDs.add(threads[2].id);
  actions.state.selected = threads[2].id;
  await elements.get("chat-confirm-action").click();
  assert.deepEqual(calls.map((call) => call.arguments_.threadID), ["chat-1", "chat-2"]);
  assert.ok(calls.every((call) => call.name === "buddy_delete_chat" && call.timeoutMs === 60000));
});

test("partial failure continues through the batch and retains only failed targets", async () => {
  const { actions, elements, calls, threads } = bulkFixture((name, args) => {
    if (args.threadID === "chat-2") throw new Error("Codex is still using this chat.");
  });
  actions.selectThreads(threads, true);
  actions.showBulkActions();
  actions.chooseBulkAction("delete");
  await elements.get("chat-confirm-action").click();
  assert.equal(calls.length, 3);
  assert.deepEqual([...actions.state.selectedThreadIDs], ["chat-2"]);
  assert.equal(elements.get("bulk-feedback").textContent, "Deleted 2 of 3 chats. 1 failed.");
  assert.equal(elements.get("chat-error-message").textContent, "Second chat: Codex is still using this chat.");
  assert.equal(elements.get("chat-error-dialog").open, true);
  assert.equal(actions.state.actionPending, false);
});

test("a pending bulk action runs sequentially and rejects duplicate submissions", async () => {
  const completions = [];
  const { actions, elements, calls, threads } = bulkFixture(() => new Promise((resolve) => completions.push(resolve)));
  actions.selectThreads(threads, true);
  actions.showBulkActions();
  actions.chooseBulkAction("delete");
  const running = elements.get("chat-confirm-action").click();
  await actions.changeChat();
  assert.equal(calls.length, 1);
  assert.equal(elements.get("chat-confirm-cancel").textContent, "Stop remaining");
  actions.setSelectionMode(false);
  assert.equal(actions.state.selectionMode, true);
  for (let index = 0; index < threads.length; index++) {
    assert.equal(elements.get("chat-action-progress").textContent, `Processing ${index + 1} of 3…`);
    completions[index]();
    await new Promise((resolve) => setImmediate(resolve));
  }
  await running;
  assert.equal(calls.length, 3);
  assert.equal(elements.get("chat-confirm-dialog").open, false);
  assert.equal(elements.get("chat-confirm-cancel").disabled, false);
});

test("stopping a batch finishes the current chat and retains the unattempted selection", async () => {
  for (const stopWithEscape of [false, true]) {
    let finish;
    const { actions, elements, calls, threads } = bulkFixture(() => new Promise((resolve) => { finish = resolve; }));
    actions.selectThreads(threads, true);
    actions.showBulkActions();
    actions.chooseBulkAction("delete");
    const running = elements.get("chat-confirm-action").click();
    if (stopWithEscape) {
      let prevented = false;
      elements.get("chat-confirm-dialog").dispatch("cancel", { preventDefault() { prevented = true; } });
      assert.equal(prevented, true);
    } else elements.get("chat-confirm-cancel").click();
    assert.equal(elements.get("chat-confirm-dialog").open, true);
    assert.equal(elements.get("chat-confirm-cancel").disabled, true);
    finish();
    await running;
    assert.equal(calls.length, 1);
    assert.deepEqual([...actions.state.selectedThreadIDs], ["chat-2", "chat-3"]);
    assert.equal(elements.get("bulk-feedback").textContent, "Deleted 1 of 3 chats. 2 not attempted.");
  }
});

test("bulk labels add and remove the chosen label on each selected chat", async () => {
  for (const action of ["addLabel", "removeLabel"]) {
    const { actions, elements, calls, threads } = bulkFixture();
    actions.state.status = { tags: [{ id: "tag", name: "Important" }], collections: [{ id: "collection", name: "Work" }] };
    actions.selectThreads(threads, true);
    actions.showBulkActions();
    assert.equal(elements.get("bulk-label").children.length, 2);
    elements.get("bulk-label").value = "collection";
    actions.chooseBulkAction(action);
    await new Promise((resolve) => setImmediate(resolve));
    assert.equal(calls.length, 3);
    assert.ok(calls.every((call) => call.name === "buddy_set_label" && call.arguments_.id === "collection" && call.arguments_.included === (action === "addLabel")));
  }
});

test("empty labels and stale search results cannot start bulk actions", () => {
  const { actions, elements, calls, threads } = bulkFixture();
  actions.selectThreads(threads, true);
  actions.showBulkActions();
  assert.equal(elements.get("bulk-label-add").disabled, true);
  assert.equal(elements.get("bulk-label-remove").disabled, true);
  elements.get("bulk-actions-cancel").click();
  elements.get("search").value = "new query";
  actions.updateBulkControls();
  assert.equal(elements.get("bulk-actions").disabled, true);
  actions.showBulkActions();
  assert.equal(elements.get("bulk-actions-dialog").open, false);
  assert.equal(calls.length, 0);
});
