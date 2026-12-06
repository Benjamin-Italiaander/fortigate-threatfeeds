# fortigate-threatfeeds

Merge public IP threat lists into **one FortiGate External Block List** (Threat
Feed) file, keep it up to date automatically, and serve it to your FortiGate
over HTTP or HTTPS.

```
 systemd timer (every 2 h)                       FortiGate
        │                                            │  polls every N minutes
        ▼                                            ▼
 fortigate-threatfeeds generate  ──►  blocklist.txt ◄── fortigate-threatfeeds serve
   download · clean · merge · aggregate                (HTTP/HTTPS, IP allow-list,
                                                        basic auth)
```

## Sources

| Feed | What it lists | Default | Key |
|---|---|---|---|
| [Spamhaus DROP](https://www.spamhaus.org/blocklists/do-not-route-or-peer/) (IPv4 + IPv6) | criminally controlled networks | on | – |
| [abuse.ch ThreatFox](https://threatfox.abuse.ch/) | malware IOCs and C2 servers | on | [abuse.ch](https://auth.abuse.ch/) |
| [abuse.ch URLhaus](https://urlhaus.abuse.ch/) | hosts serving malware right now (only URLs with an IP address as host) | on | [abuse.ch](https://auth.abuse.ch/) |
| [abuse.ch Feodo Tracker](https://feodotracker.abuse.ch/) | botnet C2 servers | on | – |
| [Emerging Threats](https://rules.emergingthreats.net/blockrules/) | known compromised hosts | on | – |
| [DShield](https://feeds.dshield.org/block.txt) | top 20 attacking /24 networks | on | – |
| [CINS Army](https://cinsscore.com/) | poor-reputation IPs (scanners, attackers) | on | – |
| [FireHOL level 1](https://iplists.firehol.org/?ipset=firehol_level1) | aggregated lists, minimum false positives | on | – |
| [Team Cymru full bogons](https://www.team-cymru.org/bogon-reference.html) IPv4 | unallocated address space (spoofed sources) | on | – |
| [AbuseIPDB](https://www.abuseipdb.com/) | community-reported abusive IPs (confidence ≥ 90) | on | [free key](https://www.abuseipdb.com/account/api) |
| [AlienVault OTX](https://otx.alienvault.com/) | IPs from your subscribed pulses (last 30 days) | on | [free key](https://otx.alienvault.com/settings) |
| [GreyNoise Block](https://viz.greynoise.io/) | internet scanners, from your own GreyNoise block list | on | your list URL |
| [blocklist.de](https://www.blocklist.de/) | brute force and attacks on SSH/mail/web | off | – |
| [IPsum level 3](https://github.com/stamparm/ipsum) | IPs found on 3+ blacklists (~17k) | on | – |
| [FireHOL level 2](https://iplists.firehol.org/?ipset=firehol_level2) | attacks seen in the last 48 hours | off | – |
| Team Cymru full bogons IPv6 | unallocated IPv6 space, **~160,000 entries** (too big for most FortiGate lists) | off | – |
| [Hagezi TIF IPs](https://github.com/hagezi/dns-blocklists#tif) | IPs from the Hagezi threat intelligence feeds (~35k) | on | – |
| [Binary Defense](https://www.binarydefense.com/banlist.txt) | Artillery threat intelligence ban list | on | – |
| [C2IntelFeeds](https://github.com/drb-ra/C2IntelFeeds) IPs | Cobalt Strike and other C2 servers, last 30 days | on | – |
| [Botvrij.eu](https://www.botvrij.eu/) | malicious destination IPs from MISP | on | – |
| [Threatview.io](https://threatview.io/) | high-confidence malicious IPs | off | – |
| [Tor exit nodes](https://check.torproject.org/torbulkexitlist) | policy choice: block traffic to/from Tor exits | off | – |
| [BruteForceBlocker](https://danger.rulez.sk/index.php/bruteforceblocker/) | SSH brute-force attackers (mostly inbound) | off | – |
| [DataPlane.org](https://dataplane.org/) SSH | SSH password-auth attackers, last 7 days (mostly inbound) | off | – |
| [abuse.ch SSLBL](https://sslbl.abuse.ch/) | malicious TLS infrastructure: **retired, currently empty** | off | – |

A feed whose key is not set is skipped automatically. Notes:
* **Private ranges are always removed.** FireHOL and the bogon lists include
  private ranges (10/8, 192.168/16, 100.64/10, ...). They are always dropped,
  so the list can never block your LAN.
* **URLhaus** lists malware URLs. Only those whose host is an IP address are
  used. Domains such as GitHub or Google Drive are shared by many people and
  are never resolved and blocked.
* **GreyNoise** has no free bulk download through its API. Create a block list
  in GreyNoise (free tier available) and put its personal URL in
  `GREYNOISE_BLOCK_URL` / `greynoise_block_url`.
* **Download limits are respected:**
  * AbuseIPDB: at most 4 downloads a day; the free tier allows 5.
  * URLhaus and OTX: every 12 hours.
  * ThreatFox: see [below](#threatfox-download-quota).
* With all default feeds on, the list can grow beyond 100,000 entries. Watch
  `status` for `blocklist-partN.txt` files if your FortiGate's per-list limit
  is lower (see [Limits](#fortigate-limits)).

You can add your own feeds too (see [Configuration](#configuration)).

## What you get

Served from `/var/lib/fortigate-threatfeeds/www/`:

| File | Content |
|---|---|
| `blocklist.txt` | **all enabled feeds merged**, IPv4 + IPv6, one entry per line |
| `domainlist.txt` | **malware / C2 / phishing domains** for a DNS filter (see [Domain block list](#3-domain-block-list-dns-filter)) |
| `domainlist-partN.txt` | the domain list split, if it exceeds `max_domain_entries` |
| `blocklist-ipv4.txt`, `blocklist-ipv6.txt` | the same, split by address family |
| `blocklist-partN.txt` | only if the list exceeds `max_entries` (see [Limits](#fortigate-limits)) |
| `feeds/<feed>.txt`, `feeds/domains-<feed>.txt` | each source on its own, if you want separate FortiGate connectors per source |
| `status.json` | when it was generated, entry counts, per-feed status, `stale_feeds` (for monitoring) |

How the list is built:
* Entries are plain IPs (`1.2.3.4`) or CIDR ranges (`1.2.3.0/24`). There are
  no comments in the files, so any FortiOS version can parse them.
* Duplicates and overlapping ranges are merged (`collapse_addresses`), so the
  list stays as short as possible.
* Private, loopback, link-local, multicast and reserved addresses are always
  removed, and so is anything in your `exclude` list. A feed can never block
  your LAN.
* If a source fails, its last good copy is used, so the list never suddenly
  shrinks.
* Each source's download limits are respected:
  * ThreatFox allows each export to be downloaded only about 4 times a day,
    so the **full** export is fetched once a day and the **recent** export
    merged in every 6 hours.
  * Other feeds are fetched at most once an hour.

## Run with Docker (easiest)

```bash
git clone https://github.com/Benjamin-Italiaander/fortigate-threatfeeds.git
cd fortigate-threatfeeds
cp .env.example .env        # set ABUSECH_AUTH_KEY, ALLOWED_CLIENTS, PUID/PGID, ...
docker compose up -d
```

That's it. The container:
* serves the list immediately on **`http://<host>:8080/blocklist.txt`**
  (`HTTP_PORT` in `.env`);
* rebuilds it every **6 hours** (`REFRESH_HOURS`);
* writes everything to folders next to `compose.yaml`, on the host:

| Host folder | Content |
|---|---|
| `./output/` | `blocklist.txt`, `blocklist-ipv4.txt`, `blocklist-ipv6.txt`, `feeds/*.txt`, `status.json` |
| `./logs/` | `fortigate-threatfeeds.log`: every generation and every download by the FortiGate, timestamped, rotated at 10 MB × 5 |
| `./cache/` | downloaded feeds, so a restart doesn't use up the ThreatFox quota and failed sources fall back to the last good copy |

```bash
tail -f logs/fortigate-threatfeeds.log   # or: docker compose logs -f
cat output/status.json                   # last run, counts, per-feed status
docker compose restart                   # apply .env changes (or: docker compose up -d)
git pull && docker compose up -d --build # upgrade
```

Notes:
* **File ownership:** the container starts as root only to give `./output`,
  `./logs` and `./cache` to `PUID:PGID` (default `1000:1000`; check yours
  with `id -u` and `id -g`). After that it runs as that unprivileged user.
* **`ALLOWED_CLIENTS`:** with Docker's default bridge network the container
  sees the FortiGate's real IP. If the log shows every client as `172.x.x.x`,
  your Docker setup hides it; allow that address or leave the setting empty.
* **SELinux hosts** (RHEL, Fedora): add `:Z` to the three volume lines in
  `compose.yaml`.
* There's no HTTPS in the Docker setup. Put it behind your reverse proxy, or
  keep it on an internal network with `ALLOWED_CLIENTS` and basic auth.

## Install without Docker

Requirements: a Linux server with systemd and Python 3.8+, reachable by the
FortiGate. Nothing else; it uses only the Python standard library.

```bash
git clone https://github.com/Benjamin-Italiaander/fortigate-threatfeeds.git
cd fortigate-threatfeeds
echo 'YOUR-ABUSECH-KEY' > ~/abusech.key && chmod 600 ~/abusech.key

sudo ./install.sh --key-file ~/abusech.key \
                  --allow 192.0.2.1 \
                  --auth --self-signed --port 8443
rm ~/abusech.key
```

* `--allow` takes the IP of your FortiGate as the server sees it. Only that
  address may download the list. Repeat the option for HA pairs or several
  FortiGates.
* `--auth` generates a random HTTP basic-auth password.
* `--self-signed` creates a TLS certificate so the list is served over HTTPS.

At the end the installer prints the URL, the credentials and a ready-to-paste
FortiGate CLI block. Open the port, `8443/tcp` in this example, in the
server's firewall.

> If git is too old to clone this repository (it may use the SHA-256 object
> format), use the tarball instead:
> `curl -fsSL https://github.com/Benjamin-Italiaander/fortigate-threatfeeds/archive/refs/tags/v1.2.0.tar.gz | tar xz`
> (a fixed release, see CHANGELOG.md; `.../refs/heads/main.tar.gz` for the latest code).

### Installer options

| Option | Meaning |
|---|---|
| `--key-file FILE` / `--key KEY` | abuse.ch Auth-Key (or env `ABUSECH_AUTH_KEY`) |
| `--enable FEED` / `--disable FEED` | toggle feeds, e.g. `--enable blocklist-de` |
| `--port PORT`, `--bind ADDR` | listen port (default 8080) and address (default `0.0.0.0`; `::` = IPv4+IPv6) |
| `--allow IP/CIDR` | clients allowed to download (repeatable). **Recommended.** |
| `--auth` | require basic auth; generates a new random password each time you pass it |
| `--self-signed` | create and use a self-signed certificate (HTTPS) |
| `--tls-cert FILE --tls-key FILE` | use your own certificate (readable by user `fgtfeeds`) |
| `--no-serve` | don't run the built-in server; publish `--output-dir` with nginx/Apache instead |
| `--output-dir DIR` | where the files are written |
| `--no-generate` | don't build the list now; the timer will |

Re-running the installer keeps your config, key and password. Upgrading is:

```bash
git pull && sudo ./install.sh
```

## FortiGate configuration

### 1. Add the threat feed

GUI: **Security Fabric → External Connectors → Create New → Threat Feeds → IP
Address**. Enter the URI, the HTTP basic authentication username and password,
and a refresh rate (for example 60 minutes).

CLI:

```
config system external-resource
    edit "threatfeeds-ip"
        set type address
        set resource "https://198.51.100.10:8443/blocklist.txt"
        set username "fortigate"
        set password "<password printed by install.sh>"
        set refresh-rate 60
    next
end
```

With a self-signed certificate, FortiOS 7.x may need
`set server-identity-check none` in the same `edit` block (or import the
certificate). Check with
`diagnose sys external-resource list threatfeeds-ip` (or the connector's
**View Entries** in the GUI) that the entries were loaded.

### 2. Use it in policies

Put deny policies **at the top** of the policy list:

```
config firewall policy
    edit 0
        set name "block-threatfeeds-out"
        set srcintf "lan"
        set dstintf "wan1"
        set srcaddr "all"
        set dstaddr "threatfeeds-ip"
        set action deny
        set schedule "always"
        set service "ALL"
        set logtraffic all
    next
    edit 0
        set name "block-threatfeeds-in"
        set srcintf "wan1"
        set dstintf "lan"
        set srcaddr "threatfeeds-ip"
        set dstaddr "all"
        set action deny
        set schedule "always"
        set service "ALL"
        set logtraffic all
    next
end
```

Adjust interface names, and use your VIPs as `dstaddr` for inbound traffic.
`edit 0` creates a new policy; move the new policies to the top afterwards
(`move <id> before <first-id>`). To protect the FortiGate's own interfaces too,
use the feed as the source in a **local-in policy**.

For IPv6 policies you can create a second connector that points at
`blocklist-ipv6.txt` if your FortiOS version wants separate IPv4/IPv6 objects.

### 3. Domain block list (DNS filter)

Most malware connects by **domain name**, and those domains move between IPs
constantly. `domainlist.txt` contains malware, C2 and phishing domains for a
FortiGate **DNS filter**:

| Domain feed | What it lists | Default |
|---|---|---|
| ThreatFox domains | malware / C2 domains (abuse.ch key) | on |
| URLhaus domains | malware download domains (abuse.ch key) | on |
| [Hagezi TIF mini](https://github.com/hagezi/dns-blocklists#tif) | threat intelligence feeds: malware, phishing, C2, scam (~135k) | on |
| [OpenPhish](https://openphish.com/) | active phishing sites | on |
| Hagezi TIF medium | larger version (~400k) | on |
| [Phishing Army](https://phishing.army/) | phishing domains (~150k) | on |
| [C2IntelFeeds](https://github.com/drb-ra/C2IntelFeeds) domains | C2 domains, last 30 days, abused platforms filtered | on |
| [CERT Polska](https://cert.pl/en/warning-list/) | phishing and scam domains (~130k, mostly already in Phishing Army) | off |
| [Phishing.Database](https://github.com/mitchellkrogza/Phishing.Database) | active phishing domains (~390k, more false positives) | off |
| [Stalkerware indicators](https://github.com/AssoEchap/stalkerware-indicators) | stalkerware / spyware apps phoning home | on |
| [malware-filter phishing](https://gitlab.com/malware-filter/phishing-filter) | phishing domains from PhishTank, OpenPhish and PhishStats (~16k) | on |
| [Scam Blocklist](https://github.com/durablenapkin/scamblocklist) | fake shops and scam sites | on |
| [NoCoin](https://github.com/hoshsadiq/adblock-nocoin-list) | cryptojacking / browser mining | on |
| [Phishunt.io](https://phishunt.io/) | fresh phishing sites | on |
| [ShadowWhisperer Malware](https://github.com/ShadowWhisperer/BlockLists) | malware domains (~30k) | off |
| [Dandelion Sprout Anti-Malware](https://github.com/DandelionSprout/adfilt) | malware and scam domains (~12k) | off |

**Safety:**
* Core services are never listed: GitHub, Google, Microsoft, Apple,
  Cloudflare, Fortinet, Ubuntu, Debian, … and all their subdomains.
* User-content platforms (`github.io`, `pages.dev`, `workers.dev`,
  `sharepoint.com`, Google Cloud Storage buckets, …) are protected
  themselves, but a single malicious site on them (`evil.pages.dev`) *is*
  blocked.
* Add your own exceptions with `EXCLUDE_DOMAINS` / `exclude_domains`.
* **Popular-domain safety net.** The exact top 1,000 domains of the
  [Tranco ranking](https://tranco-list.eu/) are never blocked, in case a feed
  lists one by mistake (`POPULAR_PROTECT` / `popular_protect`, 0 = off; refreshed weekly). Only
  the exact name and `www.` are protected: `evil.weebly.com` stays blocked.
  Every run logs which listed domains it kept reachable (`[popular] …`).
  Keep the number small: popular is not the same as safe. The top 10,000
  includes botnet C2 domains, crypto miners and stalkerware, which rank high
  because infected devices query them constantly.
* `check` shows whether a domain is listed and by which feed:
  `fortigate-threatfeeds check evil.example`.

```
config system external-resource
    edit "threatfeeds-domains"
        set type domain
        set category 192
        set resource "http://198.51.100.10:8080/domainlist.txt"
        set refresh-rate 60
    next
end
config dnsfilter profile
    edit "block-threatfeeds"
        config ftgd-dns
            config filters
                edit 0
                    set category 192
                    set action block
                next
            end
        end
        set block-botnet enable
        set log-all-domain disable
    next
end
```

* Add the DNS filter profile to your outbound policies (`set dnsfilter-profile
  "block-threatfeeds"`). It only sees DNS queries that pass through or are
  answered by the FortiGate.
* **Force all DNS through the FortiGate.** Block outbound UDP/TCP 53 and 853
  for clients except to your resolver, and block the "DNS over HTTPS" entries
  of the Internet Service Database, so malware can't use another resolver.
* `set category` gives the feed a fixed remote-category number (192–221) so
  the DNS filter can refer to it. Pick a free one.
* `DOMAIN_FORMAT=plain` (default) lists `example.com`; whether that also
  matches `www.example.com` depends on FortiOS. `DOMAIN_FORMAT=wildcard` adds
  `*.example.com` for every entry, which doubles the size.
* With the default feeds the list has about **510,000 domains**, so it is also
  written as `domainlist-part1.txt`, `domainlist-part2.txt`, … Add each part as
  its own connector (`set category 192`, `193`, …) and block all of them in
  the profile.

### FortiGate limits

FortiOS limits how many entries one external IP list may have, and how many
entries all lists together may have. The exact numbers depend on model and
firmware; check the FortiOS documentation for yours. `max_entries` (default
131072) is the per-file limit this tool assumes:
* If the merged list is larger, it also writes `blocklist-part1.txt`,
  `blocklist-part2.txt` and so on. Add each part as its own connector and put
  them in an address group.
* `fortigate-threatfeeds status` shows whether that happened.

With the default feeds the list is about 30,000–60,000 entries.

## Usage

```bash
fortigate-threatfeeds status                  # last run, entry counts, per-feed status (STALE), URL
sudo -u fgtfeeds fortigate-threatfeeds generate   # rebuild now (or: systemctl start fortigate-threatfeeds-generate)
fortigate-threatfeeds check 1.2.3.4           # which feed lists this IP? (exit 3 = listed)
journalctl -u fortigate-threatfeeds-generate  # generation log
journalctl -u fortigate-threatfeeds-serve     # who downloaded the list
```

`status` and `check` read the config, so run them as root or with
`sudo -u fgtfeeds`.

## Configuration

`/etc/fortigate-threatfeeds/config.json` (mode 640, `root:fgtfeeds`):

```json
{
  "abusech_auth_key": "",
  "abuseipdb_api_key": "",
  "abuseipdb_confidence": 90,
  "otx_api_key": "",
  "otx_days": 30,
  "greynoise_block_url": "",
  "feeds": { "spamhaus-drop": true, "threatfox": true, "blocklist-de": false, "...": "..." },
  "custom_feeds": [
    {"id": "company", "name": "Company blocklist",
     "url": "https://intranet.example/blocklist.txt", "format": "plain"}
  ],
  "exclude": ["203.0.113.0/24", "198.51.100.7"],
  "output_dir": "/var/lib/fortigate-threatfeeds/www",
  "cache_dir": "/var/lib/fortigate-threatfeeds/cache",
  "max_entries": 131072,
  "stale_hours": 48,
  "popular_protect": 1000,
  "per_feed_files": true,
  "serve": {
    "bind": "0.0.0.0", "port": 8443,
    "allowed_clients": ["192.0.2.1"],
    "basic_auth_user": "fortigate", "basic_auth_password": "…",
    "tls_cert": "/etc/fortigate-threatfeeds/tls/cert.pem",
    "tls_key": "/etc/fortigate-threatfeeds/tls/key.pem"
  }
}
```

* `custom_feeds[].format`: `plain` (one IP/CIDR per line, `#`/`;` comments),
  `dshield` or `threatfox`.
* `exclude`: never block these, for example your own public IPs, partners or
  CDNs that cause false positives. Overlapping feed entries are dropped.
* After editing, run `sudo systemctl restart fortigate-threatfeeds-serve` and
  `sudo systemctl start fortigate-threatfeeds-generate`.

### ThreatFox download quota

abuse.ch lets each export file be downloaded about **4 times its size per day**
(partial and cancelled downloads count too), and the limit resets at 00:00 UTC.
The tool therefore:
* fetches the **full** export at most once every 24 hours;
* merges the small **recent** export in between, at most every ~6 hours;
* never retries ThreatFox downloads;
* keeps the last good copy when a download is refused (HTTP 429);
* after a refusal, does not request that file again until the limit resets
  (00:00 UTC for abuse.ch; for other sources the server's `Retry-After`, or
  6 hours). This applies to every feed. The log shows `[wait]`, and it does
  not count as a failure.

The quota may apply per Auth-Key. If many machines share one key, they compete
for the same 4 downloads a day. For more than about 3 machines, give each its
own key (free at <https://auth.abuse.ch/>).

## Keeping the feeds healthy

Feeds die, move or change format without notice. Two things catch that:

* **Stale warning.** If a feed has had no successful download for
  `stale_hours` (default 48), every run logs `[STALE] <feed>: last successful
  download … ago` and `status` marks the feed `STALE`. Usually the URL
  changed or a key expired.
* **Weekly check on GitHub.** `.github/workflows/feed-health.yml` runs
  `fortigate-threatfeeds check-feeds` every Monday. It downloads every feed that
  needs no key and opens an issue (or comments on the open one) when a feed is
  broken. Run it yourself any time:

  ```bash
  fortigate-threatfeeds check-feeds     # exit code 1 = a feed is broken
  ```

## Security

* Both services run as the unprivileged user `fgtfeeds` with systemd
  sandboxing. The server can only read files in `output_dir`, and only `.txt`
  and `.json` names; path traversal is rejected.
* Restrict downloads with `allowed_clients`, and use basic auth over HTTPS so
  the password isn't sent in clear text.
* The abuse.ch key and the basic-auth password live only in the config file.
  They are never committed or logged.

## Uninstall

```bash
sudo ./uninstall.sh          # keeps config + generated lists
sudo ./uninstall.sh --purge  # removes everything, including the fgtfeeds user
```

## License

MIT, see [LICENSE](LICENSE). Respect each feed's terms of use: DShield is
CC BY-NC-SA, and blocklist.de and IPsum have their own terms.
