#!/bin/sh
set -eu

buddy_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
plugin_bin="$buddy_root/PluginMarketplace/codex-buddy/bin"

cd "$buddy_root"
plugin_configuration_set=false
for argument in "$@"; do
    case "$argument" in
        -c|--configuration|--configuration=*) plugin_configuration_set=true ;;
    esac
done
if [ "$plugin_configuration_set" = false ]; then
    set -- --configuration release "$@"
fi
swift build "$@" --product CodexBuddyPlugin
build_bin=$(swift build "$@" --show-bin-path)
mkdir -p "$plugin_bin"
mkdir -p "$buddy_root/PluginMarketplace/codex-buddy/assets"
cp "$buddy_root/Sources/CodexBuddyPlugin/Resources/icon.svg" "$buddy_root/PluginMarketplace/codex-buddy/assets/icon.svg"
cp "$build_bin/CodexBuddyPlugin" "$plugin_bin/CodexBuddyPlugin"
rm -rf "$plugin_bin/CodexBuddy_CodexBuddyPlugin.bundle"
cp -R "$build_bin/CodexBuddy_CodexBuddyPlugin.bundle" "$plugin_bin/"
