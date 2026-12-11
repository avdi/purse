# shellcheck shell=sh
# Shell environment variables — managed by chezmoi
#
# This file lives in the repo at:
#   home/dot_config/shell/env.sh
#
# chezmoi installs it to:
#   ~/.config/shell/env.sh
#
# It is sourced by ~/.config/shell/aliases.sh, which is itself sourced by
# ~/.bashrc, ~/.profile, and ~/.zshrc. Add any exported env vars here.

alias codew="code --wait"

export EDITOR="purse-editor"

# Prepend ~/.local/bin so user scripts shadow system binaries.
# Deduplicated so sourcing this file multiple times is a no-op.
if [ -d "$HOME/.local/bin" ]; then
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) PATH="$HOME/.local/bin:$PATH" ;;
  esac
fi

# purse shims must be FIRST in PATH to shadow the real devcontainer binary.
# Use strip-and-prepend (not dedup-or-skip) so this holds even when a tool
# installer appends its own PATH line to ~/.bashrc or ~/.profile after us.
if [ -d "$HOME/.local/share/purse/shims" ]; then
  _purse_shims="$HOME/.local/share/purse/shims"
  _purse_newpath=""
  _purse_rest="$PATH:"
  while [ -n "$_purse_rest" ]; do
    _purse_seg="${_purse_rest%%:*}"
    _purse_rest="${_purse_rest#*:}"
    [ "$_purse_seg" = "$_purse_shims" ] && continue
    _purse_newpath="${_purse_newpath:+$_purse_newpath:}$_purse_seg"
  done
  PATH="$_purse_shims:$_purse_newpath"
  unset _purse_shims _purse_newpath _purse_rest _purse_seg
fi
export PATH

# Dotfiles for devcontainers. The purse devcontainer shim reads PURSE_DOTFILES_*;
# project wrappers that bypass the shim (e.g. chuck-backend's script/dc) read
# DEVCONTAINER_DOTFILES_*. Both get the same values.
export DEVCONTAINER_DOTFILES_REPOSITORY="${PURSE_DOTFILES_REPOSITORY:-https://github.com/avdi/purse.git}"
export DEVCONTAINER_DOTFILES_INSTALL_COMMAND="${PURSE_DOTFILES_INSTALL_COMMAND:-install.sh}"
export DEVCONTAINER_DOTFILES_TARGET_PATH="${PURSE_DOTFILES_TARGET_PATH:-~/dotfiles}"

# Local Homebrew — wired up by `purse-install-extras` in no-root environments
# (installed to ~/.homebrew) or the standard linuxbrew prefix. `brew shellenv`
# prepends brew's bin/man paths and exports HOMEBREW_* for the session.
# No-op when neither prefix exists (e.g. macOS, where brew is already on PATH).
for _brew in "$HOME/.homebrew/bin/brew" /home/linuxbrew/.linuxbrew/bin/brew; do
  if [ -x "$_brew" ]; then
    eval "$("$_brew" shellenv)"
    break
  fi
done
unset _brew

# GPG needs to know the current TTY to prompt for passphrase on git signing.
# Git commit signing is opt-in per-repo; without GPG_TTY, pinentry-curses fails
# silently and signed commits/tags error out with "Inappropriate ioctl".
export GPG_TTY=$(tty)

# Start (or attach to) a single shared ssh-agent, when the ssh-agent binary is
# present. The agent's env vars are cached in a file so every new shell finds
# the same running agent instead of spawning one per terminal. `ssh-add -l`
# exits 2 specifically when it can't reach an agent (0 = has keys, 1 = agent
# up but empty) — that's the signal a fresh agent is needed.
if command -v ssh-agent >/dev/null 2>&1; then
  _ssh_agent_env="$HOME/.ssh/agent-environment"
  if [ -z "${SSH_AUTH_SOCK:-}" ] && [ -f "$_ssh_agent_env" ]; then
    # shellcheck disable=SC1090
    . "$_ssh_agent_env" >/dev/null
  fi
  ssh-add -l >/dev/null 2>&1
  if [ $? -eq 2 ]; then
    mkdir -p "$HOME/.ssh"
    (umask 077 && ssh-agent -s >"$_ssh_agent_env")
    # shellcheck disable=SC1090
    . "$_ssh_agent_env" >/dev/null
  fi
  unset _ssh_agent_env
fi

# Secrets pulled from Zoho Vault by setup-secrets (not chezmoi-managed, never committed)
# shellcheck disable=SC1091
[ -f "${HOME}/.config/shell/secrets.sh" ] && . "${HOME}/.config/shell/secrets.sh"

# Secrets tunnelled in from the host by `dcbridge`. A container has no keyring
# for zv to unlock, so the host resolves them and drops the file here. It sits
# on tmpfs rather than under ~/.config so it dies with the container instead of
# persisting in the named volume that holds the rest of the config tree.
# shellcheck disable=SC1091
[ -r /dev/shm/purse-secrets.sh ] && . /dev/shm/purse-secrets.sh

# One Alibaba Token Plan key: qwen reads the vault's name, opencode reads this one.
if [ -n "${BAILIAN_TOKEN_PLAN_API_KEY:-}" ]; then
  export ALIBABA_TOKEN_PLAN_API_KEY="$BAILIAN_TOKEN_PLAN_API_KEY"
fi

# $BROWSER: inside a container, dbr-open hands URLs to the host's dbr daemon.
# On a host, dbr-open would wait on a daemon that only containers talk to, so
# WSL opens the Windows browser with wslview instead.
if [ -z "${BROWSER:-}" ]; then
  if [ -f /.dockerenv ] && command -v dbr-open >/dev/null 2>&1; then
    export BROWSER=dbr-open
  elif [ -n "${WSL_DISTRO_NAME:-}" ] && command -v wslview >/dev/null 2>&1; then
    export BROWSER=wslview
  fi
fi
