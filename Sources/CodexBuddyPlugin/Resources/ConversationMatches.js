class ConversationMatches {
  constructor(query, targets, passages, error) {
    this.groups = [];
    this.current = 0;
    for (const target of targets) this.highlight(target, query, passages);
    this.toolbar = this.makeToolbar(query, error);
    this.activate(0, false);
  }

  highlight(target, query, passages) {
    const index = ConversationMatches.textIndex(target.node);
    const words = ConversationMatches.words(index.text);
    const literal = ConversationMatches.mergeRanges(ConversationMatches.queryParts(query).flatMap((part) =>
      ConversationMatches.findRanges(words, part.words, part.prefix)
    ));
    const related = [];
    let relatedMessage = false;
    for (const passage of passages || []) {
      if ((passage.kind === "title") !== target.title || !target.source.includes(passage.text)) continue;
      const rendered = MarkdownContent.render(passage.text);
      const passageWords = ConversationMatches.words(ConversationMatches.textIndex(rendered).text);
      const ranges = ConversationMatches.findRanges(words, passageWords, false, true);
      if (ranges.length) related.push(...ranges);
      else relatedMessage = true;
    }
    const ranges = literal.map((range) => ({ ...range, kind: target.title ? "Title match" : "Text match" }));
    for (const range of ConversationMatches.mergeRanges(related)) {
      if (!literal.some((item) => item.start < range.end && item.end > range.start)) {
        ranges.push({ ...range, kind: target.title ? "Related title" : "Related passage", semantic: true });
      }
    }
    ranges.sort((a, b) => a.start - b.start);
    const groups = ranges.map((range) => ({ ...range, nodes: [] }));
    for (const entry of index.nodes) {
      const overlaps = groups.filter((range) => range.start < entry.end && range.end > entry.start);
      if (!overlaps.length) continue;
      const fragment = document.createDocumentFragment();
      let cursor = 0;
      for (const group of overlaps) {
        const start = Math.max(0, group.start - entry.start);
        const end = Math.min(entry.node.length, group.end - entry.start);
        fragment.append(document.createTextNode(entry.node.data.slice(cursor, start)));
        const mark = document.createElement("mark");
        mark.className = `search-match${group.semantic ? " semantic-match" : ""}`;
        mark.textContent = entry.node.data.slice(start, end);
        fragment.append(mark);
        group.nodes.push(mark);
        cursor = end;
      }
      fragment.append(document.createTextNode(entry.node.data.slice(cursor)));
      entry.node.replaceWith(fragment);
    }
    this.groups.push(...groups.filter((group) => group.nodes.length));
    // Chunks can split Markdown syntax. Keep their source message discoverable without inventing a text range.
    if (relatedMessage && !groups.length) {
      target.node.classList.add("related-message");
      this.groups.push({ nodes: [target.node], kind: "Related message", semantic: true });
    }
  }

  makeToolbar(query, error) {
    const toolbar = document.createElement("div");
    toolbar.className = "match-toolbar";
    toolbar.setAttribute("role", "region");
    toolbar.setAttribute("aria-label", "Search matches in this chat");
    const info = document.createElement("div");
    info.className = "match-info";
    const title = document.createElement("div");
    title.className = "match-query";
    title.textContent = `Matches for “${query.trim()}”`;
    title.title = title.textContent;
    this.counter = document.createElement("div");
    this.counter.className = "match-counter";
    this.counter.setAttribute("role", "status");
    this.counter.setAttribute("aria-live", "polite");
    info.append(title, this.counter);
    toolbar.append(info);
    if (this.groups.length) {
      const controls = document.createElement("div");
      controls.className = "match-controls";
      for (const [label, direction, symbol] of [["Previous match", -1, "up"], ["Next match", 1, "down"]]) {
        const control = document.createElement("button");
        control.type = "button";
        control.className = "icon-button";
        control.setAttribute("aria-label", label);
        control.title = label;
        control.disabled = this.groups.length < 2;
        control.append(icon(symbol));
        control.addEventListener("click", () => this.activate(this.current + direction));
        controls.append(control);
      }
      toolbar.append(controls);
    }
    if (error) {
      const note = document.createElement("p");
      note.className = "match-note";
      note.textContent = error;
      toolbar.append(note);
    }
    return toolbar;
  }

  activate(index, scroll = true) {
    if (!this.groups.length) {
      this.counter.textContent = "No matching text in this preview. The result may match chat metadata.";
      return;
    }
    this.current = (index + this.groups.length) % this.groups.length;
    this.groups.forEach((group, position) => group.nodes.forEach((node) => node.classList.toggle("current-match", position === this.current)));
    const group = this.groups[this.current];
    this.counter.textContent = `${this.current + 1} of ${this.groups.length} · ${group.kind}`;
    this.counter.classList.toggle("semantic-counter", !!group.semantic);
    if (scroll) {
      const panel = this.toolbar.closest(".detail");
      if (!panel || !panel.clientHeight) return;
      const target = group.nodes[0];
      const bounds = target.getBoundingClientRect();
      const panelBounds = panel.getBoundingClientRect();
      const beforeToolbar = target.compareDocumentPosition(this.toolbar) & Node.DOCUMENT_POSITION_FOLLOWING;
      const visibleTop = beforeToolbar ? panelBounds.top + 24 : this.toolbar.getBoundingClientRect().bottom + 12;
      if (bounds.top >= visibleTop && bounds.bottom <= panelBounds.bottom - 24) return;
      const offset = bounds.top - panelBounds.top;
      panel.scrollTo({ top: panel.scrollTop + offset - this.toolbar.offsetHeight - 24, behavior: "instant" });
    }
  }

  static textIndex(root) {
    const nodes = [];
    let text = "";
    const blocks = new Set(["P", "DIV", "H1", "H2", "H3", "H4", "H5", "H6", "LI", "PRE", "BLOCKQUOTE", "TR", "TH", "TD", "BR", "HR"]);
    function visit(node) {
      if (node.nodeType === Node.TEXT_NODE) {
        nodes.push({ node, start: text.length, end: text.length + node.length });
        text += node.data;
        return;
      }
      const block = blocks.has(node.nodeName);
      if (block) text += "\n";
      for (const child of node.childNodes) visit(child);
      if (block) text += "\n";
    }
    visit(root);
    return { text, nodes };
  }

  static words(text) {
    return [...text.matchAll(/[\p{L}\p{N}\p{M}]+/gu)].map((match) => ({
      value: match[0].normalize("NFD").replace(/(\p{Script=Latin})\p{M}+/gu, "$1").normalize("NFC").toLowerCase(),
      start: match.index, end: match.index + match[0].length
    }));
  }

  static queryParts(query) {
    return [...query.matchAll(/"([^"]*)"?|([^\s"]+)/g)].map((match) => ({
      words: this.words(match[1] ?? match[2]), prefix: match[1] === undefined
    })).filter((part) => part.words.length);
  }

  static findRanges(words, needle, prefix = false, clipped = false) {
    if (!needle.length) return [];
    const ranges = [];
    for (let start = 0; start <= words.length - needle.length; start++) {
      const matches = needle.every((word, offset) => {
        const candidate = words[start + offset].value;
        if ((prefix || clipped) && offset === needle.length - 1 && candidate.startsWith(word.value)) return true;
        if (clipped && offset === 0 && candidate.endsWith(word.value)) return true;
        return candidate === word.value;
      });
      if (matches) ranges.push({ start: words[start].start, end: words[start + needle.length - 1].end });
    }
    return ranges;
  }

  static mergeRanges(ranges) {
    const merged = [];
    for (const range of ranges.sort((a, b) => a.start - b.start)) {
      const previous = merged.at(-1);
      if (previous && range.start < previous.end) previous.end = Math.max(previous.end, range.end);
      else merged.push({ ...range });
    }
    return merged;
  }
}
