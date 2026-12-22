#!/usr/bin/env bash
set -euo pipefail

# Build a slim goose CLI binary containing only the selected DB drivers.
# Uses Go module cache (go mod download) — no git clone required.

VERSION="v3.30.2"
DRIVERS="postgres"
TARGET_OS="windows"
TARGET_ARCH="amd64"
OUT=""
USE_UPX=0

ALL_DRIVERS=(azuresql clickhouse libsql mssql mysql postgres sqlite3 vertica ydb)

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --version <tag>       goose version tag (default: ${VERSION})
  --drivers <list>      comma-separated drivers to INCLUDE (default: ${DRIVERS})
                        available: ${ALL_DRIVERS[*]}
                        note: azuresql also includes mssql (build-tag dependency)
  --os <GOOS>           target OS (default: ${TARGET_OS})
  --arch <GOARCH>       target arch (default: ${TARGET_ARCH})
  --out <path>          output binary path (default: ./goose-<drivers>-<os>-<arch>[.exe])
  --upx                 compress the built binary with upx --best (requires upx in PATH; off by default)
  -h, --help            show this help

Example:
  $(basename "$0") --version v3.30.2 --drivers postgres --os windows --arch amd64 --out ./goose.exe
  $(basename "$0") --drivers postgres --os linux --arch amd64 --upx
EOF
}

need_arg() {
  local opt="$1"
  if [[ $# -lt 2 || -z "${2}" ]]; then
    echo "Error: ${opt} requires a value" >&2
    usage >&2
    exit 2
  fi
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

has_driver() {
  local needle="$1"
  shift
  local item
  for item in "$@"; do
    [[ "$item" == "$needle" ]] && return 0
  done
  return 1
}

# Decode go mod download -json and print Dir. Uses Go so JSON escapes
# (including Windows backslashes) are handled without extra tools.
decode_mod_dir() {
  local json="$1"
  local work dir
  work="$(mktemp -d "${TMPDIR:-/tmp}/goose-lite-build.XXXXXX")"
  cat > "$work/decode_mod_dir.go" <<'EOF'
package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
)

func main() {
	raw, err := io.ReadAll(os.Stdin)
	if err != nil {
		fmt.Fprintf(os.Stderr, "read module JSON: %v\n", err)
		os.Exit(1)
	}
	var info struct {
		Dir   string `json:"Dir"`
		Error string `json:"Error"`
	}
	if err := json.Unmarshal(raw, &info); err != nil {
		fmt.Fprintf(os.Stderr, "decode module JSON: %v\n", err)
		os.Exit(1)
	}
	if info.Error != "" {
		fmt.Fprintln(os.Stderr, info.Error)
		os.Exit(1)
	}
	if info.Dir == "" {
		fmt.Fprintln(os.Stderr, "module JSON is missing Dir")
		os.Exit(1)
	}
	fmt.Print(info.Dir)
}
EOF
  # Force host GOOS/GOARCH so a caller-set cross-compile environment cannot
  # make `go run` emit a target binary (exec format error on the host).
  if ! dir="$(printf '%s' "$json" | (cd "$work" && GOOS="$(go env GOHOSTOS)" GOARCH="$(go env GOHOSTARCH)" CGO_ENABLED=0 go run decode_mod_dir.go))"; then
    rm -rf "$work"
    return 1
  fi
  rm -rf "$work"
  printf '%s' "$dir"
}

# Convert a Windows path to a Bash/MSYS path when cygpath is available.
to_bash_path() {
  local path="$1"
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$path"
  else
    printf '%s' "$path"
  fi
}

# Convert a Bash path to a form Windows Go accepts. No-op elsewhere.
to_go_path() {
  local path="$1"
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -m "$path"
  else
    printf '%s' "$path"
  fi
}

is_windows_upx() {
  local upx_bin="$1"
  case "$upx_bin" in
    *.exe|*.EXE) return 0 ;;
  esac
  if command -v file >/dev/null 2>&1; then
    case "$(file -b "$upx_bin" 2>/dev/null || true)" in
      *PE32*|*MS\ Windows*|*Windows*) return 0 ;;
    esac
  fi
  return 1
}

# Convert the output path for upx on Git Bash / MSYS2 / Cygwin, or when upx is a
# Windows binary. Linux/macOS keep the POSIX path.
to_upx_path() {
  local path="$1"
  local uname_s upx_bin
  uname_s="$(uname -s 2>/dev/null || true)"
  case "$uname_s" in
    MINGW*|MSYS*|CYGWIN*)
      if command -v cygpath >/dev/null 2>&1; then
        cygpath -w "$path"
        return
      fi
      ;;
  esac
  if command -v cygpath >/dev/null 2>&1 && command -v upx >/dev/null 2>&1; then
    upx_bin="$(command -v upx)"
    if is_windows_upx "$upx_bin"; then
      cygpath -w "$path"
      return
    fi
  fi
  printf '%s' "$path"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) need_arg "$@"; VERSION="$2"; shift 2 ;;
    --drivers) need_arg "$@"; DRIVERS="$2"; shift 2 ;;
    --os)      need_arg "$@"; TARGET_OS="$2"; shift 2 ;;
    --arch)    need_arg "$@"; TARGET_ARCH="$2"; shift 2 ;;
    --out)     need_arg "$@"; OUT="$2"; shift 2 ;;
    --upx)     USE_UPX=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

command -v go >/dev/null 2>&1 || { echo "Error: 'go' is not in PATH" >&2; exit 1; }
if [[ "$USE_UPX" -eq 1 ]]; then
  command -v upx >/dev/null 2>&1 || { echo "Error: 'upx' is not in PATH. Install UPX or omit --upx." >&2; exit 1; }
