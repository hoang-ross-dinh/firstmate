#!/usr/bin/env bash
# fm-bus.sh - the remote message bus front door: the one command for both bus
# transports (bin/bus-transports/git.sh and tailscale.py), and the only place that
# parses config/fmbus. Each transport gets the keys as FMBUS_<KEY> variables. docs/remote-message-bus.md owns the protocol and the operator and
# agent duties; docs/configuration.md "Remote message bus" owns config/fmbus.
#
# Usage:
#   fm-bus.sh enable --role client --pair <pair> --url <https-url> --server-cert <path>
#                      --client-cert <path> --client-key <path> [limits]       (tailscale)
#   fm-bus.sh enable --role server --pairs <p,p> --server-cert <path> --server-key <path>
#                      --client-certs <pair:path,...> [--listen 127.0.0.1:<port>]
#                      [--client-cert <path> --client-key <path>]
#                      [--queue-dir <path>] [limits]                           (tailscale)
#   fm-bus.sh enable --transport git --role client --remote <bus-remote> --pair <pair> [limits]
#   fm-bus.sh enable --transport git --role server --remote <bus-remote> --pairs <p,p> [limits]
#   fm-bus.sh enable                     (re-enable a disabled home)
#   fm-bus.sh disable [--abandon]
#   fm-bus.sh status
#   fm-bus.sh certs [--role client|server] [--host <dns-name>]...
#   fm-bus.sh send --kind <kind> [--re <task-id>|-] [--id <id>] [--pair <pair>]
#                    [--dir in|out] [--route <mate>] [--requester <mate>] [--op <name>]
#                    [--body <text> | --body-file <file|->]
#   fm-bus.sh op                         (read a task body on stdin, print its op name)
#   fm-bus.sh poll
#   fm-bus.sh ack <id>
#   fm-bus.sh open-tasks
#   fm-bus.sh get <key>
#   fm-bus.sh run serve|listen           (foreground daemon entry for a supervisor)
#   fm-bus.sh mate-op --op <name> [--mate <id>] [--id <request-id>] [-- <arg>...]
#                                        (tailscale client: one Bosun op, stdin is its input;
#                                         bin/mate-transports/https-sse.sh is the caller)
#   fm-bus.sh ensure-agent               (macOS client: load the launchd agent if missing)
#
# limits: --ack-limit-minutes N, --silence-limit-minutes N,
#         --poll-interval-seconds N (git transport only),
#         --server-transport tailscale|git (what the server's own file says)
#
# config/fmbus holds key=value lines; the transport key is tailscale (default)
# or git. A home that still has config/gitbus is refused with the rename to do.
#
# transport=tailscale: send, open-tasks and get run bin/bus-transports/tailscale.py (override with
# FM_BUS_TAILSCALE); send first applies the kind, id, body-size, credential and
# disabled-home checks. poll and ack do not apply: the listener daemon notes
# each message into the home itself, so both print a note on stderr and exit 0.
#
# transport=git: the git message bus. A pair has two branches on the bus remote:
# <pair>/in, written only by the client, and <pair>/out, written only by the
# server. One message is one commit that adds one file, msg/<utc>-<id>.md, with
# front matter id, kind and re. kind is one of: task steer answer status
# question ack done failed blocked. re is the task id, or "-".
#
# The bus clone is a bare repository under the home's data area (never under
# projects/). Its state - handled ids, the last handled commit per branch, and
# the tasks this client sent - lives under the home's state area.
#
# poll       Fetch the branches this home reads (client: <pair>/out, server:
#            <pair>/in for each pair) and print one tab-separated line per
#            message not yet handled, oldest first:
#              <branch>\t<id>\t<kind>\t<re>\t<epoch>
#            epoch is the commit time of the message. A message whose front
#            matter is missing, malformed or disagrees with its file name is
#            printed with kind "invalid" and re "-", so it can be acked and
#            dismissed. poll prints nothing and exits 0 when there is none, and
#            exits 4 only when the fetch fails. It never marks a message
#            handled. After a successful fetch it also retries pushes that an
#            earlier send left queued, and a failed retry never changes its
#            exit status. A disabled home with no open task, and a home without
#            config/fmbus, do nothing and exit 0.
# ack <id>   Mark a message handled in this home's private state. Handling an
#            id twice is a no-op. Acking a done or failed message closes the
#            task it names.
# open-tasks Print one line per task this client sent and that is not finished:
#              <task-id>\t<sent_epoch>\t<ack_epoch or ->\t<last_status_epoch or ->
#            A task is finished when its done or failed message is received
#            (git: acked). Both transports print the same four fields. It reads
#            local state only and never touches the network. Prints nothing
#            when none.
# send       Either main may send a task, and the sender owns it: the ack, done
#            and failed come back and close it.
#            --route <mate> (task only, tailscale) is a hint: the receiving main
#            may ignore it and route by scope. --requester <mate> (task only,
#            tailscale) records the local mate that asked, in the sender's own
#            record only; the note for each message about the task names it, so
#            the main can pass the result back. --op <name> (task only,
#            tailscale) makes the first body line "op: <name>". The git transport
#            carries none of the three and refuses --route and --requester.
#            Git: commit one message to the branch this role writes, then push
#            it. It prints "delivered <id> <branch>" and exits 0 only when git
#            push exits 0. When the push fails it keeps the commit queued,
#            prints nothing on stdout, names the id on stderr and exits 4. Run
#            send again with the same --id to retry, or run poll.
# enable     Write config/fmbus. With no arguments it re-enables a disabled
#            home and keeps the other settings. Changing the transport while
#            tasks are open is refused, so the client keeps reading the old
#            transport until they end.
#            A tailscale server re-run keeps the client_cert and client_key lines
#            unless --client-cert and --client-key give new ones.
#            --doorbell-pane <tmux target> (tailscale, either role) makes the
#            listener ring that pane after it saves a new note, so an idle
#            firstmate session wakes; --doorbell-match <text> makes the ring
#            require the pane title or command to contain it. A re-run with
#            neither option keeps both lines. The listener reads them at start,
#            so a running listener needs a restart to pick up a change.
# disable    Without open tasks, remove config/fmbus. With open tasks, keep
#            reading but send no new task: it sets enabled=false until the
#            tasks end. --abandon forgets the open tasks (git) or removes the
#            config and leaves the tailscale state alone (tailscale).
# status     Print the transport, role, enabled switch and open tasks. A client
#            also prints a transport mismatch with the declared server
#            transport (M-11), whether the listener daemon runs (C-7) and, for
#            tailscale, the result of ping. A "problem:" line names each fault.
#            A tailscale home with a doorbell prints "doorbell: <pane>".
# certs      Make a self-signed certificate and private key for this home under
#            data/fmbus/certs (key mode 600, never printed, never copied), and
#            print only the public certificate path. A server needs --host with
#            its tailnet DNS name. An existing pair is kept, never replaced.
# op         Read a task body on stdin. When its first line is exactly
#            "op: <name>" with a name of lowercase letters, digits and hyphens,
#            print the name. Otherwise print nothing and exit 1. A receiver maps
#            the name to a routine it already has, never to a shell string.
# get <key>  Print one value with its default: transport (tailscale), enabled
#            (true or false), ack_limit (15, minutes), silence_limit (120,
#            minutes), peer_up_after (3, minutes), poll_interval_seconds (60), plus role, pair, pairs, url,
#            remote and the other keys. Limits may be written 15, 15m or 2h and
#            print as minutes. An unset key prints nothing and exits 1, an
#            unknown key exits 3 (git) or as the Python command says.
#
# run        The foreground entry for the two daemons, so no wrapper script is
#            needed. It reads config/fmbus, exports every key as FMBUS_<KEY>,
#            sets FM_BUS_INBOX to the fm-inbox.sh next to this script (a value
#            already in the environment wins) and execs the tailscale transport
#            with --home <home>, so status finds the process. "run serve" needs
#            role=server. "run listen" works for both roles, and keeps working
#            after disable while tasks are open. The git transport has no daemon:
#            run refuses it with exit 3. A supervisor owns restarts and logs.
# launchd    WHERE the OS is macOS and the home is a tailscale client, enable
#            writes a user launchd agent and loads it. The agent runs
#            "fm-bus.sh run listen" with RunAtLoad and KeepAlive and nothing
#            else: no interval, calendar or watch key, so it only keeps the
#            listener alive and starts no scheduled job. The plist is
#            ~/Library/LaunchAgents/com.example.firstmate-bus.<home folder
#            name>.plist, rewritten by every enable that has options (so a
#            moved home or checkout is repaired), with absolute paths of this
#            checkout and the home and logs under state/. Two homes whose
#            folders have the same name would share a label: enable refuses
#            that while the first home still exists. disable removes the agent
#            together with the config. With open tasks disable keeps both, so
#            the listener keeps reading (M-5). Other systems and the server
#            role install nothing. ensure-agent loads a missing agent for an
#            enabled client and does nothing when it is loaded, so session
#            start never restarts a healthy listener. FM_BUS_OS overrides the
#            OS name (tests) and FM_BUS_LAUNCHD_DIR the plist folder.
#
# The role is only ever read from config/fmbus. It is never inferred from a
# host name or an environment variable, and config/fmbus is not on the config
# inheritance allowlist (bin/fm-config-inherit-lib.sh).
#
# Exit codes: 0 success, 1 get found no value, 2 usage or config error,
#             3 refused (wrong writer, bad kind, credential, disabled, unsafe
#             value), 4 the network step failed. Passed-through tailscale
#             commands keep the Python command's own codes.
#
# Environment: FM_HOME, FM_STATE_OVERRIDE, FM_DATA_OVERRIDE and
#              FM_CONFIG_OVERRIDE select the directories as in the other
#              scripts. FM_FMBUS_NET_TIMEOUT bounds each git fetch and push in
#              seconds (default 90). FM_BUS_TAILSCALE names the tailscale script.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=bin/fm-timeout-lib.sh
. "$SCRIPT_DIR/fm-timeout-lib.sh"

FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
CONF="$CONFIG/fmbus"
OLD_CONF="$CONFIG/gitbus"
GB_STATE="$STATE/gitbus"
CERT_DIR="$DATA/fmbus/certs"
TAILSCALE="${FM_BUS_TAILSCALE:-$SCRIPT_DIR/bus-transports/tailscale.py}"
GIT_TRANSPORT="$SCRIPT_DIR/bus-transports/git.sh"

KINDS="task steer answer status question ack done failed blocked"
NAME_RE='^[a-z0-9][a-z0-9-]{0,63}$'
MAX_BODY=65536

# An unattended watcher must never wait on a prompt: no terminal credential
# prompt and no ssh host-key or password question.
export GIT_TERMINAL_PROMPT=0
if [ -z "${GIT_SSH_COMMAND:-}" ] && [ -z "${GIT_SSH:-}" ]; then
  export GIT_SSH_COMMAND="ssh -o BatchMode=yes"
fi

usage() {
  sed -n '2,${/^#/!q;p;}' "$0" | sed 's/^# \{0,1\}//'
}

die() {  # <exit-code> <message>
  local code=$1
  shift
  echo "fm-bus: $*" >&2
  exit "$code"
}

valid_name() {  # <value>: an id, pair or task id
  printf '%s\n' "$1" | grep -Eq "$NAME_RE"
}

