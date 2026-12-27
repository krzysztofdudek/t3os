#!/usr/bin/env bash
# Makes a t3os machine in OrbStack, or brings one to the version of this checkout.
#   orbstack/create.sh [name]        default: t3os. Safe to run again.
#
# Settings, as environment variables. The first four count only when the machine is made:
#   T3OS_MEMORY, T3OS_CPUS, T3OS_DISK   limits (8G, 4, 64G)
#   T3OS_NETWORK      isolated (default): the Mac's services and other machines are out of
#                     reach, and the Mac cannot open the machine's ports. open: both can.
#   T3OS_USER         login name (agent)
#   T3CODE_CHANNEL    stable (default), nightly, preview, or none for no T3 Code
#   TS_AUTHKEY_FILE   a file with a Tailscale key. The machine joins the tailnet with it
#   TS_TAGS           tags for that key, such as tag:agents
#   SSH_KEYS_FILE     public keys that may sign in over SSH, for example from the tailnet.
#                     The Mac itself needs none: ssh <user>@<name>@orb
#   FORCE=1           update also while agents have screens open. It closes them
set -euo pipefail
name=${1:-t3os}
here=$(cd "$(dirname "$0")/.." && pwd)
fail() { echo "create.sh: $*" >&2; exit 1; }
command -v orb >/dev/null || fail "OrbStack is not installed. See https://orbstack.dev"
[[ $name =~ ^[a-z][a-z0-9-]{0,30}$ ]] || fail "use a-z, 0-9 and - for the name"
channel=${T3CODE_CHANNEL:-stable}
[[ $channel =~ ^(stable|nightly|preview|none)$ ]] || fail "T3CODE_CHANNEL must be stable, nightly, preview or none"
for file in "${TS_AUTHKEY_FILE:-}" "${SSH_KEYS_FILE:-}"; do
  [[ -z $file || -s $file ]] || fail "there is no file $file"
done
root() { orb -m "$name" -u root "$@"; }

version=$(sed -n 's/^version=//p' "$here/VERSION") stage=$(sed -n 's/^stage=//p' "$here/VERSION")
commit=$(git -C "$here" rev-parse HEAD 2>/dev/null || sed -n 's/^commit=\([0-9a-f]\{40\}\)$/\1/p' "$here/VERSION")
modified=false
[[ -z $(git -C "$here" status --porcelain -- stick bin orbstack docs 2>/dev/null) ]] || modified=true

if orb info "$name" >/dev/null 2>&1; then
  orb start "$name" >/dev/null 2>&1 || true
  root test -e /etc/t3os/settings || fail "the machine $name exists, and it is not a t3os machine. Choose another name"
  user=$(root sed -n 's/^T3OS_USER=//p' /etc/t3os/settings)
  # An update must not add T3 Code to a machine that was made without it.
  [[ -n ${T3CODE_CHANNEL:-} ]] || channel=$(root sed -n 's/^T3CODE_CHANNEL=//p' /etc/t3os/settings)
  channel=${channel:-stable}
  if [[ ${FORCE:-} != 1 && -n $(orb -m "$name" -u "$user" /usr/local/bin/t3os-space list 2>/dev/null) ]]; then
    fail "agents have screens open on $name. Run it again when they are done, or with FORCE=1"
  fi
  snapshot=t3os-before-${commit:0:7}-$(date +%Y%m%d-%H%M%S)
  orb snapshot create "$name" "$snapshot"
  echo "snapshot: $snapshot. To go back: orb snapshot restore $name $snapshot"
  # Only the two newest of these snapshots stay. Their names end in the time.
  orb snapshot list "$name" | grep -oE 't3os-before-[0-9a-f]{7}-[0-9]{8}-[0-9]{6}' |
    awk -F- '{ print $4 $5, $0 }' | sort -r | tail -n +3 | while read -r _ old; do
      orb snapshot delete "$name" "$old" </dev/null
    done
else
  user=${T3OS_USER:-agent}
  [[ $user =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || fail "T3OS_USER '$user' is not a valid Linux user name"
  network=()
  case ${T3OS_NETWORK:-isolated} in
    isolated) network=(--isolate-network) ;;
    open) ;;
    *) fail "T3OS_NETWORK must be isolated or open" ;;
  esac
  orb create --isolated ${network[@]+"${network[@]}"} --memory "${T3OS_MEMORY:-8G}" --cpus "${T3OS_CPUS:-4}" \
    --disk "${T3OS_DISK:-64G}" --user "$user" ubuntu:resolute "$name"
fi

COPYFILE_DISABLE=1 tar -C "$here" --exclude .cache -cf - bin docs orbstack setup stick README.md UPDATING.md VERSION |
  root sh -c 'rm -rf /opt/t3os-src.new && mkdir -p /opt/t3os-src.new && tar -C /opt/t3os-src.new --no-same-owner -xf -'
# Secrets go in over stdin, never in the text of a command.
if [[ -n ${TS_AUTHKEY_FILE:-} ]]; then
  root sh -c 'mkdir -p /etc/t3os && umask 077 && cat >/etc/t3os/tailscale-authkey' <"$TS_AUTHKEY_FILE"
  if [[ -n ${TS_TAGS:-} ]]; then root sh -c 'cat >/etc/t3os/tailscale-tags' <<<"$TS_TAGS"; fi
fi
if [[ -n ${SSH_KEYS_FILE:-} ]]; then
  root sh -c 'mkdir -p /etc/t3os && cat >/etc/t3os/authorized_keys' <"$SSH_KEYS_FILE"
fi
root env T3OS_USER="$user" T3CODE_CHANNEL="$channel" T3OS_VERSION="$version" T3OS_STAGE="$stage" \
  T3OS_COMMIT="$commit" T3OS_MODIFIED="$modified" bash /opt/t3os-src.new/orbstack/install.sh

if root test -e /run/t3os-restart; then
  echo "== restart"
  orb restart "$name"
fi
orb -m "$name" -u "$user" bash -lc 'for _ in $(seq 60); do test -S /tmp/t3os-spaces/ctl.sock && exit; sleep 1; done; exit 1' ||
  fail "the screens did not start. See: orb -m $name -u $user journalctl --user -u t3os-spaced"
echo "== check"
orb -m "$name" -u "$user" bash -lc 't3os info; t3os doctor' || true
cat <<TEXT

Ready. To sign in the agents:
  ssh $user@$name@orb       then: claude, and codex login --device-auth
More: orbstack/README.md
TEXT