fi

KEEP_DRIVERS=()
IFS=',' read -r -a RAW_DRIVERS <<< "$DRIVERS"
for raw in "${RAW_DRIVERS[@]}"; do
  d="$(trim "$raw")"
  d="$(printf '%s' "$d" | tr '[:upper:]' '[:lower:]')"
  [[ -z "$d" ]] && continue
  valid=0
  for known in "${ALL_DRIVERS[@]}"; do
    [[ "$d" == "$known" ]] && valid=1 && break
  done
  if [[ $valid -eq 0 ]]; then
    echo "Error: unknown driver '$d'. Valid: ${ALL_DRIVERS[*]}" >&2
    exit 2
  fi
  if ! has_driver "$d" "${KEEP_DRIVERS[@]+"${KEEP_DRIVERS[@]}"}"; then
    KEEP_DRIVERS+=("$d")
  fi
done

if [[ ${#KEEP_DRIVERS[@]} -eq 0 ]]; then
  echo "Error: --drivers must list at least one driver. Valid: ${ALL_DRIVERS[*]}" >&2
  exit 2
fi

# azuresql is compiled only when both !no_mssql and !no_azuresql are set.
if has_driver "azuresql" "${KEEP_DRIVERS[@]}" && ! has_driver "mssql" "${KEEP_DRIVERS[@]}"; then
  KEEP_DRIVERS+=("mssql")
fi

# Keep a stable ALL_DRIVERS order for tags, display, and the default filename.
ORDERED_DRIVERS=()
for known in "${ALL_DRIVERS[@]}"; do
  if has_driver "$known" "${KEEP_DRIVERS[@]}"; then
    ORDERED_DRIVERS+=("$known")
  fi
done
KEEP_DRIVERS=("${ORDERED_DRIVERS[@]}")

EXCLUDE_TAGS=()
for known in "${ALL_DRIVERS[@]}"; do
  if ! has_driver "$known" "${KEEP_DRIVERS[@]}"; then
    EXCLUDE_TAGS+=("no_${known}")
  fi
done
TAGS="${EXCLUDE_TAGS[*]-}"

INCLUDED_DRIVERS="$(IFS=','; printf '%s' "${KEEP_DRIVERS[*]}")"
INCLUDED_DISPLAY=""
for d in "${KEEP_DRIVERS[@]}"; do
  if [[ -n "$INCLUDED_DISPLAY" ]]; then
    INCLUDED_DISPLAY+=", "
  fi
  INCLUDED_DISPLAY+="$d"
done

if [[ -z "$OUT" ]]; then
  ext=""
  [[ "$TARGET_OS" == "windows" ]] && ext=".exe"
  slug="${INCLUDED_DRIVERS//,/-}"
  OUT="$(pwd)/goose-${slug}-${TARGET_OS}-${TARGET_ARCH}${ext}"
else
  OUT="$(to_bash_path "$OUT")"
  case "$OUT" in
    /*) ;;
    [A-Za-z]:[\\/]*) ;;
    *) OUT="$(pwd)/$OUT" ;;
  esac
fi

mkdir -p "$(dirname "$OUT")"

echo "Downloading github.com/pressly/goose/v3@${VERSION}..."
if ! MOD_JSON="$(go mod download -json "github.com/pressly/goose/v3@${VERSION}")"; then
  echo "Error: go mod download failed" >&2
  exit 1
fi
if ! MOD_DIR="$(decode_mod_dir "$MOD_JSON")"; then
  echo "Error: failed to decode downloaded module directory" >&2
  exit 1
fi
MOD_DIR="$(to_bash_path "$MOD_DIR")"
if [[ -z "$MOD_DIR" || ! -d "$MOD_DIR" ]]; then
  echo "Error: failed to resolve downloaded module directory" >&2
  exit 1
fi

GO_OUT="$(to_go_path "$OUT")"

echo "Building goose ${VERSION} for ${TARGET_OS}/${TARGET_ARCH}"
echo "  included drivers : ${INCLUDED_DISPLAY}"
echo "  build tags       : ${TAGS:-<none>}"
echo "  output           : ${OUT}"

(
  cd "$MOD_DIR"
  GO_BUILD_ARGS=(build -trimpath)
  if [[ -n "$TAGS" ]]; then
    GO_BUILD_ARGS+=(-tags "$TAGS")
  fi
  GO_BUILD_ARGS+=(
    -ldflags "-s -w -X main.version=${VERSION}"
    -o "$GO_OUT"
    ./cmd/goose
  )
  CGO_ENABLED=0 GOOS="$TARGET_OS" GOARCH="$TARGET_ARCH" go "${GO_BUILD_ARGS[@]}"
)

if [[ "$USE_UPX" -eq 1 ]]; then
  BEFORE_BYTES=$(wc -c < "$OUT" | tr -d ' ')
  BEFORE_MIB=$(awk -v b="$BEFORE_BYTES" 'BEGIN { printf "%.2f", b / 1048576 }')
  echo "Uncompressed: ${OUT} (${BEFORE_MIB} MiB / ${BEFORE_BYTES} bytes)"
  echo "Compressing with upx --best..."
  UPX_OUT="$(to_upx_path "$OUT")"
  if ! upx --best "$UPX_OUT"; then
    echo "Error: upx --best failed" >&2
    exit 1
  fi
fi

BYTES=$(wc -c < "$OUT" | tr -d ' ')
MIB=$(awk -v b="$BYTES" 'BEGIN { printf "%.2f", b / 1048576 }')
echo "Done: ${OUT} (${MIB} MiB / ${BYTES} bytes)"
