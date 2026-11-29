# Codex Buddy for Windows 11

This Windows 11 x64 port of the MIT-licensed Codex Buddy plugin reuses the original library interface inside Codex desktop. It supports keyword and local Smart search, conversation previews, tags and collections, grouping and sorting, bulk actions, and linked Jira and GitHub work.

## Install the release ZIP

1. Install or update the Codex desktop app for Windows.
2. Extract the full release ZIP to a permanent folder. Open PowerShell in the extracted `Codex-Buddy-Windows-x64` folder.
3. Run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install-CodexBuddy.ps1`. This execution policy applies to that PowerShell process.
4. Restart Codex desktop. Open **Codex Buddy** from the sidebar.

Keep the extracted folder available for the local marketplace. Installing the release ZIP does not require a separate Python installation.

The plugin prefers the helper in the Microsoft Store installation of Codex. It can also find native Codex on PATH or under the npm installation. Set `CODEX_BUDDY_CODEX_EXE` to a full native `codex.exe` path before starting Codex desktop to override discovery. For installation only, the script accepts `-CodexExe` as well.

Use **Ctrl+K** or **Ctrl+F** to focus search, **Ctrl+Enter** to open the selected chat and **Ctrl-click** or **Shift-click** to select multiple chats. For the rest of the controls, see the [usage guide](https://github.com/krunchontu/codex-buddy/blob/main/docs/usage.md).

## Smart search and local data

Keyword search is available while history indexes. The first Smart search setup downloads about 91 MB of public, checksum-verified MiniLM files from Hugging Face. Smart search computes embeddings locally using ONNX Runtime. A failed model download leaves keyword search available. Use **Refresh** to retry.

Buddy stores its cache under `%LOCALAPPDATA%\Codex Buddy`, including the chat index, tags, collections, linked work and model cache. The SQLite databases are unencrypted. Set `CODEX_BUDDY_LIBRARY_DIR` before starting Codex to relocate the databases. This does not move the model cache.

Optional GitHub and Jira metadata use the existing authenticated native `gh` and `twg` executables on PATH. When those executables are unavailable, Buddy can still show links and open them in the browser.

## Build from source

On Windows 11 x64 with Python 3.13 x64 installed, run the following from the repository root.

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\script\build_windows.ps1
~~~

The build writes `dist\Codex-Buddy-Windows-x64.zip`. The Windows build packages the same HTML, CSS, JavaScript, and artwork used on macOS. Model data is downloaded by the plugin on demand.

## Uninstall

Run these commands with the same Codex executable used by the installer. If `codex` is not on PATH, use the desktop app’s bundled `codex.exe`.

~~~powershell
codex plugin remove codex-buddy@codex-buddy-local
codex plugin marketplace remove codex-buddy-local
~~~

Restart Codex. To clear the cached library separately, remove the Buddy cache directory. This does not delete the original Codex chats.
