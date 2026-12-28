## 1.0.0 (2026-12-25)

### The first release

A Samba Active Directory domain controller as a Docker container, on Debian trixie with
Samba from trixie-backports and BIND 9 as its DNS backend (`BIND9_DLZ`). `init.sh provision`
creates a new domain, `init.sh join` adds a domain controller to an existing one.
Documentation: https://stefgo.github.io/samba-ad/

- **Checks with hints:** the container checks its settings at every start and refuses to
  start with a message that says what to change. `diagnose` checks a running domain
  controller (programs, ports, DNS records, replication, clock, certificate, sysvol).
- **Commands in the image:** `diagnose`, `backup` (`samba-tool domain backup offline`),
  `restore-gpo-folders`, `check` and `version`.
- **Samba's defaults:** `smb.conf` sets only what the image needs, so that Samba updates
  bring their defaults along (e.g. the `ft_scanner` service of Samba 4.24).
- **Virtual addresses:** BIND answers on the DNS addresses of a VRRP pair as well, haproxy
  serves LDAP and the Global Catalog on its LDAP addresses; both lists are independent.
- **Certificates:** Samba's own or an own certificate for the host names; optionally a
  Let's Encrypt certificate (DNS-01 over Cloudflare) for central names on the virtual
  addresses, served by haproxy and renewed without a restart.
- **SADM agent:** optional, with `SADM_AGENT=yes`.
- **Tested images:** every image sets up a test domain before it is tagged. `latest` is the
  last release, `X.Y.Z` and `X.Y` name one; the last release is rebuilt every Monday.

### Upgrading from an image before this release

The volumes stay; `.env` has to be adapted, `docker compose up -d` then starts as before.

- Renamed in `.env`: `SAMBA_INTERFACE` → `SAMBA_INTERFACES`, `SAMBA_DNS_FORWARDER` →
  `SAMBA_DNS_FORWARDERS`, `WORKGROUP` → `SAMBA_WORKGROUP`. `SAMBA_VIRTUAL_ADDRESS` is split
  into `SAMBA_DNS_VIRTUAL_ADDRESSES` (BIND) and `SAMBA_LDAP_VIRTUAL_ADDRESSES` (haproxy);
  set both to the old address to keep its behaviour. `SAMBA_HOST_NAME` is gone: the host name of the host is used.
- The default of the domain name changed from `HOME` to the first part of `SAMBA_REALM`.
  Without `WORKGROUP` in `.env` until now, set `SAMBA_WORKGROUP=HOME`; otherwise the domain
  controller does not start.
- Take `compose.yaml` and `init.sh` from this release; `restore-gpo-folders.sh` is now a
  command of the image (`docker compose exec samba-dc restore-gpo-folders`).
- New, with the old behaviour as default: `SAMBA_LDAP_REQUIRE_STRONG_AUTH=no`.
- Changed behaviour: BIND answers recursive queries only for `SAMBA_DNS_ALLOW_RECURSION`
  (default: the host and its networks); add client networks behind a router. BIND runs as
  user `bind`, and `allow-update { any; }` is gone (Samba's secure updates are unaffected).
- `smb.conf` no longer sets `domain master`, `winbind use default domain`,
  `winbind refresh tickets`, `client ldap sasl wrapping` and the fixed `server services`
  list, and adds the missing `idmap_ldb:use rfc2307 = yes`. Samba runs in its default
  process model (prefork).
- The `YYYYMMDD` image tags are no longer produced; pin an `X.Y.Z` tag instead.
- `SAMBA_BIND_INTERFACES_ONLY` is gone: Samba listens on `SAMBA_INTERFACES` only, and
  haproxy serves LDAP (389, 636) and the Global Catalog (3268, 3269) on
  `SAMBA_LDAP_VIRTUAL_ADDRESSES`. Remove the line from `.env`; the container warns about it
  and about every other unknown `SAMBA_*` or `ACME_*` variable.
- Let's Encrypt no longer replaces Samba's certificate: haproxy serves it on
  `SAMBA_LDAP_VIRTUAL_ADDRESSES` only, which it now requires. Clients that connect to a
  domain controller by its host name get Samba's own certificate again.
- No longer used: the volume `samba-dc-bind` (`docker volume rm samba-dc-bind`) and the
  files `netlogon.conf` and `sysvol.conf` below `/etc/samba/conf.d` (delete them).

### ⚠ BREAKING CHANGES

* SAMBA_BIND_INTERFACES_ONLY is removed; only LDAP and the
  Global Catalog are served on the virtual addresses, no longer Kerberos,
  SMB or other services of Samba.
* SAMBA_INTERFACE, SAMBA_VIRTUAL_ADDRESS, SAMBA_DNS_FORWARDER
  and WORKGROUP are renamed to SAMBA_INTERFACES, SAMBA_VIRTUAL_ADDRESSES,
  SAMBA_DNS_FORWARDERS and SAMBA_WORKGROUP; SAMBA_HOST_NAME is gone. The
  volume samba-dc-bind is no longer used.
* **letsencrypt:** SAMBA_LETSENCRYPT=yes requires SAMBA_VIRTUAL_ADDRESSES
  and SAMBA_BIND_INTERFACES_ONLY=yes. StartTLS on the virtual address gets
  Samba's own certificate; applications use LDAPS there.
* SAMBA_VIRTUAL_ADDRESSES is replaced by
  SAMBA_DNS_VIRTUAL_ADDRESSES and SAMBA_LDAP_VIRTUAL_ADDRESSES; set both to
  the old value to keep its behaviour. The container warns about the old
  variable.

### Features

* check settings in the image, add diagnose and backup, keep Samba defaults ([989766f](https://github.com/stefgo/samba-ad/commit/989766fa09ad0f4c77dd20b8aa852a75456c7734))
* separate virtual addresses for DNS and LDAP ([68cc622](https://github.com/stefgo/samba-ad/commit/68cc622b909448824c7f918d9676e3e0efd1d9cf))
* serve LDAP on virtual addresses through haproxy, drop SAMBA_BIND_INTERFACES_ONLY ([103b593](https://github.com/stefgo/samba-ad/commit/103b59325e7acd58ceb49ebbfce742509dc18ebb))

### Bug Fixes

* **docker:** be healthy only once supervisord reports Samba as running ([069939b](https://github.com/stefgo/samba-ad/commit/069939b093079cf73da0a1a29e5bf230c3bb4bac))
* **letsencrypt:** serve the certificate on the virtual address only ([03885df](https://github.com/stefgo/samba-ad/commit/03885dfed207d8b287a441e348e3804f92410347))
