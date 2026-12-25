#!/bin/bash
#
# Lists what a rebuild of an image would update: the Debian packages, the
# Debian base image and the SADM agent. Runs in rebuild.yml every day, and
# locally:
#
#   .github/scripts/check-updates.sh <image> [Dockerfile]
#
# One line per update on stdout, nothing if the image is current. Every error
# ends with a status other than 0, so that a failed check never passes for a
# current image. An image that exists locally is checked as it is, not pulled.
#
# The Dockerfile has to be the one the image is rebuilt from. With a newer one
# a changed base image would be reported again after every rebuild.

set -euo pipefail

IMAGE=${1:?usage: $0 <image> [Dockerfile]}
DOCKERFILE=${2:-$(dirname "$0")/../../docker/Dockerfile}
AGENT_DIR=/opt/sadm-client

work=$(mktemp -d)
containers=()
cleanup() {
  [ ${#containers[@]} -eq 0 ] || docker rm -f "${containers[@]}" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

# Default value of a build argument in the Dockerfile
build_arg() {
  local value
  value=$(sed -n "s/^ARG $1=//p" "$DOCKERFILE" | head -n 1)
  if [ -z "$value" ]; then
    echo "ERROR: $DOCKERFILE sets no default for $1" >&2
    return 1
  fi
  echo "$value"
}

layers() {
  docker image inspect -f '{{range .RootFS.Layers}}{{println .}}{{end}}' "$1" | sed '/^$/d'
}

# Copies the agent out of an image; the image of sadm-client has no shell
copy_agent() {
  local id
  id=$(docker create "$1" none)
  containers+=("$id")
  docker cp -q "$id:$AGENT_DIR" "$2"
}

release=$(build_arg DEBIAN_RELEASE)
agent_tag=$(build_arg SADM_CLIENT_TAG)
base=debian:$release
agent=ghcr.io/stefgo/sadm-client:$agent_tag

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker pull -q "$IMAGE" >&2
docker pull -q "$base" >&2
docker pull -q "$agent" >&2

# The packages, with the package sources of the image itself. Without
# Error-Mode=any apt-get update reports success for an unreachable server.
docker run --rm --entrypoint bash "$IMAGE" -c '
  set -e
  apt-get update -qq -o APT::Update::Error-Mode=any >&2
  LC_ALL=C apt-get -s dist-upgrade' > "$work/apt"
# Inst haproxy [3.0.11-1+deb13u5] (3.0.11-1+deb13u6 Debian-Security:... [arm64])
awk '$1 == "Inst" {
  old = "(new)"; i = 3
  if ($3 ~ /^\[/) { old = $3; gsub(/[][]/, "", old); i = 4 }
  new = $i; sub(/^\(/, "", new)
  print $2, old, "->", new
}' "$work/apt"

# The layers of the base image are the lowest ones of the image
layers "$base" > "$work/base"
layers "$IMAGE" > "$work/image"
if ! head -n "$(wc -l < "$work/base")" "$work/image" | cmp -s - "$work/base"; then
  echo "$base: new base image"
fi

copy_agent "$IMAGE" "$work/agent-old"
copy_agent "$agent" "$work/agent-new"
rc=0
diff -rq --no-dereference "$work/agent-old" "$work/agent-new" > "$work/diff" || rc=$?
case $rc in
  0) ;;
  1)
    revision=$(docker image inspect \
      -f '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$agent")
    echo "sadm-client:$agent_tag -> ${revision:0:7}"
    ;;
  *)
    echo "ERROR: the SADM agents could not be compared" >&2
    exit 1
    ;;
esac
