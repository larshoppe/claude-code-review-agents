#!/usr/bin/env bash
# Claude-Code-PostToolUse-Hook (Bash): startet nach einem Commit das
# Gesamt-Review in einem neuen Fenster, sobald die PLAN.md des Einzelprojekts
# komplett abgehakt ist. Solange noch Schritte offen sind, passiert nichts
# (kein Review nach einzelnen Schritten). Ablauf des Gesamt-Reviews: erst
# schreibt der test-writer fehlende Tests (nur unter tests/, abgesichert durch
# tests-only.sh über REVIEW_TESTS_ONLY=1), dann führt der test-runner die
# komplette Suite aus, dann prüft der reviewer alles, zuletzt folgt das
# Sicherheits-Audit des security-auditor.
#
# Projektstruktur:
#   <Projekt>/httpdocs/                  Code-Repo (ohne httpdocs: <Projekt> selbst)
#   <Projekt>/projects/<Einzel>/PLAN.md  Plan (meist eigenes Repo)
# Der Hook reagiert auf Commits im Code-Repo und im Plan-Repo. Bei mehreren
# Plänen gilt die zuletzt geänderte PLAN.md. Liegt PLAN.md direkt im
# committeten Repo (kein projects/-Aufbau), sind Plan- und Code-Repo identisch.
#
# Zustand: <Code-Repo>/.git/reviewer/<Einzelprojekt>.{checked,head}
#
# Abschalten pro Projekt: Zeile "Review: aus" in PLAN.md.
#
# Aufrufe von Hand:
#   review.sh --seed <Plan-Ordner>   aktuellen Stand als reviewt merken
#   REVIEW_DRY_RUN=1                          Startbefehl nur ausgeben

[ -n "$REVIEWER_SESSION" ] && exit 0

# Code-Repo zu einem Plan-Ordner bestimmen
code_for_plan() {
  local plan_dir=$1 root
  if [ "$(basename "$(dirname "$plan_dir")")" = projects ]; then
    root=$(dirname "$(dirname "$plan_dir")")
    if [ -e "$root/httpdocs/.git" ]; then echo "$root/httpdocs"; return; fi
    if [ -e "$root/.git" ]; then echo "$root"; return; fi
  fi
  git -C "$plan_dir" rev-parse --show-toplevel 2>/dev/null
}

seed=0
tests_only=""
plan_dir=""
code=""

if [ "$1" = "--seed" ]; then
  seed=1
  plan_dir=$(cd "$2" 2>/dev/null && pwd) || exit 1
  [ -f "$plan_dir/PLAN.md" ] || { echo "Keine PLAN.md in $2" >&2; exit 1; }
  code=$(code_for_plan "$plan_dir")
