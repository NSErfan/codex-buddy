const elements = Object.fromEntries([
  "filters", "collections", "tags", "status", "refresh", "search", "group", "sort", "direction",
  "notice", "results", "detail", "filter-title", "count", "label-dialog", "label-form", "label-name",
  "dialog-title", "dialog-cancel", "dialog-delete", "app", "sidebar", "sidebar-toggle",
  "sidebar-backdrop", "brand-toggle", "preview-sidebar-toggle", "preview-back", "filter-icon", "status-dot", "library",
  "chat-actions-dialog", "chat-actions-name", "chat-archive", "chat-archive-label", "chat-delete", "chat-actions-cancel",
  "chat-confirm-dialog", "chat-confirm-title", "chat-confirm-name", "chat-confirm-description", "chat-confirm-cancel", "chat-confirm-action",
  "chat-error-dialog", "chat-error-name", "chat-error-message", "chat-error-close", "chat-action-progress",
  "selection-toggle", "selection-toolbar", "select-all", "selection-count", "selection-clear", "bulk-actions", "bulk-feedback",
  "bulk-actions-dialog", "bulk-actions-name", "bulk-archive", "bulk-restore", "bulk-delete", "bulk-actions-cancel",
  "bulk-label", "bulk-label-add", "bulk-label-remove"
].map((id) => [id, document.getElementById(id)]));

const state = {
  filter: "all", mode: "smart", grouping: "none", sort: "automatic", direction: "descending",
  sections: [], selected: null, details: null, status: null, searchRevision: 0, detailRevision: 0, statusRevision: 0,
  completedSearch: null, dialogKind: null, dialogLabel: null, detailError: null,
  collapsedGroups: new Set(), sidebarCollapsed: false, matches: null, matchContext: null, matchIndex: 0, currentDay: new Date().toDateString(),
  chatAction: null, actionPending: false, selectionMode: false, selectedThreadIDs: new Set(), selectionAnchor: null
};

const choices = {
  group: { label: "Group", key: "grouping", options: [["none", "None"], ["folder", "Folder"], ["project", "Project"], ["day", "Day"]] },
  sort: { label: "Sort", key: "sort", options: [["automatic", "Recommended"], ["createdAt", "Date created"], ["updatedAt", "Last updated"]] }
};

const dateFormatter = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric" });
const timeFormatter = new Intl.DateTimeFormat(undefined, { hour: "numeric", minute: "2-digit" });

const iconPaths = {
  buddy: ["M10.6 2.85a7.75 7.75 0 1 1-2.4 15.12l-4.55 1.15 1.1-4.18A7.75 7.75 0 0 1 10.6 2.85Z", "m16.1 16.1 5.05 5.05M7.85 8.9h5.5m-5.5 3.5h3.45"],
  chat: ["M20 11.5a8 8 0 0 1-8 8 9 9 0 0 1-3.5-.7L4 21l1.2-4.5A8 8 0 1 1 20 11.5Z"],
  chats: ["M16 7H5a3 3 0 0 0-3 3v6a3 3 0 0 0 3 3h1v3l4-3h6a3 3 0 0 0 3-3v-6a3 3 0 0 0-3-3Z", "M7 7V5a3 3 0 0 1 3-3h9a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3"],
  clock: ["M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0Z", "M12 6v6l4 2"],
  archive: ["M4 8v11a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8M3 3h18v5H3Z", "M9 12h6"],
  trash: ["M4 7h16M10 3h4l1 4H9l1-4ZM6 7l1 13h10l1-13M10 11v5m4-5v5"],
  folder: ["M3 7V5a2 2 0 0 1 2-2h5l3 4h6a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z"],
  model: ["M12 5.5C12 1.9 6.8 1.7 6.4 5.4A3.8 3.8 0 0 0 3.5 11a4.1 4.1 0 0 0 1 7.1C4.7 22.8 12 23 12 18.4c0 4.6 7.3 4.4 7.5-.3a4.1 4.1 0 0 0 1-7.1 3.8 3.8 0 0 0-2.9-5.6C17.2 1.7 12 1.9 12 5.5Z", "M12 5.5v13M4.4 8c0 1.6 1.2 2.7 2.8 2.8M19.6 8c0 1.6-1.2 2.7-2.8 2.8M7.6 16.6c.1-1.6 1.2-2.7 2.6-3M16.4 16.6c-.1-1.6-1.2-2.7-2.6-3"],
  reasoning: ["M3.8 18a9 9 0 1 1 16.4 0Z", "M5.3 10.2l1.6.8M12 5v2M12 14l4.2-5"],
  tag: ["m3 12 9-9h8a1 1 0 0 1 1 1v8l-9 9a2 2 0 0 1-3 0l-6-6a2 2 0 0 1 0-3Z", "M16.5 7.5h.01"],
  plus: ["M12 5v14M5 12h14"],
  more: ["M5 12h.01M12 12h.01M19 12h.01"],
  search: ["M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0Z", "m15 15 6 6"],
  refresh: ["M20 8a8 8 0 0 0-14-3L3 8m0-5v5h5", "M4 16a8 8 0 0 0 14 3l3-3m0 5v-5h-5"],
  sparkles: ["m12 3 2.5 6.5L21 12l-6.5 2.5L12 21l-2.5-6.5L3 12l6.5-2.5Z", "M20 2v4m-2-2h4"],
  up: ["M12 20V4m-6 6 6-6 6 6"],
  down: ["M12 4v16m-6-6 6 6 6-6"],
  external: ["M6 18 18 6M6 6h12v12"],
  chevron: ["m6 9 6 6 6-6"],
  check: ["m5 12 4 4L19 6"],
  back: ["m14 6-6 6 6 6"],
  sidebar: ["M4 3h16a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1Z", "M9 3v18"],
  person: ["M16 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z", "M4 21v-2a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v2"],
  edit: ["M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L9 17l-4 1 1-4Z"],
  jira: ["M4 5h16q2 0 2 2v2a3 3 0 0 0 0 6v2q0 2-2 2H4q-2 0-2-2v-2a3 3 0 0 0 0-6V7q0-2 2-2Zm10 3v2h2V8Zm0 6v2h2v-2Z"],
  github: ["M6 3a3 3 0 0 0-1 5.83v6.34a3 3 0 1 0 2 0V8.83A3 3 0 0 0 6 3Z", "m16 3.5-4 4 4 4 1.4-1.4-1.6-1.6H17a2 2 0 0 1 2 2v4.67a3 3 0 1 0 2 0V10.5a4 4 0 0 0-4-4h-1.2l1.6-1.6Z"],
  pin: ["m8 3 8 0-1 6 4 4v2H5v-2l4-4-1-6Z", "M12 15v7"]
};

function icon(name) {
  const node = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  node.setAttribute("class", "icon");
  node.setAttribute("viewBox", "0 0 24 24");
  node.setAttribute("aria-hidden", "true");
  node.setAttribute("focusable", "false");
  for (const path of iconPaths[name] || iconPaths.chat) {
    const shape = document.createElementNS(node.namespaceURI, "path");
    shape.setAttribute("d", path);
    node.append(shape);
  }
  return node;
}

const pendingRequests = new Map();
let requestID = 0;
let searchTimer;

