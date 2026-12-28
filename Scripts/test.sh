#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# 仅安装命令行工具时，SwiftPM 未自动把随附的 Testing.framework 加入搜索路径。
dev="$(xcode-select -p)/Library/Developer"
args=()
if [[ -d "$dev/Frameworks/Testing.framework" ]]; then
    args=(-Xswiftc "-F$dev/Frameworks" -Xlinker -rpath -Xlinker "$dev/Frameworks"
          -Xlinker -rpath -Xlinker "$dev/usr/lib")
fi
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
swift test ${args[@]+"${args[@]}"} "$@" 2>&1 | tee "$log"

# swift test 在没有发现任何用例时也可能成功，显式检查 Swift Testing 汇总。
case "${1:-}" in list|--list-tests|--help|-h|--version) exit 0 ;; esac
if ! grep -Eq 'Test run with [1-9][0-9]* tests? .*passed' "$log"; then
    echo "没有找到实际通过的 Swift Testing 用例，请检查工具链或筛选条件。" >&2
    exit 1
fi
