"""Local MiniLM embeddings and the hybrid-passage search index."""

from collections import OrderedDict
import hashlib
from pathlib import Path
import tempfile
import threading
from urllib.request import urlopen

from library_db import connect


REVISION = "855bcf54d21334332f75db10bdd48970ff0ef547"
WEIGHTS = "6fd5d72fe4589f189f8ebc006442dbb529bb7ce38f8082112682524616046452"
FILES = {
    "tokenizer.json": "be50c3628f2bf5bb5e3a7f17b1f74611b2561a3a27eeab05e5aa30f411572037",
    "onnx/model.onnx": WEIGHTS,
}
MODEL = f"all-MiniLM-L6-v2-onnx:{WEIGHTS}"
DIMENSION = 384
NEWLINES = set("\n\r\v\f\x85\u2028\u2029")


def checksum(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def model_file(directory, remote, digest, stop):
    destination = directory / Path(remote).name
    if destination.is_file() and checksum(destination) == digest:
        return destination
    url = f"https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2/resolve/{REVISION}/{remote}"
    display = "Couldn’t prepare Smart search. Check your connection and refresh."
    temporary = None
    try:
        with urlopen(url, timeout=25) as source, tempfile.NamedTemporaryFile(
            dir=directory, suffix=".download", delete=False
        ) as file:
            temporary = Path(file.name)
            hasher = hashlib.sha256()
            while data := source.read(1024 * 1024):
                if stop.is_set():
                    raise RuntimeError("Model download stopped.")
                hasher.update(data)
                file.write(data)
        if hasher.hexdigest() != digest:
            raise RuntimeError("The MiniLM model files did not match the expected SHA-256 checksums.")
        temporary.replace(destination)
    except OSError as error:
        raise RuntimeError(display) from error
    finally:
        if temporary:
            temporary.unlink(missing_ok=True)
    return destination


class Embedder:
    def __init__(self, directory):
        self.directory = directory
        self.session = None
        self.stop = threading.Event()
        self.query_cache = OrderedDict()
        self.cache_lock = threading.Lock()

    def prepare(self):
        if self.session is not None:
            return
        import numpy
        import onnxruntime
        from tokenizers import Tokenizer

        self.directory.mkdir(parents=True, exist_ok=True)
        files = {name: model_file(self.directory, name, digest, self.stop)
                 for name, digest in FILES.items()}
        tokenizer = Tokenizer.from_file(str(files["tokenizer.json"]))
        tokenizer.enable_padding(pad_to_multiple_of=32)
        tokenizer.enable_truncation(max_length=256)
        options = onnxruntime.SessionOptions()
        options.intra_op_num_threads = 2
        options.inter_op_num_threads = 1
        session = onnxruntime.InferenceSession(str(files["onnx/model.onnx"]), sess_options=options,
                                               providers=["CPUExecutionProvider"])
        self.np = numpy
        self.tokenizer = tokenizer
        self.session = session

    def embed(self, texts):
        np = self.np
        encodings = self.tokenizer.encode_batch(texts)
        mask = np.array([item.attention_mask for item in encodings], dtype=np.int64)
        feed = {
            "input_ids": np.array([item.ids for item in encodings], dtype=np.int64),
            "attention_mask": mask,
            "token_type_ids": np.array([item.type_ids for item in encodings], dtype=np.int64),
        }
        hidden = self.session.run(None, {node.name: feed[node.name] for node in self.session.get_inputs()})[0]
        attention = mask.astype(np.float32)[..., None]
        mean = (hidden * attention).sum(axis=1) / attention.sum(axis=1)
        vectors = mean / np.linalg.norm(mean, axis=1, keepdims=True)
        if vectors.shape != (len(texts), DIMENSION) or not np.isfinite(vectors).all():
            raise RuntimeError("The MiniLM model returned invalid embeddings.")
        return vectors.astype("<f4")

    def query(self, text):
        with self.cache_lock:
            if text in self.query_cache:
                self.query_cache.move_to_end(text)
                return self.query_cache[text]
        vector = self.embed([text])[0]
        with self.cache_lock:
            self.query_cache[text] = vector
            if len(self.query_cache) > 10:
                self.query_cache.popitem(last=False)
        return vector

    def score(self, query, rows):
        vector = self.query(query)
        np = self.np
        scores = []
        for offset in range(0, len(rows), 1024):
            batch = rows[offset:offset + 1024]
            matrix = np.frombuffer(b"".join(row["vector"] for row in batch), dtype="<f4").reshape(-1, DIMENSION)
            for row, score in zip(batch, matrix @ vector, strict=True):
                if score >= 0.40:
                    scores.append((float(score), row))
        return sorted(scores, key=lambda match: (
            -match[0], match[1]["thread_id"], match[1]["kind"] != "title", match[1]["passage_id"],
        ))


def chunks(text, kind, source_id):
    import regex

    characters = regex.findall(r"\X", text.strip())
    start = 0
    while start < len(characters):
        end = min(start + 200, len(characters))
        if end < len(characters):
            search = range(end - 1, start + 99, -1)
            boundary = next((index for index in search if
                             any(char in NEWLINES for char in characters[index])
                             or characters[index] in "。！？"
                             or (characters[index] in ".!?" and characters[index + 1].isspace())), None)
            if boundary is None:
                boundary = next((index for index in search if characters[index].isspace()), None)
            if boundary is not None:
                end = boundary + 1
        passage = "".join(characters[start:end]).strip()
        if passage:
            yield f"{source_id}:{start}", kind, passage
        if end == len(characters):
            break
        start = end - 40


def passages(thread, messages):
    thread_id = thread["id"]
    yield from chunks(thread["title"], "title", f"{thread_id}:title")
    seen = set()
    for index, message in enumerate(messages):
        text = message["text"].strip()
        if text and text not in seen:
            seen.add(text)
            yield from chunks(text, "message", f"{thread_id}:message:{index}:{message['id']}")
    if not seen:
        yield from chunks(thread["preview"], "message", f"{thread_id}:preview")


class SemanticIndex:
    def __init__(self, path):
        self.db = connect(path)
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS windows_semantic_threads (
                thread_id TEXT PRIMARY KEY, model TEXT NOT NULL, fingerprint TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS windows_semantic_passages (
                thread_id TEXT NOT NULL REFERENCES windows_semantic_threads(thread_id) ON DELETE CASCADE,
                passage_id TEXT NOT NULL, kind TEXT NOT NULL, text TEXT NOT NULL, vector BLOB NOT NULL,
                PRIMARY KEY (thread_id, passage_id)
            );
        """)

    def prior(self, thread_id):
        previous = self.db.execute("""
            SELECT fingerprint FROM windows_semantic_threads WHERE thread_id = ? AND model = ?
        """, (thread_id, MODEL)).fetchone()
        if not previous:
            return None, {}
        vectors = self.db.execute("""
            SELECT text, vector FROM windows_semantic_passages WHERE thread_id = ? AND length(vector) = ?
        """, (thread_id, DIMENSION * 4))
        return previous["fingerprint"], {row["text"]: row["vector"] for row in vectors}

    def replace(self, thread_id, fingerprint, records, vectors):
        with self.db:
            self.db.execute("""
                INSERT INTO windows_semantic_threads VALUES (?, ?, ?)
                ON CONFLICT(thread_id) DO UPDATE SET model = excluded.model, fingerprint = excluded.fingerprint
            """, (thread_id, MODEL, fingerprint))
            self.db.execute("DELETE FROM windows_semantic_passages WHERE thread_id = ?", (thread_id,))
            self.db.executemany("INSERT INTO windows_semantic_passages VALUES (?, ?, ?, ?, ?)",
                                ((thread_id, passage_id, kind, text, vectors[text])
                                 for passage_id, kind, text in records))

    def remove(self, thread_id):
        with self.db:
            self.db.execute("DELETE FROM windows_semantic_threads WHERE thread_id = ?", (thread_id,))

    def get(self, allowed):
        records = []
        ids = list(allowed)
        for offset in range(0, len(ids), 500):
            batch = ids[offset:offset + 500]
            placeholders = ", ".join("?" for _ in batch)
            records.extend(self.db.execute(f"""
                SELECT p.* FROM windows_semantic_passages p
                JOIN windows_semantic_threads t ON t.thread_id = p.thread_id
                WHERE t.model = ? AND length(p.vector) = ? AND p.thread_id IN ({placeholders})
            """, (MODEL, DIMENSION * 4, *batch)))
        return records


def fingerprint(records):
    digest = hashlib.sha256()
    digest.update(b"conversation-chunker-v1")
    for record in records:
        for value in record:
            data = value.encode("utf-8")
            digest.update(len(data).to_bytes(8, "big"))
            digest.update(data)
    return digest.hexdigest()