# --- config -----------------------------------------------------------------

cfg() {  # <key>: last assignment wins, surrounding blanks trimmed, "" if unset
  [ -f "$CONF" ] || return 0
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$CONF" | tail -n1 | sed 's/[[:space:]]*$//'
}

refuse_old_config() {
  # A silent read of the old name would hide that the home never joined the new bus.
  [ ! -f "$OLD_CONF" ] || die 2 "$OLD_CONF is no longer read: rename it to $CONF and add the line transport=git"
}

TRANSPORT=tailscale ROLE='' REMOTE='' PAIR='' PAIRS='' ENABLED=1
load_conf() {  # sets the globals above; refuses an unusable file
  local p v
  TRANSPORT=$(cfg transport)
  [ -n "$TRANSPORT" ] || TRANSPORT=tailscale
  case "$TRANSPORT" in tailscale|git) ;; *) die 2 "$CONF: transport must be tailscale or git" ;; esac
  ROLE=$(cfg role) REMOTE=$(cfg remote) PAIR=$(cfg pair) PAIRS=$(cfg pairs)
  v=$(cfg enabled)
  case "${v:-true}" in
    true|1) ENABLED=1 ;;
    false|0) ENABLED=0 ;;
    *) die 2 "$CONF: enabled must be true or false" ;;
  esac
  case "$ROLE" in
    client)
      valid_name "$PAIR" || die 2 "$CONF: role=client needs a valid pair"
      PAIRS=$PAIR
      ;;
    server)
      PAIRS=$(printf '%s' "$PAIRS" | tr ',' ' ')
      [ -n "$PAIRS" ] || die 2 "$CONF: role=server needs pairs"
      for p in $PAIRS; do
        valid_name "$p" || die 2 "$CONF: invalid pair name '$p'"
      done
      ;;
    *) die 2 "$CONF: role must be client or server" ;;
  esac
  if [ "$TRANSPORT" = git ]; then
    [ -n "$REMOTE" ] || die 2 "$CONF: transport=git needs remote"
  else
    [ -z "$REMOTE" ] || [ -n "$(cfg url)" ] || [ "$ROLE" = server ] || die 2 "$CONF: remote is a git setting: add transport=git, or set url for tailscale"
    if [ "$ROLE" = client ]; then
      [ -n "$(cfg url)" ] || die 2 "$CONF: transport=tailscale needs url"
    else
      check_listen "$(cfg_listen)" 2
    fi
  fi
  minutes ack_limit 15 >/dev/null
  minutes silence_limit 120 >/dev/null
  minutes peer_up_after 3 >/dev/null
}

need_conf() {  # an absent file is "off": refuse, because the caller meant to use the bus
  refuse_old_config
  [ -f "$CONF" ] || die 2 "the message bus is not configured (no $CONF)"
  load_conf
}

cfg_listen() { local v; v=$(cfg listen); printf '%s\n' "${v:-127.0.0.1:8443}"; }

check_listen() {  # <addr> <exit-code>: the service binds loopback only, never every interface
  printf '%s\n' "$1" | grep -Eq '^127\.0\.0\.1:[0-9]{1,5}$' ||
    die "$2" "listen must be 127.0.0.1:<port>: the service never binds another address"
}

minutes() {  # <key> <default>: a limit as whole minutes; accepts 15, 15m or 2h
  local key=$1 v n
  v=$(cfg "$key")
  [ -n "$v" ] || v=$(cfg "${key}_minutes")
  [ -n "$v" ] || v=$2
  printf '%s\n' "$v" | grep -Eq '^[0-9]+[mh]?$' || die 2 "$CONF: $key must be a whole number of minutes (15, 15m, 2h)"
  n=${v%[mh]}
  [ "$n" -gt 0 ] || die 2 "$CONF: $key must be positive"
  case "$v" in *h) n=$((n * 60)) ;; esac
  printf '%s\n' "$n"
}

interval() {
  local v
  v=$(cfg poll_interval_seconds)
  [ -n "$v" ] || v=60
  case "$v" in ''|*[!0-9]*|0) die 2 "$CONF: poll_interval_seconds must be a positive whole number" ;; esac
  printf '%s\n' "$v"
}

# --- transports -------------------------------------------------------------

export_conf() {  # every config key becomes FMBUS_<KEY>; limits are normalized to minutes
  local k v
  while IFS='=' read -r k v; do
    k=$(printf '%s' "$k" | tr -d '[:space:]')
    case "$k" in ''|'#'*|*[!a-z_]*) continue ;; esac
    v=$(cfg "$k")
    export "FMBUS_$(printf '%s' "$k" | tr '[:lower:]' '[:upper:]')=$v"
  done < "$CONF"
  export FMBUS_TRANSPORT="$TRANSPORT" FMBUS_ACK_LIMIT FMBUS_SILENCE_LIMIT FMBUS_PEER_UP_AFTER
  FMBUS_ACK_LIMIT=$(minutes ack_limit 15)
  FMBUS_SILENCE_LIMIT=$(minutes silence_limit 120)
  FMBUS_PEER_UP_AFTER=$(minutes peer_up_after 3)
  [ "$ENABLED" -eq 1 ] && FMBUS_ENABLED=true || FMBUS_ENABLED=false
  export FMBUS_ENABLED FM_HOME
}

