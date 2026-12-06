# Changelog

## 1.2.0 — 2026-12-06

### Added
- **Popular-domain safety net**: the exact top 1,000 domains of the Tranco
  ranking are never blocked (`popular_protect`, `POPULAR_PROTECT`, 0 = off), refreshed
  weekly. Subdomains are not protected, so phishing on popular hosting
  platforms stays blocked. Each run logs the listed domains it kept reachable.
- `vk.com` and `vkontakte.ru` added to the protected core services
  (Phishing Army listed `vkontakte.ru`).

## 1.1.0 — 2026-12-06

### Added
- **Docker**: `docker compose up` serves the lists over HTTP and rebuilds them
  every 6 hours; logs, lists and cache are written outside the container.
- **Domain list** `domainlist.txt` (+ `domainlist-partN.txt`) for a FortiGate
  DNS filter: ThreatFox, URLhaus, Hagezi TIF mini + medium, OpenPhish,
  Phishing Army, C2IntelFeeds, stalkerware indicators, malware-filter
  phishing, Scam Blocklist, NoCoin, Phishunt; optional CERT Polska,
  Phishing.Database, ShadowWhisperer, Dandelion Sprout. Core services are
  never listed; `exclude_domains`, `DOMAIN_FORMAT=wildcard`.
- IP feeds: URLhaus, FireHOL level 1/2, Team Cymru bogons, AbuseIPDB,
  AlienVault OTX, GreyNoise, Hagezi TIF IPs, Binary Defense, C2IntelFeeds,
  Botvrij; IPsum level 3 now on by default; optional Threatview, Tor exits,
  BruteForceBlocker, DataPlane SSH, SSLBL.
- **Download-limit backoff**: after HTTP 429 a URL is not requested again
  until the limit resets (`[wait]` in the log, not counted as a failure).
- **Stale warning**: `[STALE]` in the log, `STALE` in `status` and
  `stale_feeds` in `status.json` when a feed has had no successful download
  for `stale_hours` (default 48, `STALE_HOURS`).
- `check-feeds` command and a weekly GitHub Actions job that opens an issue
  when a feed breaks.

### Changed
- ThreatFox: full export once a day, recent export merged in between, no
  retries (abuse.ch download quota).

## 1.0.0 — 2026-12-06

- First release: merged FortiGate External Block List from Spamhaus DROP,
  ThreatFox, Feodo Tracker, Emerging Threats, DShield, CINS Army and more,
  served over HTTP(S) with client allowlist, basic auth and part files.
