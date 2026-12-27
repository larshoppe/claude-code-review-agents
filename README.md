# Claude-Code-Agenten für Tests, Review und Sicherheits-Audit

*Four Claude Code subagents and two hooks that review a finished plan automatically: write missing tests, run the suite, review the code, audit security. Focused on Drupal, Symfony/PHP, Shopware and WordPress. Prompts and documentation are in German.*

Sind in der `PLAN.md` eines Projekts alle Schritte abgehakt und committet, öffnet ein Hook ein neues Terminal-Fenster. Dort arbeiten vier Subagenten nacheinander:

| Agent | Aufgabe | Schreibt |
|---|---|---|
| `test-writer` | schreibt fehlende Tests gegen die Anforderung, nicht gegen den Code | nur unter `tests/` |
| `test-runner` | führt die komplette Suite aus und nennt wahrscheinliche Ursachen | nichts |
| `reviewer` | prüft die Umsetzung gegen den Plan | nichts |
| `security-auditor` | verfolgt Eingaben bis zur Senke, prüft Abhängigkeiten | nichts |

Rote Tests gelten als Befund und werden nicht an den Code angepasst. Der `test-writer` bekommt bewusst keinen Diff zu sehen, nur Plan und Schnittstellen.

## Voraussetzungen

- [Claude Code](https://claude.com/claude-code)
- `bash`, `git`, `jq` und GNU-Werkzeuge (entwickelt unter Ubuntu)
- `tmux`, GNOME Terminal, Konsole oder `x-terminal-emulator`

## Installation

```bash
mkdir -p ~/.claude/agents ~/.claude/hooks
cp -i agents/*.md ~/.claude/agents/
cp -i hooks/*.sh ~/.claude/hooks/
chmod +x ~/.claude/hooks/review.sh ~/.claude/hooks/tests-only.sh
```

Danach den Abschnitt `hooks` aus `settings.example.json` in `~/.claude/settings.json` übernehmen. Vorhandene Hooks dabei ergänzen, nicht ersetzen.

## Projektaufbau

```
projekt/
├── httpdocs/               Code-Repo (ohne httpdocs: projekt/ selbst)
└── projects/
    └── mein-vorhaben/
        └── PLAN.md         Schritte als Checkboxen
```

Liegt die `PLAN.md` direkt im Code-Repo, funktioniert es ebenfalls.

```markdown
- [x] Formular anlegen
- [ ] Zugriffsrechte prüfen
```

- **Start:** beim ersten `git commit` über Claude Code, bei dem kein Schritt mehr offen ist.
- **Abschalten:** eine Zeile `Review: aus` in der `PLAN.md`.
- **Vorhandenen Stand als geprüft merken:** `review.sh --seed <Plan-Ordner>`
- **Nur anzeigen, was gestartet würde:** Umgebungsvariable `REVIEW_DRY_RUN=1`

## Grenzen

- `tests-only.sh` sperrt nur die Werkzeuge `Write`, `Edit` und `NotebookEdit`. Shell-Befehle sind den Agenten per Anweisung verboten, aber nicht technisch gesperrt. Neben `tests/` sind `~/Downloads` und der Claude-Temp-Ordner für Berichte erlaubt.
- Jeder Lauf startet vier Agenten und verbraucht entsprechend Tokens.
- Ein Audit ohne Befund ist keine Garantie.

## Lizenz

[MIT](LICENSE) · [Lars Hoppe](https://lars-hoppe.com)
