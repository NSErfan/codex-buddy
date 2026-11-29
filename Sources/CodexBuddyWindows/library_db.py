"""SQLite history, keyword search, and organizer data."""

import json
from pathlib import Path
import sqlite3
import time
import unicodedata
import uuid


COLUMNS = ("id", "title", "preview", "cwd", "created_at", "updated_at", "archived",
           "project_id", "project_assignment_known", "model", "reasoning_effort")


def connect(path):
    db = sqlite3.connect(path, timeout=5)
    db.row_factory = sqlite3.Row
    db.execute("PRAGMA journal_mode = WAL")
    db.execute("PRAGMA foreign_keys = ON")
    return db


def search_expression(query):
    parts = []
    quoted = False
    for segment in query.split('"'):
        terms = [segment] if quoted else segment.split()
        for term in terms:
            if any(character.isalnum() for character in term):
                parts.append(f'"{term}"' + ("" if quoted else "*"))
        quoted = not quoted
    return " AND ".join(parts)


class LibraryDB:
    def __init__(self, path):
        self.db = connect(path)
        self.migrate()

    def migrate(self):
        self.db.execute("BEGIN IMMEDIATE")
        try:
            version = self.db.execute("PRAGMA user_version").fetchone()[0]
            if version > 4:
                raise ValueError("This library was created by a newer version of Codex Buddy.")
            if version == 0:
                schema = Path(__file__).with_name("library.sql").read_text(encoding="utf-8")
                statement = ""
                for line in schema.splitlines(keepends=True):
                    statement += line
                    if sqlite3.complete_statement(statement):
                        self.db.execute(statement)
                        statement = ""
            if version == 1:
                self.db.execute("ALTER TABLE threads ADD COLUMN project_id TEXT")
            if version in (1, 2):
                self.db.execute("ALTER TABLE threads ADD COLUMN project_assignment_known INTEGER NOT NULL DEFAULT 0")
            if 1 <= version <= 3:
                self.db.execute("ALTER TABLE threads ADD COLUMN model TEXT")
                self.db.execute("ALTER TABLE threads ADD COLUMN reasoning_effort TEXT")
            self.db.execute("PRAGMA user_version = 4")
            self.db.commit()
        except BaseException:
            self.db.rollback()
            raise

    def synchronize(self, threads):
        columns = ", ".join(COLUMNS)
        placeholders = ", ".join("?" for _ in COLUMNS)
        updates = ", ".join(f"{name} = excluded.{name}" for name in COLUMNS[1:])
        with self.db:
            self.db.execute("UPDATE threads SET available = 0 WHERE available = 1")
            self.db.executemany(f"""
                INSERT INTO threads ({columns}, available) VALUES ({placeholders}, 1)
                ON CONFLICT(id) DO UPDATE SET {updates}, available = 1
            """, (tuple(thread[name] for name in COLUMNS) for thread in threads))
            pending = {row[0] for row in self.db.execute("""
                SELECT id FROM threads WHERE available = 1
                AND (indexed_at IS NULL OR indexed_at != updated_at)
            """)}
        return [thread for thread in threads if thread["id"] in pending]

    def index(self, thread, messages):
        with self.db:
            self.db.execute("""
                UPDATE threads SET messages_json = ?, body = ?, indexed_at = ?
                WHERE id = ? AND available = 1 AND updated_at = ?
            """, (json.dumps(messages, ensure_ascii=False),
                  "\n\n".join(message["text"] for message in messages),
                  thread["updated_at"], thread["id"], thread["updated_at"]))

    def search(self, query, filter_name):
        query = query.strip()
        expression = search_expression(query)
        if query and not expression:
            return []
        bindings = ()
        if filter_name == "recent":
            condition = "t.archived = 0 AND t.updated_at >= ?"
            bindings = (time.time() - 7 * 86400,)
        elif filter_name == "archived":
            condition = "t.archived = 1"
        elif filter_name.startswith(("tag:", "collection:")):
            kind, label_id = filter_name.split(":", 1)
            condition = """EXISTS (SELECT 1 FROM memberships m JOIN labels l ON l.id = m.label_id
                                   WHERE m.thread_id = t.id AND m.label_id = ? AND l.kind = ?)"""
            bindings = (label_id, kind)
        else:
            condition = "t.archived = 0"
        columns = ", ".join(f"t.{name}" for name in COLUMNS)
        if expression:
            rows = self.db.execute(f"""
                SELECT {columns}, snippet(thread_search, -1, '', '', ' … ', 32) AS excerpt
                FROM thread_search JOIN threads t ON t.rowid = thread_search.rowid
                WHERE thread_search MATCH ? AND t.available = 1 AND {condition}
                ORDER BY bm25(thread_search, 9.0, 2.0, 1.0, 5.0), t.updated_at DESC, t.id
            """, (expression, *bindings))
        else:
            rows = self.db.execute(f"""
                SELECT {columns}, substr(t.preview, 1, 240) AS excerpt FROM threads t
                WHERE t.available = 1 AND {condition} ORDER BY t.updated_at DESC, t.id
            """, bindings)
        return [dict(row, matchKind="keyword") for row in rows]

    def thread(self, thread_id):
        row = self.db.execute("SELECT * FROM threads WHERE id = ? AND available = 1", (thread_id,)).fetchone()
        return dict(row) if row else None

    def messages(self, thread_id):
        row = self.db.execute("SELECT messages_json FROM threads WHERE id = ? AND available = 1",
                              (thread_id,)).fetchone()
        return json.loads(row[0]) if row else []

    def summary(self):
        total, indexed = self.db.execute("""
            SELECT count(*), count(CASE WHEN indexed_at = updated_at THEN 1 END)
            FROM threads WHERE available = 1
        """).fetchone()
        return {"threadCount": total, "indexedCount": indexed}

    def set_archived(self, thread_id, archived):
        with self.db:
            self.db.execute("UPDATE threads SET archived = ? WHERE id = ?", (archived, thread_id))

    def remove(self, thread_id):
        with self.db:
            self.db.execute("DELETE FROM threads WHERE id = ?", (thread_id,))

    def labels(self, kind, thread_id=None):
        if thread_id:
            rows = self.db.execute("""
                SELECT l.id, l.name, l.kind FROM labels l JOIN memberships m ON m.label_id = l.id
                WHERE m.thread_id = ? AND l.kind = ? ORDER BY l.normalized_name
            """, (thread_id, kind))
        else:
            rows = self.db.execute("""
                SELECT id, name, kind FROM labels WHERE kind = ? ORDER BY normalized_name
            """, (kind,))
        return [dict(row) for row in rows]

    def create_label(self, name, kind):
        if kind not in {"tag", "collection"}:
            raise ValueError("The label type is invalid.")
        name, normalized = self.validated_name(name)
        with self.db:
            self.db.execute("""
                INSERT INTO labels (id, name, normalized_name, kind) VALUES (?, ?, ?, ?)
                ON CONFLICT(kind, normalized_name) DO NOTHING
            """, (str(uuid.uuid4()).upper(), name, normalized, kind))

    def rename_label(self, label_id, name):
        name, normalized = self.validated_name(name)
        try:
            with self.db:
                self.db.execute("UPDATE labels SET name = ?, normalized_name = ? WHERE id = ?",
                                (name, normalized, label_id))
                self.update_label_names(self.member_ids(label_id))
        except sqlite3.IntegrityError as error:
            raise ValueError("That name is already in use.") from error

    def delete_label(self, label_id):
        with self.db:
            members = self.member_ids(label_id)
            self.db.execute("DELETE FROM labels WHERE id = ?", (label_id,))
            self.update_label_names(members)

    def set_label(self, label_id, thread_id, included):
        with self.db:
            if included:
                self.db.execute("INSERT OR IGNORE INTO memberships VALUES (?, ?)", (thread_id, label_id))
            else:
                self.db.execute("DELETE FROM memberships WHERE thread_id = ? AND label_id = ?",
                                (thread_id, label_id))
            self.update_label_names([thread_id])

    def member_ids(self, label_id):
        return [row[0] for row in self.db.execute("SELECT thread_id FROM memberships WHERE label_id = ?",
                                                  (label_id,))]

    def update_label_names(self, thread_ids):
        self.db.executemany("""
            UPDATE threads SET label_names = coalesce((
                SELECT group_concat(name, char(10)) FROM (
                    SELECT l.name FROM labels l JOIN memberships m ON m.label_id = l.id
                    WHERE m.thread_id = threads.id ORDER BY l.normalized_name
                )
            ), '') WHERE id = ?
        """, ((thread_id,) for thread_id in thread_ids))

    @staticmethod
    def validated_name(value):
        name = value.strip()
        if not name:
            raise ValueError("Enter a name first.")
        return name, unicodedata.normalize("NFC", name).casefold()