py() {  # <sub> [args...]: run the active transport with this home's config
  local script=$GIT_TRANSPORT
  [ "$TRANSPORT" = tailscale ] && script=$TAILSCALE
  [ -x "$script" ] || die 3 "the transport script $script is not executable"
  export_conf
  "$script" "$@"
}

proc_running() {  # <sub>: is "tailscale.py <sub>" running for this home?
  local base pid cmd
  base=$(basename "$TAILSCALE")
  for pid in $(pgrep -f "$base $1" 2>/dev/null || true); do
    [ "$pid" != "$$" ] || continue
    cmd=$(ps -o command= -p "$pid" 2>/dev/null) || continue
    # A process started with --home belongs to that home only.
    case "$cmd" in
      *"--home "*) case "$cmd" in *"--home $FM_HOME"*) return 0 ;; esac ;;
      *"$base $1"*) return 0 ;;
    esac
  done
  return 1
}

# --- launchd agent (macOS client) --------------------------------------------

bus_os() { printf '%s\n' "${FM_BUS_OS:-$(uname -s)}"; }

# The agent only exists to keep "run listen" alive, so it applies exactly where a
# listener runs under a user session: a tailscale client on macOS.
agent_applies() { [ "$(bus_os)" = Darwin ] && [ "$ROLE" = client ] && [ "$TRANSPORT" = tailscale ]; }

# The label comes from the home folder name, not its full path: a moved home keeps
# its label, so enable rewrites the one plist instead of leaving a second agent
# that still points at the old path.
agent_label() {
  local slug
  slug=$(basename "$FM_HOME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//')
  printf 'com.example.firstmate-bus.%s\n' "${slug:-home}"
}

agent_plist() { printf '%s/%s.plist\n' "${FM_BUS_LAUNCHD_DIR:-$HOME/Library/LaunchAgents}" "$(agent_label)"; }

launchctl_cmd() {
  command -v launchctl >/dev/null 2>&1 || die 3 "launchctl was not found: the launchd agent needs macOS"
  launchctl "$@"
}

agent_loaded() { launchctl_cmd list "$(agent_label)" >/dev/null 2>&1; }

xml_escape() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
xml_unescape() { printf '%s' "$1" | sed 's/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'; }

agent_plist_home() {  # the FM_HOME an installed plist was written for
  local v
  v=$(sed -n 's|.*<key>FM_HOME</key><string>\(.*\)</string>.*|\1|p' "$1" | head -n1)
  xml_unescape "$v"
}

agent_write_plist() {
  local plist tmp log
  plist=$(agent_plist)
  log=$(xml_escape "$STATE/fmbus-listen.log")
  mkdir -p "$(dirname "$plist")" "$STATE"
  tmp=$(mktemp "$plist.XXXXXX")
  # No StartInterval, StartCalendarInterval, WatchPaths or QueueDirectories: the
  # agent keeps a process alive and must never start a scheduled job (D-8). launchd
  # gives an agent a bare PATH, so the enabling shell's PATH is stored for python3.
  cat > "$tmp" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$(agent_label)</string>
  <key>ProgramArguments</key>
  <array>
    <string>$(xml_escape "$SCRIPT_DIR/fm-bus.sh")</string>
    <string>run</string>
    <string>listen</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>FM_HOME</key><string>$(xml_escape "$FM_HOME")</string>
    <key>PATH</key><string>$(xml_escape "$PATH")</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$log</string>
  <key>StandardErrorPath</key><string>$log</string>
</dict>
</plist>
EOF
  chmod 644 "$tmp"
  mv -f "$tmp" "$plist"
}

# <rewrite 1|0>: 1 always writes the plist and reloads a loaded agent, so a new
# config or a moved home takes effect. 0 only loads a missing agent.
agent_install() {
  local rewrite=$1 plist old uid
  plist=$(agent_plist)
  if [ "$rewrite" -eq 0 ] && agent_loaded; then return 0; fi
  if [ -f "$plist" ]; then
    old=$(agent_plist_home "$plist")
    if [ -n "$old" ] && [ "$old" != "$FM_HOME" ] && [ -d "$old" ]; then
      die 3 "the launchd label $(agent_label) belongs to the home $old, which still exists: give this home a folder name of its own"
    fi
  fi
  uid=$(id -u)
  agent_write_plist
  # bootstrap fails when the label is already loaded, so unload first.
  if agent_loaded; then launchctl_cmd bootout "gui/$uid/$(agent_label)" >/dev/null 2>&1 || true; fi
  launchctl_cmd bootstrap "gui/$uid" "$plist" || die 4 "launchctl could not load $plist"
  echo "agent: loaded $(agent_label)"
}

agent_remove() {
  local plist
  plist=$(agent_plist)
  # The plist is the record that this home ever had an agent, so a home that never
  # did (a server, a git client) makes no launchctl call at all.
  [ "$(bus_os)" = Darwin ] && [ -f "$plist" ] || return 0
  if agent_loaded; then
    launchctl_cmd bootout "gui/$(id -u)/$(agent_label)" >/dev/null 2>&1 || die 4 "launchctl could not unload $(agent_label)"
  fi
  rm -f "$plist"
  echo "agent: removed $(agent_label)"
}

cmd_ensure_agent() {
  refuse_old_config
  [ -f "$CONF" ] || return 0
  load_conf
  [ "$ENABLED" -eq 1 ] || return 0
  agent_applies || return 0
  agent_install 0
}

cmd_run() {
  local verb=${1:-}
  case "$verb" in serve|listen) ;; *) die 2 "run needs serve or listen" ;; esac
  need_conf
  [ "$TRANSPORT" = tailscale ] || die 3 "transport=git has no daemon: the monitoring source polls the bus remote"
  [ "$verb" != serve ] || [ "$ROLE" = server ] || die 3 "run serve needs role=server in $CONF"
  [ -x "$TAILSCALE" ] || die 3 "the transport script $TAILSCALE is not executable"
  export_conf
  # An explicit path, so the daemon never depends on where the transport script lives.
  export FM_BUS_INBOX="${FM_BUS_INBOX:-$SCRIPT_DIR/fm-inbox.sh}"
  exec "$TAILSCALE" "$verb" --home "$FM_HOME"
}

