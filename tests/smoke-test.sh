#!/bin/bash
#
# Sets up a test domain with the image and checks that the domain controller
# works: DNS, Kerberos and LDAP. Then backs it up, deletes the volumes,
# restores the archive and checks it again. Runs in GitHub Actions before an image is
# tagged, and locally:
#
#   tests/smoke-test.sh <image>
#
# Uses a Docker network of its own and removes everything afterwards.

set -euo pipefail

IMAGE=${1:?usage: $0 <image>}
NAME=samba-ad-smoke-$$
SUBNET=172.31.254.0/24
ADDRESS=172.31.254.10
OTHER_ADDRESS=172.31.254.11
REALM=SMOKE.TEST
PASSWORD=Smoke-Test-1
ARCHIVES=$(mktemp -d)

step() {
  echo
  echo "==> $*"
}

failed() {
  echo "FAILED: $*" >&2
  exit 1
}

cleanup() {
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker volume rm "$NAME-etc" "$NAME-lib" >/dev/null 2>&1 || true
  docker network rm "$NAME" >/dev/null 2>&1 || true
  # The files belong to root
  docker run --rm -v "$ARCHIVES:/backup" --entrypoint find "$IMAGE" /backup -mindepth 1 -delete || true
  rmdir "$ARCHIVES" || true
}
trap cleanup EXIT
[ -z "${KEEP:-}" ] || trap - EXIT

docker network create --subnet "$SUBNET" "$NAME" >/dev/null
common=(--network "$NAME" --ip "$ADDRESS" --hostname dc1 --dns "$ADDRESS"
  --cap-add SYS_ADMIN -e SAMBA_HOST_ADDRESS="$ADDRESS" -e SAMBA_REALM="$REALM"
  -v "$NAME-etc:/etc/samba" -v "$NAME-lib:/var/lib/samba" -v "$ARCHIVES:/backup")

start_dc() {
  docker run -d --name "$NAME" "${common[@]}" "$IMAGE" >/dev/null
  local health=starting
  for _ in $(seq 60); do
    health=$(docker inspect -f '{{.State.Health.Status}}' "$NAME")
    [ "$health" != starting ] && break
    sleep 3
  done
  if [ "$health" != healthy ]; then
    docker logs "$NAME"
    failed "the container is $health"
  fi
}

check_dc() {
  docker exec "$NAME" diagnose
  docker exec "$NAME" bash -c "echo '$PASSWORD' | kinit administrator@$REALM >/dev/null && klist -s"
  docker exec "$NAME" samba-tool user list -H "ldap://dc1.smoke.test" --use-kerberos=required | grep -x Administrator
}

# refused <expected message> <option>... <command>: the image must refuse, on
# another address, as the domain controller holds its own
refused() {
  local expected=$1 output
  shift
  if output=$(docker run --rm "${common[@]}" --ip "$OTHER_ADDRESS" \
      -e SAMBA_HOST_ADDRESS="$OTHER_ADDRESS" "$@" 2>&1); then
    echo "$output"
    failed "it was not refused"
  fi
  grep -- "$expected" <<< "$output" || { echo "$output"; failed "it was refused for another reason"; }
}

user_sid() {
  docker exec "$NAME" samba-tool user show "$1" --attributes=objectSid | sed -n 's/^objectSid: //p'
}

step "Versions"
docker run --rm "$IMAGE" version

step "A container that is not set up refuses to start"
if output=$(docker run --rm "${common[@]}" "$IMAGE" 2>&1); then
  echo "$output"
  echo "FAILED: the container started without a domain" >&2
  exit 1
fi
grep "has not been set up yet" <<< "$output"

step "Provision $REALM"
docker run --rm "${common[@]}" -e ADMIN_PASSWORD="$PASSWORD" "$IMAGE" provision

step "Start the domain controller"
start_dc
docker logs "$NAME" 2>&1 | sed -n '/Starting the domain controller/,/Time zone/p'

step "Diagnose, Kerberos and LDAP"
check_dc

step "Backup"
docker exec "$NAME" samba-tool user add smoke-before "$PASSWORD"
before=$(user_sid smoke-before)
docker exec "$NAME" bash -c 'echo kept > /var/lib/samba/sysvol/smoke.test/scripts/smoke.bat
  echo "[global]" > /etc/samba/conf.d/smoke.conf
  touch /backup/volumes-old.tar.gz && chmod 644 /backup/volumes-old.tar.gz && chmod 755 /backup'
