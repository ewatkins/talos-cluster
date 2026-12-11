#!/usr/bin/env bash
# Browse the rolling Proxmox upgrade's run logs on caspian
# (/mnt/user/appdata/pve-rolling-upgrade/logs, the last 20 runs).
#
#   logs.sh              pick a run from a menu and page through it
#   logs.sh list         table of runs, newest first
#   logs.sh <N>          open run N from the list (1 = newest)
#   logs.sh latest       open the newest run
#   logs.sh <file>       open a run by file name
#   logs.sh follow       follow the newest run live (Ctrl-C to stop)
#   logs.sh rm [-y] <what>...   delete runs; <what> is a number (3), a range
#                        (3-5), a file name, dry-runs, failed or all. Asks
#                        first unless -y; never deletes a run in progress.
#
# Uses fzf for the menu when it's installed (Enter opens, Tab marks, Ctrl-D
# deletes the marked runs), otherwise a numbered menu (d 3 5 deletes).
set -euo pipefail

HOST=${PVE_UPGRADE_HOST:-root@192.168.30.40}
DIR=/mnt/user/appdata/pve-rolling-upgrade/logs

# One line per run, newest first: file|started|kind|result|detail
runs() {
  # shellcheck disable=SC2016
  ssh -n -o BatchMode=yes "$HOST" 'cd '"$DIR"' 2>/dev/null || exit 0
    running=$(docker exec Upgrade-Orchestrator orchestrator busy 2>/dev/null && echo 1)
    newest=$(ls -1t *.log 2>/dev/null | head -1)
    for f in $(ls -1t *.log 2>/dev/null); do
      case $f in *-dry-run.log) kind="dry run" ;; *) kind="upgrade" ;; esac
      s=${f%%.log}; s=${s%-dry-run}
      started="${s:0:10} ${s:11:2}:${s:13:2}"
      if [ -n "$running" ] && [ "$f" = "$newest" ]; then result="RUNNING"; detail=$(tail -1 "$f" | cut -c23-)
      elif grep -q "Dry run finished" "$f"; then result="ok"; detail="dry run: $(grep -c "packages to upgrade" "$f") hosts with updates"
      elif l=$(grep -E "Proxmox upgrade stopped|NOTIFY: (.* Upgrade Failed|Proxmox Upgrades (Stopped|Interrupted)): " "$f" | tail -1); [ -n "$l" ]; then
        result="FAILED"; detail=${l#*stopped: }; detail=${detail#*NOTIFY: }
      elif l=$(grep -E "Proxmox upgrade finished|NOTIFY: Proxmox (Upgrades Finished|Already Up to Date): " "$f" | tail -1); [ -n "$l" ]; then
        result="ok"; detail=${l#*finished: }; detail=${detail#*NOTIFY: Proxmox Upgrades Finished: }; detail=${detail#*NOTIFY: Proxmox }
      else result="incomplete"; detail=$(tail -1 "$f" | cut -c23-)
      fi
      echo "$f|$started|$kind|$result|${detail:0:90}"
    done'
}

# Colour only when writing to a terminal (and NO_COLOR isn't set).
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  B=$'\e[1m' D=$'\e[2m' R=$'\e[31m' G=$'\e[32m' Y=$'\e[33m' BL=$'\e[34m' M=$'\e[35m' C=$'\e[36m' X=$'\e[0m'
else
  B='' D='' R='' G='' Y='' BL='' M='' C='' X=''
fi

numbered() { awk '{ print NR "|" $0 }' <<<"$list"; } # N|file|started|kind|result|detail

table() { # table from numbered() lines on stdin
  awk -F'|' -v b="$B" -v d="$D" -v r="$R" -v g="$G" -v y="$Y" -v x="$X" '
    BEGIN { printf "%s%-3s %-16s %-8s %-10s %s%s\n", b, "#", "STARTED", "KIND", "RESULT", "DETAIL", x }
    { c = ($5 == "ok") ? g : ($5 == "FAILED") ? r : y
      printf "%-3d %-16s %s%-8s%s %s%-10s%s %s%s%s\n", $1, $3, d, $4, x, c, $5, x, d, $6, x }'
}

header() { # list line: file|started|kind|result|detail
  local f started kind result detail c
  IFS='|' read -r f started kind result detail <<<"$1"
  case $result in ok) c=$G ;; FAILED) c=$R ;; *) c=$Y ;; esac
  printf '%s╭─ Proxmox rolling upgrade%s\n' "$C" "$X"
  printf '%s│%s  %sstarted%s  %s   %s%s%s\n' "$C" "$X" "$D" "$X" "$started" "$B" "$kind" "$X"
  printf '%s│%s  %sresult%s   %s%s%s%s\n' "$C" "$X" "$D" "$X" "$c$B" "$result" "$X" "${detail:+  $D$detail$X}"
  printf '%s╰─%s %s%s%s\n\n' "$C" "$X" "$D" "$f" "$X"
}