CRED_RE='(glpat-[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|xox[abprs]-[A-Za-z0-9-]{10,}|sk-ant-[A-Za-z0-9_-]{10,}|sk-[A-Za-z0-9]{32,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|[Aa]uthorization:[[:space:]]*(Bearer|Basic)[[:space:]]+[A-Za-z0-9._~+/=-]{12,}|://[^/[:space:]@]+:[^/[:space:]@]+@|(password|passwd|secret|token|api[_-]?key)[A-Za-z_-]*[[:space:]]*=[[:space:]]*[^[:space:]]{8,})'

# --- commands ---------------------------------------------------------------

KNOWN_KEYS="transport enabled role remote pair pairs url server_cert server_key client_cert client_key client_certs listen queue_dir server_transport poll_interval_seconds ack_limit silence_limit doorbell_pane doorbell_match peer_up_after"

cmd_get() {
  local key=${1:-} v
  [ -n "$key" ] || die 2 "get needs a key"
  refuse_old_config
  if [ -f "$CONF" ]; then load_conf; fi
  case "$key" in
    transport) printf '%s\n' "$TRANSPORT" ;;
    enabled) if [ -f "$CONF" ] && [ "$ENABLED" -eq 1 ]; then echo true; else echo false; fi ;;
    ack_limit|ack_limit_minutes) minutes ack_limit 15 ;;
    silence_limit|silence_limit_minutes) minutes silence_limit 120 ;;
    peer_up_after) minutes peer_up_after 3 ;;
    poll_interval_seconds) interval ;;
    *)
      case " $KNOWN_KEYS " in *" $key "*) ;; *) die 3 "unknown key '$key'" ;; esac
      v=$(cfg "$key")
      [ -n "$v" ] || exit 1
      printf '%s\n' "$v"
      ;;
  esac
}

write_conf() {  # <enabled true|false> <line>...: the whole file, atomically
  local en=$1 tmp l
  shift
  mkdir -p "$CONFIG"
  tmp=$(mktemp "$CONFIG/.fmbus.XXXXXX")
  {
    echo "# Remote message bus. Written by fm-bus.sh enable and disable."
    echo "enabled=$en"
    for l in "$@"; do printf '%s\n' "$l"; done
  } > "$tmp"
  mv -f "$tmp" "$CONF"
}

set_enabled() {  # <true|false>: change only the switch, keep every other line
  local tmp
  tmp=$(mktemp "$CONFIG/.fmbus.XXXXXX")
  { grep -v '^[[:space:]]*enabled[[:space:]]*=' "$CONF" || true; echo "enabled=$1"; } > "$tmp"
  mv -f "$tmp" "$CONF"
}

open_count() {  # the number of open tasks, or "?" when this home cannot tell
  local n
  [ -f "$CONF" ] || { echo 0; return 0; }
  load_conf
  if n=$(py open-tasks 2>/dev/null); then
    printf '%s' "$n" | awk 'NF { c++ } END { print c + 0 }'
  else
    echo '?'
  fi
}

unsafe_value() {  # a pasted private key or token has no place in the config
  case "$1" in -----*) die 3 "a certificate or key option takes a file path, never its content" ;; esac
}