acl=$(docker exec "$NAME" samba-tool ntacl get /var/lib/samba/sysvol/smoke.test/scripts/smoke.bat --as-sddl)
docker exec "$NAME" backup
modes=$(docker exec "$NAME" bash -c 'stat -c "%a %n" /backup /backup/*')
echo "$modes"
if grep -vE '^(700 /backup|600 /backup/.*)$' <<< "$modes"; then
  failed "others than root can read the archives"
fi
archive=$(docker exec "$NAME" bash -c 'echo /backup/samba-backup-*.tar.bz2')
# Lost with the restore; its SID must not come back for another account
docker exec "$NAME" samba-tool user add smoke-after "$PASSWORD"
after=$(user_sid smoke-after)

step "A backup that fails leaves nothing behind"
docker exec "$NAME" bash -c 'mkdir /backup/INCOMPLETEsambabackupfileold && touch /backup/INCOMPLETEsambabackupfileold/x'
# No file larger than 200 KB stands in for a full disk
if output=$(docker exec "$NAME" bash -c 'trap "" XFSZ; ulimit -f 200; backup' 2>&1); then
  echo "$output"
  failed "the backup did not fail"
fi
grep "nothing was kept of it" <<< "$output" || { echo "$output"; failed "it failed for another reason"; }
if docker exec "$NAME" find /backup /var/lib/samba \( -name 'INCOMPLETE*' -o -name '*.bak-offline' \) | grep .; then
  failed "the backup left unfinished files"
fi
[ "$(docker exec "$NAME" bash -c 'ls /backup/samba-backup-* | wc -l')" -eq 1 ] || failed "an archive is missing, or one too many"

step "Archives that must not be restored are refused"
docker exec "$NAME" bash -c "head -c 200000 $archive > /backup/damaged.tar.bz2"
refused "cannot be read" "$IMAGE" check-restore /backup/damaged.tar.bz2
refused "is of the domain controller DC1" --hostname dc9 "$IMAGE" check-restore "$archive"
refused "is of the domain SMOKE.TEST" -e SAMBA_REALM=OTHER.TEST "$IMAGE" check-restore "$archive"
refused "DC1 ($ADDRESS) is running" "$IMAGE" check-restore "$archive"
refused "set up already" "$IMAGE" restore "$archive"

step "A wrong name of the domain is refused with the right one"
docker rm -f "$NAME" >/dev/null
refused "Set SAMBA_WORKGROUP=SMOKE in .env" -e SAMBA_WORKGROUP=OTHER "$IMAGE"
# An image that kept no smb.conf of the setup leaves the last one
docker run --rm "${common[@]}" "$IMAGE" mv /etc/samba/smb.conf.provisioned /etc/samba/moved
refused "Set SAMBA_WORKGROUP=SMOKE in .env" -e SAMBA_WORKGROUP=OTHER "$IMAGE"

step "Restore into empty volumes"
docker volume rm "$NAME-etc" "$NAME-lib" >/dev/null
others=$(docker run --rm "${common[@]}" "$IMAGE" check-restore "$archive")
[ -z "$others" ] || failed "it reports other domain controllers: $others"
docker run --rm "${common[@]}" "$IMAGE" restore "$archive"
start_dc

step "Diagnose, Kerberos and LDAP after the restore"
check_dc
docker exec "$NAME" samba-tool dbcheck --cross-ncs
docker exec "$NAME" samba-tool ntacl sysvolcheck
docker exec "$NAME" grep -x kept /var/lib/samba/sysvol/smoke.test/scripts/smoke.bat
docker exec "$NAME" test -f /etc/samba/conf.d/smoke.conf
[ "$acl" == "$(docker exec "$NAME" samba-tool ntacl get /var/lib/samba/sysvol/smoke.test/scripts/smoke.bat --as-sddl)" ] ||
  failed "the ACL of a file in the sysvol changed"
[ "$before" == "$(user_sid smoke-before)" ] || failed "the SID of an account changed"
docker exec "$NAME" bash -c "echo '$PASSWORD' | KRB5CCNAME=/tmp/smoke kinit smoke-before@$REALM >/dev/null"
docker exec "$NAME" samba-tool user add smoke-new "$PASSWORD"
new=$(user_sid smoke-new)
[ "${new##*-}" -gt "${after##*-}" ] || failed "a new account got the SID $new, which may have been used before"
# BIND writes to the restored directory
docker exec "$NAME" samba-tool dns add dc1.smoke.test smoke.test smoke A 172.31.254.99 --use-kerberos=required
docker exec "$NAME" host smoke.smoke.test "$ADDRESS" | grep 172.31.254.99
# As the domain controller itself, signed with Kerberos
docker exec "$NAME" samba_dnsupdate --all-names

echo
echo "Smoke test passed."
