# Dynu Split-Stack Dynamic DNS Updater (`dynu-update`)

A lightweight, zero-bloat Perl daemon/cron utility for updating separate IPv6-only (`AAAA`) and IPv4-only (`A`) hostnames on [Dynu](https://www.dynu.com/) from a dual-WAN, dual-stack Linux home server.

Part of [`github.com/hizibiz/homelab`](https://github.com/hizibiz/homelab).

---

## Why Split-Stack DDNS?

In a multi-WAN home lab setup (such as behind a dual-WAN load balancer), inbound IPv6 and inbound IPv4 often arrive on different broadband links:

* **IPv6 (`AAAA` only):** Direct, NAT-free inbound connectivity via ISP Prefix Delegation (SLAAC / EUI-64) without exposing a fallback `A` record.
* **IPv4 (`A` only):** Dedicated public IPv4 tracking on a secondary/primary WAN link without leaking or advertising stale `AAAA` records.

Using Dynu's `/nic/update` API with `myip=no` and `myipv6=no` flags, this script enforces strict single-stack records on each hostname and caches the last known addresses locally so API calls are only triggered when an address actually changes.

---

## Repository Files

| File | Target Path on Host | Purpose |
| :--- | :--- | :--- |
| `dynu-update.pl` | `/usr/local/bin/dynu-update.pl` | Main Perl script. Queries public IPv4 over an IPv4-bound socket, extracts the permanent EUI-64 global IPv6 address (ignoring temporary privacy addresses) from the specified NIC, compares against cached values, and updates each Dynu hostname independently. |
| `dynu-update.conf.example` | `/etc/dynu-update.conf` | Template configuration file holding the IPv6-only hostname, IPv4-only hostname, Dynu IP update password, target network interface, and cache file path. |
| `README.md` | — | Setup, installation, and verification documentation. |

---

## Prerequisites

Install the required Perl modules on Debian/Ubuntu:

```bash
sudo apt update && sudo apt install -y perl libwww-perl liblwp-protocol-https-perl liburi-perl
