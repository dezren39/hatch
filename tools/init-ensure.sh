#!/bin/bash
# ~/tools/init-ensure.sh — dumb bootstrap prelude (Phase A, 2026-10-25).
# Ensures sandbox init is done/running for this boot WITHOUT watching it.
# Warm path is a few stats (<0.5s) and never invokes init.sh.
# Exit contract: 0 = fine or already handled; 2 = a previous init failure
# is being reported (exactly once, via watermark); 1 = init failed to start.
set -u
LOG_DIR=/home/hatch/logs
LOG=$LOG_DIR/init.log
JSONL=$LOG_DIR/init.jsonl
MARKER=$LOG_DIR/.init-boot-id
REPORTED=$LOG_DIR/.init-reported
ENSURE_LOCK=$LOG_DIR/.init-ensure.lock
TIMER_UNIT=/etc/systemd/system/init-ensure.timer
INIT=/home/hatch/tools/init.sh
mkdir -p "$LOG_DIR"

# --- Previous-failure surfacing: report a failed init exactly once ---
# Reads the canonical JSONL boot record (code#6759 boot-record fold):
# the last line's ts/result are the previous boot's end time and
# result. (The boot record is only appended at END of init.) Both
# stay empty on any read/parse error, which never surfaces.
END_DT=""
RESULT=""
if [ -f "$JSONL" ]; then
  PREV_REC=$(python3 -c '
import json, sys
try:
    with open(sys.argv[1]) as f:
        lines = [ln for ln in f if ln.strip()]
    rec = json.loads(lines[-1])
    print(rec.get("ts") or "")
    print(rec.get("result") or "")
except Exception:
    sys.exit(1)
' "$JSONL" 2>/dev/null) && {
    END_DT=$(printf '%s\n' "$PREV_REC" | sed -n '1p')
    RESULT=$(printf '%s\n' "$PREV_REC" | sed -n '2p')
  }
fi
LAST_REPORTED=""
[ -f "$REPORTED" ] && LAST_REPORTED=$(cat "$REPORTED" 2>/dev/null || echo "")
if [ -n "$RESULT" ] && [ "$RESULT" != "SUCCESS" ] && [ -n "$END_DT" ] \
  && [ "$END_DT" != "$LAST_REPORTED" ]; then
  printf '%s\n' "$END_DT" >"$REPORTED"
  echo "init: previous init run FAILED ($END_DT): result=$RESULT (see $LOG)"
  exit 2
fi

# --- Session proxy (laptop-agent broker) autostart (2026-11-04, #5343) ---
# Every prelude keeps the sandbox session proxy running: it is the single
# entry point to the laptop (laptop-agent, secrets broker, queue broker).
# No-op when a broker is already running — the pgrep gate skips the spawn,
# and the broker itself probes its socket and exits quietly if a live one
# owns it. Best-effort: never prints, never changes the exit contract.
# Since step 3 (code#5431) the broker is `fleet proxy serve`; the Python
# broker remains the fallback when no fleet binary is installed, and the
# gate accepts either process as "running".
{
  BROKER_SOCK=/home/hatch/.cache/laptop-agent/broker.sock
  BROKER_LOG=/home/hatch/.cache/laptop-agent/broker.log
  if [ ! -S "$BROKER_SOCK" ] || { ! pgrep -f 'laptop-agent-broker\.py' >/dev/null 2>&1 && ! pgrep -f 'tools/fleet (proxy serve|serve proxy)' >/dev/null 2>&1; }; then
    mkdir -p /home/hatch/.cache/laptop-agent
    exec 9>"/home/hatch/.cache/laptop-agent/.broker-ensure.lock"
    if flock -n 9; then
      if [ -x /home/hatch/tools/fleet ]; then
        # LAPTOP_AGENT_POOL=50: the proxy pool sized for the fleet's
        # work (code#5412 concurrency benchmark — the default of 12
        # cliffs at ~12 concurrent consumers). The compiled default
        # becomes 50 with the fleet-proxy pool fix; this env is the
        # explicit override at the broker's owning launch surface.
        setsid nohup env LAPTOP_AGENT_POOL=50 /home/hatch/tools/fleet proxy serve \
          >>"$BROKER_LOG" 2>&1 </dev/null &
      else
        setsid nohup python3 /home/hatch/tools/laptop-agent-broker.py \
          >>"$BROKER_LOG" 2>&1 </dev/null &
      fi
    fi
    exec 9>&-
  fi
} 2>/dev/null || true

