# Preparing to make the repository public

- [ ] Confirm `main` passes [CI](../.github/workflows/ci.yml) and that the [README install steps](../README.md#install-from-source) still match the current Codex CLI.
- [ ] Review every branch and tag on GitHub, plus issues, pull requests, release assets, and Actions logs for private data. GitHub exposes existing Actions history and logs on a [visibility change](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility#making-a-repository-public).
- [ ] Confirm the public project name and artwork against the [OpenAI brand guidelines](https://openai.com/brand/). Keep the independent-project disclosure in the README.
- [ ] Publish source first. Before distributing prebuilt binaries, bundle the required [third-party licenses and notices](../THIRD_PARTY_NOTICES.md), and verify signing, notarization, and supported Mac architectures.
- [ ] Change visibility under **Settings → General → Danger Zone**. Afterward, [enable private vulnerability reporting](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository) and confirm the README, license, and CI are visible while signed out.
