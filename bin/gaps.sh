#!/bin/bash
# gaps.sh - checks which samples are missing from raw/.
# collect.sh runs from cron every 30 minutes, at :00 and :30 (see SOURCE.md
# and the cron line in README.md). Each run saves raw/YYYY-mm-dd/HHMM.json in UTC.
# This script lists every expected run, from the first cron run until now,
# and prints the date and time of each one whose file is missing.
# Run from the project root, no arguments.
set -e -u -o pipefail

FIRST_RUN="2026-12-10 11:00 UTC"   # first sample taken by cron on the course server
INTERVAL=1800                       # 30 minutes, in seconds
GRACE=300                           # give the latest run 5 minutes to finish

start=$(date -u -d "$FIRST_RUN" +%s)
now=$(date -u +%s)
# The latest run that should already have finished, rounded down to :00 or :30
last=$(( (now - GRACE) / INTERVAL * INTERVAL ))

missing=0
for t in $(seq "$start" "$INTERVAL" "$last"); do
    day=$(date -u -d @"$t" +%F)
    hhmm=$(date -u -d @"$t" +%H%M)
    next=$(date -u -d @"$((t + 60))" +%H%M)   # a run that started a minute late
    if [ ! -e "raw/$day/$hhmm.json" ] && [ ! -e "raw/$day/$next.json" ]; then
        echo "$day $(date -u -d @"$t" +%H:%M) UTC"
        missing=$((missing + 1))
    fi
done

echo "gaps.sh: $missing missing sample(s) since $FIRST_RUN" >&2