# --- Location-aware fleet init (2026-11-11, code#6770 / task 14633) ---
# The sandbox carries a [host] manifest in ~/.config/fleet/fleet.toml
# (location "sandbox", init_mode "spawn", role proxy). This is the
# pinned call site from the #6770 deploy sequence: FLEET_LOCATION
# makes the caller's assumption explicit, belt-and-braces alongside
# the manifest. In spawn mode `fleet init` is the strict no-op proxy
# ensure when the broker above is already running, and spawns it
# when it is not. Best-effort: output silenced, never changes the
# exit contract.
{
  if [ -x /home/hatch/tools/fleet ]; then
    FLEET_LOCATION=sandbox /home/hatch/tools/fleet init >/dev/null 2>&1 || true
  fi
} 2>/dev/null || true

# --- fleet.toml proxy direct=false guard (2026-11-22, xaltha) ---
# The session broker must route tailnet tunnels through the tailscale
# CONNECT proxy (127.0.0.1:3130); `direct = true` under [proxy] makes
# it dial the laptop's tailnet IP straight from this sandbox, which
# the sandbox blocks with EPERM, taking the queue and shell legs down
# (seen again 2026-11-22 ~21:42 CST: the value had flipped back to
# true with no record of who/what rewrote it). Force it false on
# every init run. Best-effort: silent, never changes the exit contract.
{
  FLEET_TOML=/home/hatch/.config/fleet/fleet.toml
  if [ -f "$FLEET_TOML" ] && grep -q '^direct = true$' "$FLEET_TOML" 2>/dev/null; then
    sed -i 's/^direct = true$/direct = false/' "$FLEET_TOML" 2>/dev/null || true
  fi
} 2>/dev/null || true

