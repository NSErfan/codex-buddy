"""Jira and GitHub association detection, overrides, and metadata cache."""

import asyncio
import json
import os
from pathlib import Path
import re
import shutil
import time
from urllib.parse import urlsplit

from codex_history import NO_WINDOW, RPCError
from library_db import connect


KINDS = ("jira", "pullRequest")
KEY = re.compile(r"[A-Za-z][A-Za-z0-9]*-[1-9][0-9]*", re.ASCII)
COMPONENT = re.compile(r"[A-Za-z0-9_.-]+", re.ASCII)
URL = re.compile(r"""https://[^\s<>"\x60]+""", re.I)
TICKET_LABEL = r"(?:jira|tickets?|issues?)"
REFERENCE = re.compile(r"\b(examples?|references?|comparisons?|compare|compared|samples?|illustrations?|hypothetical|background)\b|for context", re.I)
ACTION = r"\b(review|implement|fix|update|continue)\b"
LINK = r"\b(link|pull request|pr)\b"


def reference(value, kind, site=None):
    value = value.strip()
    if kind == "jira" and KEY.fullmatch(value):
        if not site:
            raise ValueError("A Jira site is required for an issue key.")
        value = f"https://{site}/browse/{value.upper()}"
    try:
        parts = urlsplit(value)
        host = parts.hostname
        if (parts.scheme != "https" or not host or parts.netloc.lower() != host
                or not re.fullmatch(r"[A-Za-z0-9.-]+", host)):
            raise ValueError
    except ValueError as error:
        raise ValueError("Enter a valid HTTPS URL without credentials or a custom port.") from error
    path = parts.path.removesuffix("/").split("/")
    if kind == "jira":
        if len(path) != 3 or path[1] != "browse" or not KEY.fullmatch(path[2]):
            raise ValueError("Enter a Jira URL in the form https://site/browse/KEY-123.")
        key = path[2].upper()
        return {"kind": kind, "url": f"https://{host}/browse/{key}", "key": key}
    if host != "github.com":
        raise ValueError("Only github.com pull requests are supported.")
    if (len(path) != 5 or path[3] != "pull" or not re.fullmatch(r"[1-9][0-9]{0,18}", path[4])
            or any(not COMPONENT.fullmatch(item) or item in {".", ".."} for item in path[1:3])):
        raise ValueError("Enter a GitHub pull request URL in the form https://github.com/owner/repository/pull/123.")
    owner, repo, number = path[1].lower(), path[2].lower(), path[4]
    return {"kind": kind, "url": f"https://github.com/{owner}/{repo}/pull/{number}", "key": f"{owner}/{repo}#{number}"}


def plain(text):
    fenced = False
    lines = []
    for line in text.splitlines():
        if line.lstrip().startswith(("\x60\x60\x60", "~~~")):
            fenced = not fenced
        elif not fenced:
            lines.append(re.sub(r"\x60[^\x60]*\x60", "", line))
    return "\n".join(lines)


def candidates(text, source, site=None, strong=False):
    text = plain(text)
    found = []
    for match in URL.finditer(text):
        value = match[0].strip(".,;:!?) ]")
        for kind in KINDS:
            try:
                found.append(reference(value, kind))
                break
            except ValueError:
                pass
    if site:
        for match in re.finditer(r"(?<![A-Za-z0-9/-])[A-Za-z][A-Za-z0-9]*-[1-9][0-9]*\b", URL.sub(" ", text)):
            found.append(reference(match[0], "jira", site))
    return [dict(item, source=source, strong=strong) for item in found]


def unique(items):
    result = {}
    for item in items:
        key = item["url"]
        if key not in result or (item.get("strong") and not result[key].get("strong")):
            result[key] = item
    return list(result.values())


def inferred_site(items):
    sites = {urlsplit(item["url"]).hostname for item in items if item["kind"] == "jira"}
    return next(iter(sites)) if len(sites) == 1 else None


