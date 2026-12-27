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

### Upgrading

Update the repository as well, `init.sh` is not part of the image. A job that copies the
archives to another machine has to run as root now. Copies made earlier keep their
permissions; check them.
