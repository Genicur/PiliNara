#!/usr/bin/env bash
# windows-2025 runner 镜像移除了 unzip，而 subosito/flutter-action 的 setup.sh
# 依赖它解压 Flutter SDK（日志表现："unzip: command not found" + exit 127）。
# 这里提供一个转交 7-Zip / Expand-Archive 的兼容垫片，否则构建会在
# Setup flutter 阶段就中断。
set -euo pipefail

target_dir="${1:-$RUNNER_TEMP/unzip-shim}"
mkdir -p "$target_dir"

cat > "$target_dir/unzip" <<'SHIM'
#!/usr/bin/env bash
set -uo pipefail

if [ $# -lt 1 ]; then
  echo "unzip: missing archive" >&2
  exit 1
fi

dest="."
archive=""
while [ $# -gt 0 ]; do
  case "$1" in
    -d)
      [ $# -ge 2 ] || { echo "unzip: -d needs an argument" >&2; exit 1; }
      dest="$2"; shift 2 ;;
    -*) shift ;;
    *) archive="$1"; shift ;;
  esac
done

[ -n "$archive" ] || { echo "unzip: missing archive" >&2; exit 1; }
[ -f "$archive" ] || { echo "unzip: cannot open $archive" >&2; exit 1; }
mkdir -p "$dest"

extracted() { [ -n "$(ls -A "$dest" 2>/dev/null)" ]; }

# 优先使用自带 7-Zip；WindowsApps 里的 7z 可能只是个空壳别名，
# 因此解压后必须确认目标目录真的被填充，否则回退到 Expand-Archive。
for cand in "/c/Program Files/7-Zip/7z.exe" "/c/Program Files (x86)/7-Zip/7z.exe" 7z 7za; do
  if command -v "$cand" >/dev/null 2>&1 || [ -x "$cand" ]; then
    "$cand" x -y "-o$dest" "$archive" >/dev/null 2>&1 || true
    if extracted; then exit 0; fi
  fi
done

if command -v powershell.exe >/dev/null 2>&1 && command -v cygpath >/dev/null 2>&1; then
  powershell.exe -NoProfile -NonInteractive -Command \
    "Expand-Archive -LiteralPath '$(cygpath -w "$archive")' -DestinationPath '$(cygpath -w "$dest")' -Force" >/dev/null 2>&1 || true
  if extracted; then exit 0; fi
fi

echo "unzip: no working extractor for $archive" >&2
exit 1
SHIM

chmod +x "$target_dir/unzip"
echo "unzip shim installed at $target_dir/unzip"