function request(method, params, timeoutMs = 30000) {
  const id = ++requestID;
  return new Promise((resolve, reject) => {
    const timeout = setTimeout(() => {
      pendingRequests.delete(id);
      reject(new Error("The connection to Codex Buddy timed out."));
    }, timeoutMs);
    pendingRequests.set(id, { resolve, reject, timeout });
    window.parent.postMessage({ jsonrpc: "2.0", id, method, params }, "*");
  });
}

function notify(method, params = {}) {
  window.parent.postMessage({ jsonrpc: "2.0", method, params }, "*");
}

async function callTool(name, args = {}, timeoutMs = 30000) {
  const result = await request("tools/call", { name, arguments: args }, timeoutMs);
  if (result.isError) throw new Error(result.content?.find((item) => item.type === "text")?.text || "The action couldn’t finish.");
  return result.structuredContent || {};
}

const workLinks = typeof WorkLinks === "undefined" ? null : new WorkLinks({
  callTool, icon, dialog: document.getElementById("work-dialog"), results: elements.results,
  threads: () => resultThreads(), selected: () => state.selected
});

window.addEventListener("message", (event) => {
  if (event.source !== window.parent || event.data?.jsonrpc !== "2.0") return;
  const message = event.data;
  if (message.id !== undefined && pendingRequests.has(message.id)) {
    const pending = pendingRequests.get(message.id);
    clearTimeout(pending.timeout);
    pendingRequests.delete(message.id);
    if (message.error) pending.reject(new Error(message.error.message || "The request failed."));
    else pending.resolve(message.result || {});
  } else if (message.method === "ui/notifications/host-context-changed") {
    applyHostContext(message.params || {});
  } else if (message.method === "ui/resource-teardown" && message.id !== undefined) {
    window.parent.postMessage({ jsonrpc: "2.0", id: message.id, result: {} }, "*");
  }
});

function applyHostContext(context) {
  if (context.theme) document.documentElement.style.colorScheme = context.theme;
  for (const [name, value] of Object.entries(context.styles?.variables || {})) {
    if (typeof value === "string") document.documentElement.style.setProperty(name, value);
  }
  for (const side of ["top", "right", "bottom", "left"]) {
    if (Number.isFinite(context.safeAreaInsets?.[side])) document.documentElement.style.setProperty(`--safe-${side}`, `${context.safeAreaInsets[side]}px`);
  }
}

