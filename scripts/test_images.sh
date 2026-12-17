#!/usr/bin/env bash

set -euo pipefail

cd "$(dirname "$0")"
source "./lib.sh"

check_dependencies \
  docker

source "./images.sh"

PROJECT_ROOT="$(git rev-parse --show-toplevel)"
TAG="ubuntu"
IMAGE=""
DRY_RUN=false

function usage() {
  echo "Usage: $(basename "$0") [options]"
  echo
  echo "This script smoke-tests locally built Coder container images."
  echo
  echo "Options:"
  echo " -h, --help                   Show this help text and exit"
  echo " --dry-run                    Show commands that would run, but"
  echo "                              do not run them"
  echo " --tag=<tag>                  Select an image tag group to test,"
  echo "                              e.g. ubuntu"
  echo " --image=<name>               Only test the named image"
  exit 1
}

# Allow a failing exit status, as user input can cause this
set +o errexit
options=$(getopt \
            --name="$(basename "$0")" \
            --longoptions=" \
                help, \
                dry-run, \
                tag:, \
                image:" \
            --options="h" \
            -- "$@")
# allow checking the exit code separately here, because we need both
# the response data and the exit code
# shellcheck disable=SC2181
if [ $? -ne 0 ]; then
  usage
fi
set -o errexit

eval set -- "$options"
while true; do
  case "${1:-}" in
  --dry-run)
    DRY_RUN=true
    ;;
  --tag)
    shift
    TAG="$1"
    ;;
  --image)
    shift
    IMAGE="$1"
    ;;
  -h|--help)
    usage
    ;;
  --)
    shift
    break
    ;;
  *)
    # Default case, print an error and quit. This code shouldn't be
    # reachable, because getopt should return an error exit code.
    echo "Unknown option: $1"
    usage
    ;;
  esac
  shift
done

# common_checks are assertions shared by every image: the unprivileged
# coder user exists with the expected UID, passwordless sudo works, and
# the baseline utilities are on PATH.
function common_checks() {
  cat <<'EOF'
set -euo pipefail
test "$(id -un)" = "coder"
test "$(id -u)" = "1000"
test "$(id -g)" = "1000"
test "$HOME" = "/home/coder"
test -w "$HOME"
sudo -n true
for command in bash curl git jq sudo; do
  command -v "$command" >/dev/null
done
git --version >/dev/null
curl --version >/dev/null
jq --version >/dev/null
EOF
}

function image_checks() {
  local image="$1"
  case "$image" in
  base)
    cat <<'EOF'
for command in docker python3 gcc make vim rsync htop; do
  command -v "$command" >/dev/null
done
docker --version
docker compose version
docker-compose --version
python3 --version
gcc --version >/dev/null
make --version >/dev/null
vim --version >/dev/null
rsync --version >/dev/null
locale -a | grep -qi '^en_US\.utf8$'
EOF
    ;;
  minimal)
    cat <<'EOF'
locale -a | grep -qi '^en_US\.utf8$'
EOF
    ;;
  golang)
    cat <<'EOF'
go version
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
go mod init example.com/smoke >/dev/null
cat >main.go <<'GO'
package main

import "fmt"

func main() {
	fmt.Println("ok")
}
GO
test "$(go run .)" = "ok"
EOF
    ;;
  java)
    cat <<'EOF'
java -version
javac -version
mvn -version
gradle --version
EOF
    ;;
  node)
    cat <<'EOF'
node --version
npm --version
yarn --version
test "$(node -e 'console.log("ok")')" = "ok"
EOF
    ;;
  desktop)
    cat <<'EOF'
for command in xfce4-session xfwm4 startxfce4; do
  command -v "$command" >/dev/null
done
test -f /home/coder/.xsessionrc
grep -q 'XDG_CURRENT_DESKTOP=xfce' /home/coder/.xsessionrc
EOF
    ;;
  podman)
    cat <<'EOF'
podman --version
for command in crun fuse-overlayfs slirp4netns; do
  command -v "$command" >/dev/null
done
grep -q '^coder:100000:65536$' /etc/subuid
grep -q '^coder:100000:65536$' /etc/subgid
test -f /etc/containers/containers.conf
test -f /etc/containers/storage.conf
EOF
    ;;
  universal)
    cat <<'EOF'
for command in node npm npx python3 go java ruby dotnet; do
  command -v "$command" >/dev/null
done
node --version
npm --version
python3 --version
go version
java -version
ruby --version
dotnet --version
test ! -d /opt/conda
EOF
    ;;
  kitchensink)
    cat <<'EOF'
brew --version
go version
node --version
npm --version
yarn --version
pnpm --version
uv --version
python3 --version
cargo -V
ruby --version
java -version
gradle --version
mvn --version
just --version
tofu version
EOF
    ;;
  esac
}

tested=0
for image in "${IMAGES[@]}"; do
  if [ -n "$IMAGE" ] && [ "$IMAGE" != "$image" ]; then
    continue
  fi

  image_dir="$PROJECT_ROOT/images/$image"
  image_file="${TAG}.Dockerfile"
  image_ref="codercom/example-${image}:${TAG}"
  image_path="$image_dir/$image_file"

  if [ ! -f "$image_path" ]; then
    echo "Path '$image_path' does not exist; skipping" >&2
    continue
  fi

  if ! docker image inspect "$image_ref" >/dev/null 2>&1; then
    echo "Image '$image_ref' does not exist locally; skipping" >&2
    continue
  fi

  script="$(common_checks)
$(image_checks "$image")"

  if [ "$DRY_RUN" = true ]; then
    echo "+ docker run --rm --entrypoint /bin/bash '$image_ref' -c <smoke tests>" >&2
    tested=$((tested + 1))
    continue
  fi

  log "Testing $image_ref"
  if ! docker run --rm --entrypoint /bin/bash "$image_ref" -c "$script"; then
    error "Image '$image_ref' failed smoke tests"
  fi
  tested=$((tested + 1))
done

if [ "$tested" -eq 0 ]; then
  error "No images were tested"
fi

log "All $tested image(s) passed smoke tests"
