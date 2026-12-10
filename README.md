Eli Levey (working alone with approval from professor)

https://github.com/elilevey/git-project

## How data is collected

`bin/collect.sh` runs every 30 minutes (at :00 and :30) on the course server (194.153.101.137), from this cron line:

```
*/30 * * * * cd ~/project && bin/collect.sh >> ~/collect.log 2>&1
```

Each run saves one sample to `raw/YYYY-mm-dd/HHMM.json` (UTC). Its output and errors go to `~/collect.log` on the server. The API key is kept in `~/.twelvedata_key` on the server, outside the project. See SOURCE.md for the file format.


## What broke

### 2026-11-24 – Finnhub unreachable
- **What I saw:** the stock sample created no files, and `curl -s` printed nothing.
- **Diagnosis:** running curl with `-S` showed `Failed to connect to finnhub.io port 443`. `git pull` worked, so the network itself was up.
- **Cause:** finnhub.io was blocked on the campus Wi-Fi. Status sites showed no outage.
- **Fix:** switched to a phone hotspot and the sample worked.
- **Why this fix:** a one-time workaround. Long term, collection moves to the course server, which needs to be checked for access to finnhub.io.
- **Lesson:** use `curl -sS` so errors are shown instead of hidden.

### 2026-12-04 – Finnhub unreachable from the course server
- **What I saw:** before setting up cron, I tested access from the server. `curl` to finnhub.io failed with `Failed to connect`.
- **Diagnosis:** from the same server, `curl` to the HN API and to GitHub returned `200`, so the server had internet access and only finnhub.io was blocked. It is the same block seen on the campus Wi-Fi on 24 Nov, probably because both are on the university network. A retry on 10 Dec failed the same way.
- **Cause:** finnhub.io is blocked from the university network. Status sites showed no outage.
- **Fix:** tested other stock APIs from the server (Twelve Data, Tiingo, Alpha Vantage, Financial Modeling Prep, Stooq); all were reachable. Switched the quotes to Twelve Data, tested it from the server, and updated `collect.sh` and SOURCE.md.
- **Why this fix:** Twelve Data allows 800 requests a day (about 150 are needed), has a quote endpoint with the same information, and is reachable from the server. Alpha Vantage allows only 25 a day. Waiting for finnhub.io to be unblocked would have meant losing data.
- **Also changed:** `collect.sh` now keeps the HN data when a quote fails, recording the error in the sample, so a blocked stock API no longer loses a whole sample.

