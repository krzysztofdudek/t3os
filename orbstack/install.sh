#!/usr/bin/env bash
# Puts t3os on an Ubuntu 26.04 machine in OrbStack, as root in the machine. create.sh runs it,
# also for an update. It does the work of late.sh, t3os-firstboot and desktop.sh on a PC.
# files.txt says which files it takes from stick/root, and why the others stay out.
set -Eeuo pipefail
[[ $(uname -r) == *orbstack* ]] || { echo "This is not an OrbStack machine. Nothing was changed." >&2; exit 1; }
user=${T3OS_USER:?}
channel=${T3CODE_CHANNEL:-stable}
home=$(getent passwd "$user" | cut -d: -f6)
new=$(cd "$(dirname "$0")/.." && pwd)
src=/opt/t3os-src
state=/var/lib/t3os
history=$state/history.jsonl
first=false
[[ -e $state/done ]] || first=true
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
apt=(apt-get -y -q -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
trap 'echo "FAILED: ${current:-start}. Run create.sh again. It goes on from here." >&2' ERR
say() { current=$*; printf '\n== %s\n' "$*"; }

# The same tools in every kind of shell, as on a PC.
tool_path="export PATH=\"\$HOME/.local/bin:\$HOME/.cargo/bin:\$HOME/go/bin:\$HOME/.local/share/vite-plus/bin:\$HOME/.local/share/pnpm/bin:\$HOME/.bun/bin:\$HOME/.opencode/bin:\$HOME/.vite-plus/bin:\$PATH\""
as_user() {
  local run
  run=/run/user/$(id -u "$user")
  env -i -C "$home" HOME="$home" USER="$user" LOGNAME="$user" SHELL=/bin/bash PATH="$PATH" \
    XDG_RUNTIME_DIR="$run" DBUS_SESSION_BUS_ADDRESS="unix:path=$run/bus" \
    runuser -u "$user" -- bash -lc "set -o pipefail; $tool_path; $1"
}
problems=()
# One blocked website must not stop the rest.
try() {
  as_user "$2" && return 0
  echo "t3os: $1 failed, trying once more in 10 s"
  sleep 10
  as_user "$2" || problems+=("$1")
}

say "files"
# The list of changed files stays until the end, so a run after a failure still knows them.
mkdir -p "$state"
command -v python3 >/dev/null || { "${apt[@]}" update && "${apt[@]}" install python3; }
python3 "$new/orbstack/place.py" "$new" "$src" | tee -a "$state/files.log"
rm -rf "$src"
mv "$new" "$src"
printf 'T3OS_USER=%s\nT3CODE_CHANNEL=%s\nT3OS_INSTALL_PING=0\nT3OS_PLATFORM=orbstack\n' "$user" "$channel" >/etc/t3os/settings
# With VERSION, `t3os guide` works offline.
[[ $T3OS_MODIFIED == true ]] || printf 'version=%s\nstage=%s\ncommit=%s\n' "$T3OS_VERSION" "$T3OS_STAGE" "$T3OS_COMMIT" \
  >/usr/local/share/t3os/guide/VERSION
echo "$user ALL=(ALL) NOPASSWD:ALL" >/etc/sudoers.d/90-t3os
chmod 440 /etc/sudoers.d/90-t3os
systemctl daemon-reload

say "packages"
# shellcheck source=stick/root/usr/local/lib/t3os/packages.sh
. /usr/local/lib/t3os/packages.sh
# Ubuntu Server has these. The image of OrbStack does not.
server_packages=(ca-certificates openssh-client rsync zstd xz-utils strace lsof less man-db vim nano htop
  nftables unattended-upgrades linux-perf mesa-vulkan-drivers)
"${apt[@]}" update
"${apt[@]}" install curl ca-certificates
add_github_source
"${apt[@]}" update
"${apt[@]}" install "${base_packages[@]}" "${server_packages[@]}"
ln -sf /usr/bin/fdfind /usr/local/bin/fd

say "user"
runuser -u "$user" -- grep -Fxq "$tool_path" "$home/.bashrc" || runuser -u "$user" -- sed -i "1i $tool_path" "$home/.bashrc"
# `ssh <user>@<machine>@orb <command>` reads no .bashrc, only this file.
paths=
for dir in .local/bin .cargo/bin go/bin .local/share/vite-plus/bin .local/share/pnpm/bin .bun/bin .opencode/bin .vite-plus/bin; do
  paths+=$home/$dir:
done
grep -Fq "$paths" /etc/environment || sed -i "s|^PATH=\"|&$paths|" /etc/environment
loginctl enable-linger "$user"
until [[ -S /run/user/$(id -u "$user")/bus ]]; do sleep 1; done
as_user 'mkdir -p ~/Code'

say "agent screens"
# Without --enable-services: that starts the screens for every user, and OrbStack also keeps
# the services of root running. Root would then take the folder of the screens.
if $first || grep -qE '/etc/t3os/AGENTS.md|t3os-desktop-setup|packages.sh' "$state/files.log"; then
  /usr/local/sbin/t3os-desktop-setup
fi

say "Tailscale"
{ command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh; } &&
  tailscale set --operator="$user" || problems+=("Tailscale")
systemctl enable t3os-tailscale.service
systemctl start --no-block t3os-tailscale.service

if [[ -s /etc/t3os/authorized_keys ]]; then
  say "SSH"
  "${apt[@]}" install openssh-server
  install -d -m 700 -o "$user" -g "$user" "$home/.ssh"
  install -m 600 -o "$user" -g "$user" /etc/t3os/authorized_keys "$home/.ssh/authorized_keys"
  systemctl enable ssh.service
  systemctl restart ssh.service
fi

if $first; then
  say "system services"
  systemctl enable t3os-tmp.service t3os-firewall.service
  systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target
  systemctl start t3os-firewall.service
elif grep -q '^installed /etc/t3os/firewall.nft' "$state/files.log" && systemctl -q is-active t3os-firewall; then
  systemctl reload t3os-firewall
fi

say "agents and tools"
try "Claude Code" 'command -v claude >/dev/null || curl -fsSL https://downloads.claude.ai/claude-code-releases/bootstrap.sh | bash -s latest'
try "Codex" 'command -v codex >/dev/null || curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh'
try "Vite+" 'command -v vp >/dev/null || curl -fsSL https://vite.plus | bash'
try "uv" 'command -v uv >/dev/null || curl -fsSL https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 sh'
try "dev tools" 'bash /usr/local/share/t3os/install-linux-user.sh'
try "Playwright dependencies" 'npx -y playwright@latest install-deps chromium'
if [[ $channel != none ]]; then
  # As on a PC: macOS keeps the machine awake, and the server is open to private networks.
  # A device still needs a pairing code.
  try "T3 Code" "command -v t3 >/dev/null || {
    curl -fsSL https://t3.codes/install.sh | T3CODE_CHANNEL=$channel sh &&
    mkdir -p ~/.t3/userdata && { [ -e ~/.t3/userdata/settings.json ] ||
      (umask 077 && echo '{\"keepAwakeWhileAgentsWork\":false}' >~/.t3/userdata/settings.json); } &&
    t3 up --lan --yes </dev/null; }"
