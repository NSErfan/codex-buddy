"""Stdio MCP entry point for the native Windows Codex Buddy plugin."""

import asyncio
import base64
import json
import os
from pathlib import Path
import sys

from arrangement import DesktopState, arrange
from codex_history import Codex, codex_home, valid_thread_id
from library_db import LibraryDB
from semantic import Embedder, SemanticIndex, fingerprint, passages
from work_links import Work


ROOT = Path(__file__).resolve().parent
RESOURCES = ROOT / "Resources" if (ROOT / "Resources").is_dir() else ROOT.parent / "CodexBuddyPlugin" / "Resources"
VERSION = "0.1.21"
URI = f"ui://codex-buddy/library/{VERSION}"
VALID_URIS = {URI.rpartition("/")[0], *(f"{URI.rpartition('/')[0]}/0.1.{n}" for n in range(15, 22))}
MIME = "text/html;profile=mcp-app"
INVALID = "The request is missing required information."


def default_directory():
    return Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData" / "Local") / "Codex Buddy"


def text_arg(arguments, name, fallback=""):
    value = arguments.get(name)
    return value if isinstance(value, str) else fallback


def thread_id(value):
    if not valid_thread_id(value):
        raise ValueError("The chat identifier is invalid.")
    return value


class Library:
    def __init__(self):
        directory = Path(os.environ.get("CODEX_BUDDY_LIBRARY_DIR") or default_directory())
        directory.mkdir(parents=True, exist_ok=True)
        model_dir = (Path(os.environ["CODEX_BUDDY_MODEL_DIR"]) if os.environ.get("CODEX_BUDDY_MODEL_DIR")
                     else default_directory() / "Models" / "all-MiniLM-L6-v2")
        self.source = Codex()
        self.database = LibraryDB(directory / "library.sqlite")
        self.semantic = SemanticIndex(directory / "semantic.sqlite")
        self.embedder = Embedder(model_dir)
        self.work = Work(directory / "work.sqlite", self.source)
        self.desktop = DesktopState(None)
        self.refresh_task = None
        self.semantic_task = None
        self.pending_semantics = None
        self.refresh_again = False
        self.started = False
        self.progress = ""
        self.error = None
        self.semantic_error = None
        self.changing = set()
        self.deleted = set()

    def start(self):
        if not self.started:
            self.refresh()

    def refresh(self):
        self.started = True
        if not self.refresh_task:
            self.refresh_task = asyncio.create_task(self.index_history())

    async def index_history(self):
        try:
            while True:
                self.refresh_again = False
                self.progress = "Finding your chats…"
                self.error = None
                try:
                    self.desktop = await asyncio.to_thread(DesktopState, codex_home())
                except (OSError, ValueError, TypeError, AttributeError):
                    pass
                try:
                    threads = [row for row in await self.source.threads() if row["id"] not in self.deleted]
                    pending = self.database.synchronize(threads)
                    failures = 0
                    for position, thread in enumerate(pending, 1):
                        chat = thread["id"]
                        self.progress = f"Indexing conversations · {position} of {len(pending)}"
                        try:
                            if chat not in self.deleted:
                                messages = await self.source.messages(chat)
                                if chat not in self.deleted:
                                    self.database.index(thread, messages)
                        except Exception:
                            if chat not in self.deleted:
                                failures += 1
                    if failures:
                        self.error = f"{failures} chats couldn’t be indexed. Refresh to retry."
                    self.pending_semantics = threads
                    if not self.semantic_task:
                        self.semantic_task = asyncio.create_task(self.index_semantics())
                except Exception as error:
                    self.error = f"Couldn’t refresh chats. Your saved library is still available. {error}"
                if not self.refresh_again:
                    return
        finally:
            self.progress = ""
            self.refresh_task = None

    async def index_semantics(self):
        try:
            await asyncio.to_thread(self.embedder.prepare)
            self.semantic_error = None
            while self.pending_semantics is not None:
                threads, self.pending_semantics = self.pending_semantics, None
                for thread in threads:
                    chat = thread["id"]
                    if chat in self.deleted:
                        continue
                    try:
                        messages = self.database.messages(chat)
                        records = await asyncio.to_thread(lambda: list(passages(thread, messages)))
                        digest = fingerprint(records)
                        previous, vectors = self.semantic.prior(chat)
                        missing = list(dict.fromkeys(record[2] for record in records if record[2] not in vectors))
                        if previous == digest and not missing:
                            continue
                        for start in range(0, len(missing), 16):
                            texts = missing[start:start + 16]
                            batch = await asyncio.to_thread(self.embedder.embed, texts)
                            vectors.update((text, vector.tobytes()) for text, vector in zip(texts, batch, strict=True))
                            if chat in self.deleted:
                                break
                        if chat not in self.deleted:
                            self.semantic.replace(chat, digest, records, vectors)
                    except Exception as error:
                        self.semantic_error = f"Some chats couldn’t be indexed by meaning. {error}"
        except Exception as error:
            self.semantic_error = str(error)
        finally:
            self.semantic_task = None

    def status(self):
        self.start()
        result = {**self.database.summary(), "refreshing": self.refresh_task is not None,
                  "indexingSemantics": self.semantic_task is not None,
                  "semanticReady": self.embedder.session is not None, "progress": self.progress,
                  "tags": self.database.labels("tag"), "collections": self.database.labels("collection")}
        if self.error:
            result["error"] = self.error
        if self.semantic_error:
            result["semanticError"] = self.semantic_error
        return result

    async def search(self, arguments):
        self.start()
        query = text_arg(arguments, "query").strip()
        filter_name = text_arg(arguments, "filter", "all")
        results = self.database.search(query, filter_name)
        if self.use_semantic(arguments, query):
            try:
                keywords = {thread["id"] for thread in results}
                candidates = {thread["id"]: thread for thread in self.database.search("", filter_name)
                              if thread["id"] not in keywords}
                matches = await self.score(query, candidates)
                seen = set()
                for _, passage in matches:
                    chat = passage["thread_id"]
                    if chat in seen or chat in self.deleted:
                        continue
                    seen.add(chat)
                    results.append(dict(candidates[chat], excerpt=passage["text"],
                                        matchKind="topic" if passage["kind"] == "title" else "content"))
                    if len(seen) == 30:
                        break
            except Exception as error:
                self.semantic_error = f"Showing keyword matches. {error}"
        results = [thread for thread in results if thread["id"] not in self.deleted]
        return arrange(results, text_arg(arguments, "grouping"), text_arg(arguments, "sort"),
                       text_arg(arguments, "direction"), self.desktop,
                       self.work.cached_many(thread["id"] for thread in results))

    async def details(self, chat, arguments):
        messages = self.database.messages(chat)
        result = {"messages": messages, "tags": self.database.labels("tag", chat),
                  "collections": self.database.labels("collection", chat)}
        if thread := self.database.thread(chat):
            result["work"] = self.work.schedule(thread, messages)
        query = text_arg(arguments, "query").strip()
        if self.use_semantic(arguments, query):
            try:
                result["relatedPassages"] = [{"text": passage["text"], "kind": passage["kind"]}
                                             for _, passage in await self.score(query, [chat])]
            except Exception:
                result["matchError"] = "Related passages are unavailable. Text matches are still highlighted."
        return result

    def use_semantic(self, arguments, query):
        return self.embedder.session is not None and arguments.get("mode") == "smart" and query and '"' not in query

    async def score(self, query, allowed):
        rows = self.semantic.get(allowed)
        return await asyncio.to_thread(self.embedder.score, query, rows) if rows else []

    async def change(self, chat, method, archived=False):
        if chat in self.changing:
            raise ValueError("Another action is already changing this chat.")
        self.changing.add(chat)
        try:
            await self.source.change(chat, method)
            try:
                if method == "thread/delete":
                    self.deleted.add(chat)
                    self.database.remove(chat)
                    self.work.remove(chat)
                    self.semantic.remove(chat)
                else:
                    self.database.set_archived(chat, archived)
            except Exception as error:
                raise RuntimeError("Codex changed the chat, but Buddy couldn’t update its local cache. Refresh to retry.") from error
        finally:
            self.changing.discard(chat)
            if self.refresh_task:
                self.refresh_again = True
            else:
                self.refresh()

    async def close(self):
        self.embedder.stop.set()
        tasks = [task for task in (self.refresh_task, self.semantic_task) if task]
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await self.work.close()
        await self.source.close()
        self.database.db.close()
        self.semantic.db.close()