function element(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function button(text, className, action) {
  const node = element("button", className, text);
  node.type = "button";
  node.addEventListener("click", action);
  return node;
}

function showError(error) {
  elements.notice.textContent = error.message || String(error);
  elements.notice.hidden = false;
}

function filterButton(id, title, iconName) {
  const node = button("", `filter${state.filter === id ? " selected" : ""}`, () => setFilter(id));
  const symbol = element("span", "filter-icon");
  symbol.append(icon(iconName));
  node.dataset.filter = id;
  node.setAttribute("aria-pressed", String(state.filter === id));
  node.append(symbol, element("span", "filter-label", title));
  return node;
}

function renderFilters() {
  const focusedFilter = elements.sidebar.contains(document.activeElement) ? document.activeElement.dataset.filter : null;
  elements.filters.replaceChildren(
    filterButton("all", "All chats", "chat"), filterButton("recent", "Recent", "clock"), filterButton("archived", "Archived", "archive")
  );
  renderLabels("collections", state.status?.collections || [], "collection", "folder");
  renderLabels("tags", state.status?.tags || [], "tag", "tag");
  const labels = [...(state.status?.collections || []), ...(state.status?.tags || [])];
  elements["filter-title"].textContent = ({ all: "All chats", recent: "Recent", archived: "Archived" })[state.filter]
    || labels.find((label) => `${label.kind}:${label.id}` === state.filter)?.name || "Chats";
  const symbol = ({ all: "chats", recent: "clock", archived: "archive" })[state.filter]
    || (state.filter.startsWith("tag:") ? "tag" : "folder");
  elements["filter-icon"].replaceChildren(icon(symbol));
  if (focusedFilter) elements.sidebar.querySelector(`[data-filter="${CSS.escape(focusedFilter)}"]`)?.focus({ preventScroll: true });
}

function renderLabels(target, labels, kind, iconName) {
  const rows = labels.map((label) => {
    const row = element("div", "label-row");
    const edit = button("", "icon-button", () => showLabelDialog(kind, label));
    edit.append(icon("more"));
    edit.title = `Edit ${label.name}`;
    edit.setAttribute("aria-label", `Edit ${label.name}`);
    row.append(filterButton(`${kind}:${label.id}`, label.name, iconName), edit);
    return row;
  });
  elements[target].replaceChildren(...(rows.length ? rows : [element("p", "label-empty", `No ${target} yet`)]));
}

function setFilter(filter) {
  if (state.actionPending) return;
  clearBulkSelection();
  state.filter = filter;
  updateSelection(null);
  state.detailRevision++;
  state.details = null;
  state.detailError = null;
  renderDetails();
  hidePreview(false);
  toggleSidebar(false);
  renderFilters();
  search();
}

async function updateStatus() {
  const revision = ++state.statusRevision;
  let status;
  try { status = await callTool("buddy_status"); }
  catch (error) { if (revision === state.statusRevision) throw error; else return; }
  if (revision !== state.statusRevision) return;
  const previous = state.status;
  const currentDay = new Date().toDateString();
  const dayChanged = state.currentDay !== currentDay;
  state.currentDay = currentDay;
  state.status = status;
  const labelsChanged = !previous || JSON.stringify([previous.tags, previous.collections]) !== JSON.stringify([status.tags, status.collections]);
  if (labelsChanged) {
    renderFilters();
    if (state.details) renderDetails();
  }
  renderStatus(status);
  if (previous && (dayChanged || (previous.refreshing && !status.refreshing) || (previous.indexingSemantics && !status.indexingSemantics) || previous.indexedCount !== status.indexedCount)) search();
}

function renderStatus(status) {
  const busy = status.refreshing || status.indexingSemantics;
  const error = status.error || status.semanticError;
  elements.status.textContent = error || status.progress
    || (status.indexingSemantics ? "Preparing Smart search…" : status.refreshing ? "Refreshing chats…" : status.semanticReady ? "Smart search ready" : "Keyword search ready");
  elements.status.title = `${status.threadCount || 0} chats in your library`;
  elements["status-dot"].className = `status-dot ${error ? "error" : busy ? "busy" : "ready"}`;
  elements.refresh.setAttribute("aria-busy", String(!!status.refreshing));
  elements.refresh.disabled = !!status.refreshing;
}

async function search() {
  if (state.actionPending) return;
  const revision = ++state.searchRevision;
  const workVersions = new Map(workLinks?.versions || []);
  const parameters = searchParameters();
  const signature = JSON.stringify(parameters);
  const previous = JSON.parse(state.completedSearch || "{}");
  if (["query", "mode", "filter"].some((key) => parameters[key] !== previous[key])) clearBulkSelection();
  elements.results.setAttribute("aria-busy", "true");
  updateBulkControls();
  try {
    const result = await callTool("buddy_search", parameters);
    if (revision !== state.searchRevision) return;
    state.completedSearch = signature;
    const sections = result.sections || [];
    const threads = sections.flatMap((section) => section.results);
    workLinks?.reconcileSearch(threads, workVersions);
    state.sections = sections;
    const availableIDs = new Set(threads.map((thread) => thread.id));
    for (const id of state.selectedThreadIDs) if (!availableIDs.has(id)) state.selectedThreadIDs.delete(id);
    if (!availableIDs.has(state.selectionAnchor)) state.selectionAnchor = null;
    if (!threads.some((thread) => thread.id === state.selected)) state.selected = threads[0]?.id || null;
    elements.count.textContent = String(result.count || 0);
    elements.notice.hidden = true;
    renderResults();
    updateBulkControls();
    await loadDetails();
  } catch (error) {
    if (revision === state.searchRevision) showError(error);
  } finally {
    if (revision === state.searchRevision) elements.results.setAttribute("aria-busy", "false");
  }
}

function searchParameters() {
  return { query: elements.search.value, mode: state.mode, filter: state.filter,
    grouping: state.grouping, sort: state.sort, direction: state.direction };
}

function formatDate(timestamp) {
  return dateFormatter.format(new Date(timestamp * 1000));
}

function formatTime(timestamp) {
  return timeFormatter.format(new Date(timestamp * 1000));
}

function renderResults() {
  workLinks?.resetRows();
  const content = [];
  state.sections.forEach((section, index) => {
    if (section.title) content.push(threadSection(section, index));
    else content.push(...section.results.map(threadRow));
  });
  if (!content.length) {
    const empty = element("div", "empty");
    const symbol = element("span", "empty-icon");
    symbol.append(icon(elements.search.value ? "search" : "buddy"));
    empty.append(symbol, element("strong", "", state.status?.refreshing ? "Finding your chats" : elements.search.value ? "No chats found" : "A little quiet here"), element("span", "", elements.search.value ? "Try a different word or a broader idea." : state.filter === "all" ? "Your local Codex conversations will appear here." : "Chats in this part of your library will appear here."));
    content.push(empty);
  }
  elements.results.replaceChildren(...content);
  workLinks?.schedule();
}

function resultThreads() {
  return state.sections.flatMap((section) => section.results);
}

function canSelectResults() {
  return !state.actionPending && state.completedSearch === JSON.stringify(searchParameters());
}

function setSelectionMode(enabled) {
  if (state.actionPending) return;
  state.selectionMode = enabled;
  if (enabled) elements.app.classList.toggle("preview-visible", false);
  if (!enabled) { state.selectedThreadIDs.clear(); state.selectionAnchor = null; }
  renderResults();
  updateBulkControls();
}

function clearBulkSelection() {
  state.selectedThreadIDs.clear();
  state.selectionAnchor = null;
  elements["bulk-feedback"].hidden = true;
  updateBulkControls();
}

function selectThreads(threads, included) {
  if (!state.selectionMode || !canSelectResults()) return;
  for (const thread of threads) {
    if (included) state.selectedThreadIDs.add(thread.id);
    else state.selectedThreadIDs.delete(thread.id);
  }
  elements["bulk-feedback"].hidden = true;
  updateBulkControls();
}

function updateBulkControls() {
  const threads = resultThreads();
  const count = state.selectedThreadIDs.size;
  const selectable = canSelectResults();
  elements.results.classList.toggle("selecting", state.selectionMode);
  elements["selection-toggle"].textContent = state.selectionMode ? "Done" : "Select";
  elements["selection-toggle"].setAttribute("aria-pressed", String(state.selectionMode));
  elements["selection-toggle"].disabled = state.actionPending || (!state.selectionMode && !threads.length);
  elements["selection-toolbar"].hidden = !state.selectionMode;
  elements["selection-count"].textContent = `${count} selected`;
  elements["selection-clear"].disabled = !count || state.actionPending;
  elements["bulk-actions"].disabled = !count || !selectable;
  updateSelectionCheckbox(elements["select-all"], threads, selectable);
  for (const checkbox of elements.results.querySelectorAll(".thread-checkbox")) {
    checkbox.checked = state.selectedThreadIDs.has(checkbox.dataset.selectionId);
    checkbox.disabled = !selectable;
    checkbox.closest(".thread-container").classList.toggle("bulk-selected", checkbox.checked);
    checkbox.closest(".thread-container").querySelector(".thread").setAttribute("aria-pressed", String(checkbox.checked));
  }
  for (const checkbox of elements.results.querySelectorAll(".group-checkbox")) {
    const section = state.sections.find((item) => item.id === checkbox.dataset.groupId);
    updateSelectionCheckbox(checkbox, section?.results || [], selectable);
  }
}

function updateSelectionCheckbox(checkbox, threads, selectable) {
  const count = threads.filter((thread) => state.selectedThreadIDs.has(thread.id)).length;
  checkbox.checked = threads.length > 0 && count === threads.length;
  checkbox.indeterminate = count > 0 && count < threads.length;
  checkbox.disabled = !threads.length || !selectable;
}

function threadSection(section, index) {
  const group = element("div", "result-section");
  const header = element("div", "section-header");
  const heading = element("span", "section-title");
  const title = element("span", "section-name", section.title);
  title.id = `result-section-${index}`;
  title.title = section.title;
  group.setAttribute("role", "group");
  group.setAttribute("aria-labelledby", title.id);
  heading.append(icon(section.pinned ? "pin" : state.grouping === "day" ? "clock" : "folder"), title, element("span", "section-count", String(section.results.length)));
  if (section.pinned) title.setAttribute("aria-label", `${section.title}, pinned`);
  const rows = element("div", "section-threads");
  rows.id = `result-section-rows-${index}`;
  rows.hidden = state.collapsedGroups.has(groupKey(section));
  let rowsBuilt = false;
  const buildRows = () => {
    if (rowsBuilt) return;
    rows.append(...section.results.map(threadRow));
    rowsBuilt = true;
  };
  if (!rows.hidden) buildRows();
  const toggle = button("", "section-toggle", () => {
    rows.hidden = !rows.hidden;
    if (rows.hidden) state.collapsedGroups.add(groupKey(section));
    else { state.collapsedGroups.delete(groupKey(section)); buildRows(); workLinks?.schedule(); }
    toggle.setAttribute("aria-expanded", String(!rows.hidden));
    savePreferences();
  });
  toggle.setAttribute("aria-expanded", String(!rows.hidden));
  toggle.setAttribute("aria-controls", rows.id);
  heading.append(icon("chevron"));
  toggle.append(heading);
  if (section.subtitle) {
    const subtitle = element("span", "section-subtitle", section.subtitle);
    subtitle.title = section.subtitle;
    toggle.append(subtitle);
  }
  const headingLevel = element("h2", "section-heading");
  headingLevel.append(toggle);
  header.append(headingLevel);
  if (state.selectionMode) {
    const checkbox = element("input", "group-checkbox");
    checkbox.type = "checkbox";
    checkbox.dataset.groupId = section.id;
    checkbox.setAttribute("aria-label", `Select all chats in ${section.title}`);
    updateSelectionCheckbox(checkbox, section.results, canSelectResults());
    checkbox.addEventListener("change", () => selectThreads(section.results, checkbox.checked));
    header.append(checkbox);
  }
  group.append(header, rows);
  return group;
}

function groupKey(section) {
  return section.id;
}

function threadRow(thread) {
  const container = element("div", `thread-container${state.selected === thread.id ? " selected" : ""}`);
  const row = button("", `thread${state.selected === thread.id ? " selected" : ""}`, (event) => handleThreadClick(thread, event));
  row.dataset.threadId = thread.id;
  row.setAttribute("aria-current", String(state.selected === thread.id));
  if (state.selectionMode) row.setAttribute("aria-pressed", String(state.selectedThreadIDs.has(thread.id)));
  row.addEventListener("dblclick", (event) => handleThreadDoubleClick(thread, event));
  const top = element("div", "thread-top");
  const date = state.sort === "createdAt" ? thread.createdAt : thread.updatedAt;
  const dateLabel = (state.sort === "createdAt" ? thread.createdDateLabel : thread.updatedDateLabel) || formatDate(date);
  const timeLabel = formatTime(date);
  const title = element("span", "thread-title");
  if (thread.archived) title.append(icon("archive"), element("span", "visually-hidden", "Archived: "));
  title.append(element("span", "", thread.title || "Untitled chat"));
  const timestamp = element("span", "thread-date", state.grouping === "day" ? timeLabel : dateLabel);
  timestamp.title = `${state.sort === "createdAt" ? "Created" : "Last updated"}: ${dateLabel}, ${timeLabel}`;
  top.append(title, timestamp);
  row.append(top);
  const info = threadMetadataLine(thread, { compact: true, includeProject: state.grouping === "day" });
  const body = element("div", "thread-body");
  const excerpt = thread.excerpt || thread.preview;
  if (excerpt) body.append(element("div", "thread-excerpt", excerpt));
  if (elements.search.value && thread.matchKind !== "keyword") {
    const match = element("div", "thread-kind");
    match.append(icon("sparkles"), document.createTextNode(thread.matchKind === "topic" ? "Related topic" : "Related passage"));
    body.append(match);
  }
  container.append(row, chatActionsButton(thread));
  if (info.childElementCount) container.append(info);
  if (workLinks) container.append(workLinks.slot(thread));
  container.append(body);
  container.addEventListener("click", (event) => {
    if (!event.target.closest("button, a, input")) handleThreadClick(thread, event);
  });
  container.addEventListener("dblclick", (event) => {
    if (!event.target.closest("button, a, input")) handleThreadDoubleClick(thread, event);
  });
  if (state.selectionMode) {
    const checkbox = element("input", "thread-checkbox");
    checkbox.type = "checkbox";
    checkbox.dataset.selectionId = thread.id;
    checkbox.checked = state.selectedThreadIDs.has(thread.id);
    checkbox.disabled = !canSelectResults();
    checkbox.setAttribute("aria-label", `Select ${thread.title || "Untitled chat"}`);
    checkbox.addEventListener("click", (event) => handleThreadClick(thread, event));
    container.classList.toggle("bulk-selected", checkbox.checked);
    container.append(checkbox);
  }
  return container;
}

function handleThreadClick(thread, event) {
  if (state.actionPending) return;
  const extending = event.shiftKey;
  const toggling = event.metaKey || event.ctrlKey;
  if (!extending && !toggling && !state.selectionMode) {
    state.selectionAnchor = thread.id;
    return selectThread(thread.id, true);
  }
  if (!canSelectResults()) { updateBulkControls(); return; }
  if (!state.selectionMode) setSelectionMode(true);
  if (extending) selectThreadRange(thread.id, toggling);
  else {
    selectThreads([thread], !state.selectedThreadIDs.has(thread.id));
    state.selectionAnchor = thread.id;
  }
  if (!event.target.closest(".thread-checkbox")) {
    elements.results.querySelector(`[data-thread-id="${CSS.escape(thread.id)}"]`)?.focus({ preventScroll: true });
  }
}

function selectThreadRange(id, additive) {
  const threads = state.sections.filter((section) => !section.title || !state.collapsedGroups.has(groupKey(section)))
    .flatMap((section) => section.results);
  const end = threads.findIndex((thread) => thread.id === id);
  if (end < 0) return;
  let start = threads.findIndex((thread) => thread.id === state.selectionAnchor);
  if (start < 0) { start = end; state.selectionAnchor = id; }
  if (!additive) state.selectedThreadIDs.clear();
  selectThreads(threads.slice(Math.min(start, end), Math.max(start, end) + 1), true);
}

function handleThreadDoubleClick(thread, event) {
  if (!state.selectionMode && !event.shiftKey && !event.metaKey && !event.ctrlKey) openThread(thread.id);
}

function chatActionsButton(thread) {
  const actions = button("", "icon-button thread-actions-button", () => showChatActions(thread));
  actions.title = "Chat actions";
  actions.setAttribute("aria-label", `Actions for ${thread.title || "Untitled chat"}`);
  actions.setAttribute("aria-haspopup", "dialog");
  actions.append(icon("more"));
  return actions;
}

function threadMetadataLine(thread, { compact = false, includeProject = false } = {}) {
  const info = element("dl", `thread-meta ${compact ? "thread-meta-row" : "thread-meta-detail"}`);
  function add(iconName, label, value, displayValue = value) {
    if (!value) return;
    const item = element("div", `thread-meta-item thread-meta-${iconName}`);
    item.title = `${label}: ${value}`;
    const term = element("dt", "thread-meta-term");
    term.append(icon(iconName), element("span", compact ? "visually-hidden" : "thread-meta-label", label));
    item.append(term, element("dd", "thread-meta-value", displayValue));
    info.append(item);
  }
  if (includeProject) add("folder", "Project", thread.projectName);
  add("model", "Model", thread.modelName);
  add("reasoning", "Reasoning effort", thread.reasoningEffortName, compact ? `${thread.reasoningEffortName} effort` : thread.reasoningEffortName);
  if (!thread.modelName && !thread.reasoningEffortName) add("model", "Model settings", thread.modelConfiguration);
  return info;
}

async function selectThread(id, preview = false) {
  updateSelection(id);
  if (preview) {
    elements.app.classList.add("preview-visible");
    if (window.matchMedia("(max-width: 1039px)").matches) elements["preview-back"].focus();
    else focusSelectedThread();
  }
  await loadDetails();
}

function updateSelection(id) {
  const previous = elements.results.querySelector('.thread[aria-current="true"]');
  const selected = id && elements.results.querySelector(`[data-thread-id="${CSS.escape(id)}"]`);
  for (const [row, active] of [[previous, false], [selected, true]]) {
    if (!row) continue;
    row.classList.toggle("selected", active);
    row.closest(".thread-container")?.classList.toggle("selected", active);
    row.setAttribute("aria-current", String(active));
  }
  state.selected = id;
}

async function loadDetails() {
  const id = state.selected;
  const workVersion = workLinks?.version(id);
  const revision = ++state.detailRevision;
  const parameters = JSON.parse(state.completedSearch || "{}");
  const matchContext = JSON.stringify([id, parameters.query, parameters.mode]);
  state.matchIndex = state.matchContext === matchContext ? state.matches?.current ?? state.matchIndex : 0;
  if (state.matchContext !== matchContext) elements.detail.closest(".detail").scrollTop = 0;
  state.matchContext = matchContext;
  state.details = null;
  state.detailError = null;
  renderDetails();
  if (!id) { state.details = null; renderDetails(); return; }
  try {
    const details = await callTool("buddy_details", { threadID: id, query: parameters.query || "", mode: parameters.mode || "keyword" });
    if (revision !== state.detailRevision || state.selected !== id) return;
    state.details = details;
    const currentWork = resultThreads().find((item) => item.id === id)?.work;
    if (details.work && (!currentWork?.updatedAt || !details.work.updatedAt || details.work.updatedAt >= currentWork.updatedAt))
      workLinks?.update(id, details.work, workVersion);
    renderDetails();
  } catch (error) {
    if (revision === state.detailRevision) {
      state.detailError = error.message || String(error);
      renderDetails();
    }
  }
}

function renderDetails() {
  workLinks?.resetDetail();
  state.matches = null;
  const thread = state.sections.flatMap((section) => section.results).find((item) => item.id === state.selected);
  if (!thread) {
    const empty = element("div", "detail-empty");
    const symbol = element("span", "empty-icon");
    symbol.append(icon("buddy"));
    empty.append(symbol, element("strong", "", "Pick up a conversation"), element("span", "", "Select a chat to see where you left off."));
    elements.detail.replaceChildren(empty);
    return;
  }
  const header = element("div", "detail-header");
  const open = button("Open", "open-button", () => openThread(thread.id));
  open.append(icon("external"));
  const title = element("h2", "", thread.title || "Untitled chat");
  const actions = element("div", "detail-actions");
  actions.append(chatActionsButton(thread));
  if (workLinks) actions.append(workLinks.editButton(thread, true));
  actions.append(open);
  header.append(title, actions);
  const info = threadMetadataLine(thread);
  if (info.childElementCount) header.append(info);
  if (workLinks) header.append(workLinks.slot(thread, true));
  const meta = element("div", "detail-meta");
  if (thread.workingDirectory) meta.append(icon("folder"));
  meta.append(element("span", "", [thread.workingDirectory, thread.archived ? "Archived" : ""].filter(Boolean).join(" · ")));
  const picker = element("div", "label-picker");
  if (state.details) picker.append(labelPicker("Tags", "tag", state.status?.tags || [], state.details.tags || []), labelPicker("Collections", "folder", state.status?.collections || [], state.details.collections || []));
  const targets = [{ node: title, source: thread.title || "", title: true }];
  const messages = (state.details?.messages || []).map((message) => {
    const node = element("article", `message ${message.role === "user" ? "user" : "assistant"}`);
    node.setAttribute("aria-label", message.role === "user" ? "You" : "Codex");
    const content = MarkdownContent.render(message.text);
    node.append(content);
    targets.push({ node: content, source: message.text, title: false });
    return node;
  });
  if (!state.details) messages.push(element("p", "detail-loading", state.detailError || "Loading conversation…"));
  else if (!messages.length && thread.preview) {
    const content = MarkdownContent.render(thread.preview);
    const preview = element("article", "message assistant");
    preview.setAttribute("aria-label", "Chat excerpt");
    preview.append(content);
    targets.push({ node: content, source: thread.preview, title: false });
    messages.push(preview);
  } else if (!messages.length) messages.push(element("p", "detail-loading", "No messages to preview yet."));
  const conversation = element("div", "conversation");
  conversation.append(...messages);
  elements.detail.replaceChildren(header, meta, picker, conversation);
  workLinks?.schedule();
  const query = JSON.parse(state.completedSearch || "{}").query;
  if (state.details && query?.trim()) {
    const matches = new ConversationMatches(query, targets, state.details.relatedPassages, state.details.matchError);
    state.matches = matches;
    conversation.before(matches.toolbar);
    requestAnimationFrame(() => {
      if (state.matches === matches) matches.activate(Math.min(state.matchIndex, matches.groups.length - 1));
    });
  }
}

function labelPicker(title, iconName, labels, selected) {
  const container = element("details", "");
  const summary = element("summary", "");
  summary.append(icon(iconName), document.createTextNode(`${title}${selected.length ? ` · ${selected.length}` : ""}`), icon("chevron"));
  const menu = element("div", "label-menu");
  if (!labels.length) menu.append(element("div", "notice", `No ${title.toLowerCase()} yet`));
  for (const label of labels) {
    const option = element("label", "");
    const checkbox = element("input", "");
    checkbox.type = "checkbox";
    checkbox.checked = selected.some((item) => item.id === label.id);
    checkbox.addEventListener("change", async () => {
      try { await callTool("buddy_set_label", { id: label.id, threadID: state.selected, included: checkbox.checked }); await loadDetails(); }
      catch (error) { checkbox.checked = !checkbox.checked; showError(error); }
    });
    option.append(checkbox, document.createTextNode(label.name));
    menu.append(option);
  }
  container.append(summary, menu);
  return container;
}

async function openThread(id) {
  if (state.completedSearch !== JSON.stringify(searchParameters())) return;
  if (!state.sections.some((section) => section.results.some((thread) => thread.id === id))) return;
  try { await callTool("buddy_open_chat", { threadID: id }); }
  catch (error) { showError(error); }
}

function showChatActions(thread) {
  if (state.actionPending) return;
  state.chatAction = { threads: [{ ...thread }], bulk: false, action: null };
  elements["chat-actions-name"].textContent = thread.title || "Untitled chat";
  elements["chat-archive-label"].textContent = thread.archived ? "Restore chat" : "Archive chat";
  elements["chat-actions-dialog"].showModal();
}

function chooseChatAction(action) {
  if (!state.chatAction || state.actionPending) return;
  elements["chat-actions-dialog"].close();
  prepareChatAction({ ...state.chatAction, action });
}

function showBulkActions() {
  if (!state.selectionMode || !canSelectResults()) return;
  const threads = resultThreads().filter((thread) => state.selectedThreadIDs.has(thread.id)).map((thread) => ({ ...thread }));
  if (!threads.length) return;
  state.chatAction = { threads, bulk: true, action: null };
  elements["bulk-actions-name"].textContent = `${chatCount(threads.length)} selected`;
  const archived = threads.filter((thread) => thread.archived).length;
  elements["bulk-archive"].textContent = `Archive ${chatCount(threads.length - archived)}…`;
  elements["bulk-archive"].disabled = archived === threads.length;
  elements["bulk-restore"].textContent = `Restore ${chatCount(archived)}`;
  elements["bulk-restore"].disabled = archived === 0;
  renderBulkLabels();
  elements["bulk-actions-dialog"].showModal();
}

function renderBulkLabels() {
  const groups = [];
  for (const [title, labels] of [["Tags", state.status?.tags || []], ["Collections", state.status?.collections || []]]) {
    if (!labels.length) continue;
    const group = element("optgroup");
    group.label = title;
    for (const label of labels) {
      const option = element("option", "", label.name);
      option.value = label.id;
      group.append(option);
    }
    groups.push(group);
  }
  elements["bulk-label"].replaceChildren(...(groups.length ? groups : [element("option", "", "Create a tag or collection in the sidebar")]));
  for (const id of ["bulk-label", "bulk-label-add", "bulk-label-remove"]) elements[id].disabled = !groups.length;
}

function chooseBulkAction(action) {
  const selection = state.chatAction;
  if (!selection?.bulk || state.actionPending) return;
  const threads = selection.threads.filter((thread) => action === "archive" ? !thread.archived : action === "restore" ? thread.archived : true);
  if (!threads.length) return;
  let label;
  if (["addLabel", "removeLabel"].includes(action)) {
    label = [...(state.status?.tags || []), ...(state.status?.collections || [])].find((item) => item.id === elements["bulk-label"].value);
    if (!label) return;
  }
  elements["bulk-actions-dialog"].close();
  prepareChatAction({ ...selection, threads, action, label });
}

function chatCount(count) {
  return `${count} ${count === 1 ? "chat" : "chats"}`;
}

function prepareChatAction(selection) {
  state.chatAction = selection;
  const { action, threads, bulk } = selection;
  const deleting = action === "delete";
  const target = bulk ? chatCount(threads.length) : "chat";
  const verb = ({ archive: "Archive", restore: "Restore", delete: "Delete", addLabel: "Update", removeLabel: "Update" })[action];
  elements["chat-confirm-title"].textContent = `${verb} ${target}${deleting ? " permanently" : ""}?`;
  elements["chat-confirm-name"].textContent = bulk ? threads.map((thread) => thread.title || "Untitled chat").slice(0, 3).join(", ") + (threads.length > 3 ? ` and ${threads.length - 3} more` : "") : threads[0].title || "Untitled chat";
  elements["chat-confirm-description"].textContent = deleting
    ? "This permanently deletes the selected chats and any chats they spawned in Codex. This cannot be undone."
    : action === "archive" ? "Codex may also archive chats the selected chats spawned. You can restore the selected chats later from Archived."
    : action === "restore" ? "Moving the selected chats out of Archived."
    : `${action === "addLabel" ? "Adding" : "Removing"} “${selection.label.name}” ${action === "addLabel" ? "on" : "from"} the selected chats.`;
  elements["chat-confirm-action"].textContent = deleting ? "Delete permanently" : `${verb} ${target}`;
  elements["chat-confirm-action"].classList.toggle("destructive", deleting);
  elements["chat-action-progress"].hidden = true;
  elements["chat-confirm-dialog"].showModal();
  if (action !== "archive" && action !== "delete") changeChat();
}

async function changeChat() {
  const selection = state.chatAction;
  if (!selection?.action || state.actionPending) return;
  setActionPending(true);
  const failures = [];
  let attempted = 0;
  try {
    for (const [index, thread] of selection.threads.entries()) {
      if (selection.stopRequested) break;
      elements["chat-action-progress"].textContent = `Processing ${index + 1} of ${selection.threads.length}…`;
      attempted++;
      try {
        await performChatAction(selection, thread.id);
        state.selectedThreadIDs.delete(thread.id);
      } catch (error) {
        failures.push({ thread, message: error.message || String(error) });
      }
    }
  } finally {
    setActionPending(false);
    state.chatAction = null;
    if (elements["chat-confirm-dialog"].open) elements["chat-confirm-dialog"].close();
  }
  reportChatAction(selection, failures, attempted);
  try { await updateStatus(); } catch (error) { showError(error); }
  await search();
}

async function performChatAction(selection, threadID) {
  if (selection.action === "delete") await callTool("buddy_delete_chat", { threadID }, 60000);
  else if (["addLabel", "removeLabel"].includes(selection.action)) {
    await callTool("buddy_set_label", { id: selection.label.id, threadID, included: selection.action === "addLabel" }, 60000);
  } else await callTool("buddy_set_archived", { threadID, archived: selection.action === "archive" }, 60000);
}

function setActionPending(pending) {
  state.actionPending = pending;
  if (pending) {
    state.searchRevision++;
    elements.results.setAttribute("aria-busy", "false");
  }
  elements["chat-confirm-action"].disabled = pending;
  elements["chat-confirm-cancel"].textContent = pending ? "Stop remaining" : "Cancel";
  elements["chat-confirm-cancel"].disabled = pending && !state.chatAction?.bulk;
  elements["chat-action-progress"].hidden = !pending;
  updateBulkControls();
}

function cancelChatAction() {
  if (!state.actionPending) { elements["chat-confirm-dialog"].close(); return; }
  if (!state.chatAction?.bulk) return;
  state.chatAction.stopRequested = true;
  elements["chat-confirm-cancel"].disabled = true;
  elements["chat-action-progress"].textContent = "Stopping after the current chat finishes…";
}

function reportChatAction(selection, failures, attempted) {
  const completed = attempted - failures.length;
  const remaining = selection.threads.length - attempted;
  const verb = ({ archive: "Archived", restore: "Restored", delete: "Deleted", addLabel: "Updated", removeLabel: "Updated" })[selection.action];
  const summary = `${verb} ${completed} of ${chatCount(selection.threads.length)}.${failures.length ? ` ${failures.length} failed.` : ""}${remaining ? ` ${remaining} not attempted.` : ""}`;
  if (selection.bulk) {
    elements["bulk-feedback"].textContent = summary;
    elements["bulk-feedback"].hidden = false;
  }
  if (!failures.length) return;
  elements["chat-error-name"].textContent = selection.bulk ? summary : selection.threads[0].title || "Untitled chat";
  elements["chat-error-message"].textContent = selection.bulk
    ? failures.map(({ thread, message }) => `${thread.title || "Untitled chat"}: ${message}`).join("\n\n")
    : failures[0].message;
  elements["chat-error-dialog"].showModal();
}

async function submitSearch() {
  const signature = JSON.stringify(searchParameters());
  await search();
  if (state.completedSearch === signature && signature === JSON.stringify(searchParameters()) && state.selected) openThread(state.selected);
}

function showLabelDialog(kind, label = null) {
  state.dialogKind = kind;
  state.dialogLabel = label;
  elements["dialog-title"].textContent = `${label ? "Edit" : "New"} ${kind}`;
  elements["label-name"].value = label?.name || "";
  elements["dialog-delete"].hidden = !label;
  elements["dialog-delete"].textContent = "Remove";
  elements["label-dialog"].showModal();
  elements["label-name"].focus();
}

async function saveLabel(event) {
  event.preventDefault();
  const name = elements["label-name"].value.trim();
  if (!name) return;
  try {
    if (state.dialogLabel) await callTool("buddy_rename_label", { id: state.dialogLabel.id, name });
    else await callTool("buddy_create_label", { kind: state.dialogKind, name });
    elements["label-dialog"].close();
    await updateStatus();
    await search();
  } catch (error) { showError(error); }
}

async function deleteLabel() {
  if (!state.dialogLabel) return;
  if (elements["dialog-delete"].textContent !== "Confirm removal") {
    elements["dialog-delete"].textContent = "Confirm removal";
    return;
  }
  try {
    await callTool("buddy_delete_label", { id: state.dialogLabel.id });
    if (state.filter === `${state.dialogKind}:${state.dialogLabel.id}`) state.filter = "all";
    elements["label-dialog"].close();
    await updateStatus();
    await search();
  } catch (error) { showError(error); }
}

function savePreferences() {
  try { localStorage.setItem("codex-buddy:preferences", JSON.stringify({ mode: state.mode, grouping: state.grouping, sort: state.sort, direction: state.direction, collapsedGroups: [...state.collapsedGroups], sidebarCollapsed: state.sidebarCollapsed })); } catch {}
}

function restorePreferences() {
  try {
    const saved = JSON.parse(localStorage.getItem("codex-buddy:preferences") || "{}");
    if (["smart", "keyword"].includes(saved.mode)) state.mode = saved.mode;
    if (["none", "folder", "project", "day"].includes(saved.grouping)) state.grouping = saved.grouping;
    if (["automatic", "createdAt", "updatedAt"].includes(saved.sort)) state.sort = saved.sort;
    if (["ascending", "descending"].includes(saved.direction)) state.direction = saved.direction;
    if (Array.isArray(saved.collapsedGroups)) state.collapsedGroups = new Set(saved.collapsedGroups.filter((key) => typeof key === "string"));
    if (typeof saved.sidebarCollapsed === "boolean") state.sidebarCollapsed = saved.sidebarCollapsed;
  } catch {}
  updateControls();
}

function createChoiceMenus() {
  for (const [id, choice] of Object.entries(choices)) {
    const root = elements[id];
    const trigger = button("", "choice-trigger", () => toggleChoiceMenu(root));
    trigger.id = `${id}-trigger`;
    trigger.setAttribute("aria-haspopup", "menu");
    trigger.setAttribute("aria-expanded", "false");
    trigger.setAttribute("aria-controls", `${id}-menu`);
    trigger.append(element("span", "control-label", choice.label), element("span", "choice-value"), icon("chevron"));
    const menu = element("div", "choice-menu");
    menu.id = `${id}-menu`;
    menu.hidden = true;
    menu.setAttribute("role", "menu");
    menu.setAttribute("aria-label", choice.label);
    for (const [value, label] of choice.options) {
      const option = button("", "choice-option", () => {
        state[choice.key] = value;
        updateControls();
        closeChoiceMenu(root, true);
        savePreferences();
        search();
      });
      option.dataset.value = value;
      option.tabIndex = -1;
      option.setAttribute("role", "menuitemradio");
      option.append(icon("check"), element("span", "", label));
      menu.append(option);
    }
    root.append(trigger, menu);
    root.addEventListener("keydown", (event) => handleChoiceKey(event, root));
  }
  document.addEventListener("click", (event) => {
    for (const id of Object.keys(choices)) if (!elements[id].contains(event.target)) closeChoiceMenu(elements[id]);
  });
  document.addEventListener("focusin", (event) => {
    for (const id of Object.keys(choices)) if (!elements[id].contains(event.target)) closeChoiceMenu(elements[id]);
  });
  window.addEventListener("resize", () => {
    for (const id of Object.keys(choices)) closeChoiceMenu(elements[id], elements[id].contains(document.activeElement));
  });
}

function toggleChoiceMenu(root, focusLast = false) {
  const menu = root.querySelector(".choice-menu");
  if (!menu.hidden) { closeChoiceMenu(root, true); return; }
  for (const id of Object.keys(choices)) closeChoiceMenu(elements[id]);
  menu.hidden = false;
  root.querySelector(".choice-trigger").setAttribute("aria-expanded", "true");
  const options = [...menu.children];
  const selected = menu.querySelector('[aria-checked="true"]');
  (focusLast ? options.at(-1) : selected || options[0]).focus();
}

function closeChoiceMenu(root, restoreFocus = false) {
  const menu = root.querySelector(".choice-menu");
  if (menu.hidden) return;
  menu.hidden = true;
  root.querySelector(".choice-trigger").setAttribute("aria-expanded", "false");
  if (restoreFocus) root.querySelector(".choice-trigger").focus();
}

function handleChoiceKey(event, root) {
  const menu = root.querySelector(".choice-menu");
  if (menu.hidden) {
    if (["ArrowDown", "ArrowUp"].includes(event.key)) {
      event.preventDefault();
      toggleChoiceMenu(root, event.key === "ArrowUp");
    }
    return;
  }
  if (event.key === "Escape" || event.key === "Tab") {
    if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); }
    closeChoiceMenu(root, true);
    return;
  }
  const options = [...menu.children];
  const current = options.indexOf(document.activeElement);
  let next;
  if (event.key === "ArrowDown") next = (current + 1) % options.length;
  else if (event.key === "ArrowUp") next = (current - 1 + options.length) % options.length;
  else if (event.key === "Home") next = 0;
  else if (event.key === "End") next = options.length - 1;
  else if (event.key.length === 1 && /\S/.test(event.key) && !event.metaKey && !event.ctrlKey) {
    const ordered = [...options.slice(current + 1), ...options.slice(0, current + 1)];
    const match = ordered.find((option) => option.textContent.toLowerCase().startsWith(event.key.toLowerCase()));
    if (match) next = options.indexOf(match);
  }
  if (next !== undefined) { event.preventDefault(); options[next].focus(); }
}

