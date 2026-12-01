#!/bin/zsh
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: zsh onboarding_script.zsh [OWNER/REPOSITORY ...]

Install desktop apps, GitHub CLI, Node.js (with npm), and Kilo CLI on macOS.
Configure Oh My Zsh and the Dracula theme for Ghostty.
Sign in to the Mac App Store for apps that are installed there.
Optional GitHub repositories are cloned into ~/Documents/Code and opened
as local projects in the Codex desktop app when available.
EOF
}

configure_homebrew() {
  local brew_bin brew_env installer
  brew_bin=$(command -v brew || true)
  if [[ -z "$brew_bin" ]]; then
    case "$(uname -m)" in
      arm64) brew_bin=/opt/homebrew/bin/brew ;;
      x86_64) brew_bin=/usr/local/bin/brew ;;
      *) print -u2 'Unsupported architecture for Homebrew.'; return 1 ;;
    esac
  fi

  if [[ ! -x "$brew_bin" ]]; then
    print 'Installing Homebrew...'
    installer=$(mktemp)
    {
      curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh -o "$installer"
      /bin/bash "$installer"
    } always {
      rm -- "$installer"
    }
  fi

  brew_env=$("$brew_bin" shellenv zsh)
  eval "$brew_env"

  local zprofile="${ZDOTDIR:-$HOME}/.zprofile"
  local shellenv_line="eval \"\$(${(q)brew_bin} shellenv zsh)\""
  local standard_shellenv_line="eval \"\$(${(q)brew_bin} shellenv)\""
  if [[ ! -f "$zprofile" ]] || ! grep -qxF -e "$shellenv_line" -e "$standard_shellenv_line" "$zprofile"; then
    mkdir -p "${zprofile:h}"
    printf '\n%s\n' "$shellenv_line" >> "$zprofile"
  fi
}

app_is_installed() {
  [[ -d "/Applications/$1.app" || -d "$HOME/Applications/$1.app" ]]
}

install_desktop_apps() {
  local -a casks=(
    '1password:1Password'
    'aqua-voice:Aqua Voice'
    'chatgpt:ChatGPT'
    'fantastical:Fantastical'
    'ghostty:Ghostty'
    'google-chrome:Google Chrome'
    'slack:Slack'
    'superhuman:Superhuman'
    'visual-studio-code:Visual Studio Code'
  )
  local -a store_apps=(
    '937984704:Amphetamine'
    '1500855883:CapCut'
    '640199958:Developer'
    '899247664:TestFlight'
    '585829637:Todoist'
    '497799835:Xcode'
  )
  local -a pending_store_apps=() failed=()
  local item app package

  for item in "$casks[@]"; do
    app=${item#*:}
    package=${item%%:*}
    app_is_installed "$app" && continue
    brew install --cask "$package" || failed+=("$app")
  done

  for item in "$store_apps[@]"; do
    app_is_installed "${item#*:}" || pending_store_apps+=("$item")
  done

  if (( ${#pending_store_apps} )); then
    print 'Installing Mac App Store apps. Sign in to the App Store and approve any prompts.'
    if command -v mas >/dev/null || brew install mas; then
      for item in "$pending_store_apps[@]"; do
        mas get "${item%%:*}" || failed+=("${item#*:}")
      done
    else
      for item in "$pending_store_apps[@]"; do failed+=("${item#*:}"); done
    fi
  fi

  if (( ${#failed} )); then
    print -u2 "Apps still to install: ${(j:, :)failed}"
    return 1
  fi
}

install_javascript_tools() {
  if ! command -v npm >/dev/null; then
    brew install node || return 1
  fi
  if ! command -v kilo >/dev/null; then
    npm install --global --prefix "$HOME/.local" --no-fund @kilocode/cli || return 1
  fi
  node --version && npm --version && kilo --version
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

code_dir="$HOME/Documents/Code"
mkdir -p "$HOME/.local/bin" "$code_dir"
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  export PATH="$HOME/.local/bin:$PATH"
fi

configure_homebrew
install_status=0
install_desktop_apps || install_status=1
install_javascript_tools || install_status=1

if ! xcode-select -p >/dev/null 2>&1 || ! /usr/bin/git --version >/dev/null 2>&1; then
  print -u2 'Open Xcode to complete first-launch setup and select Xcode in'
  print -u2 'Settings → Locations → Command Line Tools. Then run this again.'
  exit 1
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
Open the installed apps to complete any account sign-in or first-launch setup.
EOF
exit "$install_status"
