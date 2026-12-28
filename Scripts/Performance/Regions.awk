# vmmap -w 的区域模式只用于解释内存来源。共享库区域可包含其他进程的驻留页，不能求和当作 RSS。
function bytes(value, unit) {
    unit = substr(value, length(value))
    if (unit == "K") return 1024 * value
    if (unit == "M") return 1048576 * value
    if (unit == "G") return 1073741824 * value
    return value + 0
}
/SM=(PRV|COW|ALI|SHM)/ && /\[/ {
    split($0, fields, /\[|\]/)
    gsub(/^ +| +$/, "", fields[2])
    if (split(fields[2], sizes, / +/) != 4) next
    resident = bytes(sizes[2])
    dirty = bytes(sizes[3])
    if (/SM=PRV/) privateDirty += dirty
    if (/SM=ALI|SM=SHM/) sharedClean += resident - dirty
    if (/SM=COW/) { copyClean += resident - dirty; copyDirty += dirty }
    regions++
}
END {
    if (!regions) { print "无法解析此版本的 vmmap 区域格式"; exit 1 }
    printf "vmmap 区域估计，单位 MiB。各列均不能代替进程 RSS。\n"
    printf "PRV dirty %.3f\nALI/SHM clean %.3f\n", privateDirty/1048576, sharedClean/1048576
    printf "COW clean %.3f\nCOW dirty %.3f\n", copyClean/1048576, copyDirty/1048576
}
