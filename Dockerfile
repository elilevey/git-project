FROM ubuntu:noble
ENV DEBIAN_FRONTEND=noninteractive

# Packages the project's scripts use:
#   curl + ca-certificates : collect.sh downloads from HN and Twelve Data over HTTPS
#   jq                     : collect.sh, normalise.sh and analyse.sh read/write JSON
#   python3                : analyse.sh (time windows, CSV with quoted commas)
RUN apt-get update && \
    apt-get install -y --no-install-recommends curl ca-certificates jq python3 && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

# No ENV TZ=Asia/Jerusalem: all times in the project are UTC (date -u)

COPY bin/ /app/bin/
COPY tickers.csv /app/
COPY raw/ /app/raw/

RUN chmod +x /app/bin/*.sh

# collect.sh needs the API key, which is not copied into the image (never commit keys).
# If the key is missing, collect.sh fails but normalise and analyse still run on the copied raw/.
CMD ["bash", "-c", "bin/collect.sh; bin/normalise.sh && bin/analyse.sh"]
