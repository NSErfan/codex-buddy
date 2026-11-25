class MarkdownContent {
  static render(source) {
    const root = document.createElement("div");
    root.className = "message-text";
    this.append(root, marked.lexer(source, { gfm: true }));
    return root;
  }

  // Build only known DOM elements. Conversation HTML never enters an HTML parser.
  static append(parent, tokens) {
    for (const token of tokens || []) {
      let node;
      switch (token.type) {
        case "space": case "def": continue;
        case "heading": node = document.createElement(`h${Math.min(6, token.depth + 1)}`); break;
        case "paragraph": node = document.createElement("p"); break;
        case "blockquote": node = document.createElement("blockquote"); break;
        case "strong": case "em": case "del": node = document.createElement(token.type); break;
        case "br": case "hr": parent.append(document.createElement(token.type)); continue;
        case "code": {
          const pre = document.createElement("pre");
          const code = document.createElement("code");
          code.textContent = token.text;
          pre.append(code);
          parent.append(pre);
          continue;
        }
        case "codespan":
          node = document.createElement("code");
          node.textContent = this.decodeEntities(token.text);
          parent.append(node);
          continue;
        case "list": this.appendList(parent, token); continue;
        case "table": this.appendTable(parent, token); continue;
        case "link": case "image": {
          node = document.createElement("span");
          const href = this.safeURL(token.href);
          if (href) {
            node = document.createElement("a");
            node.href = href;
            node.target = "_blank";
            node.rel = "noopener noreferrer";
          }
          if (token.title) node.title = this.decodeEntities(token.title);
          if (token.type === "image") {
            node.className = "markdown-image-link";
            node.textContent = `Image: ${this.decodeEntities(token.text || "View attachment")}`;
            parent.append(node);
            continue;
          }
          break;
        }
        case "html": parent.append(document.createTextNode(token.text)); continue;
        default:
          if (token.tokens) this.append(parent, token.tokens);
          else parent.append(document.createTextNode(this.decodeEntities(token.text || token.raw || "")));
          continue;
      }
      this.append(node, token.tokens);
      parent.append(node);
    }
  }

  static appendList(parent, token) {
    const list = document.createElement(token.ordered ? "ol" : "ul");
    if (token.ordered) list.start = token.start;
    for (const item of token.items) {
      const row = document.createElement("li");
      if (item.task) {
        row.className = "task-item";
        const checkbox = document.createElement("input");
        checkbox.type = "checkbox";
        checkbox.checked = item.checked;
        checkbox.disabled = true;
        checkbox.setAttribute("aria-label", item.checked ? "Completed" : "Incomplete");
        row.append(checkbox, document.createTextNode(" "));
      }
      this.append(row, item.tokens);
      list.append(row);
    }
    parent.append(list);
  }

  static appendTable(parent, token) {
    const wrapper = document.createElement("div");
    wrapper.className = "markdown-table";
    const table = document.createElement("table");
    const head = document.createElement("thead");
    const body = document.createElement("tbody");
    for (const [index, cells] of [token.header, ...token.rows].entries()) {
      const row = document.createElement("tr");
      for (const [column, cell] of cells.entries()) {
        const node = document.createElement(index === 0 ? "th" : "td");
        if (index === 0) node.scope = "col";
        if (["left", "center", "right"].includes(token.align[column])) node.style.textAlign = token.align[column];
        this.append(node, cell.tokens);
        row.append(node);
      }
      (index === 0 ? head : body).append(row);
    }
    table.append(head, body);
    wrapper.append(table);
    parent.append(wrapper);
  }

  static safeURL(value) {
    try {
      const url = new URL(this.decodeEntities(value));
      return ["https:", "http:", "mailto:"].includes(url.protocol) ? url.href : null;
    } catch { return null; }
  }

  static decodeEntities(text) {
    return text.replace(/&(?:#[0-9]+|#x[0-9a-f]+|[a-z][a-z0-9]+);/gi, (entity) => {
      const decoder = document.createElement("textarea");
      // Only a single entity matching the grammar above reaches this decoder.
      decoder.innerHTML = entity;
      return decoder.value;
    });
  }
}
