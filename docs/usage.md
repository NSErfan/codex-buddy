# Using Codex Buddy

[Back to setup](../README.md)

In the plugin view, click a group header to collapse or expand it; collapsed groups are remembered. Search results highlight matching text in the preview, with previous/next controls. Smart search also highlights related passages in lavender and labels them separately from text matches. If a semantic chunk cannot be mapped through Markdown formatting, its source message is marked as a related message instead.

Use the **•••** button on a chat or in its preview to archive, restore, or permanently delete it. Codex may also archive chats spawned by an archived chat, and permanently deletes spawned chats when their parent is deleted. Buddy asks for confirmation before archiving or deleting. These actions cannot change a chat while another Codex process holds its writer lock; Buddy shows an error and the chat stays unchanged.

Use **⌘-click** on chat rows to toggle individual chats, or **Shift-click** to select the range from the last clicked chat. **⌘⇧-click** adds a range to the existing selection. Ranges follow the current list order and skip collapsed groups. These gestures enter selection mode automatically; while selecting, a plain row click also toggles that chat. You can also choose **Select** above the list to use checkboxes. **Select all results** includes the current search/filter results, even in collapsed groups; each group also has its own checkbox. **Actions…** can archive active chats, restore archived chats, permanently delete chats, or add/remove a tag or collection. Archive and delete show the affected count before confirmation. Actions run one chat at a time with progress and a completion summary; failures are listed individually and remain selected if still in the results. **Stop remaining** (or **Escape** during a batch) finishes the current request, then leaves unattempted chats selected. Changing search text, search mode, or filters clears selection; grouping, sorting, and refresh preserve selected chats that remain in the results. **⌘A** (or **Ctrl+A**) from the list selects all results; **Escape** or **Done** exits selection mode.

Conversation previews render Markdown headings, lists, tasks, quotes, tables, links, and code. The bundled Marked 13.0.3 lexer is MIT-licensed (see [upstream notices](../Sources/CodexBuddyPlugin/Resources/marked-LICENSE.md)). A DOM renderer keeps raw HTML inert, restricts link schemes, and shows images as links without fetching them automatically.

## Use

- **Smart** search combines exact keyword matches with related titles and conversation passages. **Keyword** searches only the words you enter. Meaning search currently works best in English.
- Search titles, user messages, assistant answers, tags, and collection names. Words use prefix matching; quotes find a phrase, such as `"audio routing"`.
- **⌘K** or **⌘F** focuses search. **↑ / ↓** browses results. **Return** from search opens the selected chat in Codex. On a chat row, **Return** previews it normally or toggles it in selection mode; in selection mode, **Space** also toggles a focused row or checkbox. **⌘Return** opens the focused chat from the list, or the previewed chat elsewhere.
- Add tags and collections in the sidebar. Use the plus controls in the preview to assign them. A chat can belong to several collections.
- Use **Group** above the chat list to group by **Folder**, **Project**, or **Day**, or choose **None**. Folder uses the chat’s exact working directory; Project uses Codex’s project assignments and configured roots, falling back to the working folder when no project metadata is available. Pinned Codex projects appear first with a pin marker in Project grouping. Explicitly projectless chats stay under No project.
- Use **Sort** to choose **Date created** or **Last updated**, then **Ascending** (oldest first) or **Descending** (newest first). **Recommended** keeps newest-first browsing and search relevance. Day groups use the selected date field, or last updated under Recommended, in your local time zone. They label today and yesterday by name and use weekday names for the rest of the last seven calendar days. The plugin uses the same labels for dates throughout its chat list and shows the model and reasoning effort in every grouping when available. Day-grouped rows also show the time and project. Model settings reflect the current configuration or the latest persisted values, rather than per-turn usage. Folder and project groups are alphabetical, with date sorting applied within each group. Grouping and sorting preferences persist between launches.
- Right-click a tag or collection to rename or remove it. Removing organization never removes the conversation.
- Use the refresh button to refresh chats. Refresh also runs on launch and once a minute while the plugin view is visible.

The initial history index builds in the background; titles are searchable as soon as discovery finishes. Existing cached history remains searchable while refreshing. Recent means the last seven days. All chats excludes archived chats; Archived and tag/collection filters can retrieve them.

## Linked Jira tickets and pull requests

Chat rows show compact **Jira** and **Pull request** links with their identifiers and states. The preview aligns their full titles, identifiers, and states, and shows the Jira assignee. Model and reasoning effort appear in both the row and preview when available. Click a link to open the item. Hover for its full details and association source. The pencil button opens **Linked work**, where Jira and PR links each support **Automatic**, **Manual**, or **Hidden**. Manual choices persist across refreshes and launches; switching back to Automatic restores detection. Paste a complete Jira URL when the chat does not identify a unique Jira site.

Automatic detection prefers Codex's explicit PR attachments, then an unambiguous PR URL in the chat title or first explicit user request. Jira comes from an identifiable ticket in the chat title or a single primary ticket linked by the selected PR. Ordinary conversation mentions and ambiguous references remain suggestions in the editor. Buddy does not guess a ticket's Jira site or treat every mentioned link as an association.

```mermaid
flowchart LR
    Chat[Chat attachments, title, and messages] --> Detect[Detect associated work]
    PR[PR title, branch, and Jira links] --> Detect
    Manual[Manual override] --> Choice[Selected links]
    Detect --> Choice
    Choice --> Metadata[Read Jira and GitHub metadata]
    Metadata --> Header[Chat header]
```