function updateControls() {
  for (const [id, choice] of Object.entries(choices)) {
    const selected = choice.options.find(([value]) => value === state[choice.key]);
    elements[id].querySelector(".choice-value").textContent = selected[1];
    elements[id].querySelector(".choice-trigger").setAttribute("aria-label", `${choice.label}: ${selected[1]}`);
    elements[id].querySelectorAll(".choice-option").forEach((option) => option.setAttribute("aria-checked", String(option.dataset.value === selected[0])));
  }
  document.querySelectorAll("[data-mode]").forEach((node) => {
    const active = node.dataset.mode === state.mode;
    node.classList.toggle("active", active);
    node.setAttribute("aria-pressed", String(active));
  });
  elements.direction.replaceChildren(icon(state.direction === "ascending" ? "up" : "down"));
  elements.direction.disabled = state.sort === "automatic";
  const directionLabel = state.sort === "automatic" ? "Recommended order" : `${state.direction === "ascending" ? "Oldest" : "Newest"} first. Reverse order`;
  elements.direction.title = directionLabel;
  elements.direction.setAttribute("aria-label", directionLabel);
}

function bindEvents() {
  window.matchMedia("(max-width: 639px)").addEventListener("change", () => toggleSidebar(false));
  const toggle = () => {
    if (window.matchMedia("(max-width: 639px)").matches) toggleSidebar(!elements.app.classList.contains("filters-visible"));
    else { state.sidebarCollapsed = !state.sidebarCollapsed; updateSidebar(); savePreferences(); }
  };
  elements["sidebar-toggle"].addEventListener("click", toggle);
  elements["preview-sidebar-toggle"].addEventListener("click", toggle);
  elements["brand-toggle"].addEventListener("click", () => {
    toggle();
    if (!window.matchMedia("(max-width: 639px)").matches) elements["sidebar-toggle"].focus();
  });
  elements["sidebar-backdrop"].addEventListener("click", () => toggleSidebar(false));
  elements["preview-back"].addEventListener("click", () => hidePreview());
  elements.search.addEventListener("input", () => { clearBulkSelection(); clearTimeout(searchTimer); searchTimer = setTimeout(search, 140); });
  elements.direction.addEventListener("click", () => { state.direction = state.direction === "ascending" ? "descending" : "ascending"; updateControls(); savePreferences(); search(); });
  document.querySelectorAll("[data-mode]").forEach((node) => node.addEventListener("click", () => { state.mode = node.dataset.mode; updateControls(); savePreferences(); search(); }));
  document.querySelectorAll("[data-create]").forEach((node) => node.addEventListener("click", () => showLabelDialog(node.dataset.create)));
  elements.refresh.addEventListener("click", async () => { workLinks?.refresh(); try { await callTool("buddy_refresh"); await updateStatus(); } catch (error) { showError(error); } });
  elements["label-form"].addEventListener("submit", saveLabel);
  elements["dialog-cancel"].addEventListener("click", () => elements["label-dialog"].close());
  elements["dialog-delete"].addEventListener("click", deleteLabel);
  elements["selection-toggle"].addEventListener("click", () => setSelectionMode(!state.selectionMode));
  elements["select-all"].addEventListener("change", () => selectThreads(resultThreads(), elements["select-all"].checked));
  elements["selection-clear"].addEventListener("click", clearBulkSelection);
  elements["bulk-actions"].addEventListener("click", showBulkActions);
  elements["bulk-archive"].addEventListener("click", () => chooseBulkAction("archive"));
  elements["bulk-restore"].addEventListener("click", () => chooseBulkAction("restore"));
  elements["bulk-delete"].addEventListener("click", () => chooseBulkAction("delete"));
  elements["bulk-label-add"].addEventListener("click", () => chooseBulkAction("addLabel"));
  elements["bulk-label-remove"].addEventListener("click", () => chooseBulkAction("removeLabel"));
  elements["bulk-actions-cancel"].addEventListener("click", () => elements["bulk-actions-dialog"].close());
  elements["chat-archive"].addEventListener("click", () => chooseChatAction(state.chatAction?.threads[0].archived ? "restore" : "archive"));
  elements["chat-delete"].addEventListener("click", () => chooseChatAction("delete"));
  elements["chat-actions-cancel"].addEventListener("click", () => elements["chat-actions-dialog"].close());
  elements["chat-confirm-cancel"].addEventListener("click", cancelChatAction);
  elements["chat-confirm-dialog"].addEventListener("cancel", (event) => { if (state.actionPending) { event.preventDefault(); cancelChatAction(); } });
  elements["chat-confirm-dialog"].addEventListener("close", () => { if (!state.actionPending) state.chatAction = null; });
  elements["chat-confirm-action"].addEventListener("click", changeChat);
  elements["chat-error-close"].addEventListener("click", () => elements["chat-error-dialog"].close());
  document.addEventListener("keydown", handleKey);
}

