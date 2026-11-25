class WorkLinks {
  constructor({ callTool, icon, dialog, results, threads, selected }) {
    this.callTool = callTool;
    this.icon = icon;
    this.dialog = dialog;
    this.results = results;
    this.threads = threads;
    this.selected = selected;
    this.slots = new Map();
    this.versions = new Map();
    this.snapshots = new Map();
    this.requested = new Set();
    this.lastAttempt = new Map();
    this.forceIDs = new Set();
    this.timer = null;
    this.pending = false;
    this.refreshRequested = false;
    this.recheckRequested = false;
    this.pollCursor = 0;
    this.saving = false;
    this.editing = null;
    results.addEventListener("scroll", () => this.schedule(150));
    dialog.addEventListener("cancel", (event) => { if (this.saving) event.preventDefault(); });
    document.addEventListener?.("visibilitychange", () => { if (!document.hidden) this.schedule(); });
    setInterval(() => { if (!document.hidden) this.refreshVisible(true); }, 60000);
  }

  node(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined) node.textContent = text;
    return node;
  }

  resetRows() {
    this.requested.clear();
    for (const [id, slots] of this.slots) {
      const kept = slots.filter((slot) => slot.detail);
      if (kept.length) this.slots.set(id, kept); else this.slots.delete(id);
    }
  }

  resetDetail() {
    for (const [id, slots] of this.slots) {
      const kept = slots.filter((slot) => !slot.detail);
      if (kept.length) this.slots.set(id, kept); else this.slots.delete(id);
    }
  }

  slot(thread, detail = false) {
    const node = this.node("div", `work-links ${detail ? "work-links-detail" : "work-links-row"}`);
    const slot = { node, detail };
    this.slots.set(thread.id, [...(this.slots.get(thread.id) || []), slot]);
    this.render(thread, slot);
    return node;
  }

  version(id) { return this.versions.get(id) || 0; }

  update(id, work, expectedVersion = this.version(id)) {
    if (this.version(id) !== expectedVersion || !work) return;
    this.snapshots.set(id, work);
    const thread = this.threads().find((item) => item.id === id);
    if (!thread) return;
    thread.work = work;
    for (const slot of this.slots.get(id) || []) this.render(thread, slot);
  }

  reconcileSearch(threads, versions) {
    for (const thread of threads) {
      if (this.version(thread.id) !== (versions.get(thread.id) || 0)) {
        if (this.snapshots.has(thread.id)) thread.work = this.snapshots.get(thread.id);
        else delete thread.work;
      } else if (thread.work) this.snapshots.set(thread.id, thread.work);
    }
  }

  editButton(thread, detail = false) {
    const button = this.node("button", `icon-button work-edit${detail ? " work-edit-detail" : ""}`);
    button.type = "button";
    button.title = "Edit linked work";
    button.setAttribute("aria-label", `Edit linked work for ${thread.title || "Untitled chat"}`);
    button.setAttribute("aria-haspopup", "dialog");
    button.append(this.icon("edit"));
    button.addEventListener("click", (event) => { event.stopPropagation(); this.showDialog(thread); });
    return button;
  }

  render(thread, slot) {
    const work = thread.work || {};
    const content = [];
    const groups = [
      { kind: "jira", provider: "Jira", label: "Jira", items: work.jira || [], mode: work.jiraMode },
      { kind: "pullRequest", provider: "GitHub", label: "Pull request", items: work.pullRequests || [], mode: work.pullRequestMode }
    ].filter((group) => group.mode !== "none" && (slot.detail || group.items.length));
    if (groups.some((group) => group.items.length)) {
      for (const group of groups) {
        const section = this.node("div", `work-group work-group-${group.kind}`);
        section.setAttribute("role", "group");
        section.setAttribute("aria-label", group.label);
        const heading = this.node("div", "work-group-heading");
        const symbol = this.node("span", `work-symbol work-symbol-${group.kind}`);
        symbol.setAttribute("aria-hidden", "true");
        symbol.append(this.icon(group.provider.toLowerCase()));
        heading.append(symbol, this.node("span", "work-group-label", group.provider));
        const items = this.node("div", "work-group-items");
        for (const item of group.items) items.append(this.link(group.kind, item, work));
        if (!group.items.length) items.append(this.node("span", "work-hint", work.loading ? `Finding ${group.label}…` : `${group.label} not linked`));
        section.append(heading, items);
        content.push(section);
      }
    }
    if (work.loading && !content.length) content.push(this.node("span", "work-hint", "Finding linked work…"));
    if (work.error) {
      const error = this.node("span", "work-hint work-error", content.length ? "Refresh unavailable" : "Linked work unavailable");
      error.title = work.error;
      content.push(error);
    }
    if (!slot.detail) content.push(this.editButton(thread));
    slot.node.replaceChildren(...content);
    slot.node.classList.toggle("work-links-empty", !content.length || (content.length === 1 && !slot.detail && !work.loading && !work.error));
  }

  link(kind, item, work) {
    const line = this.node("div", `work-line work-line-${kind}`);
    const main = this.node("div", "work-main");
    const meta = this.node("div", "work-meta");
    let url;
    try { const parsed = new URL(item.url); if (["http:", "https:"].includes(parsed.protocol)) url = parsed.href; } catch (_) {}
    const link = this.node(url ? "a" : "span", "work-link");
    if (url) { link.href = url; link.target = "_blank"; link.rel = "noopener noreferrer"; }
    const fullKey = item.key || (kind === "jira" ? "Jira" : "Pull request");
    const shortKey = kind === "pullRequest" ? (fullKey.match(/#\d+$/)?.[0] || fullKey) : fullKey;
    if (item.title) link.append(this.node("span", "work-title", item.title));
    link.append(this.node("span", "work-key", shortKey));
    const updated = item.updatedAt || work.updatedAt;
    const stale = updated && Date.now() / 1000 - updated > 300;
    const availability = item.error ? (item.title || item.status || item.updatedAt ? "Refresh unavailable" : "Unavailable") : "";
    const sources = { manual: "Manual", chatAttachment: "Chat attachment", pullRequest: "Pull request", title: "Chat title", message: "Chat message" };
    const provenance = [item.source ? `Source: ${sources[item.source] || item.source}` : "", updated ? `Updated: ${new Date(updated * 1000).toLocaleString()}` : "", item.error || ""].filter(Boolean).join(" · ");
    const description = [kind === "jira" ? "Jira" : "Pull request", fullKey, item.title, item.status || item.statusCategory, item.assignee ? `Assigned to ${item.assignee}` : "", availability, stale ? "Stale" : ""].filter(Boolean).join(", ");
    link.setAttribute("aria-label", description);
    if (provenance) line.title = provenance;
    link.title = [description, kind === "pullRequest" ? item.url : "", provenance].filter(Boolean).join(" · ");
    main.append(link);
    if (item.status || item.statusCategory) {
      const status = this.node("span", `work-status work-status-${["new", "indeterminate", "done", "open", "draft", "merged", "closed"].includes(item.statusCategory) ? item.statusCategory : "unknown"}`, item.status || item.statusCategory);
      meta.append(status);
    }
    if (item.assignee) {
      const assignee = this.node("span", "work-assignee");
      const person = this.node("span", "work-assignee-icon");
      person.setAttribute("aria-hidden", "true");
      person.append(this.icon("person"));
      assignee.append(person, this.node("span", "", item.assignee));
      meta.append(assignee);
    }
    if (availability) meta.append(this.node("span", "work-item-error", availability));
    if (stale) meta.append(this.node("span", "work-stale", "Stale"));
    line.append(main);
    if (meta.childElementCount) line.append(meta);
    return line;
  }

  schedule(delay = 0) {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      const recheck = this.recheckRequested;
      this.recheckRequested = false;
      this.refreshVisible(recheck);
    }, delay);
  }

  visibleIDs() {
    const bounds = this.results.getBoundingClientRect();
    const ids = [];
    for (const [id, slots] of this.slots) {
      const visible = slots.some(({ node, detail }) => {
        const host = detail ? node.closest(".detail") : node.closest(".thread-container");
        if (!host || (detail && id !== this.selected())) return false;
        const rect = host.getBoundingClientRect();
        if (!rect.width || !rect.height) return false;
        if (detail) return true;
        return rect.bottom >= bounds.top && rect.top <= bounds.bottom;
      });
      if (visible) ids.push(id);
    }
    return ids;
  }

  refresh() {
    for (const id of this.visibleIDs()) this.forceIDs.add(id);
    this.schedule();
  }

  async refreshVisible(recheck = false) {
    if (this.pending) { this.refreshRequested = true; this.recheckRequested ||= recheck; return; }
    if (document.hidden) return;
    const now = Date.now();
    const visible = this.visibleIDs();
    const forcing = visible.some((id) => this.forceIDs.has(id));
    let ids = visible.filter((id) => {
      if (forcing) return this.forceIDs.has(id);
      const work = this.threads().find((thread) => thread.id === id)?.work;
      const hasError = work?.error || [...(work?.jira || []), ...(work?.pullRequests || [])].some((item) => item.error);
      const due = recheck && now - (this.lastAttempt.get(id) || 0) >= 60000 &&
        (hasError || !work?.updatedAt || now / 1000 - work.updatedAt >= 300);
      if (due) this.requested.delete(id);
      return !this.requested.has(id) || work?.loading || due;
    });
    if (!ids.length) return;
    const selected = this.selected();
    const selectedSlot = this.slots.get(selected)?.find((slot) => slot.detail);
    const detailRect = selectedSlot?.node.closest(".detail")?.getBoundingClientRect();
    const priority = detailRect?.width && detailRect?.height ? selected : null;
    ids.sort((a, b) => Number(b === priority) - Number(a === priority) || Number(this.requested.has(a)) - Number(this.requested.has(b)));
    if (ids.every((id) => this.requested.has(id)) && ids.length > 12) {
      const fixed = ids[0] === priority ? ids.shift() : null;
      const offset = this.pollCursor % ids.length;
      ids.push(...ids.splice(0, offset));
      this.pollCursor = (offset + 12) % ids.length;
      if (fixed) ids.unshift(fixed);
    }
    const remaining = ids.slice(12).some((id) => forcing || !this.requested.has(id));
    ids.length = Math.min(ids.length, 12);
    this.pending = true;
    const versions = new Map(ids.map((id) => [id, this.version(id)]));
    for (const id of ids) this.lastAttempt.set(id, now);
    let succeeded = false;
    try {
      const response = await this.callTool("buddy_work", { threadIDs: ids, ...(forcing ? { refresh: true } : {}) });
      succeeded = true;
      for (const id of ids) {
        this.requested.add(id);
        this.update(id, response.work?.[id], versions.get(id));
      }
    } catch (_) {
      // Keep the cached metadata visible until a later retry succeeds.
    } finally {
      if (forcing) for (const id of ids) this.forceIDs.delete(id);
      this.pending = false;
      const retry = ids.some((id) => this.threads().find((thread) => thread.id === id)?.work?.loading);
      if (this.refreshRequested || (succeeded && (remaining || retry))) this.schedule(remaining || this.refreshRequested ? 0 : 1500);
      this.refreshRequested = false;
    }
  }

  showDialog(thread) {
    if (this.saving) return;
    this.editing = { id: thread.id, title: thread.title || "Untitled chat" };
    const work = thread.work || {};
    const title = this.node("h2", "", "Linked work");
    title.id = "work-dialog-title";
    const subtitle = this.node("p", "dialog-chat-name", this.editing.title);
    const form = this.node("form", "work-form");
    const controls = {};
    for (const [kind, label, valueName] of [["jira", "Jira", "jiraValue"], ["pullRequest", "Pull request", "pullRequestValue"]]) {
      const section = this.node("fieldset", "work-fieldset");
      const legend = this.node("legend", "", label);
      const mode = this.node("select", "work-mode");
      mode.setAttribute("aria-label", `${label} link mode`);
      for (const [value, text] of [["automatic", "Automatic"], ["manual", "Manual"], ["none", "Hidden"]]) {
        const option = this.node("option", "", text); option.value = value; mode.append(option);
      }
      mode.value = work[`${kind}Mode`] || "automatic";
      const input = this.node("input", "work-input");
      input.placeholder = kind === "jira" ? "Jira URL or issue key" : "Pull request URL";
      input.setAttribute("aria-label", input.placeholder);
      input.value = work[valueName] || "";
      input.hidden = mode.value !== "manual";
      let suggestionList;
      mode.addEventListener("change", () => {
        input.hidden = mode.value !== "manual";
        if (suggestionList) suggestionList.hidden = mode.value === "none";
      });
      section.append(legend, mode, input);
      const suggestions = (work.suggestions || []).filter((item) => item.kind === kind);
      if (suggestions.length) {
        suggestionList = this.node("div", "work-suggestions");
        suggestionList.hidden = mode.value === "none";
        suggestionList.append(this.node("span", "", "Suggestions"));
        for (const suggestion of suggestions) {
          const choice = this.node("button", "work-suggestion", suggestion.key || suggestion.url);
          choice.type = "button";
          choice.title = suggestion.source ? `Source: ${suggestion.source}` : "Use this suggestion";
          choice.addEventListener("click", () => { mode.value = "manual"; input.hidden = false; input.value = suggestion.url || suggestion.key || ""; input.focus(); });
          suggestionList.append(choice);
        }
        section.append(suggestionList);
      }
      controls[kind] = { mode, input };
      form.append(section);
    }
    const error = this.node("p", "work-dialog-error");
    error.setAttribute("role", "alert"); error.hidden = true;
    const actions = this.node("div", "dialog-actions");
    const cancel = this.node("button", "", "Cancel"); cancel.type = "button";
    cancel.addEventListener("click", () => this.dialog.close());
    const save = this.node("button", "primary", "Save"); save.type = "submit";
    actions.append(cancel, save); form.append(error, actions);
    form.addEventListener("submit", async (event) => {
      event.preventDefault();
      if (save.disabled) return;
      const target = this.editing.id;
      const args = { threadID: target, jiraMode: controls.jira.mode.value, jiraValue: controls.jira.input.value.trim(), pullRequestMode: controls.pullRequest.mode.value, pullRequestValue: controls.pullRequest.input.value.trim() };
      if ((args.jiraMode === "manual" && !args.jiraValue) || (args.pullRequestMode === "manual" && !args.pullRequestValue)) {
        error.textContent = "Enter a value for each manual link."; error.hidden = false; return;
      }
      this.saving = true; save.disabled = true; cancel.disabled = true; error.hidden = true;
      this.versions.set(target, (this.versions.get(target) || 0) + 1);
      try {
        const response = await this.callTool("buddy_set_work", args);
        this.versions.set(target, (this.versions.get(target) || 0) + 1);
        this.update(target, response.work);
        this.dialog.close();
        this.schedule(0);
      } catch (failure) { error.textContent = failure.message || String(failure); error.hidden = false; }
      finally { this.saving = false; save.disabled = false; cancel.disabled = false; }
    });
    this.dialog.replaceChildren(title, subtitle, form);
    this.dialog.showModal();
  }
}