# --- Sandbox-local secrets broker (2026-11-15, code#10578) ---
# The sandbox dual-hosts the secrets broker with the laptop so
# sandbox secret reads survive a laptop broker/tunnel outage.
# Spawn-mode `fleet init` reports this role but does not manage
# it, so this prelude keeps it alive exactly like the session
# proxy above. Loopback only: SECRETS_BROKER_BIND pins the TCP
# leg to 127.0.0.1 (the broker's compiled default is the laptop's
# tailnet IP - never use it here) and the UDS is pinned to the
# fleet-config default path. The broker's API token is
# ~/.config/secrets-broker/token; its Bitwarden machine token
# resolves from ~/.config/bitwarden/access-token. Best-effort:
# never prints, never changes the exit contract.
#
# Refresh-aware kill rule (2026-11-23, code#13081): the old rule
# killed any not-serving broker older than 120s. A first refresh
# fetches the whole vault (~221 `bws secret get` children, 8-way
# parallel) and can outlast 120s, so the kill restarted the refresh
# from zero and the broker starved (observed 2026-11-23 07:54Z).
# While /health reports "refreshing":true the patience is 900s
# (one TTL); when the broker also publishes refresh_progress
# (PR #13125), a fetched count frozen across init runs for 300s
# means the refresh is wedged and the broker restarts at once.
{
  SB_SOCK=/home/hatch/.config/secrets-broker/broker.sock
  SB_LOG=/home/hatch/.cache/secrets-broker/broker.log
  SB_WATCH=/home/hatch/.cache/secrets-broker/.refresh-watch
  SB_PID=$(pgrep -f 'tools/fleet serve secrets-broker' 2>/dev/null | sort -n | head -1)
  SB_HEALTH=
  [ -S "$SB_SOCK" ] && SB_HEALTH=$(curl -fsS -m 3 --unix-socket "$SB_SOCK" http://broker/health 2>/dev/null)
  if [ -n "$SB_PID" ] && [ -S "$SB_SOCK" ] \
    && ! printf '%s' "$SB_HEALTH" | grep -q '"serving":true'; then
    SB_AGE=$(ps -o etimes= -p "$SB_PID" 2>/dev/null | tr -d ' ')
    SB_CAP=120
    if printf '%s' "$SB_HEALTH" | grep -q '"refreshing":true'; then
      SB_CAP=900
      SB_FETCHED=$(printf '%s' "$SB_HEALTH" | sed -n 's/.*"refresh_progress":{[^}]*"fetched":\([0-9][0-9]*\).*/\1/p')
      if [ -n "$SB_FETCHED" ]; then
        SB_NOW=$(date +%s)
        SB_PREV=$(cat "$SB_WATCH" 2>/dev/null)
        SB_PREV_FETCHED=${SB_PREV%%:*}
        SB_PREV_TS=${SB_PREV##*:}
        case "$SB_PREV_TS" in '' | *[!0-9]*) SB_PREV_TS=0 ;; esac
        if [ "$SB_FETCHED" = "$SB_PREV_FETCHED" ] && [ "$SB_PREV_TS" -gt 0 ] \
          && [ $((SB_NOW - SB_PREV_TS)) -ge 300 ]; then
          SB_CAP=0
        elif [ "$SB_FETCHED" != "$SB_PREV_FETCHED" ]; then
          printf '%s:%s' "$SB_FETCHED" "$SB_NOW" >"$SB_WATCH" 2>/dev/null
        fi
      fi
    fi
    if [ "${SB_AGE:-0}" -ge "$SB_CAP" ]; then
      kill "$SB_PID" 2>/dev/null
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$SB_PID" 2>/dev/null || break
        sleep 0.5
      done
      rm -f "$SB_SOCK" "$SB_WATCH"
    fi
  else
    rm -f "$SB_WATCH"
  fi
  if [ ! -S "$SB_SOCK" ] || ! pgrep -f 'tools/fleet serve secrets-broker' >/dev/null 2>&1; then
    mkdir -p /home/hatch/.cache/secrets-broker /home/hatch/.config/secrets-broker
    exec 9>"/home/hatch/.cache/secrets-broker/.broker-ensure.lock"
    if flock -n 9; then
      if [ -x /home/hatch/tools/fleet ] && [ -s /home/hatch/.config/secrets-broker/token ]; then
        setsid nohup env PATH="/home/hatch/tools/bin:/home/hatch/tools:$PATH" \
          SECRETS_BROKER_BIND=127.0.0.1:4800 \
          SECRETS_BROKER_SOCKET="$SB_SOCK" \
          /home/hatch/tools/fleet serve secrets-broker \
          >>"$SB_LOG" 2>&1 </dev/null &
      fi
    fi
    exec 9>&-
  fi
} 2>/dev/null || true

# --- Local gh credential-cache daemon (2026-11-22, code#10742) ---
# `fleet gh` resolves its rotation tokens (personal token, then the
# three GitHub Apps' installation tokens) through a cache daemon
# when one answers. The client's fallback order is fixed in the
# binary: local daemon (127.0.0.1:4802) first, then the laptop daemon
# (100.99.113.103:4802), then in-process resolution. In-process works
# but is slow — every call re-walks the secrets chain, and when the
# secrets broker is cold or dead its retry budget burns ~120s per
# call (measured: 2m02s for one `fleet gh issue view`). The laptop
# daemon is only reachable while the tailnet leg is up, so it is a
# fallback, never the primary. This prelude therefore keeps a LOCAL
# daemon running at all times, exactly like the session proxy and
# the secrets broker above: memory-only cache, cold after a restart,
# never stale. `fleet gh cache-status` probes both daemons.
#
# Fallback stickiness lives at THIS layer, not in the client: this
# build's client re-probes every daemon address on every call
# (gh_cache::fetch_any, 2s connect timeout per address) and has no
# negative cache or cooldown knob, so a dead preferred path costs a
# probe on every call until it returns. Keeping the local daemon
# alive at all times — and reviving it within one prelude run when
# it dies — is what keeps calls stuck on the fast working path
# instead of re-probing dead ones. Do not "fix" gh slowness by
# pointing FLEET_GH_CACHE at the laptop only: that makes every call
# depend on the flaky tailnet leg.
#
# 2026-11-23 (code#13135 repair): a daemon running a DELETED binary
# is stale and must be restarted too. The fleet binary was swapped
# under a running daemon (muse-boot clobbered the #12500 fixed build
# with ad0707b, then the fixed build was reinstalled), and this
# section only restarted the daemon when it stopped listening — so
# it kept serving the pre-fix code for hours while
# /proc/<pid>/exe read ".../fleet (deleted)". The check below
# restarts the daemon when its exe is deleted or no longer resolves
# to the current ~/tools/fleet. This is the sanctioned lifecycle
# restart, not an ad-hoc kill: the old daemon is stopped only so a
# new one on the current binary can take the port.
{
  GC_LOG=/home/hatch/.cache/gh-cache/daemon.log
  GC_STALE_PID=""
  for _pid in $(pgrep -f 'tools/fleet gh cache-serve' 2>/dev/null); do
    # pgrep -f also matches any ancestor shell whose command line
    # merely contains the pattern (e.g. the exec session that invoked
    # this script) — only accept processes actually exec'd as fleet.
    _cmd0=$(tr '\0' ' ' <"/proc/$_pid/cmdline" 2>/dev/null | awk '{print $1}')
    [ "$_cmd0" = "/home/hatch/tools/fleet" ] || continue
    _exe=$(readlink "/proc/$_pid/exe" 2>/dev/null || echo "")
    _cur=$(readlink -f /home/hatch/tools/fleet 2>/dev/null || echo "")
    if [ -z "$_exe" ] || [ "$_exe" != "$_cur" ]; then GC_STALE_PID="$_pid"; fi
  done
  if [ -n "$GC_STALE_PID" ] \
    || ! pgrep -f 'tools/fleet gh cache-serve' >/dev/null 2>&1 \
    || ! (exec 3<>/dev/tcp/127.0.0.1/4802) 2>/dev/null; then
    mkdir -p /home/hatch/.cache/gh-cache
    exec 9>"/home/hatch/.cache/gh-cache/.daemon-ensure.lock"
    if flock -n 9; then
      if [ -n "$GC_STALE_PID" ]; then
        kill "$GC_STALE_PID" 2>/dev/null
        for _i in 1 2 3 4 5 6 7 8 9 10; do
          kill -0 "$GC_STALE_PID" 2>/dev/null || break
          sleep 0.5
        done
      fi
      if [ -x /home/hatch/tools/fleet ]; then
        setsid nohup env PATH="/home/hatch/tools/bin:/home/hatch/tools:$PATH" \
          /home/hatch/tools/fleet gh cache-serve \
          >>"$GC_LOG" 2>&1 </dev/null &
      fi
    fi
    exec 9>&-
  fi
} 2>/dev/null || true

# --- fleet binary links (2026-11-04, code#5343) ---
# ~/tools/bin/fleet is the PATH entry point for the fleet multicall
# binary, and repo-queue is its argv0 alias. Recreate either link if it
# has gone missing or dangling; a present, resolvable link is left
# untouched. Best-effort: never prints, never changes the exit contract.
{
  for link in fleet repo-queue; do
    if [ ! -e "/home/hatch/tools/bin/$link" ] && [ -x /home/hatch/tools/fleet ]; then
      ln -sfn /home/hatch/tools/fleet "/home/hatch/tools/bin/$link"
    fi
  done
} 2>/dev/null || true

# --- gh -> fleet gh shim (2026-11-14, Drew directive) ---
# /usr/local/bin is overlay state: a recycle rebuilds it with gh
# pointing at the nix profile again. Repoint it at the shim in
# ~/tools (which survives) whenever it does not already resolve
# there; the shim pins FLEET_GH_BIN to the real gh so fleet's own
# gh calls cannot recurse, and gh-orig keeps the pristine binary
# one name away. Best-effort: never prints, never changes the
# exit contract.
{
  SHIM=/home/hatch/tools/gh-shim.sh
  if [ -x "$SHIM" ] && [ -w /usr/local/bin ]; then
    if [ "$(readlink -f /usr/local/bin/gh 2>/dev/null || echo none)" != "$SHIM" ]; then
      ln -sfn "$SHIM" /usr/local/bin/gh
    fi
    if [ ! -e /usr/local/bin/gh-orig ] && [ -x /home/hatch/.nix-profile/bin/gh ]; then
      ln -sfn /home/hatch/.nix-profile/bin/gh /usr/local/bin/gh-orig
    fi
  fi
} 2>/dev/null || true

# --- Tailnet host seat + session broker proxy env (2026-11-22) ---
# Findings (xaltha, 2026-11-22): three stacked local failures took the
# queue and shell legs down for a whole night while the laptop was fine.
# (1) tailscaled for the DEFAULT seat (~/.local/state/tailscale) was not
# running at all after recycles — nothing in ensure started it.
# (2) The repo bootstrap's tailnet phase picks kernel mode in this
# sandbox and tailscaled dies on TUN creation ("operation not
# permitted"); the working mode here is userspace networking with the
# outbound CONNECT proxy on 127.0.0.1:3130.
# (3) The seat can come up Logged out (saved node key not accepted);
# re-register with the auth key resolved BY NAME via fleet secrets
# (never print it). `tailscale up` is launched detached, never awaited.
# ROOT CAUSE of the 2026-11-22 all-day register-400 outage (owner
# diagnosis, proven 20:48 CST): tailscaled must NEVER inherit the
# egress proxy env. Behind hatch-egress-proxy its /machine/register
# POST returns 400 forever — with any key, on fresh or old state.
# Dialing DIRECT (proxy vars stripped) it registered in seconds as
# muse-3. The env strip on the tailscaled launch below is the fix;
# do not remove it. (The session broker in (4) is the opposite: it
# MUST use the tailscale proxy at 127.0.0.1:3130.)
# (4) `fleet proxy serve` (the session broker) must run with
# HTTPS_PROXY=http://127.0.0.1:3130 so its CONNECT tunnels ride
# tailscaled; with the default egress proxy env it cannot route
# tailnet IPs and every tunnel closes during CONNECT. If the broker
# is already running with the wrong env while the tailnet is up,
# restart it by PID (never pkill -f: the pattern matches the
# caller's own shell and SIGTERMs it — learned the hard way).
# Best-effort like every section here: never prints on success,
# never changes the exit contract.
# 2026-11-23 (xaltha): the binary accepts BOTH `fleet proxy serve`
# and `fleet serve proxy`, and brokers in the wild run under either
# form — the pgrep gates below must match both, or a wrong-env
# broker running as `serve proxy` is invisible to the env check
# and never gets restarted (the #13078 lane found pid 2026 in
# exactly that state and restarted it by hand).
{
  TSBIN=/home/hatch/.local/share/muse-bootstrap/bin
  TS_STATE=/home/hatch/.local/state/tailscale
  TS_SOCK=$TS_STATE/tailscaled.sock
  if [ -x "$TSBIN/tailscaled" ] && [ -x "$TSBIN/tailscale" ]; then
    if ! "$TSBIN/tailscale" --socket="$TS_SOCK" status >/dev/null 2>&1; then
      mkdir -p "$TS_STATE"
      rm -f "$TS_SOCK"
      setsid nohup env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy -u ALL_PROXY -u all_proxy \
        "$TSBIN/tailscaled" --tun=userspace-networking \
        --state="$TS_STATE/tailscaled.state" --socket="$TS_SOCK" \
        --outbound-http-proxy-listen=127.0.0.1:3130 \
        >"$TS_STATE/tailscaled.log" 2>&1 </dev/null &
      sleep 3
    fi
    TS_BACKEND=$("$TSBIN/tailscale" --socket="$TS_SOCK" status --json 2>/dev/null \
      | python3 -c 'import json,sys; print(json.load(sys.stdin).get("BackendState",""))' 2>/dev/null || echo "")
    if [ -n "$TS_BACKEND" ] && [ "$TS_BACKEND" != "Running" ]; then
      if ! pgrep -f "tailscale.*--socket=$TS_SOCK up" >/dev/null 2>&1; then
        setsid nohup bash -c '
          KF=$(mktemp); chmod 600 "$KF"
          /home/hatch/tools/fleet secrets get tailscale.auth-key >"$KF" 2>/dev/null
          if [ -s "$KF" ]; then
            "'"$TSBIN"'/tailscale" --socket="'"$TS_SOCK"'" up --auth-key="file:$KF" \
              --hostname=muse --operator="$(id -un)" --accept-dns=false >/dev/null 2>&1
          fi
          rm -f "$KF"' >/dev/null 2>&1 </dev/null &
      fi
    fi
    if [ "$TS_BACKEND" = "Running" ]; then
      BROKER_PID=$(pgrep -f "tools/fleet (proxy serve|serve proxy)" | head -1)
      if [ -n "$BROKER_PID" ] && ! tr "\0" "\n" <"/proc/$BROKER_PID/environ" 2>/dev/null | grep -q "127.0.0.1:3130"; then
        kill "$BROKER_PID" 2>/dev/null
        sleep 1
        LAPTOP_AGENT_POOL=50 HTTPS_PROXY=http://127.0.0.1:3130 \
          setsid nohup /home/hatch/tools/fleet proxy serve \
          >/home/hatch/logs/fleet-proxy.log 2>&1 </dev/null &
      fi
    fi
  fi
} 2>/dev/null || true

# --- fleet.toml proxy direct=false guard, late re-application (2026-11-22, xaltha) ---
# The early guard above loses a race: a broker (re)start in the
# session-proxy or tailnet sections is backgrounded, and the new
# broker rewrites fleet.toml with direct = true ~1-2s after start —
# after the early guard already ran. Seen 2026-11-22 23:44 CST:
# fleet.toml mtime 05:44:01, ~1.7s after the 05:44:00 broker start,
# while `fleet init` was proven innocent (no rewrite) and a plain
# broker restart does not rewrite it — the flip comes from a broker
# start racing the early guard. Re-apply here, after every section
# that can (re)start the broker and after the tailnet section's own
# sleeps, so the startup write has landed first. The running broker
# re-reads the file per request (proven 2026-11-22 23:45: flipping
# the file with the broker running fixed queue+shell with no
# restart), so this late application fixes the live broker too.
# Best-effort: silent, never changes the exit contract.
{
  FLEET_TOML=/home/hatch/.config/fleet/fleet.toml
  if [ -f "$FLEET_TOML" ] && grep -q '^direct = true$' "$FLEET_TOML" 2>/dev/null; then
    sed -i 's/^direct = true$/direct = false/' "$FLEET_TOML" 2>/dev/null || true
  fi
} 2>/dev/null || true

# --- git-pull.timer restore (2026-11-30, xaltha, hatch-personal#216) ---
# The git-pull units live in /etc/systemd/system, which does not
# survive a sandbox recycle; on the archer seat the timer was found
# entirely missing because no restore block covered it (#216). This
# seat had the same gap: timer active only because the units happen
# to be installed this boot, with no block to bring them back. If
# either unit is missing, run the hatch-personal clone's installer
# (idempotent: refreshes units in place, daemon-reload, enable --now).
# The clone path is this seat's canonical hatch-personal checkout.
# Best-effort: silent, never changes the exit contract.
{
  GP_DIR=/home/hatch/workspace/github-work/hatch-personal/scripts/git-pull
  if [ ! -f /etc/systemd/system/git-pull.timer ] \
    || [ ! -f /etc/systemd/system/git-pull.service ]; then
    if [ -x "$GP_DIR/install-git-pull-units.sh" ]; then
      bash "$GP_DIR/install-git-pull-units.sh" >/dev/null 2>&1 || true
    fi
  fi
} 2>/dev/null || true

# --- Sync timers ensure: autocommit restore + active-state (2026-12-02, xaltha, hatch-personal#313) ---
# #313: hatch-autocommit.timer and git-pull.timer were BOTH lost twice
# on this seat on 2026-12-02 (units absent at the 11:41 CST pass,
# reinstalled, absent again by 13:41 CST). The git-pull block above
# covers only git-pull's missing-file case; nothing covered
# hatch-autocommit at all, and nothing revived a timer whose unit
# files exist but which is stopped/inactive — so a loss between
# clone-cleaning passes went unwatched. This block runs on every
# init-ensure pass (muse-boot cadence): reinstall hatch-autocommit
# via the clone's installer when either unit file is missing, and
# enable --now either sync timer when it is not active.
# Best-effort: silent, never changes the exit contract.
{
  HA_DIR=/home/hatch/workspace/github-work/hatch-personal/scripts/hatch-autocommit
  if [ ! -f /etc/systemd/system/hatch-autocommit.timer ] \
    || [ ! -f /etc/systemd/system/hatch-autocommit.service ]; then
    if [ -x "$HA_DIR/install-autocommit-units.sh" ]; then
      bash "$HA_DIR/install-autocommit-units.sh" >/dev/null 2>&1 || true
    fi
  fi
  for T in hatch-autocommit.timer git-pull.timer; do
    if [ -f "/etc/systemd/system/$T" ] \
      && ! systemctl is-active --quiet "$T" 2>/dev/null; then
      systemctl enable --now "$T" >/dev/null 2>&1 || true
    fi
  done
} 2>/dev/null || true

# --- Fleet snapshot timer recovery (developing-today/code#22556) ---
# Existing installs survive a checkout update. Refresh only recognized units
# on the active system timer, never start a stopped timer or a second writer.
refresh_fetch_units() (
  src=/home/hatch/hatch-personal/scripts/fleet-units
  dst=/etc/systemd/system
  svc=fleet-fetch.service
  timer=fleet-fetch.timer
  systemctl is-active --quiet "$timer" || exit 0
  [[ ! -L "$dst/$svc" && ! -L "$dst/$timer" ]] || exit 0
  [[ -f "$src/check-fetch-d1.sh" ]] || exit 0
  grep -Fxq "ExecStartPre=/bin/bash $src/check-fetch-d1.sh" "$src/$svc" || exit 0
  grep -Eq "^Environment=PATH=.*:/home/hatch/tools(:|$)" "$src/$svc" || exit 0
  # Require the original enable link if the unit file vanished after load.
  if [[ ! -f "$dst/$timer" ]]; then
    link=$dst/timers.target.wants/$timer
    [[ -L "$link" && $(readlink -m "$link") == "$dst/$timer" ]] || exit 0
  else
    [[ $(systemctl is-enabled "$timer") == enabled ]] || exit 0
  fi
  [[ $(systemctl is-enabled "$svc") != masked* ]] || exit 0
  changed=0
  for unit in "$svc" "$timer"; do
    cmp -s "$src/$unit" "$dst/$unit" && continue
    if [[ -f "$dst/$unit" ]]; then
      # Historical Hatch blobs before the D1 guard and service PATH fix.
      case "$unit:$(git hash-object --no-filters "$dst/$unit")" in
        fleet-fetch.service:a57cefa0d412bc4cb6541f001a5cd3e191038dc2 | \
          fleet-fetch.service:4eb4278c8df61f51ce142adcc3b031f79caa99d2 | \
          fleet-fetch.timer:f91464ca2cdeb6e74d011cafe97540fe58c93416) ;;
        *) continue ;;
      esac
    fi
    tmp=$(mktemp "$dst/.$unit.XXXXXX") || exit 1
    if ! install -m 0644 "$src/$unit" "$tmp" || ! mv -T "$tmp" "$dst/$unit"; then
      rm -f "$tmp"
      exit 1
    fi
    changed=1
  done
  if [[ $changed == 1 || $(systemctl show "$svc" -p NeedDaemonReload --value) == yes ]]; then
    systemctl daemon-reload || exit 1
  fi
)
refresh_fetch_units 2>/dev/null || echo "$(date -Is) init-ensure: fleet-fetch refresh failed" >>"$LOG"