def primary_pr(text):
    request = "\n".join(line for line in plain(text).splitlines() if not line.lstrip().startswith(">"))
    context = re.sub(r"\]\(https://[^)]*\)", "] LINK", request)
    context = URL.sub("LINK", re.sub(r"\]\([^)]*\)", "]", context))
    if REFERENCE.search(context) or not re.search(
        rf"{ACTION}[^.!?\n]{{0,200}}{LINK}|{LINK}[^.!?\n]{{0,200}}{ACTION}|\[\$pr-review\]", context, re.I
    ):
        return None
    links = unique(item for item in candidates(request, "message") if item["kind"] == "pullRequest")
    return links[0]["url"] if len(links) == 1 else None


def detected(title, messages):
    direct = candidates(title, "title")
    message_links = [item for message in messages for item in candidates(message["text"], "message")]
    seen = {item["url"] for item in direct + message_links}
    site = inferred_site(direct + message_links)
    titled = candidates(title, "title", site)
    for item in titled:
        label = re.search(rf"\[{re.escape(item['key'])}\]|\b{TICKET_LABEL}\s*[:#-]?\s*{re.escape(item['key'])}\b", title, re.I)
        item["strong"] = bool((item["url"] in seen or (item["kind"] == "jira" and label))
                              and not REFERENCE.search(URL.sub("", title)))
    first = next((message for message in messages if message["role"] == "user" and plain(message["text"]).strip()), None)
    primary = primary_pr(first["text"]) if first else None
    conversation = []
    for message in messages:
        for item in candidates(message["text"], "message", site):
            item["strong"] = message == first and item["url"] == primary
            conversation.append(item)
    return unique(titled + conversation)


def pull_request_tickets(title, branch, body):
    site = inferred_site(candidates(body, "pullRequestBody"))
    section = False
    links = []
    for line in plain(body).splitlines():
        if line.lstrip().startswith("#"):
            section = bool(re.search(rf"\b{TICKET_LABEL}\b", line, re.I))
        label = re.search(rf"^\s*(?:[-*+]\s*)?(?:\*\*|__)?{TICKET_LABEL}(?:\*\*|__)?\s*:", line, re.I)
        links.extend(candidates(line, "pullRequestBody", site, bool(section or label)))
    titled = candidates(title, "pullRequestBody", site)
    branched = candidates(branch.replace("/", " "), "pullRequestBody", site)
    confirmed = {item["url"] for item in titled} & {item["url"] for item in branched}
    return [dict(item, strong=item["strong"] or item["url"] in confirmed)
            for item in unique(links + titled + branched) if item["kind"] == "jira"]


async def metadata(item):
    url, key = item["url"], item["key"]
    jira = item["kind"] == "jira"
    if jira:
        name, args = "twg", ["jira", "workitem", "get", key, "--site", urlsplit(url).hostname,
                              "--fields", "summary,status,assignee", "-o", "json", "--output-summary", "none"]
    else:
        name, args = "gh", ["pr", "view", url, "--json", "title,state,isDraft,body,headRefName,url,number"]
    exe = shutil.which(f"{name}.exe") or shutil.which(name)
    if not exe or Path(exe).suffix.lower() in {".bat", ".cmd", ".ps1"}:
        raise ValueError(f"Install {name} and ensure its executable is available on PATH.")
    child = await asyncio.create_subprocess_exec(
        exe, *args, stdin=asyncio.subprocess.DEVNULL, stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL, creationflags=NO_WINDOW,
        env={**os.environ, "GH_PROMPT_DISABLED": "1"},
    )
    try:
        output, _ = await asyncio.wait_for(child.communicate(), 20)
    except TimeoutError as error:
        raise ValueError("The metadata request timed out.") from error
    finally:
        if child.returncode is None:
            try:
                child.kill()
            except ProcessLookupError:
                pass
            await child.wait()
    if child.returncode:
        raise ValueError("The local CLI needs authentication or access to this item.")
    if len(output) > 4 * 1024 * 1024:
        raise ValueError("The metadata response was too large.")
    try:
        reply = json.loads(output)
        if jira:
            row, = reply["data"]
            if row["key"].upper() != key:
                raise ValueError
            return {"title": row["summary"], "status": row["status"]["name"],
                    "statusCategory": (row["status"].get("statusCategory") or {}).get("key", "unknown"),
                    "assignee": (row.get("assignee") or {}).get("displayName") or "Unassigned",
                    "updatedAt": time.time()}
        if reference(reply["url"], "pullRequest")["url"] != url:
            raise ValueError
        state = "Draft" if reply["isDraft"] and reply["state"] == "OPEN" else reply["state"].title()
        return {"title": reply["title"], "status": state, "statusCategory": state.lower(),
                "tickets": pull_request_tickets(reply["title"], reply["headRefName"], reply["body"]),
                "updatedAt": time.time()}
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        raise ValueError("The metadata service returned an unexpected response.") from error


