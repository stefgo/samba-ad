<!--
The hand-written part of the next release: what is new, why it matters, and
what an upgrade needs. It is placed above the list of commits in the GitHub
release and in CHANGELOG.md.

Write below this comment. Use "###" for headings -- "##" is the level of the
version itself. A release with nothing written here is refused. A beta from
dev keeps the text; the stable release from main empties this file again.

Nothing inside an HTML comment is published.
-->

### Backups can be restored, and only root can read them

- **`./init.sh restore backup/samba-backup-<date>.tar.bz2`** brings the domain back when no
  domain controller is left. It checks the archive before it deletes anything and refuses
  while another domain controller of the domain is running.
  [Step by step](https://stefgo.github.io/samba-ad/operation/#restore-a-backup-archive)
- **The archives were readable for every user of the host**, although they contain the
  password hashes of all accounts. `backup/` is `0700` now and the archives are `0600`,
  existing ones included after the next `backup`.
- Every image restores a backup of its test domain before it is published.

### A way back from a bad update

- **Every build of a release keeps a tag of its own**, e.g. `1.1.0-20270104-0949`. `1.1.0`,
  `1.1` and `latest` move with every package update; until now, the image before it was
  deleted. [Roll back](https://stefgo.github.io/samba-ad/operation/#roll-back)

### Fixes

- A backup that fails, e.g. on a full disk, no longer leaves an unfinished archive behind
  that keeps the disk full, nor copies of Samba's databases. The next backup removes those
  of earlier versions.
- `init.sh` also deletes volumes that Docker Compose did not create, e.g. after a volume
  archive was restored. It stopped halfway before and claimed that the volumes were empty.
- If `SAMBA_WORKGROUP` does not match the domain, the container names the right value
  instead of restarting forever, e.g. after a join without it.

### Upgrading

Update the repository as well, `init.sh` is not part of the image. A job that copies the
archives to another machine has to run as root now. Copies made earlier keep their
permissions; check them.
