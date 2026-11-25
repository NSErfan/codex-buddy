# Contributing to Codex Buddy

## Report a problem

Open a GitHub issue for bugs or feature requests. Include what you expected, what happened, and enough steps to reproduce it. For bugs, include the macOS version, `codex --version`, and the plugin version or commit.

Use a synthetic chat when possible. Leave out real chat history, database files, credentials, private work links, and screenshots with personal data. Report vulnerabilities through the [security policy](SECURITY.md).

## Submit a change

1. Build the plugin using the [setup instructions](README.md#install-from-source).
2. Keep the pull request focused. Describe the behavior that changed and how you checked it.
3. Run the default checks. Use Node 22 or later for the UI suite.

```sh
swift test --force-resolved-versions
node --test Tests/PluginUITests/*.js
./script/build_plugin.sh --force-resolved-versions
```

The default tests use fixtures. Live history, work metadata, and model checks are [opt-in](docs/development.md#validation). For changes to installation or the linked work UI, also exercise the local plugin with synthetic data and describe that check in the pull request.

Maintainers: see the [public launch checklist](docs/public-launch.md) before changing repository visibility or distributing binaries.
