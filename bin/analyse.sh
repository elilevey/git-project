#!/bin/bash
# analyse.sh - reads data/dataset.csv and writes data/findings.json.
# Research question (SOURCE.md): when a public company's post reaches the HN
# front page, does its stock move more than the market (abnormal return)
# within 1 hour, 1 day and 1 week, and is the effect larger for small
# companies than for large ones?
# Run from the project root, no arguments. Exits 0 on success.
# Python is used here (allowed by the contract, see README) because the
# titles contain commas inside quotes and the windows need time arithmetic.
set -e -u -o pipefail

DATASET="data/dataset.csv"
TICKERS="tickers.csv"
OUT="data/findings.json"

# Company size and the market benchmark for each size group.
# large -> QQQ (Nasdaq-100), small -> IWM (Russell 2000).
SIZES="GOOGL=large MSFT=large META=large ANT=large PANW=large SNOW=small BLZE=small BB=small"

[ -f "$DATASET" ] || { echo "analyse.sh: $DATASET not found, run normalise.sh first" >&2; exit 1; }

tmp=$(mktemp "$OUT.XXXXXX")
trap 'rm -f "$tmp"' EXIT

SIZES="$SIZES" python3 - "$DATASET" "$TICKERS" > "$tmp" <<'PY'
import csv, json, os, sys, statistics
from datetime import datetime, timedelta

dataset, tickers_file = sys.argv[1], sys.argv[2]
size_of = dict(p.split("=") for p in os.environ["SIZES"].split())
benchmark_of = {"large": "QQQ", "small": "IWM"}

# window name -> (length, how old the closest sample may be)
WINDOWS = {"1h": (timedelta(hours=1), timedelta(minutes=35)),
           "1d": (timedelta(days=1),  timedelta(hours=3)),
           "1w": (timedelta(days=7),  timedelta(days=1))}

def ts(s):
    return datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ")

# domain -> ticker, same matching rule as collect.sh
domains = {}
with open(tickers_file) as f:
    for r in csv.DictReader(f):
        domains[r["Domain"].strip().lower()] = r["Ticker"].strip()

def ticker_for(domain):
    d = (domain or "").lower()
    for k, t in domains.items():
        if d == k or d.endswith("." + k):
            return t
    return None

prices = {}      # symbol -> list of (sample_time, price, quote_time), sorted
posts = {}       # post_id -> first front-page appearance
with open(dataset) as f:
    for r in csv.DictReader(f):
        t = ts(r["sample_time"])
        if r["source"] == "stock" and r["price"]:
            prices.setdefault(r["symbol"], []).append((t, float(r["price"]), ts(r["quote_time"])))
        elif r["source"] == "hn":
            sym = ticker_for(r["domain"])
            if sym and (r["post_id"] not in posts or t < posts[r["post_id"]]["t0"]):
                posts[r["post_id"]] = {"t0": t, "symbol": sym, "title": r["title"],
                                       "domain": r["domain"], "rank": int(r["rank"])}
for s in prices:
    prices[s].sort()

def price_at(symbol, when, max_age):
    """Latest price sampled at or before `when`, if it is not older than max_age."""
    best = None
    for t, p, q in prices.get(symbol, []):
        if t <= when:
            best = (t, p, q)
        else:
            break
    if best and when - best[0] <= max_age:
        return best
    return None

def pct(a, b):
    return round((b / a - 1) * 100, 3)

events, skipped = [], []
for pid, e in sorted(posts.items(), key=lambda kv: kv[1]["t0"]):
    sym, t0 = e["symbol"], e["t0"]
    size = size_of.get(sym, "unknown")
    bench = benchmark_of.get(size)
    base = price_at(sym, t0, timedelta(minutes=1))
    base_m = price_at(bench, t0, timedelta(minutes=1)) if bench else None
    if not base or not base_m:
        skipped.append({"post_id": pid, "symbol": sym, "time": t0.isoformat() + "Z",
                        "reason": "no stock quote collected at the time of the post"})
        continue
    ev = {"post_id": pid, "symbol": sym, "size": size, "benchmark": bench,
          "title": e["title"], "domain": e["domain"], "first_rank": e["rank"],
          "time": t0.isoformat() + "Z",
          # market was open if the quote is fresh (less than 1 hour old)
          "market_open": t0 - base[2] < timedelta(hours=1),
          "price": base[1], "returns": {}}
    for w, (length, max_age) in WINDOWS.items():
        s1 = price_at(sym, t0 + length, max_age)
        m1 = price_at(bench, t0 + length, max_age)
        if s1 and m1:
            r_s, r_m = pct(base[1], s1[1]), pct(base_m[1], m1[1])
            ev["returns"][w] = {"stock_pct": r_s, "market_pct": r_m,
                                "abnormal_pct": round(r_s - r_m, 3)}
        else:
            ev["returns"][w] = None   # no stock price near that time
    events.append(ev)

def summarise(evs, w):
    ab = [e["returns"][w]["abnormal_pct"] for e in evs if e["returns"][w]]
    if w == "1h":   # within one hour only means something while trading
        ab = [e["returns"][w]["abnormal_pct"] for e in evs
              if e["returns"][w] and e["market_open"]]
    if not ab:
        return {"n": 0, "mean_abnormal_pct": None, "median_abnormal_pct": None,
                "mean_abs_abnormal_pct": None, "n_positive": 0}
    return {"n": len(ab),
            "mean_abnormal_pct": round(statistics.mean(ab), 3),
            "median_abnormal_pct": round(statistics.median(ab), 3),
            "mean_abs_abnormal_pct": round(statistics.mean(abs(x) for x in ab), 3),
            "n_positive": sum(1 for x in ab if x > 0)}

groups = {}
for g in ["large", "small"]:
    evs = [e for e in events if e["size"] == g]
    groups[g] = {"symbols": sorted({e["symbol"] for e in evs}),
                 "events": len(evs),
                 "windows": {w: summarise(evs, w) for w in WINDOWS}}
by_symbol = {s: {w: summarise([e for e in events if e["symbol"] == s], w) for w in WINDOWS}
             for s in sorted({e["symbol"] for e in events})}

all_times = [t for v in prices.values() for t, _, _ in v]
findings = {
    "question": "Does a company's stock move more than the market within 1 hour, "
                "1 day and 1 week of its post reaching the HN front page, and is "
                "the effect larger for small companies?",
    "data_from": min(all_times).isoformat() + "Z",
    "data_to": max(all_times).isoformat() + "Z",
    "method": {
        "event": "first sample in which a post from a company domain (tickers.csv) is in the HN top 30",
        "return": "percent change of price from the event sample to the latest sample at or before event + window",
        "abnormal_return": "stock return minus benchmark return (QQQ for large, IWM for small)",
        "max_sample_age": {w: str(a) for w, (_, a) in WINDOWS.items()},
        "1h_only_when_market_open": True,
        "note": "stock quotes are collected only while the company is on the front page, "
                "so a window has no result when the company was not on the front page at its end"},
    "groups": groups,
    "by_symbol": by_symbol,
    "events": events,
    "skipped_events": skipped,
}
json.dump(findings, sys.stdout, indent=2, ensure_ascii=False)
print()
PY

jq -e '.events | type == "array"' "$tmp" > /dev/null
mv "$tmp" "$OUT"
trap - EXIT
echo "analyse.sh: wrote $OUT ($(jq '.events | length' "$OUT") events, $(jq '.skipped_events | length' "$OUT") skipped)"
