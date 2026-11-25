# Codex Buddy

Find a conversation you had in Codex without remembering exactly what you called it. Codex Buddy is a macOS desktop plugin that searches your local Codex history and lets you organize it with tags and collections.

- **Find chats by word or meaning.** Search titles and messages, then preview the matching passage before opening the chat in Codex.
- **Organize your library.** Group chats by project, folder, or day. Tag, archive, or restore several chats at once.
- **See related work.** Detect or attach Jira issues and GitHub pull requests.

Codex Buddy is an independent project. It is not affiliated with or endorsed by OpenAI.

## Install from source

You need macOS 14 or later (macOS 15 or later for Smart search), Xcode 26 or a Swift 6.2+ toolchain, the Codex desktop app, and the Codex CLI. The local marketplace install was tested with Codex CLI 0.167.2. GitHub and Jira integrations are optional.

```sh
git clone https://github.com/NSErfan/codex-buddy.git
cd codex-buddy
./script/build_plugin.sh --force-resolved-versions
codex plugin marketplace add "$(pwd)/PluginMarketplace"
codex plugin add codex-buddy@codex-buddy-local
```

Restart the desktop app and open **Codex Buddy**. The first build fetches the pinned Swift packages. The plugin is built for the Mac you compile on. To update, pull the source, rerun the build and plugin add commands, and restart the desktop app.

If chats don't load, check that a compatible CLI is installed at `/opt/homebrew/bin/codex` or `/usr/local/bin/codex`. If neither is present, Buddy tries the helper in `/Applications/Codex.app`. See the [usage guide](docs/usage.md#integration-and-scope) for compatibility details.

## Where your data goes

Buddy caches conversation text, search indexes, tags, collections, and linked work in unencrypted SQLite databases on your Mac. Keyword search works without a model. Smart search downloads about 91 MB of public model files from Hugging Face, then computes embeddings locally. Optional linked work lookups use your existing `gh` or `twg` login and send the relevant PR or Jira identifier to that provider.

```mermaid
flowchart LR
    A[Local Codex history] --> B[Local SQLite indexes]
    C[Public MiniLM model download] --> D[Local embedding inference]
    D --> B
    B --> E[Search and chat preview]
    E -->|Open selected chat| F[Codex desktop]
```

The plugin can archive, restore, or permanently delete Codex chats when you choose those actions. Deleting a parent chat can also delete its spawned chats. See the [usage guide](docs/usage.md#data-boundaries) for what the plugin reads, writes, and retains.

### Uninstall and clear local data

Quit Codex, then run:

```sh
codex plugin remove codex-buddy@codex-buddy-local
codex plugin marketplace remove codex-buddy-local
```

To clear Buddy’s indexes, organization, and model cache, move `~/Library/Application Support/Codex Buddy/` to the Trash. If you set `CODEX_BUDDY_LIBRARY_DIR`, remove that database directory too. This does not delete your original Codex chats.

## Contribute

Read the [usage guide](docs/usage.md), [development guide](docs/development.md), and [contribution guidelines](CONTRIBUTING.md). For security issues, see the [security policy](SECURITY.md).

Codex Buddy is available under the [MIT License](LICENSE). [Third-party components](THIRD_PARTY_NOTICES.md) have their own terms.
