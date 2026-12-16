#!/bin/bash
# Sets up the terminal and Claude Code: Homebrew tools, Oh My Zsh with theme and plugins, linked config
# files, git defaults, Claude settings, plugin and skills, then the agent rules questionnaire (setup.sh).
# Safe to run again. Files it would replace are copied to ~/.config/claude-setup/backups/ first.
#
# Usage: ./install.sh [--dry-run] [--extras]
#   --extras   also install Brewfile.extras
set -euo pipefail

dry_run=false
extras=false
for argument in "$@"; do
    case "$argument" in
        --dry-run) dry_run=true ;;
        --extras) extras=true ;;
        *) echo "Error: unknown argument '$argument'. Usage: ./install.sh [--dry-run] [--extras]" >&2; exit 1 ;;
    esac
done

repository="$(cd "$(dirname "$0")" && pwd -P)"
backup_directory="$HOME/.config/claude-setup/backups/$(date +%Y%m%d-%H%M%S)-$$"
skills_directory="${CLAUDE_SETUP_SKILLS_DIRECTORY:-$(dirname "$repository")/skills-library}"
questionnaire="${CLAUDE_SETUP_QUESTIONNAIRE:-$repository/setup.sh}"
brew_paths="${CLAUDE_SETUP_BREW_PATHS:-/opt/homebrew/bin/brew /usr/local/bin/brew}"

fail() { echo "Error: $*" >&2; exit 1; }

find_brew() {
    local candidate
    for candidate in $brew_paths; do
        if [ -x "$candidate" ]; then echo "$candidate"; return; fi
    done
    return 1
}

install_packages() {
    local brew
    if ! brew="$(find_brew)"; then
        if "$dry_run"; then echo "would install: Homebrew, then everything in the Brewfile"; return; fi
        local answer=""
        read -r -p "Homebrew is not installed. Run its official installer now? [y/N] " answer || true
        case "$answer" in y|Y) ;; *) fail "Homebrew is needed to install the tools. Nothing was changed." ;; esac
        local installer
        installer="$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" \
            || fail "could not download the Homebrew installer"
        /bin/bash -c "$installer"
        brew="$(find_brew)" || fail "Homebrew was not found after installing it"
    fi
    local bundles=("$repository/Brewfile") bundle
    if "$extras"; then bundles+=("$repository/Brewfile.extras"); fi
    if "$dry_run"; then
        for bundle in "${bundles[@]}"; do echo "would install: what is missing from ${bundle##*/}"; done
        return
    fi
    eval "$("$brew" shellenv)"
    for bundle in "${bundles[@]}"; do "$brew" bundle --file="$bundle" --no-upgrade; done
}

# ~/.gitconfig stays a local file that includes the shared one, so that `git config --global`
# never writes a name or email into this public repository.
configure_git() {
    local shared="$repository/home/gitconfig" key value
    if ! git config --global --get-all include.path 2>/dev/null | grep -qxF "$shared"; then
        if "$dry_run"; then echo "would include in ~/.gitconfig: $shared"
        else
            if [ -f "$HOME/.gitconfig" ]; then back_up_copy .gitconfig; fi
            git config --global --add include.path "$shared"
        fi
    fi
    for key in user.name user.email; do
        if git config --global --includes "$key" >/dev/null 2>&1; then continue; fi
        if "$dry_run"; then echo "would ask for: git $key"; continue; fi
        value=""
        read -r -p "git $key (Enter to skip): " value || true
        if [ -n "$value" ]; then git config --global "$key" "$value"; fi
    done
}

back_up_copy() { # <path under HOME>
    mkdir -p "$(dirname "$backup_directory/$1")"
    cp "$HOME/$1" "$backup_directory/$1"
    echo "backed up: $HOME/$1 -> $backup_directory/$1"
}

install_claude_code() {
    command -v claude >/dev/null && return 0
    if "$dry_run"; then echo "would ask to install: Claude Code"; return 0; fi
    local answer="" installer
    read -r -p "Claude Code is not installed. Run its official installer now? [y/N] " answer || true
    case "$answer" in y|Y) ;; *) echo "Skipped Claude Code."; return 0 ;; esac
    installer="$(curl -fsSL https://claude.ai/install.sh)" || fail "could not download the Claude Code installer"
    /bin/bash -c "$installer"
}