cmd_enable() {
  local role="" transport=tailscale remote="" pair="" pairs="" url="" scert="" ccert="" ckey="" skey=""
  local ccerts="" listen="" qdir="" stransport="" ack="" sil="" poll="" lines=() p old n
  local dpane="" dmatch=""
  refuse_old_config
  if [ "$#" -eq 0 ]; then
    [ -f "$CONF" ] || die 2 "enable needs --role and the settings of its transport"
    load_conf
    set_enabled true
    echo "enabled"
    if agent_applies; then agent_install 0; fi
    return 0
  fi
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || die 2 "$1 needs a value"
    case "$1" in
      --role) role=$2 ;;
      --transport) transport=$2 ;;
      --remote) remote=$2 ;;
      --pair) pair=$2 ;;
      --pairs) pairs=$2 ;;
      --url) url=$2 ;;
      --server-cert) scert=$2 ;;
      --client-cert) ccert=$2 ;;
      --client-key) ckey=$2 ;;
      --server-key) skey=$2 ;;
      --client-certs) ccerts=$2 ;;
      --listen) listen=$2 ;;
      --queue-dir) qdir=$2 ;;
      --server-transport) stransport=$2 ;;
      --ack-limit-minutes) ack=$2 ;;
      --silence-limit-minutes) sil=$2 ;;
      --poll-interval-seconds) poll=$2 ;;
      --doorbell-pane) dpane=$2 ;;
      --doorbell-match) dmatch=$2 ;;
      *) die 2 "unknown enable option '$1'" ;;
    esac
    unsafe_value "$2"
    shift 2
  done
  case "$transport" in tailscale|git) ;; *) die 2 "--transport must be tailscale or git" ;; esac
  case "$stransport" in ''|tailscale|git) ;; *) die 2 "--server-transport must be tailscale or git" ;; esac
  if [ -f "$CONF" ]; then
    old=$(cfg transport)
    old=${old:-tailscale}
    n=$(open_count)
    if [ "$old" != "$transport" ] && [ "$n" != 0 ]; then
      die 3 "transport $old has open tasks: the home keeps reading it until they end, so the transport cannot change now"
    fi
  fi
  case "$role" in
    client)
      [ -z "$pairs" ] || die 2 "a client takes --pair, not --pairs"
      valid_name "$pair" || die 2 "a client needs a valid --pair (lowercase letters, digits, hyphens)"
      lines=("role=client" "transport=$transport" "pair=$pair")
      ;;
    server)
      [ -z "$pair" ] || die 2 "a server takes --pairs, not --pair"
      [ -n "$pairs" ] || die 2 "a server needs --pairs"
      for p in $(printf '%s' "$pairs" | tr ',' ' '); do
        valid_name "$p" || die 2 "invalid pair name '$p'"
      done
      lines=("role=server" "transport=$transport" "pairs=$pairs")
      ;;
    *) die 2 "--role must be client or server" ;;
  esac
  if [ "$transport" = git ]; then
    [ -n "$remote" ] || die 2 "enable needs --remote"
    # A credential in the remote URL would be stored in the config and in the bus
    # clone; ssh keys or a credential helper carry the login instead.
    if printf '%s\n' "$remote" | grep -Eq '://[^/@]*:[^/@]*@'; then
      die 3 "the remote must not embed a password or token"
    fi
    lines+=("remote=$remote")
    [ -z "$poll" ] || lines+=("poll_interval_seconds=$poll")
  elif [ "$role" = client ]; then
    printf '%s\n' "$url" | grep -Eq '^https://[A-Za-z0-9._-]+(:[0-9]{1,5})?/?$' ||
      die 2 "a tailscale client needs --url https://<host>[:port] with no login in it"
    [ -n "$scert" ] && [ -n "$ccert" ] && [ -n "$ckey" ] || die 2 "a tailscale client needs --server-cert, --client-cert and --client-key"
    lines+=("url=$url" "server_cert=$scert" "client_cert=$ccert" "client_key=$ckey")
  else
    [ -n "$scert" ] && [ -n "$skey" ] && [ -n "$ccerts" ] || die 2 "a tailscale server needs --server-cert, --server-key and --client-certs"
    listen=${listen:-127.0.0.1:8443}
    check_listen "$listen" 3
    for p in $(printf '%s' "$pairs" | tr ',' ' '); do
      case ",$ccerts," in *",$p:"?*) ;; *) die 2 "--client-certs has no certificate for pair $p" ;; esac
    done
    lines+=("listen=$listen" "queue_dir=${qdir:-$DATA/fmbus/queue}" "server_cert=$scert" "server_key=$skey" "client_certs=$ccerts")
    # The box listener reads the service as a client and needs a clientAuth certificate.
    # Without these two lines it presents server_cert (serverAuth only) and the handshake
    # fails, so a re-run keeps what an earlier enable or the operator wrote.
    ccert=${ccert:-$(cfg client_cert)}
    ckey=${ckey:-$(cfg client_key)}
    [ -z "$ccert" ] || lines+=("client_cert=$ccert")
    [ -z "$ckey" ] || lines+=("client_key=$ckey")
  fi
  if [ "$transport" = tailscale ]; then
    # Like client_cert above: a re-run that names neither option must not
    # silently turn the doorbell off.
    dpane=${dpane:-$(cfg doorbell_pane)}
    dmatch=${dmatch:-$(cfg doorbell_match)}
    case "$dpane" in
      -*|*[!A-Za-z0-9_.:%@=-]*) die 2 "--doorbell-pane must be a plain tmux target such as example-session:0.0" ;;
    esac
    case "$dmatch" in *[[:cntrl:]]*) die 2 "--doorbell-match must not hold a control character" ;; esac
    [ -z "$dmatch" ] || [ -n "$dpane" ] || die 2 "--doorbell-match needs a doorbell pane"
    [ -z "$dpane" ] || lines+=("doorbell_pane=$dpane")
    [ -z "$dmatch" ] || lines+=("doorbell_match=$dmatch")
  fi
  [ -z "$stransport" ] || lines+=("server_transport=$stransport")
  [ -z "$ack" ] || lines+=("ack_limit=$ack")
  [ -z "$sil" ] || lines+=("silence_limit=$sil")
  write_conf true "${lines[@]}"
  # Validate what was written (limits included) so a typo fails now.
  load_conf
  [ "$TRANSPORT" != git ] || interval >/dev/null
  echo "enabled role=$role transport=$transport"
  # A home that is no longer a macOS tailscale client must not keep an agent
  # that runs a listener for its old role.
  if agent_applies; then agent_install 1; else agent_remove; fi
}


