# Operation

## Commands

| Command | Purpose |
|---|---|
| `docker compose logs -f` | Log of BIND, Samba and the optional programs |
| `docker compose exec samba-dc diagnose` | [Check the domain controller](#check-the-domain-controller) |
| `docker compose exec samba-dc backup` | [Back up the domain](#backup) |
| `docker compose exec samba-dc restore-gpo-folders` | [Missing group policy folders](#missing-group-policy-folders) |
| `docker compose run --rm samba-dc check` | Check `.env` and show the effective settings |
| `docker compose run --rm samba-dc version` | Versions of Samba, BIND and the image |
| `docker compose exec samba-dc samba-tool …` | Samba's own administration tool |

## Check the domain controller

```sh
docker compose exec samba-dc diagnose
```

It checks, without changing anything: the programs, the ports, the DNS
records of the domain, name resolution outside the domain, replication, the
clock against `SAMBA_PEER_SERVER`, the group policy folders, the certificate
and the free space. Each failed check names the next step. `--dbcheck` adds
a check of the directory database, which takes longer.

At every start the log shows the versions and the effective settings:

```sh
docker compose logs samba-dc | grep -A 16 "Starting the domain controller"
```

Docker's health check tests every 30 seconds that BIND and Samba run and that
DNS, Kerberos, LDAP and SMB answer;
`docker compose ps` shows the result, `docker inspect samba-dc` the output.

## Update

The image is checked for updates of its Debian and Samba packages every day,
rebuilt when there are any, and published as `latest`. To update a domain controller:

```sh
docker compose pull
docker compose up -d
docker compose exec samba-dc diagnose
```

- **One domain controller at a time.** Update the next one only after
  `diagnose` reports no failed check on the first.
- **Back up first** (`backup`). A newer Samba may upgrade the database; going
  back to an older image is then not possible.
- **Release lines:** `SAMBA_IMAGE_TAG=1.2` in `.env` stays on the 1.2 line. Only
  the last release gets package updates, 1.2 therefore none once 1.3 is out.
  `1.2.0` moves with the updates as well. The changes of each release are in the
  [releases](https://github.com/stefgo/samba-ad/releases).
- An unattended update tool (e.g. Watchtower) would update every domain
  controller at the same moment; leave domain controllers out of it.

### Roll back

Every build of a release keeps a tag of its own with the time it was built (UTC),
e.g. `1.1.0-20270104-0949`. To go back to the one before a bad update:

1. Find it in the
   [list of the images](https://github.com/stefgo/samba-ad/pkgs/container/samba-ad/versions):
   the newest is the one `latest` names, take the next older one.
2. Set it in `.env`, e.g. `SAMBA_IMAGE_TAG=1.1.0-20270104-0949`.
3. `docker compose up -d`, then `docker compose exec samba-dc diagnose`.

Remove the line from `.env` again once a newer image works; until then this
domain controller gets no updates. The builds of the last 90 days are kept, and the
ten newest before that. Releases before 1.1.0 have no such tags.

If the newer Samba has already upgraded the database, the older image does not
start on it. Then [restore](#restore) the domain controller, or join it anew if
there are others.

## Backup

```sh
docker compose exec samba-dc backup
```

`samba-tool domain backup offline` writes the directory database, the
sysvol and the configuration into `backup/samba-backup-<date>.tar.bz2` on
the host, while the domain controller keeps running. `--keep 7` deletes all
but the seven newest archives. For a daily backup at 02:30, as a cron job of
the host:

```sh
30 2 * * * cd /path/to/samba-ad && docker compose exec -T samba-dc backup --keep 7
```

The archives contain the password hashes of all accounts: whoever has one,
has the domain. Only root can read them, `backup` and `init.sh` set
`backup/` to `0700` and the archives in it to `0600`, older ones included.

- **Copy them to another machine**, as root, and protect the copies the same
  way. They are not encrypted.
- **Save these files next to `compose.yaml` as well**, the archive does not
  contain them: `.env`, `acme.env`, `tls/`, `letsencrypt/` and
  `sadm-config.yaml`.

## Restore

Which way fits depends on what is lost:

**One of several domain controllers.** Do not restore it; set it up anew
from the others. On a remaining domain controller, remove the lost one from
the directory (here `DC2`), then join it again on its host:

```sh
docker compose exec samba-dc samba-tool domain demote --remove-other-dead-server=DC2
./init.sh join
```

**The only domain controller, from a volume archive.** `init.sh` offers to
save the volumes before it deletes them (`backup/volumes-<date>.tar.gz`). To
go back to such an archive on the same host (this deletes the present volumes):

```sh
docker compose down
docker volume rm -f samba-dc-etc samba-dc-lib
docker volume create samba-dc-etc
docker volume create samba-dc-lib
docker run --rm --cap-add SYS_ADMIN --entrypoint tar \
  -v samba-dc-etc:/volumes/samba-dc-etc -v samba-dc-lib:/volumes/samba-dc-lib \
  -v "$PWD/backup:/backup:ro" ghcr.io/stefgo/samba-ad \
  --xattrs --xattrs-include='*' -xzf /backup/volumes-<date>.tar.gz -C /volumes
docker compose up -d
```

!!! danger "Never with further domain controllers"
    A domain controller restored to an older state while others kept
    running confuses replication for good (USN rollback). With further
    domain controllers, take the first way.

**Every domain controller, or the only one, from a `backup` archive.** See
the next section.

## Restore a backup archive

Only if no domain controller is left. The archive brings back the domain
controller it was made on, with its name and identity:

1. Use a host with the **same host name** and, if possible, the same address
   as the domain controller of the archive. Install Docker and clone this
   repository, or use the existing folder.
2. Put `.env` and the other saved files next to `compose.yaml`, and the
   archive into `backup/`.
3. Make sure that every other domain controller of the domain is shut down
   and stays so.
4. Restore the archive, and answer the questions:

    ```sh
    sudo ./init.sh restore backup/samba-backup-<date>.tar.bz2
    ```

Before it deletes anything, `init.sh` checks that the archive is complete, that
domain and host name match, that it is not from a newer Samba, and that none
of the other domain controllers in the archive answers. If one does, it stops:
an older state next to a running domain controller would break the replication
for good. A domain controller that was joined after the backup is not in the
archive; only you know of it.

### After a restore

- **Check it:** `docker compose exec samba-dc diagnose`. With lost domain
  controllers, it reports replication errors until they are removed.
- **Remove the lost domain controllers.** `init.sh` prints the command for
  each of them. The restored one takes over their roles; until then it may be
  unable to create accounts.

    ```sh
    docker compose exec samba-dc samba-tool domain demote --remove-other-dead-server=DC2
    ```

- **Then join them again**, one after the other, with `./init.sh join` on
  their hosts.
- **Changes since the backup are lost**, e.g. new accounts and passwords.
  Everybody has to log on again, as the Kerberos key of the domain is renewed.
  A computer that changed its password since then has to join the domain anew.
- New accounts continue with higher RIDs: up to ten pools (5000 numbers) are
  skipped, so that nobody gets the SID of an account that was lost.

`samba-tool domain backup restore`, Samba's own command, does not fit this
image: it creates a domain controller with a new name, while the image uses
the name of the host.

## Missing group policy folders

Samba does not replicate the sysvol. A group policy that exists in the
directory can therefore lack its folder below `sysvol/<realm>/Policies` on
a domain controller, e.g. after a join; `diagnose` reports it.

```sh
docker compose exec samba-dc restore-gpo-folders            # show what is missing
docker compose exec samba-dc restore-gpo-folders --apply    # create it
```

It creates `{GUID}/GPT.INI` with the version the directory names and empty
`MACHINE` and `USER` folders, then resets the ACLs of the sysvol. Folders that
exist are left alone. The folders it creates hold no policy settings: copy
the folder of a policy with settings from a domain controller that has it
instead.