fi

say "screens of $user"
as_user 'mkdir -p ~/.config/t3os && umask 077 && cd ~/.config/t3os && { [ -s vncpasswd ] || {
  python3 -c "import secrets
print(\"\".join(secrets.choice(\"abcdefghijkmnopqrstuvwxyz23456789\") for _ in range(8)), end=\"\")" >vnc-password &&
  vncpasswd -f <vnc-password >vncpasswd; }; }'
as_user 'systemctl --user daemon-reload'
if $first; then
  as_user 'systemctl --user enable --now t3os-display t3os-wm t3os-panel t3os-spaced t3os-update-agents.timer'
elif grep -qE '/usr/local/(bin/t3os-space|lib/t3os/|bin/google-chrome)|/etc/xdg/|/etc/systemd/user/' "$state/files.log"; then
  as_user 'systemctl --user try-restart t3os-wm t3os-panel t3os-spaced'
fi
as_user 'tailscale status >/dev/null 2>&1 && tailscale serve --bg --tcp 5999 tcp://localhost:5999 >/dev/null || true'
as_user 'claude mcp get desktop >/dev/null 2>&1 ||
  claude mcp add --scope user desktop -- /usr/bin/python3 /usr/local/lib/t3os/desktop_mcp.py' || problems+=("desktop tools in Claude Code")
as_user 'grep -Eq "^[[:space:]]*\[mcp_servers\.desktop\]" ~/.codex/config.toml 2>/dev/null || { mkdir -p ~/.codex && cat >>~/.codex/config.toml <<TOML

[mcp_servers.desktop]
command = "/usr/bin/python3"
args = ["/usr/local/lib/t3os/desktop_mcp.py"]
default_tools_approval_mode = "approve"
TOML
}'

say "record"
python3 - "$history" <<'PY'
import json, os, sys, time
path, env = sys.argv[1], os.environ
line = {"time": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "kind": "install", "version": env["T3OS_VERSION"],
        "stage": env["T3OS_STAGE"], "commit": env["T3OS_COMMIT"] or None, "modified": env["T3OS_MODIFIED"] == "true",
        "build": None, "by": "orbstack/create.sh"}
try:
    last = json.loads(open(path).read().splitlines()[-1])
except (OSError, IndexError, ValueError):
    last = None
same = last and all(last.get(key) == line[key] for key in ("version", "commit", "modified"))
if last and not same:
    kept = sorted({text.split(" ", 1)[1].strip() for text in open("/var/lib/t3os/files.log") if text.startswith("kept ")})
    line.update(kind="updated", **{"from": {"version": last.get("version"), "commit": last.get("commit")}}, applied=["orbstack"], kept=kept)
if not same:
    with open(path, "a") as file:
        file.write(json.dumps(line) + "\n")
PY
chmod 644 "$history"
rm "$state/files.log"
touch "$state/done"
# /tmp moves to the disk, and the new file limits count, only after a restart.
if $first || [[ $(findmnt -no FSTYPE /tmp) == tmpfs ]]; then touch /run/t3os-restart; fi
sync
if ((${#problems[@]})); then
  printf '\nIncomplete. These failed twice: %s\n' "$(IFS=,; echo "${problems[*]}")"
else
  printf '\nEverything is installed.\n'
fi
