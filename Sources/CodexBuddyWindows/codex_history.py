"""Windows Codex app-server discovery, transport, and history parsing."""

import asyncio
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess


UUID = re.compile(r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}", re.I | re.ASCII)
NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0)


def codex_home():
    return Path(os.environ.get("CODEX_HOME") or Path.home() / ".codex")


def resolve_codex():
    override = os.environ.get("CODEX_BUDDY_CODEX_EXE")
    if override:
        if Path(override).is_file():
            return Path(override).resolve()
        raise RuntimeError("CODEX_BUDDY_CODEX_EXE does not point to a file.")
    # Prefer the helper shipped with the installed desktop app over an older PATH CLI.
    if os.name == "nt":
        try:
            command = [
                "powershell.exe", "-NoProfile", "-NonInteractive", "-Command",
                "[Console]::OutputEncoding=[Text.Encoding]::UTF8; "
                "Get-AppxPackage OpenAI.Codex | Sort-Object Version -Descending | "
                "Select-Object -First 1 -ExpandProperty InstallLocation",
            ]
            result = subprocess.run(command, capture_output=True, encoding="utf-8",
                                    errors="replace", timeout=8, creationflags=NO_WINDOW)
            if result.returncode == 0 and result.stdout.strip():
                helper = Path(result.stdout.strip()) / "app" / "resources" / "codex.exe"
                if helper.is_file():
                    return helper
        except (OSError, subprocess.TimeoutExpired):
            pass
    binary = shutil.which("codex.exe") or shutil.which("codex")
    if binary and Path(binary).suffix.lower() not in {".cmd", ".bat", ".ps1"}:
        return Path(binary)
    if os.name == "nt":
        parents = [Path(os.environ.get("APPDATA") or Path.home()) / "npm"]
        for value in (os.environ.get("PATH") or "").split(os.pathsep):
            if value:
                parents.append(Path(value.strip('"')))
        for parent in parents:
            package = parent / "node_modules" / "@openai" / "codex"
            for base in (package.parent, package / "node_modules" / "@openai"):
                for helper in base.glob("codex-win32-*/vendor/*/bin/codex.exe"):
                    return helper
    raise RuntimeError("Codex was not found. Install Codex desktop or set CODEX_BUDDY_CODEX_EXE.")


class RPCError(Exception):
    def __init__(self, error):
        self.code = error.get("code")
        self.message = str(error.get("message", "Unknown Codex error."))
        super().__init__(self.message)

    @property
    def permits_fallback(self):
        message = self.message.lower()
        return self.code == -32601 or any(word in message for word in
                                          ("not supported", "unsupported", "requires experimentalapi"))


class ConnectionError(RuntimeError):
    pass