function handleKey(event) {
  if (workLinks?.dialog.open) return;
  if (elements["label-dialog"].open || elements["chat-actions-dialog"].open || elements["bulk-actions-dialog"].open || elements["chat-confirm-dialog"].open || elements["chat-error-dialog"].open) return;
  if (event.key === "Escape") {
    if (elements.app.classList.contains("filters-visible")) { toggleSidebar(false); return; }
    if (elements.app.classList.contains("preview-visible")) { hidePreview(); return; }
    if (state.selectionMode) { setSelectionMode(false); elements["selection-toggle"].focus(); return; }
  }
  if ((event.metaKey || event.ctrlKey) && ["k", "f"].includes(event.key.toLowerCase())) { event.preventDefault(); hidePreview(false); toggleSidebar(false); elements.search.focus(); return; }
  const fromResults = elements.results.contains(event.target);
  const focusedID = event.target.closest(".thread")?.dataset.threadId || event.target.closest(".thread-checkbox")?.dataset.selectionId || state.selected;
  if ((event.metaKey || event.ctrlKey) && event.key === "Enter" && focusedID) { event.preventDefault(); openThread(focusedID); return; }
  if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "a" && (fromResults || elements["selection-toolbar"].contains(event.target))) {
    event.preventDefault();
    if (!state.selectionMode) setSelectionMode(true);
    selectThreads(resultThreads(), true);
    elements["select-all"].focus();
    return;
  }
  if (event.target.closest(".section-toggle, .thread-actions-button, .thread-checkbox, .group-checkbox, .work-links")) return;
  if (event.target !== elements.search && !fromResults) return;
  if (event.key === "Escape") { elements.search.value = ""; search(); }
  if (event.key === "Enter") {
    event.preventDefault();
    if (fromResults) {
      const thread = resultThreads().find((item) => item.id === focusedID);
      if (thread) handleThreadClick(thread, event);
    } else submitSearch();
    return;
  }
  if (!["ArrowUp", "ArrowDown"].includes(event.key)) return;
  const threads = state.sections.filter((section) => !section.title || !state.collapsedGroups.has(groupKey(section))).flatMap((section) => section.results);
  if (!threads.length) return;
  event.preventDefault();
  const current = threads.findIndex((thread) => thread.id === focusedID);
  const next = Math.min(Math.max(current + (event.key === "ArrowDown" ? 1 : -1), 0), threads.length - 1);
  selectThread(threads[next].id);
  if (fromResults) focusSelectedThread();
  elements.results.querySelector(`[data-thread-id="${CSS.escape(threads[next].id)}"]`)?.scrollIntoView({ block: "nearest" });
}

