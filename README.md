# claude-setup

A questionnaire that adds a shared set of agent rules to an existing Claude Code and Codex setup.
It merges; it does not replace, and assumes Claude Code and Codex are already set up (a missing `~/.claude` or `~/.codex` is skipped, not created). macOS and Linux, bash 3.2 or newer.

## Use

    ./setup.sh              # assess the machine, ask questions, write rules
    ./setup.sh --print      # show the rules without writing (copy and paste into any agent)
    ./setup.sh --dry-run    # show what would change
    ./setup.sh --yes        # accept every default

If you cannot clone, paste `setup.sh` into a file on the machine and run it. Add the `statusline/` folder
next to it only if you want the status line.

## What it does

1. **Assesses** the folder you start sessions from: repositories, languages, existing agent files, tools.
2. **Asks** about agents, folder, languages, tools, commit style, git access, cloud guardrails, workflow rules,
   the test-first rule, the repo-setup reminder and the status line. Defaults come from the assessment and
   from your earlier answers in `~/.config/claude-setup/answers.env`.
3. **Writes one marked block** into `~/.claude/CLAUDE.md` and `~/.codex/AGENTS.md`. Running it again replaces
   only that block. Everything else in those files is left alone, and the original is copied to
   `~/.config/claude-setup/backups/` first.
4. **Skips duplicates:** a rule that already appears word for word in your file is not repeated.
5. **Flags overlaps:** lines in your own text that touch commits, pushes, Terraform, tests or tools are listed
   so you can reconcile them. Nothing is deleted.

The generated rules also ask agents to hold commits, pushes and other outward-facing actions until you
explicitly ask, to end with suggested replies when they need you, and to finish with a short summary.

## Managed environments

If organization-managed files are present (`/Library/Application Support/ClaudeCode/`, `/etc/codex/`),
the script says so, never writes to them, and defaults the optional extras (repo-setup reminder, status line)
to off. Your user-level files may still be limited by managed policy; check what your agents actually load.

Devin has no file the script can write to; include `devin` in the agents answer to print the rules for pasting.

## Terminal setup (macOS)

    ./install.sh --dry-run   # show what would change
    ./install.sh             # safe to run again
    ./install.sh --extras    # also the tools in Brewfile.extras

It runs these steps, asking before it downloads Homebrew or Claude Code:

1. Installs the tools in `Brewfile`, then Oh My Zsh with Powerlevel10k and two plugins.
2. Links the zsh, prompt and Ghostty files in `home/`.
3. Includes `home/gitconfig` from your `~/.gitconfig` and asks for a name and email if none is set.
4. Adds `home/claude-settings.json` to your Claude settings (your own values win), the `swift-lsp`
   plugin, and the skills from `skills-library`, cloned next to this repository.
5. Runs `setup.sh` for the agent rules.

A file it would replace or edit is saved in `~/.config/claude-setup/backups/` first. Put settings for
one machine in `~/.zshrc.local`. On a new Mac, cloning this repository needs the Xcode command line
tools (`xcode-select --install`).

## Privacy

Answers stay on the device in `~/.config/claude-setup/`. This repository contains no personal data.

## Tests

    tests/setup_test.sh
    tests/install_test.sh