# --- Nix boot-state assertion + repair (2026-11-30, xaltha, code#12752) ---
# init.sh restores /nix, the wrapper, and the nixbld users at boot, but
# nothing asserted that state afterwards: on this seat's 2026-11-30
# 13:14Z boot /nix and /usr/local/bin/nix were still missing ~2h later,
# and the nixbld traverse ACLs were missing on /home/hatch,
# ~/nix-persist, and taint_shim.so (the 2026-11-22 finding: restarts
# strip overlay/xattr state while persistent home stays current, and
# without the ACLs every local build fails Permission denied).
# nix-keeper-check.py asserts all of it on every ensure run — /nix
# symlink, wrapper, the five nixbld ACLs (additive repair via ctypes
# setxattr, existing entries preserved), and a store-currency tripwire
# (ValidPaths vs its high-watermark; detection only). It is fast
# (~0.5s when healthy; the heavy nix-ensure repair runs only when the
# symlink/wrapper leg is actually missing), fail-soft per leg, and
# prints FAILED tokens that land in the log below. Best-effort like
# every section here: never prints on success, never changes the
# exit contract.
{
  NIX_TOKENS=$(python3 /home/hatch/tools/nix-keeper-check.py 2>/dev/null || echo "")
  if [ -n "$NIX_TOKENS" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S %Z')] init-ensure: nix-keeper FAILED: $NIX_TOKENS" >>"$LOG"
  fi
} 2>/dev/null || true

# --- Quota watch ensure (2026-11-30, xaltha; hatch-personal install entry 8) ---
# The quota-watch hook (~/hooks/scripts/quota-watch.sh, registered with
# the Muse hooks runtime) polls the Muse subscription quota every
# 5 min, samples it to JSONL, reports milestones, and at the config
# threshold wakes a worker that disables scheduled tasks until the
# weekly reset. The Muse-side registrations (the hook itself and the
# quota-weekly-reset cron) are agent work — canonical text lives in
# hatch-personal docs/install/prompts/quota-watch.md. This prelude only
# guarantees the on-disk pieces: state dir present, script executable,
# and a NEEDS-REGISTRATION marker when the hook definition is absent
# (the weekly reset run checks for it and repairs registration).
# Best-effort: silent, never changes the exit contract.
{
  QW_DIR="$HOME/hooks/state/quota-watch"
  mkdir -p "$QW_DIR" 2>/dev/null || true
  if [ -f "$HOME/hooks/scripts/quota-watch.sh" ]; then
    chmod +x "$HOME/hooks/scripts/quota-watch.sh" 2>/dev/null || true
  fi
  if ls "$HOME/hooks/definitions/" 2>/dev/null | grep -qi quota; then
    rm -f "$QW_DIR/NEEDS-REGISTRATION" 2>/dev/null || true
  elif [ ! -f "$QW_DIR/NEEDS-REGISTRATION" ]; then
    date -u +%FT%TZ >"$QW_DIR/NEEDS-REGISTRATION" 2>/dev/null || true
  fi
} 2>/dev/null || true

# --- Muse subscription panel transcription (2026-12-02, xaltha lane 1811-B-V, code#1528) ---
# Acceptance item 1 of code#1528 names the boot-init verify step as one of
# the two candidate owners for transcribing the newest boot-capture Muse
# subscription panel into the stewardship quota records. This section is
# that owner: on every ensure run it reads the newest init END line's
# quota=[...] panel from $LOG and, when the panel (plan, % used, reset,
# additional-tokens) differs from the last muse-subscription record in
# the stewardship quota-records JSONL, appends a fresh record. A plan
# NAME change is recorded as a plan-change event (acceptance item 2:
# a plan change invalidates the pool's prior figures). Best-effort:
# silent on any error, never changes the exit contract.
python3 - "$LOG" <<'PYEOF' >/dev/null 2>&1 || true
import json, re, sys
from datetime import datetime, timezone

log_path = sys.argv[1]
try:
    with open(log_path, errors="replace") as f:
        lines = f.readlines()
except Exception:
    sys.exit(0)
panel = None
for ln in reversed(lines):
    m = re.search(r"quota=\[(.*?)\]", ln)
    if m:
        panel = m.group(1)
        ts_m = re.match(r"\[(.*?)\]", ln)
        panel_ts = ts_m.group(1) if ts_m else ""
        break
if not panel:
    sys.exit(0)
plan_m = re.search(r"on the (\w+) subscription", panel)
pct_m = re.search(r"Usage: ([\d.]+)% of weekly limit", panel)
reset_m = re.search(r"Weekly limit resets ([^;]+)", panel)
add_m = re.search(r"Additional tokens: ([\d.]+)% used \(([^)]+)\)", panel)
if not (plan_m and pct_m and reset_m):
    sys.exit(0)
now = datetime.now(timezone.utc)
rec_dir = "/home/hatch/workspace/goals/stewardship-commission-recurring-review-and-dispatch/hidden_files/visibility"
rec_path = f"{rec_dir}/quota-records-{now:%Y-%m}.jsonl"
last = None
try:
    with open(rec_path) as f:
        for ln in f:
            try:
                r = json.loads(ln)
            except Exception:
                continue
            if r.get("source") == "muse-subscription":
                last = r
except Exception:
    pass
new = {
    "ts": now.strftime("%Y-%m-%dT%H:%M:%S+00:00"),
    "source": "muse-subscription",
    "plan": plan_m.group(1),
    "weekly_percent": float(pct_m.group(1)),
    "resets": reset_m.group(1).strip(),
    "additional_percent": float(add_m.group(1)) if add_m else None,
    "additional_left": add_m.group(2) if add_m else None,
    "capture": panel_ts,
    "via": "init-ensure boot-capture transcription (code#1528)",
}
if last and all(last.get(k) == new[k] for k in ("plan", "weekly_percent", "resets", "additional_percent")):
    sys.exit(0)
try:
    with open(rec_path, "a") as f:
        if last and last.get("plan") != new["plan"]:
            f.write(json.dumps({"kind": "plan-change", "ts": new["ts"],
                                "source": "muse-subscription",
                                "from": last.get("plan"), "to": new["plan"],
                                "note": "plan-name change: prior figures invalidated (code#1528 item 2)"}) + "\n")
        f.write(json.dumps(new) + "\n")
except Exception:
    pass
PYEOF

# --- Warm check: marker matches this boot AND backstop timer installed ---
BOOT_ID=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || echo unknown)
if [ -f "$MARKER" ] && [ "$(cat "$MARKER" 2>/dev/null || echo none)" = "$BOOT_ID" ] \
  && [ -f "$TIMER_UNIT" ]; then
  exit 0
