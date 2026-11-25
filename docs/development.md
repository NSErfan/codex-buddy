# Developing Codex Buddy

## Code organization

- `CodexBuddyCore/Services`: source contract, app-server adapter, transport, history parsing.
- `CodexBuddyCore/Stores`: SQLite persistence, full-text indexing, query translation.
- `CodexBuddyCore/Models`: framework-independent chat and organizer values.
- `CodexBuddyPlugin`: MCP server, library orchestration, and plugin view resources.
- `PluginMarketplace`: local marketplace and plugin manifests.

Source adapters conform to `ThreadSource`; search and organization do not depend on the app-server protocol. Before adding a second host/account, expand persisted identity to include the source as well as thread ID.

## Validation

```sh
swift test --force-resolved-versions
node --test Tests/PluginUITests/*.js
```

Tests cover incremental vector persistence, chunk coverage, hybrid retrieval, model failure fallback, full-text search, punctuation and phrases, persistence across reopen, tag/collection filters, history replacement, missing-thread reconciliation, transport framing, cancellation, and history pagination. Organization tests cover grouping, date sorting in both directions, local day boundaries, project assignments and pins, and project schema migration. Plugin UI tests cover chat actions, loading, error handling, and grouped results. Live history verification is opt-in; see [`CodexAppServerTests.swift`](../Tests/CodexBuddyCoreTests/CodexAppServerTests.swift) for its environment variables.

Linked-work tests cover URL validation, detection confidence, override persistence, ambiguous mentions, stale metadata, request deduplication, and late-response protection. [`WorkMetadataLiveTests.swift`](../Tests/CodexBuddyCoreTests/WorkMetadataLiveTests.swift) optionally reads real items when `CODEX_BUDDY_LIVE_JIRA_URL` and/or `CODEX_BUDDY_LIVE_PR_URL` are set; no Jira or GitHub writes are performed.

For opt-in real-model ranking validation, point to an already downloaded model (this test never downloads):

```sh
CODEX_BUDDY_MODEL_DIR="$HOME/Library/Application Support/Codex Buddy/Models/all-MiniLM-L6-v2" swift test --filter MiniLMEmbedderTests
```

References: [Codex app-server](https://learn.chatgpt.com/docs/app-server), [thread deep links](https://learn.chatgpt.com/docs/reference/commands#deep-links).

The [CI workflow](../.github/workflows/ci.yml) uses Xcode 26.3 and Node 22, runs the default test suites, and builds the release plugin. It does not require signing, a Codex login, or live credentials. Use `./script/build_plugin.sh -c debug` for a development build.

The sidebar icon is advertised by the MCP server. Keep `Sources/CodexBuddyPlugin/Resources/icon.svg` as the source of truth; the build script copies it into the marketplace listing. After changing the UI resources, reinstall and restart the desktop app so its plugin process loads the new copy.
