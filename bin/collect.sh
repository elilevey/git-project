#!/bin/bash
# collect.sh - takes one sample of the project's sources and saves it as
# raw/YYYY-mm-dd/HHMM.json (UTC), as defined in the project contract.
# Run from the project root, no arguments. Exits 0 on success.
set -e -u -o pipefail

# --- settings ---
HN_API="https://hacker-news.firebaseio.com/v0"
QUOTE_API="https://api.twelvedata.com/quote"
KEY_FILE="$HOME/.twelvedata_key"
TICKERS_FILE="tickers.csv"
TOP_N=30
BASELINES="QQQ IWM"
USER_AGENT="HN-Stocks/1.0 (Eli Levey; eli.levey@post.runi.ac.il; +https://github.com/elilevey/git-project) curl"

# --- time and target path (one moment, UTC) ---
now=$(date -u +%s)
sample_date=$(date -u -d @"$now" +%F)
sample_time=$(date -u -d @"$now" +%H%M)
sample_iso=$(date -u -d @"$now" +%Y-%m-%dT%H:%M:%SZ)
raw_folder="raw/$sample_date"
raw_file="$raw_folder/$sample_time.json"

# Never overwrite an existing sample (raw/ is append-only)
if [ -e "$raw_file" ]; then
    echo "collect.sh: $raw_file already exists, not overwriting" >&2
    exit 1
fi

# --- temporary workspace (inside the project, so the final mv is atomic) ---
tmp=$(mktemp -d "./.collect.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# fetch URL OUTFILE: download with retries, a time limit and a polite
# User-Agent. Succeeds only if the server answered with HTTP 200.
fetch() {
    local code
    code=$(curl -sS --retry 3 --retry-delay 5 --max-time 60 \
                --user-agent "$USER_AGENT" \
                -o "$2" -w '%{http_code}' "$1") || code="000"
    if [ "$code" != "200" ]; then
        echo "collect.sh: HTTP $code from ${1%%\?*}" >&2
        return 1
    fi
}

# --- HN: front page and details of the top posts (required) ---
fetch "$HN_API/topstories.json" "$tmp/hn_top.json"
jq -e 'type == "array" and length > 0' "$tmp/hn_top.json" > /dev/null
for id in $(jq -r ".[:$TOP_N][]" "$tmp/hn_top.json"); do
    fetch "$HN_API/item/$id.json" "$tmp/item.json"
    jq -c . "$tmp/item.json"
done > "$tmp/hn_items.jsonl"

# --- find companies: post domain matches a table domain, or ends with "." + it ---
jq -r '.url // empty' "$tmp/hn_items.jsonl" | cut -d/ -f3 > "$tmp/domains.txt"
awk -F, '
    NR == FNR { gsub(/\r/, ""); if (FNR > 1) map[tolower($1)] = $2; next }
    {
        d = tolower($0)
        for (k in map)
            if (d == k || substr(d, length(d) - length(k)) == "." k) print map[k]
    }' "$TICKERS_FILE" "$tmp/domains.txt" > "$tmp/matched.txt"
tickers=$( { echo "$BASELINES" | tr ' ' '\n'; cat "$tmp/matched.txt"; } | sort -u)

# --- stock quotes (Twelve Data). A failed quote does not lose the HN data:
#     it is saved as {"symbol": ..., "error": ...} instead. ---
key=$(cat "$KEY_FILE")
for s in $tickers; do
    rm -f "$tmp/quote.json"
    if fetch "$QUOTE_API?symbol=$s&apikey=$key" "$tmp/quote.json" \
       && jq -e '.close != null' "$tmp/quote.json" > /dev/null 2>&1; then
        jq -c --arg s "$s" '{symbol: $s} + .' "$tmp/quote.json"
    else
        msg=$(jq -r '.message // empty' "$tmp/quote.json" 2>/dev/null || true)
        echo "collect.sh: no quote for $s ${msg:+($msg)}" >&2
        jq -nc --arg s "$s" --arg m "${msg:-request failed}" '{symbol: $s, error: $m}'
    fi
done > "$tmp/quotes.jsonl"

# --- combine everything into one file ---
jq -n \
    --arg sample_time "$sample_iso" \
    --slurpfile hn_top "$tmp/hn_top.json" \
    --slurpfile hn_items "$tmp/hn_items.jsonl" \
    --slurpfile quotes "$tmp/quotes.jsonl" \
    '{sample_time: $sample_time, quote_source: "twelvedata",
      hn_top: $hn_top[0], hn_items: $hn_items, quotes: $quotes}' \
    > "$tmp/sample.json"

# --- validate: valid JSON, all posts present, every ticker has a quote or an error ---
jq -e --argjson n "$TOP_N" \
    '(.hn_items | length) == $n
     and (.quotes | length) > 0
     and all(.quotes[]; .close != null or .error != null)' \
    "$tmp/sample.json" > /dev/null

# --- only now, move the complete file into raw/ ---
mkdir -p "$raw_folder"
mv "$tmp/sample.json" "$raw_file"
echo "collect.sh: saved $raw_file"
