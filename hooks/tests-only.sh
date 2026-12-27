#!/usr/bin/env bash
# Claude-Code-PreToolUse-Hook (Write|Edit|NotebookEdit): sperrt in Sitzungen mit
# REVIEW_TESTS_ONLY=1 jedes Schreiben außerhalb eines tests/-Verzeichnisses.
# review.sh setzt die Variable für das Gesamt-Review-Fenster, in dem
# der test-writer läuft. In allen anderen Sitzungen tut der Hook nichts.

[ -z "$REVIEW_TESTS_ONLY" ] && exit 0

input=$(cat)
path=$(printf '%s' "$input" | jq -r '.tool_input.file_path // .tool_input.notebook_path // empty')
cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')
[ -z "$path" ] && exit 0

[[ $path = /* ]] || path="${cwd:-$PWD}/$path"
path=$(realpath -m -- "$path")

case $path in
  */tests/*) exit 0 ;;
esac

# Berichte nach ~/Downloads/ (beliebige Dateien, z. B. HTML/Markdown als
# Zwischenstufe fürs PDF) und Zwischendateien im Claude-Temp-Ordner.
downloads=$(realpath -m -- "$HOME/Downloads")
tmpdir=$(realpath -m -- "/tmp/claude-$(id -u)")
case $path in
  "$downloads"/*|"$tmpdir"/*) exit 0 ;;
esac

echo "Gesperrt: In dieser Review-Sitzung darf nur unter tests/ geschrieben werden ($path). Nötige Änderung stattdessen im Bericht melden." >&2
exit 2