else
  input=$(cat)
  command=$(printf '%s' "$input" | jq -r '.tool_input.command // empty')
  cwd=$(printf '%s' "$input" | jq -r '.cwd // empty')

  # Nur nach git commit (auch in Ketten wie "git add -A && git commit ...")
  printf '%s' "$command" | grep -qE '(^|[;&|[:space:]])git([[:space:]]+-C[[:space:]]+[^[:space:]]+)?[[:space:]]+commit' || exit 0

  dir=${cwd:-$PWD}

  # Zielverzeichnis aus "git -C <pfad> commit" bzw. "cd <pfad> && ... git commit"
  p='("[^"]+"|'"'"'[^'"'"']+'"'"'|[^[:space:];&|]+)'
  re_c="git[[:space:]]+-C[[:space:]]+${p}[[:space:]]+commit"
  re_cd="(^|[;&|[:space:]])cd[[:space:]]+${p}[[:space:]]*(&&|;).*git.*commit"
  target=""
  if [[ $command =~ $re_c ]]; then
    target=${BASH_REMATCH[1]}
  elif [[ $command =~ $re_cd ]]; then
    target=${BASH_REMATCH[2]}
  fi
  if [ -n "$target" ]; then
    target=${target#[\"\']}
    target=${target%[\"\']}
    target=${target/#\~/$HOME}
    [[ $target = /* ]] || target="$dir/$target"
    [ -d "$target" ] && dir=$target
  fi

  commit_top=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)
  [ -z "$commit_top" ] && exit 0

  if [ -f "$commit_top/PLAN.md" ]; then
    # Commit im Plan-Repo (oder Repo mit eigener PLAN.md)
    plan_dir=$commit_top
    code=$(code_for_plan "$plan_dir")
  else
    # Commit im Code-Repo: Plan unter ../projects/*/ (httpdocs) bzw. ./projects/*/
    for pdir in "$(dirname "$commit_top")/projects" "$commit_top/projects"; do
      [ -d "$pdir" ] || continue
      # Projekt-Root mit eigenem httpdocs-Repo ist kein Code-Repo (Vagrant/Template)
      [ "$pdir" = "$commit_top/projects" ] && [ -e "$commit_top/httpdocs/.git" ] && continue
      newest=$(ls -t "$pdir"/*/PLAN.md 2>/dev/null | head -1)
      if [ -n "$newest" ]; then
        plan_dir=$(dirname "$newest")
        code=$commit_top
        break
      fi
    done
  fi
fi

[ -z "$plan_dir" ] || [ -z "$code" ] && exit 0
plan="$plan_dir/PLAN.md"

code_git=$(git -C "$code" rev-parse --absolute-git-dir 2>/dev/null) || exit 0
head=$(git -C "$code" rev-parse HEAD 2>/dev/null) || exit 0
state_dir="$code_git/reviewer"
key=$(basename "$plan_dir")
state_checked="$state_dir/$key.checked"   # bereits reviewte Checkbox-Zeilen
state_head="$state_dir/$key.head"         # Code-Commit des letzten Reviews

current=$(grep -E '^\s*[-*] \[[xX]\]' "$plan" | sed -E 's/^\s*[-*] \[[xX]\] *//')

if [ "$seed" = 1 ]; then
  mkdir -p "$state_dir"
  printf '%s\n' "$current" > "$state_checked"
  echo "$head" > "$state_head"
  echo "Seed: $plan -> $code ($(printf '%s' "$current" | grep -c .) Schritte als reviewt gemerkt)"
  exit 0
fi

# Opt-out: Zeile "Review: aus" (auch off/nein, Groß/klein egal, gern als
# HTML-Kommentar <!-- Review: aus -->) in PLAN.md -> kein Gesamt-Review.
grep -qiE '^\s*(<!--\s*)?review:\s*(aus|off|nein)\b' "$plan" && exit 0

# Review erst, wenn der Plan komplett abgearbeitet ist: bei offenen Schritten
# nichts tun (Zustand bleibt unverändert).
grep -qE '^\s*[-*] \[ \]' "$plan" && exit 0

# Neu abgehakte Schritte ermitteln (leer = dieser Stand wurde schon reviewt)
[ -z "$current" ] && exit 0
mkdir -p "$state_dir"
touch "$state_checked"
new_steps=$(printf '%s\n' "$current" | grep -Fxv -f "$state_checked")
[ -z "$new_steps" ] && exit 0

# Getrennte Repos: Plan abgehakt, aber seit dem letzten Review kein neuer
# Code-Commit -> auf den Code-Commit warten.
stored=$(cat "$state_head" 2>/dev/null)
[ "$code" != "$plan_dir" ] && [ "$stored" = "$head" ] && exit 0

# Basis für das Gesamt-Review: Stand des Codes beim Anlegen der PLAN.md
plan_base=""
if [ "$code" = "$plan_dir" ]; then
  plan_base=$(git -C "$code" log --diff-filter=A --format=%H -- PLAN.md | tail -1)
else
  ts=$(git -C "$plan_dir" log --diff-filter=A --format=%ct -- PLAN.md 2>/dev/null | tail -1)
  [ -n "$ts" ] && plan_base=$(git -C "$code" rev-list -1 --before="$ts" HEAD 2>/dev/null)
fi
[ -z "$plan_base" ] && plan_base=$(git -C "$code" rev-list --max-parents=0 HEAD | tail -1)

steps_list=$(printf '%s\n' "$new_steps" | sed 's/^/- /')

label="Gesamt"
tests_only=1
prompt="Der Plan ist vollständig abgehakt. Führe nacheinander vier Subagenten aus.
Plan: ${plan}
Code-Repo: ${code}
Seit dem letzten Review abgehakt:
${steps_list}

A. test-writer-Subagent: fehlende Tests für die neue Logik schreiben.
   Gib ihm NUR: den Pfad zu PLAN.md, das Code-Repo und für die Liste der geänderten
   Dateien den Befehl: git -C ${code} diff --name-only ${plan_base}..${head}
   Gib ihm KEINEN Diff-Inhalt und keine Beschreibung der Umsetzung – er testet gegen
   die Anforderung und liest nur Schnittstellen. Er schreibt nur unter tests/ und
   committet nichts.

B. Danach test-runner-Subagent: die komplette Test-Suite (inklusive der neuen Tests aus A)
   in der Vagrant-VM bzw. im Container ausführen, Fehlschläge zusammenfassen und die
   wahrscheinliche Ursache benennen. Er arbeitet nur lesend.

C. Danach reviewer-Subagent:
   1. Gesamt-Review der kompletten Umsetzung gegen PLAN.md: git -C ${code} diff ${plan_base}..${head}
      Jeden Schritt des Plans prüfen, dazu das Zusammenspiel der Schritte, die
      Vollständigkeit und offene Fragen in ${plan_dir}/PROGRESS.md.
   2. Die neuen, noch uncommitteten Tests aus A (git -C ${code} status --short) mitprüfen.
   Gib ihm die Berichte aus A und B mit. Er führt die Test-Suite NICHT noch einmal aus,
   sondern bewertet die Fehlschläge aus B (höchstens einzelne Tests gezielt nachstellen).

D. Zuletzt security-auditor-Subagent: Sicherheits-Audit der kompletten Umsetzung.
   Umfang: git -C ${code} diff ${plan_base}..${head} und der davon berührte eigene Code,
   dazu die Abhängigkeits-Prüfungen des Projekts (composer audit, drush pm:security usw.).
   Gib ihm die Sicherheits-Befunde des reviewer aus C mit, damit er sie vertieft statt
   wiederholt. Er arbeitet nur lesend und nur gegen die lokale Umgebung.

Gib am Ende alle vier Berichte aus: neue Tests (Dateien, offene Punkte), Testlauf
(Ergebnis, Fehlschläge mit Ursache), Review-Befunde und Sicherheits-Befunde, jeweils nach
Schweregrad sortiert. Ändere selbst nichts am Code. Berichte (z. B. als PDF) darfst du
auf Wunsch nach ~/Downloads/ schreiben, Zwischendateien nach /tmp/claude-$(id -u)/."

short=$(git -C "$code" rev-parse --short "$head")
title="Review ${label} ${short}: ${key}"
env_vars="REVIEWER_SESSION=1"
[ -n "$tests_only" ] && env_vars="$env_vars REVIEW_TESTS_ONLY=1"
cmd="cd $(printf '%q' "$code") && $env_vars claude $(printf '%q' "$prompt"); exec bash"

# Startweg bestimmen; ohne Terminal den Zustand NICHT sichern
if [ -n "$REVIEW_DRY_RUN" ]; then
  launcher=dry
elif [ -n "$TMUX" ] && command -v tmux >/dev/null; then
  launcher=tmux
elif command -v gnome-terminal >/dev/null; then
  launcher=gnome-terminal
elif command -v konsole >/dev/null; then
  launcher=konsole
elif command -v x-terminal-emulator >/dev/null; then
  launcher=x-terminal-emulator
else
  echo "Review fällig, aber kein Terminal gefunden: $cmd" >&2
  exit 0
fi

# Zustand vor dem Start sichern (verhindert Doppelstarts)
printf '%s\n' "$current" > "$state_checked"
echo "$head" > "$state_head"

case $launcher in
  dry)
    printf '%s\n---\n%s\n' "$title" "$cmd" ;;
  tmux)
    tmux new-window -d -n "rv-${short}" -c "$code" "bash -lc $(printf '%q' "$cmd")" ;;
  gnome-terminal)
    setsid gnome-terminal --title="$title" -- bash -lc "$cmd" >/dev/null 2>&1 & ;;
  konsole)
    setsid konsole -p tabtitle="$title" -e bash -lc "$cmd" >/dev/null 2>&1 & ;;
  x-terminal-emulator)
    setsid x-terminal-emulator -e bash -lc "$cmd" >/dev/null 2>&1 & ;;
esac

exit 0