# Adds the shared settings; anything already set on this machine wins.
merge_claude_settings() {
    local shared="$repository/home/claude-settings.json" target="$HOME/.claude/settings.json" merged
    if "$dry_run"; then echo "would add missing settings to: $target"; return 0; fi
    if [ ! -f "$target" ]; then cp "$shared" "$target"; echo "created: $target"; return 0; fi
    jq -e 'type == "object"' "$target" >/dev/null 2>&1 || fail "$target is not a JSON object; left alone"
    merged="$(jq -s '.[0] * .[1]' "$shared" "$target")"
    [ "$(jq -S . <<< "$merged")" != "$(jq -S . "$target")" ] || return 0
    back_up_copy .claude/settings.json
    printf '%s\n' "$merged" > "$target"
    echo "updated: $target"
}

install_plugin() {
    local plugin="swift-lsp@claude-plugins-official"
    if "$dry_run"; then echo "would install plugin: $plugin"; return 0; fi
    command -v claude >/dev/null || return 0
    if claude plugin list 2>/dev/null | grep -qF "$plugin"; then return 0; fi
    claude plugin install "$plugin" || echo "Warning: could not install $plugin. Run Claude Code once, then run this again." >&2
}

install_skills() {
    # Cloned from the same account as this repository, so a fork uses its owner's skills.
    local origin
    origin="$(git config --file "$repository/.git/config" --get remote.origin.url 2>/dev/null || true)"
    if [ ! -d "$skills_directory" ] && [ -z "$origin" ]; then
        echo "Skipped skills: no origin to clone skills-library from." >&2; return 0
    fi
    if ! clone "${origin%/*}/skills-library.git" "$skills_directory"; then
        echo "Warning: could not clone skills-library; skipped." >&2; return 0
    fi
    if "$dry_run"; then echo "would run: $skills_directory/install.sh"; return 0; fi
    "$skills_directory/install.sh" || echo "Warning: some skills were not linked; see the messages above." >&2
}

clone() { # <repository> <destination>
    [ ! -d "$2" ] || return 0
    if "$dry_run"; then echo "would clone: $1"; else git clone -q --depth 1 "$1" "$2"; fi
}

link() { # <file in home/> <path under HOME>
    local source="$repository/home/$1" target="$HOME/$2"
    if [ -L "$target" ] && [ "$(readlink "$target")" = "$source" ]; then return 0; fi
    if [ -e "$target" ] || [ -L "$target" ]; then
        if "$dry_run"; then echo "would back up: $target"
        else
            mkdir -p "$(dirname "$backup_directory/$2")"
            mv "$target" "$backup_directory/$2"
            echo "backed up: $target -> $backup_directory/$2"
        fi
    fi
    if "$dry_run"; then echo "would link: $target"; return 0; fi
    mkdir -p "$(dirname "$target")"
    ln -s "$source" "$target"
    echo "linked: $target"
}

install_packages

zsh_directory="$HOME/.oh-my-zsh"
clone https://github.com/ohmyzsh/ohmyzsh.git "$zsh_directory"
clone https://github.com/romkatv/powerlevel10k.git "$zsh_directory/custom/themes/powerlevel10k"
clone https://github.com/zsh-users/zsh-autosuggestions.git "$zsh_directory/custom/plugins/zsh-autosuggestions"
clone https://github.com/zsh-users/zsh-syntax-highlighting.git "$zsh_directory/custom/plugins/zsh-syntax-highlighting"

link zshrc .zshrc
link zprofile .zprofile
link p10k.zsh .p10k.zsh
link ghostty.config .config/ghostty/config
configure_git

PATH="$PATH:$HOME/.local/bin"
# Both installers below skip Claude when this folder is missing, as it is before its first run.
"$dry_run" || mkdir -p "$HOME/.claude"
install_claude_code
merge_claude_settings
install_plugin
install_skills
if "$dry_run"; then echo "would run: the agent rules questionnaire (setup.sh)"
else
    "$questionnaire"
    echo "Done. For the shared expense skill, run: python3 -I \"$skills_directory/own-skills/shared-expense-split/scripts/setup.py\""
fi