# mawk (Debian/Ubuntu's default awk) buffers piped input, which stalls follow.
AWK_LIVE=()
awk -W version 2>&1 | grep -q mawk && AWK_LIVE=(-W interactive)

colorize() { # log lines on stdin
  awk "${AWK_LIVE[@]}" -v b="$B" -v d="$D" -v r="$R" -v g="$G" -v y="$Y" -v bl="$BL" -v m="$M" -v c="$C" -v x="$X" '
    {
      ts = ""; msg = $0
      if (match($0, /^\[[0-9-]+ [0-9:]+\] /)) { ts = substr($0, 13, 8); msg = substr($0, RLENGTH + 1) }
      if (msg ~ /^=== /) { h = substr(msg, 5); rule = ""; for (i = length(h); i < 40; i++) rule = rule "─"; printf "\n%s%s── %s %s%s\n", c, b, h, rule, x; next }
      col = ""
      if (msg ~ /stopped|FAIL|[Ee]rror|failed|timed out/) col = r b
      else if (msg ~ /incomplete|still draining/)          col = y
      else if (msg ~ /finished|upgraded| after |passed|service up|uncordoned/) col = g
      else if (msg ~ /^NOTIFY:/)                          col = m
      else if (msg ~ /^DRY RUN|packages to upgrade|will restart|[Ww]aiting/) col = y
      else if (msg ~ /^Migrating|[Rr]eboot|draining/)     col = bl
      printf "%s%s%s  %s%s%s\n", d, ts, x, col, msg, x; fflush()
    }'
}

show() { # list line
  local f=${1%%|*}
  {
    header "$1"
    ssh -n -o BatchMode=yes "$HOST" "cat '$DIR/$f'" | colorize
  } | if [ -t 1 ]; then less -R -S --prompt="${f%.log}  (↑/↓ scroll, G end, q quit)"; else cat; fi
}

list=$(runs)
[ -n "$list" ] || { echo "No runs logged yet on caspian."; exit 0; }

pick_by_number() { sed -n "${1}p" <<<"$list"; }

