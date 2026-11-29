CREATE TABLE IF NOT EXISTS threads (
    id TEXT PRIMARY KEY, title TEXT NOT NULL, preview TEXT NOT NULL, cwd TEXT NOT NULL,
    created_at REAL NOT NULL, updated_at REAL NOT NULL, archived INTEGER NOT NULL DEFAULT 0,
    available INTEGER NOT NULL DEFAULT 1, indexed_at REAL, project_id TEXT,
    project_assignment_known INTEGER NOT NULL DEFAULT 0, model TEXT, reasoning_effort TEXT,
    body TEXT NOT NULL DEFAULT '', label_names TEXT NOT NULL DEFAULT '', messages_json TEXT NOT NULL DEFAULT '[]'
);

CREATE INDEX IF NOT EXISTS threads_recency ON threads (available, archived, updated_at DESC);

CREATE TABLE IF NOT EXISTS labels (
    id TEXT PRIMARY KEY, name TEXT NOT NULL, normalized_name TEXT NOT NULL,
    kind TEXT NOT NULL CHECK (kind IN ('tag', 'collection')), UNIQUE (kind, normalized_name)
);

CREATE TABLE IF NOT EXISTS memberships (
    thread_id TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
    label_id TEXT NOT NULL REFERENCES labels(id) ON DELETE CASCADE,
    PRIMARY KEY (thread_id, label_id)
);

CREATE INDEX IF NOT EXISTS memberships_label ON memberships (label_id, thread_id);

CREATE VIRTUAL TABLE IF NOT EXISTS thread_search USING fts5 (
    title, preview, body, label_names, content = 'threads', content_rowid = 'rowid',
    tokenize = 'unicode61 remove_diacritics 2', prefix = '2 3 4'
);

CREATE TRIGGER IF NOT EXISTS threads_insert AFTER INSERT ON threads BEGIN
    INSERT INTO thread_search (rowid, title, preview, body, label_names)
    VALUES (new.rowid, new.title, new.preview, new.body, new.label_names);
END;

CREATE TRIGGER IF NOT EXISTS threads_delete AFTER DELETE ON threads BEGIN
    INSERT INTO thread_search (thread_search, rowid, title, preview, body, label_names)
    VALUES ('delete', old.rowid, old.title, old.preview, old.body, old.label_names);
END;

CREATE TRIGGER IF NOT EXISTS threads_update AFTER UPDATE OF title, preview, body, label_names ON threads
WHEN old.title != new.title OR old.preview != new.preview OR old.body != new.body OR old.label_names != new.label_names BEGIN
    INSERT INTO thread_search (thread_search, rowid, title, preview, body, label_names)
    VALUES ('delete', old.rowid, old.title, old.preview, old.body, old.label_names);
    INSERT INTO thread_search (rowid, title, preview, body, label_names)
    VALUES (new.rowid, new.title, new.preview, new.body, new.label_names);
END;
