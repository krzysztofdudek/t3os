# t3os in OrbStack

t3os for a Mac with Apple silicon. It runs in an [OrbStack](https://orbstack.dev) machine
with Ubuntu 26.04 for ARM, so you need no spare PC and no USB drive.

This is a fork. The t3os project does not support it, so do not report its problems there.

## Start

You need OrbStack, about 15 GB of free disk and 8 GB of memory for the machine.

```sh
git clone -b orbstack-arm https://github.com/krzysztofdudek/t3os.git
cd t3os
orbstack/create.sh
```

It makes a machine with the name `t3os`, installs everything, restarts it once and runs
`t3os doctor`. Another name goes at the end: `orbstack/create.sh agents`.

Then sign in the agents in the machine:

```sh
ssh agent@t3os@orb
claude
codex login --device-auth
```

## Settings

Put them before the command, such as `T3OS_MEMORY=16G orbstack/create.sh`.

| Setting | What it does | Default |
|---|---|---|
| `T3OS_MEMORY`, `T3OS_CPUS`, `T3OS_DISK` | The limits of the machine | `8G`, `4`, `64G` |
| `T3OS_NETWORK` | `isolated`: the machine and the Mac cannot open each other's ports. `open`: they can | `isolated` |
| `T3OS_USER` | Login name | `agent` |
| `T3CODE_CHANNEL` | `stable`, `nightly`, `preview`, or `none` for no T3 Code | `stable` |
| `TS_AUTHKEY_FILE`, `TS_TAGS` | A file with a Tailscale key, and its tags. The machine joins your tailnet | not joined |
| `SSH_KEYS_FILE` | A file with public keys for SSH over the tailnet. The Mac itself needs none | no SSH server |

The limits, the network and the login name count only when the machine is made.

## Use it

**T3 Code.** Choose one way:

- With T3 Connect: `ssh agent@t3os@orb t3 connect --help`
- With Tailscale: run `sudo tailscale up --operator=$USER` in the machine, then `t3 pair --tailscale`
- Only on this Mac: make the machine with `T3OS_NETWORK=open`, then run `t3 pair` in it

**Watch an agent.** Each agent session has its own screen. With Tailscale, open the address
that the agent gives you. Without it, open a tunnel to the main screen, which has a menu of all of them:

```sh
ssh -L 5999:localhost:5999 agent@t3os@orb      # then open vnc://localhost:5999
ssh agent@t3os@orb cat .config/t3os/vnc-password
```

**Go back.** `orb snapshot create t3os before-the-test` takes less than a second.
`orb snapshot restore t3os before-the-test` puts the whole machine back and stops it, and
`orb start t3os` starts it. Everything made since then is lost. A PC with t3os has no snapshots.

## Update

```sh
git fetch upstream --tags       # upstream is https://github.com/pingdotgg/t3os.git
git merge v0.0.9                # the new release
python3 -m unittest discover tests
orbstack/create.sh
```

It takes a snapshot first, and keeps the two newest of these. A file that you changed on the machine stays, and the output names
it. It stops while agents have screens open. Claude Code and Codex update themselves each hour,
and Ubuntu installs its security fixes each day.

The tests fail when a release adds a file that [files.txt](files.txt) does not know, or changes
the notes for agents. Then decide if the machine needs it.

## What differs from a PC

| On a PC | In OrbStack |
|---|---|
| Linux 7.3 from Ubuntu, with settings of t3os | The kernel of OrbStack. It already has what t3os sets, except `vm.max_map_count`: 262144 and not 1048576. All machines share it, so t3os does not touch it |
| The GPU draws the screens | The processor does. OpenGL works, and WebGL with a flag |
| Volumes for T3 Code and for projects | One disk. A full disk also stops T3 Code |
| `/tmp` stays after a restart | A restart empties it. It is on the disk on both |
| Watchdogs restart a PC that hangs | OrbStack runs the machine |
| It never sleeps | It sleeps when the Mac sleeps |
| Virtual machines and Android emulators | They do not work, because there is no `/dev/kvm` |

[files.txt](files.txt) has every file of a PC, and why it is or is not here.

## Not tested yet

- Joining a tailnet with `TS_AUTHKEY_FILE`, and pairing T3 Code over it
- Work of a signed-in Codex on its screen. Two Claude Code sessions at the same time worked
- Taking a newer t3os release, because there is none yet

## Check it

`orbstack/check.py` starts two agent screens at the same time. Chrome opens on both, and both
get mouse clicks and text at once. It fails when anything lands on the wrong screen.

```sh
orb -m t3os -u agent python3 /opt/t3os-src/orbstack/check.py /tmp
```