Live GitHub metadata requires an authenticated local `gh` CLI. Live Jira metadata requires an authenticated local `twg` CLI with access to the ticket’s site. Both integrations are optional; links can still open in your browser when the corresponding CLI is unavailable. Buddy uses their existing logins and runs read-only commands; it does not store credentials or modify Jira or GitHub. GitHub PR URLs currently support `github.com`. Explicit PR attachments require a Codex CLI exposing `thread/attachment/list` (verified with 0.167.2); title/message detection still works if that method is unavailable.

Only visible chats and the selected preview request metadata. Reads run in the background with bounded concurrency, shared caching, and a five-minute freshness window. Refresh requests a new lookup for visible items. If a service is unavailable, saved details remain visible with a refresh warning; link controls and chat search continue to work. Associations, manual choices, and metadata are stored separately in `~/Library/Application Support/Codex Buddy/work.sqlite`.

## Data boundaries

```mermaid
flowchart LR
    Codex[Local Codex history] --> Reader[CodexAppServer]
    Reader --> Library[LibraryDatabase]
    Library --> UI[Plugin library]
    UI -->|codex://threads/ID| Desktop[Codex desktop]
```

Buddy stores its own database at `~/Library/Application Support/Codex Buddy/library.sqlite`. It contains the local message cache, search index, tags, and collections. Buddy performs embedding inference on this Mac. Conversation text and queries are never sent to an embedding service. Smart search downloads only public model files from Hugging Face. The Codex helper uses the existing Codex configuration. When an authenticated metadata integration is available, Buddy passes the linked item’s identifier to the matching CLI to look it up. The databases are unencrypted; keep the database directory private. Follow the [uninstall steps](../README.md#uninstall-and-clear-local-data) to remove Buddy’s cached data.

Buddy reads Codex conversations through history methods and uses `useStateDbOnly: true` when listing. The plugin can also request archive, restore, and deletion when the user chooses those actions; it never requests start, resume, or rename, and does not edit Codex’s internal SQLite files. Deleting a chat removes that selected chat from Buddy’s local search indexes and label memberships. Missing chats, including any affected spawned chats, are hidden on refresh; Buddy retains their cached data under its existing missing-chat policy. The search index includes user/assistant text, excluding tool output and reasoning items. Project grouping additionally reads `.codex-global-state.json` under `CODEX_HOME` (or `~/.codex`) for desktop project names, assignments, roots, and pins. This is internal, version-dependent desktop metadata; missing or unreadable state does not prevent chat search, and Buddy never writes it. Project metadata refreshes with the chat library.

## Integration and scope

The reader checks `/opt/homebrew/bin/codex`, `/usr/local/bin/codex`, then the desktop app’s bundled helper. For the setup verified here, use Codex CLI 0.167.2. A CLI available only through your shell’s `PATH` may not be picked up by the desktop plugin. The installed bundled helper at 0.144.2 could list chats but could not read their newer paginated history. Update the Codex CLI if history indexing reports a compatibility error.

The helper inherits `CODEX_HOME` when set; otherwise it uses Codex’s default configuration. `CodexAppServer` also accepts explicit executable and home URLs for embedding/tests. The plugin is scoped to one local Codex history source. Remote hosts, regular ChatGPT chats, native custom-section synchronization, writing project organization back to Codex, and login-at-launch are outside this first version.

## Local semantic search

The retrieval part of RAG is sufficient here: the plugin finds existing conversations and shows their text, without generating answers. It uses [all-MiniLM-L6-v2](https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2), a 384-dimensional English sentence embedding model, with attention-masked mean pooling and normalized cosine similarity. Native inference uses [swift-embeddings](https://github.com/jkrukowski/swift-embeddings) 0.0.16 and [swift-transformers](https://github.com/huggingface/swift-transformers) 0.1.20.

```mermaid
flowchart LR
    History[Titles and messages] --> Chunks[Overlapping passages]
    Chunks --> Model[Local MiniLM]
    Model --> Vectors[Semantic SQLite index]
    Query --> Model
    Query --> FTS[Keyword index]
    Vectors --> Results[Filtered chats and excerpts]
    FTS --> Results
```

Titles and complete user/assistant text are split into short overlapping passages, with no conversation-length cap. Unchanged passages reuse persisted vectors. Tags, collections, and archive filters apply to both retrieval paths. Under Recommended sorting, keyword hits preserve their full-text ranking; related matches follow in cosine order with a prototype threshold of 0.40. Quoted searches stay exact. Similarity is a ranking signal, not a probability of relevance.

Files stay under `~/Library/Application Support/Codex Buddy/`:

- `library.sqlite`: text cache, keyword index, tags, and collections.
- `semantic.sqlite`: passage vectors, model identity, and content fingerprints.
- `work.sqlite`: Jira/PR associations, manual choices, and cached metadata.
- `Models/all-MiniLM-L6-v2/`: pinned public model and tokenizer files. Weights are SHA-256 verified. Once cached, inference works offline.

Model preparation and indexing run in the background. Keyword search remains available throughout, and the plugin displays indexing progress. A missing model needs a working connection for its initial download. Models are not included in Git. Set `CODEX_BUDDY_LIBRARY_DIR` in the plugin process environment to move the SQLite databases to a different directory. The model cache keeps its default location.

`TextEmbedder` is the provider boundary for future models; a changed model identity isolates its vectors. The UI receives `ThreadSearchResult` with the original matching passage and match kind. No generated summaries are stored or required.