class Work:
    def __init__(self, path, source, provider=metadata):
        self.db = connect(path)
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS windows_work (
                id TEXT PRIMARY KEY, preferences TEXT NOT NULL DEFAULT '{}', version TEXT, snapshot TEXT
            );
            CREATE TABLE IF NOT EXISTS windows_metadata (url TEXT PRIMARY KEY, payload TEXT NOT NULL);
        """)
        self.source = source
        self.provider = provider
        self.jobs = {}
        self.lookups = {}
        self.failures = {}
        self.slots = asyncio.Semaphore(2)

    def cached(self, thread_id):
        record = self.db.execute("SELECT * FROM windows_work WHERE id = ?", (thread_id,)).fetchone()
        preferences = json.loads(record["preferences"]) if record else {}
        snapshot = json.loads(record["snapshot"]) if record and record["snapshot"] else {}
        result = {"jira": [], "pullRequests": [], "suggestions": [], **snapshot,
                  "loading": thread_id in self.jobs}
        for kind, group in zip(KINDS, ("jira", "pullRequests"), strict=True):
            choice = preferences.get(kind, {})
            mode = choice.get("mode", "automatic")
            result[f"{kind}Mode"] = mode
            if mode == "manual":
                item = choice["item"]
                result[f"{kind}Value"] = item["url"]
                if not result[group]:
                    result[group] = [dict(item, source="manual")]
        return result

    def cached_many(self, ids):
        return {thread_id: self.cached(thread_id) for thread_id in ids}

    def schedule(self, thread, messages, refresh=False):
        thread_id = thread["id"]
        snapshot = self.cached(thread_id)
        version = json.dumps((thread["title"], thread["updated_at"], len(messages), thread["indexed_at"]))
        old = self.db.execute("SELECT version FROM windows_work WHERE id = ?", (thread_id,)).fetchone()
        failures = snapshot.get("error") or any(item.get("error") for item in snapshot["jira"] + snapshot["pullRequests"])
        retry = 60 if failures else 300
        fresh = old and version == old["version"] and time.time() - snapshot.get("updatedAt", 0) < retry
        if refresh or (not snapshot["loading"] and not fresh):
            self.cancel(thread_id)
            self.jobs[thread_id] = asyncio.create_task(self.resolve(thread_id, thread["title"], messages, version, refresh))
            snapshot["loading"] = True
        return snapshot

    def cancel(self, thread_id):
        task = self.jobs.pop(thread_id, None)
        if task:
            task.cancel()

    def set(self, thread, messages, arguments):
        thread_id = thread["id"]
        snapshot = self.cached(thread_id)
        site = inferred_site(detected(thread["title"], messages) + [
            dict(item, kind="jira") for item in snapshot["jira"]
        ])
        preferences = {}
        for kind in KINDS:
            mode = arguments.get(f"{kind}Mode")
            if mode not in {"automatic", "manual", "none"}:
                raise ValueError("Choose Automatic, Manual, or Hidden for each link.")
            preferences[kind] = {"mode": mode}
            if mode == "manual":
                value = arguments.get(f"{kind}Value")
                preferences[kind]["item"] = reference(value if isinstance(value, str) else "", kind, site)
        self.cancel(thread_id)
        with self.db:
            self.db.execute("""
                INSERT INTO windows_work (id, preferences) VALUES (?, ?)
                ON CONFLICT(id) DO UPDATE SET preferences = excluded.preferences, version = NULL, snapshot = NULL
            """, (thread_id, json.dumps(preferences)))
        return self.schedule(thread, messages)

    def remove(self, thread_id):
        self.cancel(thread_id)
        with self.db:
            self.db.execute("DELETE FROM windows_work WHERE id = ?", (thread_id,))

    async def close(self):
        tasks = list(self.jobs.values()) + list(self.lookups.values())
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        self.db.close()

    async def resolve(self, thread_id, title, messages, version, refresh):
        try:
            async with self.slots:
                snapshot = await self.associate(thread_id, title, messages, refresh)
            if self.jobs.get(thread_id) != asyncio.current_task():
                return
            snapshot["updatedAt"] = time.time()
            with self.db:
                self.db.execute("""
                    INSERT INTO windows_work (id, version, snapshot) VALUES (?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET version = excluded.version, snapshot = excluded.snapshot
                """, (thread_id, version, json.dumps(snapshot)))
        finally:
            if self.jobs.get(thread_id) == asyncio.current_task():
                self.jobs.pop(thread_id)

    async def associate(self, thread_id, title, messages, refresh):
        current = self.cached(thread_id)
        found = detected(title, messages)
        error = None
        if current["pullRequestMode"] == "automatic":
            pull_requests = []
            try:
                for url in await self.source.attachments(thread_id):
                    try:
                        pull_requests.append(dict(reference(url, "pullRequest"), source="chatAttachment"))
                    except ValueError:
                        continue
            except (RPCError, RuntimeError) as failure:
                pull_requests = [dict(item, kind="pullRequest") for item in current["pullRequests"]
                                 if item["source"] == "chatAttachment"]
                if not isinstance(failure, RPCError) or not failure.permits_fallback:
                    error = f"Attached PRs couldn’t refresh. {failure}"
            if not pull_requests:
                pull_requests = self.only_strong(found, "pullRequest", "title") or self.only_strong(found, "pullRequest", "message")
        else:
            pull_requests = current["pullRequests"]
        prs = [await self.enrich(item, refresh) for item in unique(pull_requests)]
        tickets = unique(item for _, linked in prs for item in linked)
        if current["jiraMode"] == "automatic":
            jira = self.only_strong(found, "jira", "title")
            primary = [dict(item, source="pullRequest") for item in tickets if item["strong"]]
            if not jira and len(primary) == 1:
                jira = primary
        else:
            jira = current["jira"]
        jira_items = [item for item, _ in [await self.enrich(item, refresh) for item in jira]]
        pr_items = [item for item, _ in prs]
        selected = {item["url"] for item in jira_items + pr_items}
        suggestions = [{key: item[key] for key in ("kind", "url", "key", "source")}
                       for item in unique(tickets + found)
                       if item["url"] not in selected and current[f"{item['kind']}Mode"] == "automatic"]
        result = {"jira": jira_items, "pullRequests": pr_items, "suggestions": suggestions}
        if error:
            result["error"] = error
        return result

    @staticmethod
    def only_strong(items, kind, source):
        matches = [item for item in items if item["kind"] == kind and item["source"] == source and item["strong"]]
        return matches if len(matches) == 1 else []

    async def enrich(self, item, refresh):
        url = item["url"]
        record = self.db.execute("SELECT payload FROM windows_metadata WHERE url = ?", (url,)).fetchone()
        saved = json.loads(record["payload"]) if record else {}
        failure = self.failures.get(url)
        message = None
        if refresh or not saved or time.time() - saved["updatedAt"] >= 300:
            if not refresh and failure and failure[0] > time.time():
                message = failure[1]
            else:
                task = self.lookups.get(url)
                if not task:
                    task = self.lookups[url] = asyncio.create_task(self.fetch(item))
                    task.add_done_callback(self.consume_lookup_error)
                try:
                    saved = await asyncio.shield(task)
                except (RuntimeError, OSError, ValueError) as error:
                    message = str(error)
        result = {key: item[key] for key in ("kind", "url", "key", "source")}
        result.update((key, value) for key, value in saved.items() if key != "tickets")
        if message:
            result["error"] = message
        return result, saved.get("tickets", [])

    @staticmethod
    def consume_lookup_error(task):
        if not task.cancelled():
            task.exception()

    async def fetch(self, item):
        url = item["url"]
        try:
            value = await self.provider(item)
            with self.db:
                self.db.execute("INSERT OR REPLACE INTO windows_metadata VALUES (?, ?)", (url, json.dumps(value)))
            self.failures.pop(url, None)
            return value
        except (RuntimeError, OSError, ValueError) as error:
            self.failures[url] = (time.time() + 60, str(error))
            raise
        finally:
            self.lookups.pop(url, None)