def resource():
    def read(name):
        return (RESOURCES / name).read_text(encoding="utf-8")

    template = read("index.html").replace("⌘K", "Ctrl+K").replace("⌘-click", "Ctrl-click")
    style = read("library.css")
    script = "\n;\n".join(read(f"{name}.js") for name in (
        "marked.min", "MarkdownContent", "ConversationMatches", "WorkLinks", "library",
    ))
    svg = base64.b64encode(read("icon.svg").encode("utf-8")).decode("ascii")
    icon = {"src": f"data:image/svg+xml;base64,{svg}", "mimeType": "image/svg+xml", "sizes": ["any"]}
    return template.replace("{{STYLES}}", style).replace("{{SCRIPT}}", script), icon


class Server:
    def __init__(self):
        self.html, self.icon = resource()
        self.library = Library()
        self.tools = json.loads((ROOT / "tools.json").read_text(encoding="utf-8"))
        self.tools[0]["icons"] = [self.icon]
        self.specs = {tool["name"]: tool["inputSchema"] for tool in self.tools}

    async def receive(self, line):
        try:
            request = json.loads(line)
            if not isinstance(request, dict):
                raise ValueError
        except (UnicodeDecodeError, ValueError):
            return self.error(None, -32700, "Invalid JSON")
        if "id" not in request:
            return None
        request_id = request["id"]
        method = request.get("method")
        if not isinstance(method, str):
            return self.error(request_id, -32600, "Invalid request")
        params = request.get("params")
        try:
            result = await self.dispatch(method, params if isinstance(params, dict) else {})
            return {"jsonrpc": "2.0", "id": request_id, "result": result}
        except (ValueError, RuntimeError) as error:
            return self.error(request_id, -32603, str(error))

    @staticmethod
    def error(request_id, code, message):
        return {"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}}

    async def dispatch(self, method, params):
        match method:
            case "initialize":
                return {"protocolVersion": "2025-11-25", "capabilities": {"tools": {}, "resources": {}},
                        "serverInfo": {"name": "codex-buddy", "title": "Codex Buddy", "version": VERSION,
                                       "icons": [self.icon]}}
            case "ping":
                return {}
            case "tools/list":
                return {"tools": self.tools}
            case "resources/list":
                return {"resources": [{"uri": URI, "name": "Codex Buddy", "mimeType": MIME}]}
            case "resources/read":
                uri = params.get("uri")
                if not isinstance(uri, str) or uri not in VALID_URIS:
                    raise ValueError("The requested view is unavailable.")
                return {"contents": [{"uri": uri, "mimeType": MIME, "text": self.html,
                                      "_meta": {"openai/ui": {"availableDisplayModes": ["fullscreen"],
                                                              "preferredDisplayMode": "fullscreen"}}}]}
            case "tools/call":
                try:
                    name = params.get("name")
                    if not isinstance(name, str) or name not in self.specs:
                        raise ValueError("The requested action is unavailable.")
                    arguments = params.get("arguments", {})
                    self.validate(name, arguments)
                    result = await self.perform(name, arguments)
                    return {"content": [], "structuredContent": result}
                except Exception as error:
                    return {"content": [{"type": "text", "text": str(error)}], "isError": True}
            case _:
                raise ValueError(f"Unsupported method: {method}")

    def validate(self, name, arguments):
        if not isinstance(arguments, dict):
            raise ValueError(INVALID)
        schema = self.specs[name]
        for key in schema["required"]:
            value = arguments.get(key)
            match schema["properties"][key]["type"]:
                case "string" if not isinstance(value, str) or not value:
                    raise ValueError(INVALID)
                case "boolean" if not isinstance(value, bool):
                    raise ValueError(INVALID)
                case "array" if not isinstance(value, list):
                    raise ValueError(INVALID)

    async def perform(self, name, args):
        library = self.library
        chat = thread_id(args["threadID"]) if "threadID" in args else None
        match name:
            case "buddy_library":
                library.start()
            case "buddy_status":
                return library.status()
            case "buddy_search":
                return await library.search(args)
            case "buddy_details":
                return await library.details(chat, args)
            case "buddy_work":
                ids = args["threadIDs"]
                if len(ids) > 20:
                    raise ValueError("Load linked work for at most 20 chats at a time.")
                work = {}
                for chat in dict.fromkeys(thread_id(value) for value in ids):
                    if thread := library.database.thread(chat):
                        work[chat] = library.work.schedule(thread, library.database.messages(chat),
                                                           args.get("refresh") is True)
                return {"work": work}
            case "buddy_set_work":
                thread = library.database.thread(chat)
                if not thread or chat in library.deleted:
                    raise ValueError("The chat identifier is invalid.")
                return {"work": library.work.set(thread, library.database.messages(chat), args)}
            case "buddy_refresh":
                library.refresh()
            case "buddy_open_chat":
                try:
                    os.startfile(f"codex://threads/{chat}")
                except OSError as error:
                    raise ValueError("Codex couldn’t open this chat.") from error
            case "buddy_set_archived":
                archived = args["archived"]
                await library.change(chat, "thread/archive" if archived else "thread/unarchive", archived)
            case "buddy_delete_chat":
                await library.change(chat, "thread/delete")
            case "buddy_create_label":
                library.database.create_label(args["name"], args["kind"])
            case "buddy_set_label":
                library.database.set_label(args["id"], chat, args["included"])
            case "buddy_rename_label":
                library.database.rename_label(args["id"], args["name"])
            case "buddy_delete_label":
                library.database.delete_label(args["id"])
        return {}


async def main():
    server = Server()
    requests = set()

    async def answer(line):
        response = await server.receive(line)
        if response is not None:
            sys.stdout.buffer.write(json.dumps(response, ensure_ascii=False).encode("utf-8") + b"\n")
            sys.stdout.buffer.flush()

    try:
        while line := await asyncio.to_thread(sys.stdin.buffer.readline):
            task = asyncio.create_task(answer(line))
            requests.add(task)
            task.add_done_callback(requests.discard)
        await asyncio.gather(*requests, return_exceptions=True)
    finally:
        await server.library.close()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except (OSError, ValueError) as error:
        print(f"Codex Buddy: {error}", file=sys.stderr)
        raise SystemExit(1) from error
