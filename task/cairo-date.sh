#!/bin/sh
# Gives the Cairo date of a release, read from its GitHub release page. Run from anywhere.
#
#   sh task/cairo-date.sh <tool id> <tag>   e.g. sh task/cairo-date.sh codex rust-v0.178.0
#       prints the Cairo date (YYYY-MM-DD) to use in docs/_data/releases.json and task/state.json.
#   sh task/cairo-date.sh <UTC time>         e.g. sh task/cairo-date.sh 2026-12-15T22:13:51Z
#       prints the Cairo date of that time (no web page read).
#   sh task/cairo-date.sh --check
#       checks every release in docs/_data/releases.json that is not committed yet (new in this run)
#       against its release page, and prints the line to fix if a date is wrong.
#   sh task/cairo-date.sh --now
#       prints the current Cairo time with its UTC offset, e.g. 2026-12-17 08:30 +0200 (the run time).
#
# Why: six releases got their UTC date instead of their Cairo date (all were published between
# 22:00 and 24:00 UTC, which is already the next day in Cairo). One cause: on a machine without
# time-zone data, `TZ=Africa/Cairo date` silently gives UTC. This script never trusts that blindly:
# it tests the time-zone data first, and if the test fails it uses Egypt's clock rules written below.
# Egypt: UTC+2; summer time UTC+3 from the last Friday of April 00:00 to the end of the last Thursday
# of October (rule in force since 2023).
#
# Exit code 0 = fine, 1 = no date could be read or a date is wrong, 2 = wrong usage.
cd "$(dirname "$0")/.." || exit 2

# Prints Cairo's UTC offset in seconds (7200 or 10800) at a moment given in seconds since 1970.
cairo_offset() {
  epoch=$1
  # Use the system time-zone data only if it knows Cairo (January is UTC+2 there, never +0000).
  if [ "$(TZ=Africa/Cairo date -d @0 +%z 2>/dev/null)" = "+0200" ]; then
    case $(TZ=Africa/Cairo date -d "@$epoch" +%z) in
      +0200) echo 7200; return ;;
      +0300) echo 10800; return ;;
    esac                                               # any other offset: use the rules below
  fi
  y=$(date -u -d "@$epoch" +%Y)
  w=$(date -u -d "$y-04-30" +%u)                     # weekday of April 30, Monday=1 ... Sunday=7
  start_day=$((30 - (w - 5 + 7) % 7))                # last Friday of April
  start=$(( $(date -u -d "$y-04-$start_day" +%s) - 7200 ))   # 00:00 Cairo (UTC+2) = 22:00 UTC the day before
  w=$(date -u -d "$y-10-31" +%u)
  end_day=$((31 - (w - 4 + 7) % 7))                  # last Thursday of October
  end=$(( $(date -u -d "$y-10-$end_day" +%s) + 75600 ))      # 24:00 Cairo (UTC+3) = 21:00 UTC that day
  if [ "$epoch" -ge "$start" ] && [ "$epoch" -lt "$end" ]; then echo 10800; else echo 7200; fi
}

# Prints the Cairo date of a UTC time such as 2026-12-15T22:13:51Z.
cairo_date() {
  e=$(date -u -d "$1" +%s 2>/dev/null) || { echo "Cannot read the time: $1" >&2; return 1; }
  date -u -d "@$(( e + $(cairo_offset "$e") ))" +%Y-%m-%d
}

# Prints the current Cairo time as YYYY-MM-DD HH:MM +HHMM.
cairo_now() {
  e=$(date -u +%s)
  off=$(cairo_offset "$e")
  echo "$(date -u -d "@$((e + off))" '+%Y-%m-%d %H:%M') +0$((off / 3600))00"
}

# Prints owner/repo of a tool id, from task/sources.yml.
repo_of() {
  tr -d '\r' < task/sources.yml | awk -v id="$1" '$1=="-" && $2=="id:" {cur=$3} $1=="repo:" && cur==id {print $2; exit}'
}

# Prints the Cairo date of one release, read from its release page.
release_date() {
  repo=$(repo_of "$1")
  [ -n "$repo" ] || { echo "Unknown tool id: $1 (see task/sources.yml)" >&2; return 1; }
  utc=$(curl -sS --retry 2 --retry-delay 5 "https://github.com/$repo/releases/tag/$2" | grep -o 'datetime="[^"]*"' | head -1 | cut -d'"' -f2)
  [ -n "$utc" ] || { echo "No time on https://github.com/$repo/releases/tag/$2 (page did not load, or no release)" >&2; return 1; }
  cairo_date "$utc"
}

# Prints "tool tag date" for each release in a releases.json text read from stdin.
triples() {
  tr -d '\r' | awk -F'"' '/"tool":/ {t=$4} /"tag":/ {g=$4} /"date":/ {print t, g, $4}'
}

case "$1" in
  --check)
    git show HEAD:docs/_data/releases.json 2>/dev/null | triples | sort > /tmp/cairo-date-old.$$
    triples < docs/_data/releases.json | sort > /tmp/cairo-date-new.$$
    bad=0; n=0
    for line in $(comm -13 /tmp/cairo-date-old.$$ /tmp/cairo-date-new.$$ | tr ' ' '|'); do
      tool=${line%%|*}; rest=${line#*|}; tag=${rest%%|*}; date=${rest#*|}
      n=$((n + 1))
      if ! real=$(release_date "$tool" "$tag"); then bad=1; continue; fi
      if [ "$real" != "$date" ]; then
        echo "Wrong date: $tool $tag has \"$date\" in docs/_data/releases.json; the Cairo date is \"$real\"."
        bad=1
      fi
    done
    rm -f /tmp/cairo-date-old.$$ /tmp/cairo-date-new.$$
    [ "$bad" = 0 ] && echo "dates ok ($n new release(s) checked)"
    exit $bad ;;
  --now) cairo_now ;;
  *T*Z) cairo_date "$1" || exit 1 ;;
  "") sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  *) [ -n "$2" ] || { echo "Give a tool id and a tag, e.g. codex rust-v0.178.0" >&2; exit 2; }
     release_date "$1" "$2" || exit 1 ;;
esac