fi

# --- Stale-init detector (report only; never kills, never spawns) ---
# Every init step is timeout-bounded, so an init still holding the lock
# past STALE_INIT_SECS is stuck on something outside the step model.
# Without this, ensure would exit 0 silently on every poll forever and
# no failure would ever surface (the boot record is only appended at END).
STALE_INIT_SECS=5400
exec 7>"$LOG_DIR/.init.lock"
if ! flock -n 7; then
  INIT_PID=$(pgrep -f 'tools/init\.sh' 2>/dev/null | sort -n | head -1)
  if [ -n "${INIT_PID:-}" ]; then
    INIT_AGE=$(ps -o etimes= -p "$INIT_PID" 2>/dev/null | tr -d ' ')
    if [ -n "${INIT_AGE:-}" ] && [ "$INIT_AGE" -gt "$STALE_INIT_SECS" ] 2>/dev/null; then
      echo "init: WARNING init.sh (pid $INIT_PID) has held the init lock for ${INIT_AGE}s (> ${STALE_INIT_SECS}s) — it appears stuck; see $LOG"
      echo "[$(date '+%Y-%m-%d %H:%M:%S %Z')] init-ensure: stale init detected pid=$INIT_PID age=${INIT_AGE}s" >>"$LOG"
    fi
  fi
fi
exec 7>&-

# --- Cold path: spawn init detached, exactly once, return immediately ---
if [ ! -x "$INIT" ]; then
  echo "init: FAILED TO START: $INIT missing or not executable"
  exit 1
fi
exec 8>"$ENSURE_LOCK"
if ! flock -n 8; then
  exit 0 # another ensure already spawned init; nothing more to do
fi
setsid nohup bash "$INIT" >>"$LOG" 2>&1 </dev/null &
exit 0
