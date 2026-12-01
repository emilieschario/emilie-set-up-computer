#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: zsh onboarding_script.zsh [OWNER/REPOSITORY ...]

Set up GitHub CLI, Oh My Zsh, and the Dracula theme for Ghostty on macOS.
Optional GitHub repositories are cloned into ~/Documents/Code and opened
as local projects in the Codex desktop app when available.
EOF
}

install_github_cli() {
  command -v gh >/dev/null && return

  local arch scratch tag version archive checksum
  case "$(uname -m)" in
    arm64) arch=arm64 ;;
    x86_64) arch=amd64 ;;
    *) print -u2 'Unsupported architecture for GitHub CLI.'; return 1 ;;
  esac

  print 'Installing GitHub CLI from GitHub Releases...'
  scratch=$(mktemp -d)
  {
    curl -fsSL https://api.github.com/repos/cli/cli/releases/latest -o "$scratch/release.json"
    tag=$(plutil -extract tag_name raw -o - "$scratch/release.json")
    [[ "$tag" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' ]]
    version=${tag#v}
    archive="gh_${version}_macOS_${arch}.zip"
    local release="https://github.com/cli/cli/releases/download/$tag"

    curl -fsSL "$release/$archive" -o "$scratch/$archive"
    curl -fsSL "$release/gh_${version}_checksums.txt" -o "$scratch/checksums.txt"
    checksum=$(awk -v archive="$archive" '$2 == archive { print $1 }' "$scratch/checksums.txt")
    printf '%s  %s\n' "$checksum" "$scratch/$archive" | shasum -a 256 --check

    unzip -p "$scratch/$archive" "gh_${version}_macOS_${arch}/bin/gh" > "$scratch/gh"
    install -m 0755 "$scratch/gh" "$HOME/.local/bin/gh"
  } always {
    local item
    for item in "$scratch"/*(N); do rm -- "$item"; done
    rmdir "$scratch"
  }
  gh --version
}

configure_zsh() {
  local omz_dir=${ZSH:-$HOME/.oh-my-zsh}
  local plugin_dir="${ZSH_CUSTOM:-$omz_dir/custom}/plugins/zsh-autosuggestions"
  local zshrc="${ZDOTDIR:-$HOME}/.zshrc" updated original=/dev/null
  zshrc=${zshrc:A}

  if [[ ! -f "$omz_dir/oh-my-zsh.sh" ]]; then
    git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$omz_dir"
  fi
  if [[ ! -f "$plugin_dir/zsh-autosuggestions.plugin.zsh" ]]; then
    mkdir -p "${plugin_dir:h}"
    git clone --depth 1 https://github.com/zsh-users/zsh-autosuggestions.git "$plugin_dir"
  fi

  if [[ -f "$zshrc" ]] && grep -qxF '# macOS onboarding' "$zshrc"; then
    return
  fi

  mkdir -p "${zshrc:h}"
  updated=$(mktemp "$zshrc.XXXXXXXX")
  if [[ -f "$zshrc" ]]; then
    original=$zshrc
    cp -p "$original" "$updated"
  fi

  # Keep existing settings and plugins. Add our settings before Oh My Zsh loads.
  awk '
    function settings() {
      print ""
      print "# macOS onboarding"
      print "export ZSH=\"${ZSH:-$HOME/.oh-my-zsh}\""
      print "ZSH_THEME=\"bira\""
      print "typeset -aU plugins"
      print "plugins+=(git zsh-autosuggestions jump)"
      print "if [[ \":$PATH:\" != *\":$HOME/.local/bin:\"* ]]; then"
      print "  export PATH=\"$HOME/.local/bin:$PATH\""
      print "fi"
    }
    !sourced && /^[[:space:]]*(source|\.)[[:space:]]+.*\/oh-my-zsh\.sh/ {
      settings()
      sourced = 1
    }
    { print }
    END {
      if (!sourced) {
        settings()
        print "source \"$ZSH/oh-my-zsh.sh\""
      }
    }
  ' "$original" > "$updated"
  zsh -n "$updated"
  mv -- "$updated" "$zshrc"
}

configure_ghostty() {
  local config_dir="$HOME/Library/Application Support/com.mitchellh.ghostty"
  local config="$config_dir/config.ghostty" updated original=/dev/null

  # Ghostty loads the legacy macOS file after config.ghostty when both exist.
  if [[ -f "$config_dir/config" ]]; then config="$config_dir/config"; fi
  config=${config:A}
  mkdir -p "${config:h}"
  updated=$(mktemp "$config.XXXXXXXX")
  if [[ -f "$config" ]]; then
    original=$config
    cp -p "$original" "$updated"
  fi

  awk '!/^[[:space:]]*theme[[:space:]]*=/ { print } END { print "theme = Dracula" }' \
    "$original" > "$updated"
  mv -- "$updated" "$config"
}

set_up_repositories() {
  local repo destination origin codex_cli
  if ! gh auth status --hostname github.com >/dev/null 2>&1; then
    gh auth login --hostname github.com --web
  fi

  codex_cli=$(command -v codex || true)
  local bundled_cli=/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex
  if [[ -z "$codex_cli" && -x "$bundled_cli" ]]; then codex_cli=$bundled_cli; fi

  for repo in "$@"; do
    destination="$code_dir/${repo:t}"
    if [[ -e "$destination" || -L "$destination" ]]; then
      origin=$(git -C "$destination" remote get-url origin 2>/dev/null || true)
      case "${${origin:l}%.git}" in
        "https://github.com/${repo:l}"|"git@github.com:${repo:l}"|"ssh://git@github.com/${repo:l}") ;;
        *) print -u2 "Cannot clone $repo: $destination already exists with a different origin."; return 1 ;;
      esac
    else
      gh repo clone "$repo" "$destination"
    fi

    if [[ -n "$codex_cli" && ( -d /Applications/ChatGPT.app || -d /Applications/Codex.app ) ]]; then
      "$codex_cli" app "$destination"
    else
      print -r -- "In Codex, add a local project for $destination."
    fi
  done
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  usage
  exit 0
fi

for repo in "$@"; do
  if [[ ! "$repo" =~ '^[[:alnum:]][[:alnum:]-]*/[[:alnum:]_.-]+$' || "${repo:t}" == (.|..) ]]; then
    print -u2 "Use OWNER/REPOSITORY for GitHub repositories: $repo"
    exit 1
  fi
done

if [[ "$(uname -s)" != Darwin ]]; then
  print -u2 'This onboarding script is for macOS.'
  exit 1
fi

if ! xcode-select -p >/dev/null 2>&1 || ! /usr/bin/git --version >/dev/null 2>&1; then
  print -u2 'Install Xcode from the Mac App Store, open it to complete first-launch setup,'
  print -u2 'and select Xcode in Settings → Locations → Command Line Tools. Then run this again.'
  exit 1
fi

code_dir="$HOME/Documents/Code"
mkdir -p "$HOME/.local/bin" "$code_dir"
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  export PATH="$HOME/.local/bin:$PATH"
fi

install_github_cli
configure_zsh
configure_ghostty

if (( $# )); then
  set_up_repositories "$@"
else
  print 'To connect GitHub CLI to your account, run gh auth login --web.'
fi

cat <<'EOF'

Open a new Ghostty tab for the bira prompt and Zsh plugins.
If Ghostty is already open, press Command+Shift+, to reload Dracula.

Apps to install and sign in to as needed:
  Mac App Store: Amphetamine, CapCut, Apple Developer, TestFlight, Slack, Todoist, Xcode
  Vendor downloads: 1Password, Aqua Voice, ChatGPT, Ghostty, Google Chrome, Superhuman
EOF