cmd_disable() {
  local abandon=0 n git=0
  refuse_old_config
  [ "${1:-}" != --abandon ] || { abandon=1; shift; }
  [ "$#" -eq 0 ] || die 2 "unknown disable option '$1'"
  if [ ! -f "$CONF" ]; then
    echo "already off"
    return 0
  fi
  [ "$(cfg transport)" != git ] || git=1
  if [ "$abandon" -eq 1 ]; then
    # Only the git transport keeps state this script may clear; the tailscale
    # state belongs to its script and stays.
    if [ "$git" -eq 1 ]; then rm -rf "$GB_STATE/open"; fi
    n=0
  fi
  n=${n:-$(open_count)}
  if [ "$n" = 0 ]; then
    rm -f "$CONF"
    echo "disabled: config removed"
    agent_remove
    return 0
  fi
  # Open tasks keep the home reading its inbound messages; only new tasks stop.
  set_enabled false
  echo "disabled: $n open task(s), still reading until they end"
}

# --- tailscale send ---------------------------------------------------------

ts_send() {
  local kind="" id="" re="" body="" have_body=0 body_file="" args=() op="" route="" requester=""
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || die 2 "$1 needs a value"
    case "$1" in
      --kind) kind=$2 ;;
      --id) id=$2 ;;
      # "-" means "answers no task" (the git transport's spelling). The tailscale wire
      # format spells that as an empty re, which the Python command cannot take as "-".
      --re) re=$2; [ "$re" != - ] || { re=""; shift 2; continue; } ;;
      --body) body=$2; have_body=1; shift 2; continue ;;
      --body-file) body_file=$2; have_body=1; shift 2; continue ;;
      --op) op=$2; shift 2; continue ;;
      --route) route=$2 ;;
      --requester) requester=$2 ;;
      --pair) ;;
      *) die 2 "unknown send option '$1'" ;;
    esac
    args+=("$1" "$2")
    shift 2
  done
  [ -n "$kind" ] || die 2 "send needs --kind"
  case " $KINDS " in *" $kind "*) ;; *) die 3 "kind must be one of: $KINDS" ;; esac
  [ -z "$re" ] || [ "$re" = - ] || valid_name "$re" || die 3 "--re must be a task id or -"
  [ -z "$id" ] || valid_name "$id" || die 3 "--id must be lowercase letters, digits and hyphens"
  if [ "$kind" = task ] && [ "$ENABLED" -eq 0 ]; then
    die 3 "the message bus is disabled: no new task is sent"
  fi
  # A name only: it is dispatched on by the receiver, so it must never hold a command.
  [ -z "$route" ] || { [ "$kind" = task ] && valid_name "$route"; } || die 3 "--route names one mate and only a task takes it"
  [ -z "$requester" ] || { [ "$kind" = task ] && valid_name "$requester"; } || die 3 "--requester names one mate and only a task takes it"
  [ -z "$op" ] || { [ "$kind" = task ] && valid_name "$op"; } || die 3 "--op is a name of lowercase letters, digits and hyphens and only a task takes it"
  if [ -n "$body_file" ]; then
    if [ "$body_file" = - ]; then body=$(cat); else body=$(cat "$body_file") || die 2 "cannot read $body_file"; fi
  fi
  if [ -n "$op" ]; then
    body="op: $op${body:+$'\n'$body}"
    have_body=1
  fi
  [ "${#body}" -le "$MAX_BODY" ] || die 3 "the message body is over $MAX_BODY bytes: reference code and data, do not paste them"
  if printf '%s\n' "$body" | grep -Eq "$CRED_RE"; then
    die 3 "the message body looks like it holds a credential or token"
  fi
  [ "$have_body" -eq 0 ] || args+=(--body "$body")
  py send "${args[@]}"
}

# --- certificates -----------------------------------------------------------

cmd_certs() {
  local role="" hosts="" h name crt key cnf eku san=""
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || die 2 "$1 needs a value"
    case "$1" in
      --role) role=$2 ;;
      --host) hosts="$hosts $2" ;;
      *) die 2 "unknown certs option '$1'" ;;
    esac
    shift 2
  done
  if [ -z "$role" ] && [ -f "$CONF" ]; then role=$(cfg role); fi
  case "$role" in client|server) ;; *) die 2 "certs needs --role client or --role server" ;; esac
  command -v openssl >/dev/null 2>&1 || die 3 "certs needs openssl"
  name=$role
  crt="$CERT_DIR/$name.crt"
  key="$CERT_DIR/$name.key"
  if [ -f "$crt" ] && [ -f "$key" ]; then
    # A new certificate would break the trust the other side already holds.
    echo "fm-bus: certificate already exists, kept: $crt" >&2
    printf '%s\n' "$crt"
    return 0
  fi
  { [ ! -e "$crt" ] && [ ! -e "$key" ]; } || die 3 "only one of $crt and $key exists: remove both to start over"
  if [ "$role" = server ]; then
    [ -n "$hosts" ] || die 2 "a server certificate needs --host <its tailnet DNS name>"
    eku=serverAuth
    san="subjectAltName=DNS:localhost,IP:127.0.0.1"
    for h in $hosts; do
      printf '%s\n' "$h" | grep -Eq '^[A-Za-z0-9.-]+$' || die 2 "invalid --host '$h'"
      san="$san,DNS:$h"
    done
  else
    eku=clientAuth
  fi
  (
    umask 077
    mkdir -p "$CERT_DIR"
    chmod 700 "$CERT_DIR"
    cnf=$(mktemp "$CERT_DIR/.cnf.XXXXXX")
    trap 'rm -f "$cnf"' EXIT
    {
      printf '[req]\ndistinguished_name=dn\nprompt=no\nx509_extensions=ext\n[dn]\nCN=fmbus-%s\n' "$role"
      printf '[ext]\nbasicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=%s\n' "$eku"
      printf 'subjectKeyIdentifier=hash\n'
      [ -z "$san" ] || printf '%s\n' "$san"
    } > "$cnf"
    openssl ecparam -name prime256v1 -genkey -noout -out "$key" 2>/dev/null
    openssl req -new -x509 -key "$key" -config "$cnf" -days 3650 -out "$crt" 2>/dev/null
    chmod 600 "$key"
    chmod 644 "$crt"
  ) || { rm -f "$crt" "$key"; die 3 "openssl could not make the certificate"; }
  printf '%s\n' "$crt"
}