class Codex:
    def __init__(self, executable=None, home=None):
        self.executable = executable
        self.home = home or codex_home()
        self.process = None
        self.reader = None
        self.pending = {}
        self.next_id = 0
        self.connection_lock = asyncio.Lock()

    async def connect(self):
        async with self.connection_lock:
            if self.process and self.process.returncode is None and not self.reader.done():
                return
            await self.close()
            executable = self.executable or await asyncio.to_thread(resolve_codex)
            try:
                self.process = await asyncio.create_subprocess_exec(
                    str(executable), "app-server", "--listen", "stdio://",
                    stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.DEVNULL, limit=64 * 1024 * 1024,
                    env={**os.environ, "CODEX_HOME": str(self.home)},
                    creationflags=NO_WINDOW,
                )
            except OSError as error:
                raise ConnectionError(f"Codex could not be started: {error}") from error
            self.reader = asyncio.create_task(self.read(self.process))
            try:
                await self.request("initialize", {
                    "clientInfo": {"name": "codex_buddy", "title": "Codex Buddy", "version": "0.1.21"},
                    "capabilities": {"experimentalApi": True},
                })
                await self.send({"method": "initialized"})
            except BaseException:
                await self.close()
                raise

    async def read(self, process):
        try:
            while line := await process.stdout.readline():
                response = json.loads(line)
                call = self.pending.get(response.get("id"))
                if call is None or call.done():
                    continue
                if "error" in response:
                    call.set_exception(RPCError(response["error"]))
                elif isinstance(response.get("result"), dict):
                    call.set_result(response["result"])
                else:
                    call.set_exception(ConnectionError("Codex returned an unexpected response."))
        except (OSError, ValueError, AttributeError, TypeError):
            pass
        finally:
            for call in self.pending.values():
                if not call.done():
                    call.set_exception(ConnectionError("The connection to local Codex history closed."))

    async def send(self, value):
        try:
            self.process.stdin.write(json.dumps(value, ensure_ascii=False).encode("utf-8") + b"\n")
            await self.process.stdin.drain()
        except (OSError, RuntimeError) as error:
            raise ConnectionError("The connection to local Codex history closed.") from error

    async def request(self, method, params):
        self.next_id += 1
        request_id = self.next_id
        call = asyncio.get_running_loop().create_future()
        self.pending[request_id] = call
        try:
            await self.send({"id": request_id, "method": method, "params": params})
            return await asyncio.wait_for(call, 45)
        except TimeoutError as error:
            raise ConnectionError("Codex took too long to respond. Try refreshing.") from error
        finally:
            self.pending.pop(request_id, None)
            if not call.done():
                call.cancel()
            elif not call.cancelled():
                call.exception()

    async def call(self, method, params):
        await self.connect()
        return await self.request(method, params)

    async def close(self):
        process, reader = self.process, self.reader
        self.process = self.reader = None
        if process:
            process.stdin.close()
            try:
                await process.stdin.wait_closed()
            except (OSError, RuntimeError):
                pass
            try:
                await asyncio.wait_for(process.wait(), 3)
            except TimeoutError:
                try:
                    process.kill()
                except ProcessLookupError:
                    pass
                await process.wait()
        if reader:
            await asyncio.gather(reader, return_exceptions=True)

    async def pages(self, method, params):
        cursor = None
        seen = set()
        while True:
            result = await self.call(method, {**params, **({"cursor": cursor} if cursor else {})})
            rows = result.get("data")
            if not isinstance(rows, list) or any(not isinstance(row, dict) for row in rows):
                raise ConnectionError("Codex returned history in an unexpected format.")
            yield rows
            cursor = result.get("nextCursor")
            if cursor is None:
                return
            if not isinstance(cursor, str) or not cursor or cursor in seen:
                raise ConnectionError("Codex returned an invalid history cursor.")
            seen.add(cursor)

    async def threads(self):
        threads = []
        for archived in (False, True):
            async for rows in self.pages("thread/list", {
                "limit": 100, "archived": archived, "sortKey": "updated_at",
                "sourceKinds": ["cli", "vscode", "appServer"], "modelProviders": [],
                "useStateDbOnly": True,
            }):
                threads.extend(parse_thread(row, archived) for row in rows
                               if valid_thread_id(row.get("id")))
        return sorted(threads, key=lambda row: row["updated_at"], reverse=True)

    async def messages(self, thread_id):
        try:
            messages = []
            async for rows in self.pages("thread/items/list", {
                "threadId": thread_id, "limit": 100, "sortDirection": "asc",
            }):
                for row in rows:
                    if message := parse_message(row.get("item"), row.get("turnId") or thread_id):
                        messages.append(message)
            return messages
        except RPCError as error:
            if not error.permits_fallback:
                raise
        try:
            messages = []
            async for rows in self.pages("thread/turns/list", {
                "threadId": thread_id, "limit": 10, "sortDirection": "asc", "itemsView": "full",
            }):
                messages.extend(parse_turns(rows))
            return messages
        except RPCError as error:
            if not error.permits_fallback:
                raise
        try:
            result = await self.call("thread/read", {"threadId": thread_id, "includeTurns": True})
        except RPCError as error:
            if error.permits_fallback:
                raise RuntimeError("Update Codex to read this saved history format.") from error
            raise
        return parse_turns(result["thread"]["turns"])

    async def attachments(self, thread_id):
        urls = []
        async for rows in self.pages("thread/attachment/list", {"threadId": thread_id, "limit": 100}):
            for row in rows:
                if row.get("attachmentType") == "pull_request":
                    url = row.get("payload", {}).get("url")
                    if isinstance(url, str):
                        urls.append(url)
        return urls

    async def change(self, thread_id, method):
        try:
            await self.call(method, {"threadId": thread_id})
        except ConnectionError as error:
            raise RuntimeError("Codex didn’t confirm whether the action finished. Refresh the chat list before trying again.") from error
        except RPCError as error:
            if "already has an active writer" in error.message.lower():
                raise RuntimeError("Codex is still using this chat. Try the action from Codex’s chat list, or try again later.") from error
            raise RuntimeError(f"Codex couldn’t change this chat: {error.message}") from error


def valid_thread_id(value):
    return isinstance(value, str) and UUID.fullmatch(value) is not None


def clean(value):
    return value.strip() if isinstance(value, str) else ""


def timestamp(value, fallback):
    # Keep dates representable by the Windows local-time conversion.
    return value if type(value) in (int, float) and math.isfinite(value) and 0 <= value < 253402214400 else fallback


def parse_thread(record, archived):
    preview = record.get("preview") or ""
    title = clean(record.get("name")) or clean(record.get("title"))
    if not title:
        title = next((row.strip()[:120] for row in preview.splitlines() if row.strip()), "Untitled chat")
    created = timestamp(record.get("createdAt"), timestamp(record.get("updatedAt"), 0))
    return {
        "id": record["id"], "title": title, "preview": preview, "cwd": record.get("cwd") or "",
        "created_at": created, "updated_at": timestamp(record.get("updatedAt"), created),
        "archived": int(archived), "project_id": clean(record.get("projectId")) or None,
        "project_assignment_known": int("projectId" in record), "model": clean(record.get("model")) or None,
        "reasoning_effort": clean(record.get("reasoningEffort")) or None,
    }


def parse_message(item, turn_id):
    if not isinstance(item, dict) or not clean(item.get("id")):
        return None
    match item.get("type"):
        case "userMessage":
            role = "user"
            text = "\n".join(part["text"] for part in item.get("content", [])
                             if part.get("type") == "text" and isinstance(part.get("text"), str))
        case "agentMessage":
            role = "assistant"
            text = item.get("text")
        case _:
            return None
    if clean(text):
        return {"id": f"{turn_id}:{item['id']}", "role": role, "text": text}
    return None


def parse_turns(turns):
    return [message for turn in turns for item in turn.get("items", [])
            if (message := parse_message(item, turn.get("id") or "turn"))]
