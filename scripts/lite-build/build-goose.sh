#!/usr/bin/env bash
set -euo pipefail

# Build a slim goose CLI binary containing only the selected DB drivers.
# Uses Go module cache (go mod download) — no git clone required.

VERSION="v3.30.2"
DRIVERS="postgres"
TARGET_OS="windows"
TARGET_ARCH="amd64"
OUT=""

ALL_DRIVERS=(azuresql clickhouse libsql mssql mysql postgres sqlite3 vertica ydb)

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --version <tag>       goose version tag (default: ${VERSION})
  --drivers <list>      comma-separated drivers to INCLUDE (default: ${DRIVERS})
                        available: ${ALL_DRIVERS[*]}
  --os <GOOS>           target OS (default: ${TARGET_OS})
  --arch <GOARCH>       target arch (default: ${TARGET_ARCH})
  --out <path>          output binary path (default: ./goose-<drivers>-<os>-<arch>[.exe])
  -h, --help            show this help

Example:
  $(basename "$0") --version v3.30.2 --drivers postgres --os windows --arch amd64 --out ./goose.exe
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="$2"; shift 2 ;;
    --drivers) DRIVERS="$2"; shift 2 ;;
    --os)      TARGET_OS="$2"; shift 2 ;;
    --arch)    TARGET_ARCH="$2"; shift 2 ;;
    --out)     OUT="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v go >/dev/null 2>&1 || { echo "Error: 'go' is not in PATH" >&2; exit 1; }

IFS=',' read -r -a KEEP_DRIVERS <<< "$DRIVERS"
for d in "${KEEP_DRIVERS[@]}"; do
  valid=0
  for known in "${ALL_DRIVERS[@]}"; do
    [[ "$d" == "$known" ]] && valid=1 && break
  done
  if [[ $valid -eq 0 ]]; then
    echo "Error: unknown driver '$d'. Valid: ${ALL_DRIVERS[*]}" >&2
    exit 2
  fi
done

EXCLUDE_TAGS=()
for known in "${ALL_DRIVERS[@]}"; do
  keep=0
  for d in "${KEEP_DRIVERS[@]}"; do
    [[ "$known" == "$d" ]] && keep=1 && break
  done
  if [[ $keep -eq 0 ]]; then
    EXCLUDE_TAGS+=("no_${known}")
  fi
done
TAGS="${EXCLUDE_TAGS[*]}"

if [[ -z "$OUT" ]]; then
  ext=""
  [[ "$TARGET_OS" == "windows" ]] && ext=".exe"
  slug="${DRIVERS//,/-}"
  OUT="$(pwd)/goose-${slug}-${TARGET_OS}-${TARGET_ARCH}${ext}"
else
  case "$OUT" in
    /*) ;;
    *) OUT="$(pwd)/$OUT" ;;
  esac
fi

mkdir -p "$(dirname "$OUT")"

echo "Downloading github.com/pressly/goose/v3@${VERSION}..."
MOD_DIR=$(go mod download -json "github.com/pressly/goose/v3@${VERSION}" | awk -F'"' '/"Dir":/ {print $4; exit}')
if [[ -z "$MOD_DIR" || ! -d "$MOD_DIR" ]]; then
  echo "Error: failed to resolve downloaded module directory" >&2
  exit 1
fi

echo "Building goose ${VERSION} for ${TARGET_OS}/${TARGET_ARCH}"
echo "  included drivers : ${DRIVERS}"
echo "  build tags       : ${TAGS:-<none>}"
echo "  output           : ${OUT}"

(
  cd "$MOD_DIR"
  CGO_ENABLED=0 GOOS="$TARGET_OS" GOARCH="$TARGET_ARCH" go build \
    -trimpath \
    -tags "$TAGS" \
    -ldflags "-s -w -X main.version=${VERSION}" \
    -o "$OUT" \
    ./cmd/goose
)

BYTES=$(wc -c < "$OUT" | tr -d ' ')
MIB=$(awk -v b="$BYTES" 'BEGIN { printf "%.2f", b / 1048576 }')
echo "Done: ${OUT} (${MIB} MiB / ${BYTES} bytes)"