# --- status -----------------------------------------------------------------

cmd_status() {
  local n st rc=0
  refuse_old_config
  if [ ! -f "$CONF" ]; then
    echo "off: no $CONF"
    return 0
  fi
  load_conf
  n=$(open_count)
  echo "transport: $TRANSPORT"
  echo "role: $ROLE"
  # R3-2: the bus joins exactly two main firstmates, so a second pair means a third party.
  case "$ROLE:$PAIRS" in server:*" "*) echo "problem: more than one pair: only the two main firstmates use the bus" ;; esac
  if [ "$ENABLED" -eq 1 ]; then echo "enabled: true"; else echo "enabled: false"; fi
  echo "open tasks: $n"
  if [ "$ROLE" = client ]; then
    st=$(cfg server_transport)
    if [ -n "$st" ]; then
      echo "server transport: $st"
      if [ "$st" != "$TRANSPORT" ]; then
        echo "problem: transport mismatch: this client uses $TRANSPORT and its server uses $st"
      fi
    fi
  fi
  if [ "$TRANSPORT" = git ]; then
    echo "listener: not applicable, the monitoring source polls the bus remote"
    return 0
  fi
  [ -z "$(cfg doorbell_pane)" ] || echo "doorbell: $(cfg doorbell_pane)"
  if agent_applies; then
    if agent_loaded; then
      echo "agent: loaded $(agent_label)"
    else
      echo "agent: not loaded $(agent_label)"
      if [ "$ENABLED" -eq 1 ]; then echo "problem: the launchd agent is not loaded: run fm-bus.sh enable"; fi
    fi
  fi
  if proc_running listen; then
    echo "listener: running"
  else
    echo "listener: not running"
    if [ "$ENABLED" -eq 1 ] || [ "$n" != 0 ]; then echo "problem: the listener daemon is not running"; fi
  fi
  if [ "$ROLE" = server ]; then
    if proc_running serve; then echo "service: running"; else echo "service: not running"; echo "problem: the service is not running"; fi
  else
    (export_conf; fm_run_timed 20 "$TAILSCALE" check >/dev/null 2>&1) || rc=$?
    if [ "$rc" -eq 0 ]; then echo "check: ok"; else echo "check: failed"; echo "problem: the server did not answer ping"; fi
  fi
  return 0
}

cmd_op() {
  local first
  IFS= read -r first || true
  case "$first" in "op: "*) ;; *) exit 1 ;; esac
  first=${first#op: }
  valid_name "$first" || exit 1
  printf '%s\n' "$first"
}

transport_of() { local t; t=$(cfg transport); printf '%s\n' "${t:-tailscale}"; }

[ "$#" -gt 0 ] || { usage; exit 2; }
cmd=$1
shift
case "$cmd" in
  -h|--help|help) usage ;;
  enable) cmd_enable "$@" ;;
  disable) cmd_disable "$@" ;;
  status) cmd_status "$@" ;;
  certs) cmd_certs "$@" ;;
  op) cmd_op ;;
  mate-op)
    need_conf
    [ "$TRANSPORT" = tailscale ] || die 3 "mate-op needs transport=tailscale"
    py mate-op "$@"
    ;;
  run) cmd_run "$@" ;;
  ensure-agent) cmd_ensure_agent ;;
  get) cmd_get "$@" ;;
  send)
    need_conf
    if [ "$TRANSPORT" = git ]; then
      for a in "$@"; do
        case "$a" in --route|--requester|--op) die 3 "$a is not carried by the git transport: use transport=tailscale" ;; esac
      done
      py send "$@"
    else
      ts_send "$@"
    fi
    ;;
  poll|ack)
    refuse_old_config
    [ -f "$CONF" ] || exit 0
    load_conf
    if [ "$TRANSPORT" = git ]; then py "$cmd" "$@"; else echo "fm-bus: $cmd does not apply to transport=tailscale: the listener notes each message" >&2; fi
    ;;
  open-tasks)
    refuse_old_config
    [ -f "$CONF" ] || exit 0
    load_conf
    py open-tasks
    ;;
  *) echo "fm-bus: unknown command '$cmd'" >&2; usage >&2; exit 2 ;;
esac
