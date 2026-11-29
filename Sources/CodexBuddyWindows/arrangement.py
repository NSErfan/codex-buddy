"""Codex desktop projects and library section presentation."""

from collections import defaultdict
from datetime import date, datetime, time
import json
import ntpath
from pathlib import PureWindowsPath
import re


def normalize(path):
    if not path or not PureWindowsPath(path).is_absolute():
        return None
    if path.startswith("\\\\?\\UNC\\"):
        path = "\\\\" + path[8:]
    elif path.startswith("\\\\?\\"):
        path = path[4:]
    return ntpath.normcase(ntpath.normpath(path))


def basename(path):
    return ntpath.basename(path.rstrip("\\/")) or path


class DesktopState:
    def __init__(self, home):
        try:
            state = {} if home is None else json.loads((home / ".codex-global-state.json").read_text(encoding="utf-8-sig"))
        except FileNotFoundError:
            state = {}
        home_key = normalize(str(home))
        migrations = state.get("app-server-project-id-by-legacy-project-id-by-host", {})
        assignment_migrations = state.get("app-server-projects-migration-by-host", {})
        alias_key = next((key for key in migrations if key.startswith("local:")
                          and normalize(key[6:]) == home_key), None)
        assignment_key = next((key for key in assignment_migrations if key.startswith("local:")
                               and normalize(key[6:]) == home_key), None)
        self.aliases = migrations.get(alias_key, {})
        self.authoritative = (not state or
                              assignment_migrations.get(assignment_key, {}).get("threadAssignmentsMigrated", False))
        self.pinned = {self.aliases.get(value, value) for value in state.get("pinned-project-ids", [])}
        self.projectless = set(state.get("projectless-thread-ids", []))
        self.hints = state.get("thread-workspace-root-hints", {})
        self.assignments = {key: value["projectId"]
                            for key, value in state.get("thread-project-assignments", {}).items()
                            if isinstance(value, dict) and value.get("projectKind") == "local"
                            and value.get("projectId")}
        writable = state.get("project-writable-roots", {})
        self.projects = {}
        for key, project in sorted(state.get("local-projects", {}).items()):
            if not isinstance(project, dict) or not project.get("name"):
                continue
            legacy_id = project.get("id", key)
            project_id = self.aliases.get(legacy_id, legacy_id)
            paths = project.get("rootPaths", []) + [root.get("path") for root in writable.get(legacy_id, [])
                                                     if root.get("kind") == "local"]
            roots = {normalize(path): ntpath.normpath(path) for path in paths if normalize(path)}
            self.projects[project_id] = (project["name"], dict(sorted(roots.items())))

    def match_path(self, path):
        path = normalize(path)
        if not path:
            return None
        matches = [(-len(root), project_id)
                   for project_id, (_, roots) in self.projects.items() for root in roots
                   if path == root or path.startswith(root.rstrip("\\") + "\\")]
        return min(matches)[1] if matches else None

    def project_for(self, thread):
        project_id = thread["project_id"]
        if project_id:
            return self.aliases.get(project_id, project_id), False
        thread_id = thread["id"]
        if (thread["project_assignment_known"] and self.authoritative) or thread_id in self.projectless:
            return None, True
        project_id = (self.assignments.get(thread_id) or self.match_path(self.hints.get(thread_id))
                      or self.match_path(thread["cwd"]))
        return self.aliases.get(project_id, project_id), False

    def project_name(self, thread):
        project_id, projectless = self.project_for(thread)
        if project_id:
            return self.projects.get(project_id, ("Unknown project", {}))[0]
        return "No project" if projectless or not thread["cwd"] else basename(thread["cwd"])


def date_label(day, today):
    age = (today - day).days
    if age == 0:
        return "Today"
    if age == 1:
        return "Yesterday"
    if 1 < age <= 6:
        return day.strftime("%A")
    return f"{day:%B} {day.day}, {day.year}"


def natural_key(value):
    return tuple((1, int(part)) if part.isdigit() else (0, part.casefold())
                 for part in re.split(r"([0-9]+)", value))


def arrange(threads, grouping, sort, direction, desktop, work):
    today = date.today()
    field = "created_at" if sort == "createdAt" else "updated_at"
    ascending = direction == "ascending" and sort in {"createdAt", "updatedAt"}
    if sort in {"createdAt", "updatedAt"}:
        threads = sorted(threads, key=lambda thread: (
            thread[field] if ascending else -thread[field], thread["id"]
        ))
    sections = {}
    days = {}
    for thread in threads:
        title = subtitle = None
        pinned = False
        if grouping == "day":
            day = datetime.fromtimestamp(thread[field]).date()
            section_id = f"day:{datetime.combine(day, time.min).timestamp()}"
            days[section_id] = day
            title = date_label(day, today)
        elif grouping in {"folder", "project"}:
            project_id, projectless = desktop.project_for(thread) if grouping == "project" else (None, False)
            if project_id:
                title, roots = desktop.projects.get(project_id, ("Unknown project", {}))
                section_id, subtitle = f"project:id:{project_id}", " · ".join(roots.values()) or project_id
                pinned = project_id in desktop.pinned
            elif projectless or not thread["cwd"]:
                section_id = f"{grouping}:none"
                title = "No project" if grouping == "project" else "No folder"
            else:
                subtitle = thread["cwd"]
                section_id, title = f"{grouping}:path:{subtitle}", basename(subtitle)
        else:
            section_id = "all"

        if section_id not in sections:
            sections[section_id] = {"id": section_id, "pinned": pinned, "results": []}
            if title is not None:
                sections[section_id]["title"] = title
            if subtitle is not None:
                sections[section_id]["subtitle"] = subtitle
        sections[section_id]["results"].append(row(thread, today, desktop if grouping == "day" else None, work))

    if grouping == "day":
        order = sorted(days, key=days.get, reverse=not ascending)
    elif grouping in {"folder", "project"}:
        order = sorted(sections, key=lambda key: (
            not sections[key]["pinned"], natural_key(sections[key]["title"]),
            natural_key(sections[key].get("subtitle", "")), key,
        ))
    else:
        order = list(sections)
    return {"sections": [sections[key] for key in order], "count": len(threads)}


def row(thread, today, desktop, work):
    result = {
        "id": thread["id"], "title": thread["title"], "preview": thread["preview"],
        "workingDirectory": thread["cwd"], "createdAt": thread["created_at"], "updatedAt": thread["updated_at"],
        "createdDateLabel": date_label(datetime.fromtimestamp(thread["created_at"]).date(), today),
        "updatedDateLabel": date_label(datetime.fromtimestamp(thread["updated_at"]).date(), today),
        "archived": bool(thread["archived"]), "excerpt": thread["excerpt"], "matchKind": thread["matchKind"],
        "work": work.get(thread["id"]),
    }
    if desktop is not None:
        result["projectName"] = desktop.project_name(thread)
    effort = thread["reasoning_effort"]
    if effort:
        effort = "Extra High" if effort.lower() == "xhigh" else effort.title()
        result["reasoningEffortName"] = effort
    if thread["model"]:
        result["modelName"] = thread["model"]
    if configuration := " · ".join(value for value in (thread["model"], effort) if value):
        result["modelConfiguration"] = configuration
    return result
