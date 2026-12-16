#!/bin/bash
# Sets up the terminal: Homebrew tools, Oh My Zsh with theme and plugins, and linked config files.
# Safe to run again. Files it would replace are moved to ~/.config/claude-setup/backups/ first.
#
# Usage: ./install.sh [--dry-run]
set -euo pipefail

dry_run=false
case "$#:${1:-}" in
    0:) ;;
    1:--dry-run) dry_run=true ;;
    *) echo "Error: unknown arguments '$*'. Usage: ./install.sh [--dry-run]" >&2; exit 1 ;;
esac

repository="$(cd "$(dirname "$0")" && pwd -P)"
backup_directory="$HOME/.config/claude-setup/backups/$(date +%Y%m%d-%H%M%S)-$$"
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
    if "$dry_run"; then echo "would install: everything in the Brewfile that is missing"; return; fi
    eval "$("$brew" shellenv)"
    "$brew" bundle --file="$repository/Brewfile" --no-upgrade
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
