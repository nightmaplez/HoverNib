#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cd -P .
if [[ -L Scripts || -L Scripts/build-inputs.sh ]]; then echo "构建脚本不能是符号链接" >&2; exit 1; fi
source Scripts/build-inputs.sh

SIGN_IDENTITY="${SIGN_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" != *[![:space:]]* ]]; then
    echo "SIGN_IDENTITY 不能仅含空白字符，使用 - 可进行 ad-hoc 签名" >&2
    exit 2
fi

dist="$PWD/dist"
check_release_paths "$dist"
check_build_inputs
mkdir -p dist
# 发布和回滚都相对于已进入的目录操作，不能跟随中途被替换的 dist 路径。
cd -P dist
[[ "$PWD" == "$dist" ]] || { echo "发布目录不能是符号链接：$dist" >&2; exit 1; }
app=HoverNib.app
stage=""
interrupted=0
cleanup() {
    trap 'interrupted=1' HUP INT TERM
    [[ ! -L "$stage" ]] || { echo "暂存目录已被替换，停止清理" >&2; return 1; }
    # 验签后移走暂存清单即完成发布。仅在清单仍在暂存区时回滚应用。
    if [[ -n "$stage" && -f "$stage/$app.sha256" ]]; then
        if [[ ! -e "$bundle" && -d "$app" ]]; then
            mv -h "$app" "$stage/failed.app" || { echo "无法撤下新包，保留 $stage" >&2; return 1; }
        fi
        if [[ -e "$previous" || -L "$previous" ]]; then
            if [[ -e "$app" || -L "$app" ]] || ! mv -h "$previous" "$app"; then
                echo "未能自动恢复，上一版保存在 $previous" >&2
                return 1
            fi
            echo "已恢复上一版 $app" >&2
        fi
    fi
    # 发布或回滚已完成。旧包中的只读目录即便删不掉，也不能占着发布锁。
    rmdir "$release_lock"
    if [[ -n "$stage" ]] && ! rm -r "$stage"; then
        echo "清理暂存目录失败，请检查 $dist/$stage" >&2
    fi
    if (( interrupted )); then exit 130; fi
}
# 仅让 mkdir 忽略中断并返回真实的建锁结果。父进程记下取消请求，确认锁归属后再退出。
trap 'interrupted=1' HUP INT TERM
(trap '' HUP INT TERM; exec mkdir -m 700 "$release_lock") || {
    echo "无法取得发布锁，请检查是否仍在构建：$dist/$release_lock" >&2
    exit 1
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
if (( interrupted )); then exit 130; fi

stage="$(mktemp -d .hover-build.XXXXXX)"
bundle="$stage/$app"
previous="$stage/previous.app"

(cd .. && swift Scripts/GenerateBrand.swift)
xmllint --nonet --noout ../Assets/Brand/{HoverNib-Logo,HoverNib-MenuBar}.svg
iconutil -c iconset ../Assets/Brand/AppIcon.icns -o "$stage/Check.iconset"
for points in 16 32 128 256 512; do
    for suffix in "" "@2x"; do
        [[ -s "$stage/Check.iconset/icon_${points}x${points}${suffix}.png" ]] || {
            echo "图标缺少 ${points} pt ${suffix} 资源" >&2
            exit 1
        }
    done
done

inputs="$(cd .. && build_input_hash)"
# 同大小、同时间戳的源码变更也可能被 SwiftPM 增量构建跳过。
swift build --package-path .. -c release --scratch-path "$dist/$stage/build"
bin="$(swift build --package-path .. -c release --scratch-path "$dist/$stage/build" --show-bin-path)"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
install -m 755 "$bin/HoverNib" "$bundle/Contents/MacOS/HoverNib"
strip -x "$bundle/Contents/MacOS/HoverNib"
cp ../Assets/Info.plist "$bundle/Contents/"
# 菜单栏和工具条直接调用 BrandMark 的矢量绘制，PNG 仅供品牌预览。
cp ../Assets/Brand/{AppIcon.icns,About.png,About@2x.png} "$bundle/Contents/Resources/"
plist="$bundle/Contents/Info.plist"
plutil -lint "$plist"
[[ "$(plutil -extract CFBundleExecutable raw "$plist")" == HoverNib ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == app.hovernib.HoverNib ]]
[[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == 14.0 ]]
[[ "$(plutil -extract LSUIElement raw "$plist")" == true ]]
[[ -s "$bundle/Contents/Resources/$(plutil -extract CFBundleIconFile raw "$plist")" ]]
codesign --force --sign "$SIGN_IDENTITY" "$bundle"
codesign --verify --strict --verbose "$bundle"
binary="$(binary_hash "$bundle/Contents/MacOS/HoverNib")"
check_release_paths "$dist"
[[ . -ef "$dist" && ! -L "$stage" ]] || { echo "发布目录已被替换" >&2; exit 1; }
echo "$inputs $binary" > "$bundle.sha256"
if [[ -e "$app" ]]; then mv -h "$app" "$previous"; fi
mv -h "$bundle" "$app"
codesign --verify --strict "$app"
mv -h "$bundle.sha256" "$app.sha256"
echo "已生成 $dist/$app"