# Follow a log live, reconnecting when SSH drops. A run reboots the nodes
# this connection may be routed through (or the pod it runs from), so resume
# from the next unseen line rather than dying. Ctrl-C to stop.
follow() { # file
  local f=$1 next=0 line
  while :; do
    # First connect: the last 100 lines. The remote prints the line it
    # starts from, so the count below stays an absolute line number.
    while IFS= read -r line; do
      case $line in '#START '*) next=${line#\#START }; continue ;; esac
      printf '%s\n' "$line"; next=$((next + 1))
    done < <(ssh -n -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=10 -o ServerAliveCountMax=3 \
      "$HOST" "f='$DIR/$f'; s=$next"'; if [ "$s" -eq 0 ]; then s=$(( $(wc -l < "$f") - 99 )); fi
        [ "$s" -ge 1 ] || s=1; echo "#START $s"; exec tail -n +"$s" -F "$f"' 2>/dev/null)
    printf '%s\n' "${D}-- connection lost; reconnecting --${X}" >&2
    sleep 3
  done
}

select_runs() { # what... -> matching numbered() lines
  local w
  for w in "$@"; do
    if [ "$w" = all ]; then numbered
    elif [ "$w" = dry-runs ] || [ "$w" = dry-run ]; then numbered | awk -F'|' '$4 == "dry run"'
    elif [ "$w" = failed ]; then numbered | awk -F'|' '$5 == "FAILED"'
    elif [[ $w =~ ^([0-9]+)-([0-9]+)$ ]]; then
      numbered | awk -F'|' -v a="${BASH_REMATCH[1]}" -v b="${BASH_REMATCH[2]}" '$1 >= a && $1 <= b'
    elif [[ $w =~ ^[0-9]+$ ]]; then numbered | awk -F'|' -v n="$w" '$1 == n'
    else numbered | awk -F'|' -v f="$w" '$2 == f || $2 == f ".log"'
    fi
  done | sort -t'|' -k1,1n -u
}

delete_runs() { # yes(0/1) what...
  local yes=$1 sel files n a; shift
  sel=$(select_runs "$@")
  [ -n "$sel" ] || { echo "No runs match: $*"; exit 1; }
  if grep -q '|RUNNING|' <<<"$sel"; then
    echo "Leaving the run in progress alone."
    sel=$(grep -v '|RUNNING|' <<<"$sel" || true)
    [ -n "$sel" ] || exit 0
  fi
  n=$(wc -l <<<"$sel")
  if [ "$yes" != 1 ]; then
    table <<<"$sel"
    read -r -p "Delete ${n} run(s)? [y/N] " a </dev/tty || a=
    [[ $a =~ ^[Yy] ]] || { echo "Nothing deleted."; exit 0; }
  fi
  files=$(cut -d'|' -f2 <<<"$sel")
  # Names come from ls on caspian, but check the shape before they go near rm.
  if grep -vqE '^[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}(-dry-run)?\.log$' <<<"$files"; then
    echo "Unexpected log name; not deleting:"; echo "$files"; exit 1
  fi
  ssh -o BatchMode=yes "$HOST" "cd '$DIR' && xargs rm -f --" <<<"$files"
  echo "Deleted ${n} run(s)."
}

case "${1:-}" in
  list) numbered | table ;;
  rm|delete)
    shift; yes=0
    [ "${1:-}" = -y ] && { yes=1; shift; }
    [ $# -gt 0 ] || { echo "Usage: logs.sh rm [-y] <N|N-M|file|dry-runs|failed|all>..."; exit 1; }
    delete_runs "$yes" "$@" ;;
  latest) show "$(pick_by_number 1)" ;;
  follow) l=$(pick_by_number 1); header "$l"; follow "${l%%|*}" | colorize ;;
  ''|pick)
    if command -v fzf >/dev/null; then
      out=$(numbered | table | fzf --ansi --multi --header-lines=1 --no-sort --prompt="run> " \
        --expect=ctrl-d --header="enter open · tab mark · ctrl-d delete marked") || exit 0
      key=$(head -1 <<<"$out")
      picked=$(tail -n +2 <<<"$out" | awk '{print $1}')
      if [ "$key" = ctrl-d ]; then
        [ -n "$picked" ] || exit 0
        # shellcheck disable=SC2086
        delete_runs 0 $picked
        exit 0
      fi
      choice=$(head -1 <<<"$picked")
    else
      numbered | table
      read -r -p "Open which run? [1-$(wc -l <<<"$list"), Enter for 1, d N... to delete, q to quit] " choice
      [ "$choice" = q ] && exit 0
      if [[ $choice =~ ^d[[:space:]]+(.+)$ ]]; then
        # shellcheck disable=SC2086
        delete_runs 0 ${BASH_REMATCH[1]}
        exit 0
      fi
      choice=${choice:-1}
    fi
    [ -n "$choice" ] || exit 0
    f=$(pick_by_number "$choice")
    [ -n "$f" ] || { echo "No run #$choice"; exit 1; }
    show "$f" ;;
  *)
    if [[ $1 =~ ^[0-9]+$ ]]; then f=$(pick_by_number "$1")
    else f=$(grep -F -- "$1|" <<<"$list" | head -1 || true)
    fi
    [ -n "$f" ] || { echo "No run matching '$1'. Runs:"; numbered | table; exit 1; }
    show "$f" ;;
esac
