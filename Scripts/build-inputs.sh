release_lock=.hover-build.lock
reject_symlinks() {
    local link
    link="$(find "$@" -type l -print -quit)" || return 1
    if [[ -n "$link" ]]; then
        echo "拒绝符号链接：$link" >&2
        return 1
    fi
}

# SwiftPM 也会选择版本化清单。每次检查时重新展开，保留悬空链接以便明确拒绝。
check_build_inputs() {
    local manifest
    build_inputs=(Package.swift Sources Assets Scripts/{build.sh,build-inputs.sh,GenerateBrand.swift})
    for manifest in Package@swift-*.swift; do
        if [[ -e "$manifest" || -L "$manifest" ]]; then build_inputs+=("$manifest"); fi
    done
    reject_symlinks "${build_inputs[@]}" "$@"
}

check_release_paths() {
    local app="$1/HoverNib.app"
    if [[ -L "$1" || -L "$app" || -L "$1/$release_lock" ]]; then
        echo "发布目录、应用和发布锁不能是符号链接：$app" >&2
        return 1
    fi
    if [[ -L "$app.sha256" || -d "$app.sha256" ]]; then
        echo "清单目标不能是目录或符号链接：$app.sha256" >&2
        return 1
    fi
    if [[ -d "$app" ]]; then reject_symlinks "$app"; fi
}

# shasum 的输出包含相对路径，增删或重命名文件也会改变指纹。
build_input_hash() {
    check_build_inputs || return 1
    {
        # 性能采样只复用同一签名身份的发行包。默认签名沿用原摘要格式。
        if [[ "${SIGN_IDENTITY:--}" != - ]]; then printf 'SIGN_IDENTITY=%s\0' "$SIGN_IDENTITY"; fi
        find "${build_inputs[@]}" -type f -print0 |
            LC_ALL=C sort -z | xargs -0 shasum -a 256
    } | shasum -a 256 | awk '{print $1}'
}

binary_hash() {
    shasum -a 256 < "$1" | awk '{print $1}'
}

# 切换分支可能只替换已签名的应用，清单还须与磁盘上的可执行文件匹配。
current_release_snapshot() {
    local app="$1" inputs binary file_id
    [[ -x "$app/Contents/MacOS/HoverNib" && -f "$app.sha256" ]] || return 1
    inputs="$(build_input_hash)" || return 1
    # 只打开一次，从同一个文件描述符读取设备号、inode 和摘要，避免路径在两次读取间换包。
    {
        file_id="$(stat -f 'D0x%Xd:i%i' <&9)" || return 1
        binary="$(binary_hash /dev/fd/9)" || return 1
    } 9<"$app/Contents/MacOS/HoverNib" || return 1
    [[ "$(<"$app.sha256")" == "$inputs $binary" ]] || return 1
    # 返回刚核对的值，避免调用方再次读取时拿到另一轮发布的清单。
    printf '%s %s %s\n' "$file_id" "$inputs" "$binary"
}

release_is_current() {
    current_release_snapshot "$1" >/dev/null
}
