#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cd -P .
if [[ -L Scripts || -L Scripts/build-inputs.sh ]]; then echo "构建脚本不能是符号链接" >&2; exit 1; fi
source Scripts/build-inputs.sh

plist_version="$(plutil -extract CFBundleShortVersionString raw Assets/Info.plist)"
raw_version="${1:-${VERSION:-$plist_version}}"
version="${raw_version#v}"
if [[ -z "$version" || "$version" != "$plist_version" ]]; then
    echo "版本号不匹配：参数为 '$version'，Assets/Info.plist 为 '$plist_version'" >&2
    exit 2
fi

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" != *[![:space:]]* ]]; then
    echo "SIGN_IDENTITY 不能仅含空白字符，使用 - 可进行 ad-hoc 签名" >&2
    exit 2
fi

OUT_DIR="${OUT_DIR:-$PWD/dist/release}"
check_build_inputs
mkdir -p "$OUT_DIR"

stage="$(mktemp -d "${TMPDIR:-/tmp}/hovernib-release.XXXXXX")"
cleanup() { rm -rf "$stage"; }
trap cleanup EXIT

swift Scripts/GenerateBrand.swift
xmllint --nonet --noout Assets/Brand/{HoverNib-Logo,HoverNib-MenuBar}.svg
iconutil -c iconset Assets/Brand/AppIcon.icns -o "$stage/Check.iconset"
for points in 16 32 128 256 512; do
    for suffix in "" "@2x"; do
        [[ -s "$stage/Check.iconset/icon_${points}x${points}${suffix}.png" ]] || {
            echo "图标缺少 ${points} pt ${suffix} 资源" >&2
            exit 1
        }
    done
done

# 分别构建 arm64 与 x86_64 后用 lipo 合并，兼容独立 Command Line Tools 与 Xcode 环境。
swift build -c release --arch arm64 --scratch-path "$stage/build-arm64"
bin_arm64="$(swift build -c release --arch arm64 --scratch-path "$stage/build-arm64" --show-bin-path)/HoverNib"
[[ -x "$bin_arm64" ]] || { echo "未找到 arm64 二进制产物：$bin_arm64" >&2; exit 1; }

swift build -c release --arch x86_64 --scratch-path "$stage/build-x86_64"
bin_x86_64="$(swift build -c release --arch x86_64 --scratch-path "$stage/build-x86_64" --show-bin-path)/HoverNib"
[[ -x "$bin_x86_64" ]] || { echo "未找到 x86_64 二进制产物：$bin_x86_64" >&2; exit 1; }

strip -x "$bin_arm64"
strip -x "$bin_x86_64"

app="$stage/HoverNib.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
lipo -create "$bin_arm64" "$bin_x86_64" -output "$app/Contents/MacOS/HoverNib"
chmod 755 "$app/Contents/MacOS/HoverNib"

archs="$(lipo -archs "$app/Contents/MacOS/HoverNib")"
for arch in arm64 x86_64; do
    if [[ " $archs " != *" $arch "* ]]; then
        echo "产物缺少必需架构 ${arch}（实际：${archs}）" >&2
        exit 1
    fi
done

cp Assets/Info.plist "$app/Contents/"
cp Assets/Brand/{AppIcon.icns,About.png,About@2x.png} "$app/Contents/Resources/"

plist="$app/Contents/Info.plist"
plutil -lint "$plist"
[[ "$(plutil -extract CFBundleExecutable raw "$plist")" == HoverNib ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == app.hovernib.HoverNib ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
[[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == 14.0 ]]
[[ "$(plutil -extract LSUIElement raw "$plist")" == true ]]
[[ -s "$app/Contents/Resources/$(plutil -extract CFBundleIconFile raw "$plist")" ]]

sign_args=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != - ]]; then
    sign_args+=(--options runtime --timestamp)
fi
codesign "${sign_args[@]}" "$app"
codesign --verify --strict --deep --verbose=2 "$app"

base_name="HoverNib-${version}-macos-universal"
zip_path="$OUT_DIR/${base_name}.zip"
dmg_path="$OUT_DIR/${base_name}.dmg"
sums_path="$OUT_DIR/SHA256SUMS.txt"

rm -f "$zip_path" "$dmg_path" "$sums_path"

# 使用 ditto 打包 zip，完整保留 macOS 代码签名与扩展属性。
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip_path"

# 验证 zip 解压后签名与架构保持完整。
verify_zip_dir="$stage/verify-zip"
mkdir -p "$verify_zip_dir"
ditto -x -k "$zip_path" "$verify_zip_dir"
codesign --verify --strict --deep "$verify_zip_dir/HoverNib.app"
zip_archs="$(lipo -archs "$verify_zip_dir/HoverNib.app/Contents/MacOS/HoverNib")"
[[ "$zip_archs" == "$archs" ]] || { echo "zip 解压后架构异常：$zip_archs" >&2; exit 1; }

# 组装带 /Applications 快捷方式的只读压缩 DMG。
dmg_root="$stage/dmg-root"
mkdir -p "$dmg_root"
ditto "$app" "$dmg_root/HoverNib.app"
ln -s /Applications "$dmg_root/Applications"
hdiutil create \
    -volname "HoverNib ${version}" \
    -srcfolder "$dmg_root" \
    -ov \
    -format UDZO \
    "$dmg_path" >/dev/null
hdiutil verify "$dmg_path" >/dev/null

(
    cd "$OUT_DIR"
    shasum -a 256 "${base_name}.dmg" "${base_name}.zip" > SHA256SUMS.txt
    shasum -a 256 -c SHA256SUMS.txt
)

echo "Release 产物已生成（架构：${archs}）："
ls -lh "$dmg_path" "$zip_path" "$sums_path"