function focusSelectedThread() {
  const row = elements.results.querySelector('.thread[aria-current="true"]');
  let target = row?.closest(".section-threads")?.hidden ? row.closest(".result-section").querySelector(".section-toggle") : row;
  if (!target && state.selected) {
    const index = state.sections.findIndex((section) => section.title && section.results.some((thread) => thread.id === state.selected));
    if (index >= 0) target = elements.results.querySelector(`[aria-controls="result-section-rows-${index}"]`);
  }
  target?.focus({ preventScroll: true });
}

function hidePreview(restoreFocus = true) {
  elements.app.classList.remove("preview-visible");
  if (restoreFocus) focusSelectedThread();
}

function toggleSidebar(visible) {
  const wasVisible = elements.app.classList.contains("filters-visible");
  elements.app.classList.toggle("filters-visible", visible);
  const narrow = window.matchMedia("(max-width: 639px)").matches;
  updateSidebar();
  if (narrow) {
    if (visible) elements.filters.querySelector(".selected")?.focus();
    else if (wasVisible) elements["sidebar-toggle"].focus();
  }
}

function updateSidebar() {
  const narrow = window.matchMedia("(max-width: 639px)").matches;
  const visible = narrow ? elements.app.classList.contains("filters-visible") : !state.sidebarCollapsed;
  elements.app.classList.toggle("sidebar-collapsed", state.sidebarCollapsed);
  elements.library.inert = narrow && visible;
  const label = visible ? "Hide library filters" : "Show library filters";
  for (const id of ["sidebar-toggle", "preview-sidebar-toggle"]) {
    elements[id].setAttribute("aria-expanded", String(visible));
    elements[id].setAttribute("aria-label", label);
    elements[id].title = label;
  }
}

async function start() {
  document.querySelectorAll("[data-icon]").forEach((node) => node.replaceChildren(icon(node.dataset.icon)));
  createChoiceMenus();
  renderFilters();
  renderDetails();
  restorePreferences();
  updateSidebar();
  bindEvents();
  try {
    const initialization = await request("ui/initialize", {
      protocolVersion: "2026-01-26", appInfo: { name: "Codex Buddy", version: "0.1.21" },
      appCapabilities: { availableDisplayModes: ["fullscreen"] }
    });
    applyHostContext(initialization.hostContext || {});
    notify("ui/notifications/initialized");
    elements.search.focus();
    setInterval(() => { if (!document.hidden) updateStatus().catch(showError); }, 3000);
    setInterval(() => { if (!document.hidden) callTool("buddy_refresh").catch(showError); }, 60000);
    updateStatus().catch(showError);
    search();
  } catch (error) {
    elements.status.textContent = "Couldn’t connect to Codex Buddy.";
    showError(error);
  }
}

start();
