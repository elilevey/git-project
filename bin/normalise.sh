#!/bin/bash
# normalise.sh - merges every sample under raw/ into one table, data/dataset.csv,
# with the columns defined in SOURCE.md (section 3, "Schema").
# Run from the project root, no arguments. Running it twice on the same data
# gives the same file.
set -e -u -o pipefail

OUT="data/dataset.csv"
HEADER="sample_time,source,rank,post_id,title,url,domain,score,comments,author,post_time,symbol,price,prev_close,change_pct,quote_time"

# (a) delete the old dataset, if it exists
rm -f "$OUT"
mkdir -p data

# Temporary file for the rows, before sorting
rows=$(mktemp)
trap 'rm -f "$rows"' EXIT

# --- jq filters that turn one post / one quote into one CSV row ---
# $t is the sample time (ISO 8601, UTC). Empty cells are written as null.
HN_ROWS='
  to_entries[]
  | select(.value != null)
  | .key as $i | .value
  | [$t, "hn", ($i + 1), .id, .title, .url,
     ((.url // "") | split("/")[2] // null),
     .score, .descendants, .by, (.time | todate),
     null, null, null, null, null]
  | @csv'

# Works for both quote sources: Twelve Data (close, previous_close,
# percent_change, last_quote_at) and Finnhub (c, pc, dp, t).
# Quotes that failed (an "error" field instead of a price) are skipped.
QUOTE_ROW='
  select((.close // .c) != null and (.close // .c) != 0)
  | [$t, "stock", null, null, null, null, null, null, null, null, null,
     (if $s == "" then .symbol else $s end),
     ((.close // .c) | tonumber + 0),
     ((.previous_close // .pc) | tonumber + 0),
     ((.percent_change // .dp) | tonumber + 0),
     ((.last_quote_at // .t) | todate)]
  | @csv'

# (b) read every sample file under raw/*
for dir in raw/*/; do
    day=$(basename "$dir")
    for f in "$dir"*.json; do
        name=$(basename "$f" .json)

        if [[ "$name" =~ ^[0-9]{4}$ ]]; then
            # Format of collect.sh (from 26 Nov 2026): one file per sample,
            # with sample_time inside it.
            t=$(jq -r '.sample_time' "$f")
            jq -r --arg t "$t" ".hn_items | $HN_ROWS" "$f"
            jq -r --arg t "$t" --arg s "" ".quotes[] | $QUOTE_ROW" "$f"

        else
            # Older manual samples (19-24 Nov 2026): several files per sample,
            # e.g. 0952_hn_items.json, 1636_QQQ.json. Up to 22 Nov they were
            # named in Israel time (UTC+2); from 24 Nov in UTC.
            hhmm=${name%%_*}
            kind=${name#*_}
            if [[ "$day" < "2026-11-24" ]]; then tz="+0200"; else tz="+0000"; fi
            t=$(date -u -d "$day ${hhmm:0:2}:${hhmm:2:2} $tz" +%Y-%m-%dT%H:%M:%SZ)
            case "$kind" in
                hn_items)
                    jq -s -r --arg t "$t" "$HN_ROWS" "$f" ;;
                hn_top)
                    ;;  # the ranking is already given by the order of hn_items
                *)
                    jq -r --arg t "$t" --arg s "$kind" "$QUOTE_ROW" "$f" ;;
            esac
        fi
    done
done > "$rows"

# Write the header, then all the rows sorted by time, source and rank
{
    echo "$HEADER"
    LC_ALL=C sort -t, -k1,1 -k2,2 -k3,3n -k12,12 "$rows"
} > "$OUT"

echo "normalise.sh: wrote $OUT ($(($(wc -l < "$OUT") - 1)) rows)"
