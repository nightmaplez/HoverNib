#!/bin/bash
# 在临时副本中制造失败和旧进程，不改动工作树、正式包或当前用户实例。
set -euo pipefail
unset SIGN_IDENTITY
cd "$(dirname "$0")/.."
temp="${TMPDIR:-/tmp}"
work="$(mktemp -d "${temp%/}/HoverNib checks.XXXXXX")"
pid=""
cleanup() {
    if [[ -n "$pid" ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    # 只读旧包的残留目录同样只属于临时副本。
    find "$work" -type d -name Resources ! -perm -0200 -exec chmod u+w {} +
    rm -r "$work"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
cp -R Package.swift Assets Sources Tests Scripts "$work/"
cd "$work"
source Scripts/build-inputs.sh

# 入口必须在调用 Swift 或创建采样目录前拒绝链接。外部目录也在临时副本内。
mkdir bin external external/HoverNib.app
touch external/HoverNib.app/sentinel
printf '%s\n' '#!/bin/bash' 'exit 73' >bin/swift
chmod +x bin/swift

# 建锁成功的瞬间中断，若继续生成资源，Swift 替身将返回 73。
cat >bin/mkdir <<'SH'
#!/bin/bash
set -e
/bin/mkdir "$@"
[[ "${!#}" == "$LOCK" ]] || exit 0
if [[ "$TARGET" == both ]]; then kill -TERM "$PPID" "$$"; else kill -TERM "$PPID"; fi
SH
chmod +x bin/mkdir
for target in parent both; do
    result=0
    TARGET="$target" LOCK="$release_lock" PATH="$work/bin:$PATH" Scripts/build.sh >lock.log 2>&1 || result=$?
    [[ "$result" == 130 ]] || { cat lock.log; echo "建锁中断 $target 退出码 $result"; exit 1; }
    rmdir dist
done
rm bin/mkdir
echo "通过：建锁时仅父进程或父子进程同时收到 TERM 均取消并释放锁"

reject_link() {
    local script
    for script in build performance; do
        if PATH="$work/bin:$PATH" "Scripts/$script.sh" >link.log 2>&1; then
            echo "$script 误接受符号链接"; exit 1
        fi
        grep -q '符号链接' link.log || { cat link.log; exit 1; }
        [[ -f external/HoverNib.app/sentinel && ! -e .build/performance ]]
    done
}
ln -s external dist
reject_link
rm dist
mkdir dist
ln -s ../external/HoverNib.app dist/HoverNib.app
reject_link
rm dist/HoverNib.app
mkdir dist/HoverNib.app
ln -s ../../external dist/HoverNib.app/Contents
reject_link
rm dist/HoverNib.app/Contents
rmdir dist/HoverNib.app
ln -s ../external "dist/$release_lock"
reject_link
rm "dist/$release_lock"
original="$(build_input_hash)"
cp Package.swift Package@swift-6.swift
versioned="$(build_input_hash)"
[[ "$versioned" != "$original" ]]
rm Package@swift-6.swift
ln -s Package.swift Package@swift-6.swift
reject_link
rm Package@swift-6.swift
[[ "$(build_input_hash)" == "$original" ]]
echo "通过：版本化清单参与摘要并拒绝链接"
mv Assets/Info.plist external/
ln -s ../external/Info.plist Assets/Info.plist
reject_link
if build_input_hash >link.log 2>&1; then echo "摘要漏检符号链接"; exit 1; fi
grep -q 'Assets/Info.plist' link.log
rm Assets/Info.plist
mv external/Info.plist Assets/
mv Assets/Brand external/
ln -s ../external/Brand Assets/Brand
reject_link
rm Assets/Brand bin/swift
mv external/Brand Assets/
echo "通过：拒绝发布目录、应用、输入文件和品牌目录链接"

# 不实际生成键鼠事件，覆盖首轮、两次显示间隙、长静置、锁屏与安全输入。
cat >GuardCheck.swift <<'SWIFT'
import Foundation

@main
struct GuardCheck {
    static func main() {
        let guardState = DesktopSafety(started: 100)
        precondition(!guardState.allowsPresentation(now: 100, inputAge: 9, available: true))
        precondition(guardState.allowsPresentation(now: 100, inputAge: 11, available: true))
        precondition(!guardState.allowsPresentation(now: 100.3, inputAge: 0.1, available: true))
        precondition(!guardState.allowsPresentation(now: 125, inputAge: 17, available: true))
        precondition(guardState.allowsPresentation(now: 125, inputAge: 36, available: true))
        precondition(!guardState.allowsPresentation(now: 125, inputAge: 36, available: false))
    }
}
SWIFT
swiftc -swift-version 6 -parse-as-library Scripts/Performance/{DesktopSafety,Measurement}.swift GuardCheck.swift -o guard-check
./guard-check
echo "通过：逐轮输入保护"

# 在没有发行包的副本中运行。检查各自的负载与原始数据，避免把瞬时值或其他进程的峰值写入汇总。
check_scenarios() (
    local mode="$1"
    shift
    Scripts/performance.sh "--$mode" >"$mode.log" 2>&1 || { cat "$mode.log"; exit 1; }
    mv .build/performance "$mode-results"
    cd "$mode-results"/*
    awk -F, -v count="$#" '
        BEGIN {
            header="phase,rss,peakRSS,footprint,peakFootprint,internal,external,compressed,device,graphics," \
                   "heap,allocations,windows,panels,layers,paths,animations,fd,threads,ports"
            expected["drawing"]=" first-pen first-box first-arrow first-ellipse"
            expected["text"]=" first-text plain"
            expected["ime"]=" first-text composing marked"
            expected["mixed"]=expected["drawing"] " first-text marked"
        }
        FILENAME=="summary.csv" {
            if(FNR==1) next
            s=$1
            if(NF!=11 || !(s in expected) || seen[s]++ || $2!=pid[s] || used[$2]++) exit 1
            if(columns[s]!=header || steps[s]!=expected[s] || !completed[s]) exit 1
            if($3!=rss[s] || $4!=peakRSS[s] || $5!=$4-$3 || $6!=fp[s] || $7!=peakFP[s] || $8!=$7-$6) exit 1
            if($9!=external[s] || $10!=opened[s] || $11!=$10-$9) exit 1
            rows++
            next
        }
        FNR==1 {s=FILENAME; sub(/\.csv$/, "", s)}
        /^# PID / {split($1, fields, " "); pid[s]=fields[3]}
        /^# 已验证 1 轮会话及弱引用释放$/ {completed[s]=1}
        /^#/ {next}
        NF!=20 {exit 1}
        $1=="phase" {columns[s]=$0}
        $1=="idle" {rss[s]=$2; fp[s]=$4; external[s]=$7}
        $1~/^first-/ || $1=="plain" || $1=="composing" || $1=="marked" {steps[s]=steps[s] " " $1}
        $1=="open-1" {opened[s]=$7}
        $1=="settled" {peakRSS[s]=$3; peakFP[s]=$5; if($14!=0) exit 1}
        END {if(rows!=count) {print "分场景 CSV 校验失败",FILENAME,FNR,s; exit 1}}
    ' "$@" summary.csv
)
check_scenarios split drawing.csv text.csv ime.csv mixed.csv
for scenario in drawing text ime mixed; do
    check_scenarios "$scenario" "$scenario.csv"
done
[[ ! -e dist/HoverNib.app ]]
echo "通过：分场景与单项入口、单轮负载、CSV 列与内核峰值"

# 只让目标位置的最后一次校验失败，临时目录中的签名和校验仍调用系统工具。
cat >bin/codesign <<'SH'
#!/bin/bash
if [[ "${!#}" == HoverNib.app ]]; then exit 71; fi
exec /usr/bin/codesign "$@"
SH
chmod +x bin/codesign
fail_final_verification() {
    local result=0
    PATH="$work/bin:$PATH" Scripts/build.sh >build.log 2>&1 || result=$?
    if [[ "$result" != 71 ]]; then cat build.log; exit 1; fi
}

app="$work/dist/HoverNib.app"
exe="$app/Contents/MacOS/HoverNib"
reject_manifest_target() {
    if Scripts/build.sh >build.log 2>&1; then echo "误接受无效清单目标"; exit 1; fi
    grep -q '清单目标不能是目录或符号链接' build.log || { cat build.log; exit 1; }
}

# 首次安装前链接悬空，装入应用后才会指向包内的资源目录。
ln -s HoverNib.app/Contents/Resources "$app.sha256"
reject_manifest_target
[[ ! -e "$app" && -L "$app.sha256" ]]
rm "$app.sha256"
echo "通过：首次安装拒绝指向包内资源的悬空清单链接"

fail_final_verification
[[ ! -e "$app" && ! -e "$app.sha256" ]]
echo "通过：首次安装失败不残留应用"

# 后续只构建、运行独立标识的空应用，沿用真实打包流程，不注册快捷键。
mkdir Sources/Control
src=Sources/Control/Control.swift
sed 's/app\.run()/print("HoverNib-offline-fixture-v1"); app.run()/' Scripts/Performance/Control.swift > "$src"
sed -i '' 's|.executableTarget(name: "HoverNib")|.executableTarget(name: "HoverNib", path: "Sources/Control")|' Package.swift
sed -i '' 's/app\.hovernib\.HoverNib/app.hovernib.check.previous/g' Assets/Info.plist Scripts/build.sh
touch -t 202001010000 "$src"
# 旧包可移走，但非空只读目录不能删除。后续验签失败与重建用例会再次取锁。
mkdir -p "$app/Contents/Resources"
touch "$app/Contents/Resources/old"
chmod 0555 "$app/Contents/Resources"
Scripts/build.sh >build.log 2>cleanup.log || { cat build.log cleanup.log; exit 1; }
grep -q '清理暂存目录失败' cleanup.log || { cat cleanup.log; exit 1; }
[[ ! -e "dist/$release_lock" ]]
LC_ALL=C grep -aFq 'HoverNib-offline-fixture-v1' "$exe"
release_is_current "$app"
echo "通过：只读旧包清理失败时报告残留目录，已提交的应用和清单可用且不留锁"
cp -R "$app" old.app
if release_is_current old.app; then echo "误用缺少清单的旧包"; exit 1; fi
mv "$app.sha256" old.sha256

# 模拟归档中有发行包却没有清单，压力测试只能使用临时隔离探针。
Scripts/performance.sh --stress >stress.log 2>&1 || { cat stress.log; exit 1; }
mv .build/performance stress-results
grep -Fxq '# 已验证 300 轮会话及弱引用释放' stress-results/*/Cycles.csv
[[ ! -e "$app.sha256" ]]
diff -r old.app "$app"
echo "通过：缺清单时压力探针不改写发行包"

# 目录和指向目录的符号链接都不能接收清单。rmdir 同时检查目录仍为空。
mkdir "$app.sha256"
reject_manifest_target
mv "$app.sha256" manifest-dir
ln -s "$work/manifest-dir" "$app.sha256"
reject_manifest_target
diff -r old.app "$app"
rm "$app.sha256"
rmdir manifest-dir
cp old.sha256 "$app.sha256"
echo "通过：清单目标为目录或指向目录时保留原包"

extra="Assets/extra input"
cp -p Assets/Info.plist "$extra"
added="$(build_input_hash)"
if release_is_current "$app"; then echo "漏检新增文件"; exit 1; fi
echo 'changed' >> "$extra"
touch -r "$exe" "$extra"
[[ "$(build_input_hash)" != "$added" ]]
fail_final_verification
codesign --verify --strict "$app"
cmp old.app/Contents/MacOS/HoverNib "$exe"
cmp old.sha256 "$app.sha256"
rm "$extra"
release_is_current "$app"
echo "通过：输入文件增删改、目标校验失败后恢复原包和清单"

"$exe" >previous.log 2>&1 &
pid=$!
# 只更新修改时间，默认模式仍须复用运行中的版本。
touch -t 203001010000 Package.swift
Scripts/performance.sh >warm.log 2>&1 || { cat warm.log; exit 1; }
grep -q 'Running 均值' warm.log || { cat warm.log; exit 1; }
grep -q 'Cycles 探针峰值' warm.log || { cat warm.log; exit 1; }
grep -Fxq '# 已验证 100 轮会话及弱引用释放' .build/performance/*/Cycles.csv
steps="$(awk -F, '/^first-|^marked,|^stationary,|^closed-100,|^settled,/ {print $1}' .build/performance/*/Cycles.csv | paste -sd ' ' -)"
[[ "$steps" == "first-pen first-box first-arrow first-ellipse first-text marked stationary closed-100 settled" ]]
echo "通过：内容不变复用原包、默认混合负载、首轮静置与 100 轮开关"

# 模拟归档中所有输入与旧包同时间戳，再把等长源码的时间退回首次编译时。
sed -i '' 's/fixture-v1/fixture-v2/' "$src"
find Sources Assets Package.swift Scripts -type f -exec touch -r "$exe" {} +
if release_is_current "$app"; then echo "漏检同时间戳的源码改动"; exit 1; fi
touch -t 202001010000 "$src"
Scripts/performance.sh --idle >changed.log 2>&1 || { cat changed.log; exit 1; }
grep -q 'Unverified 均值' changed.log || { cat changed.log; exit 1; }
LC_ALL=C grep -aFq 'HoverNib-offline-fixture-v2' "$exe"
release_is_current "$app"
cp "$app.sha256" old.app.sha256
if release_is_current old.app; then echo "误用配有新清单的旧包"; exit 1; fi
echo "通过：拦截同时间戳旧包、缺失和错配的清单，重建后包含新源码"
# 再运行一次时已无本次重建的 PID 提示，仍要识别运行中的旧映像。
Scripts/performance.sh --idle >stale.log 2>&1 || { cat stale.log; exit 1; }
grep -q 'Unverified 均值' stale.log || { cat stale.log; exit 1; }
[[ "$(find .build/performance -name 'Unverified-1.csv' | wc -l)" -eq 2 ]]
kill -0 "$pid"
codesign --verify --strict "$app"
echo "通过：原进程仍在，热态数据与新包分开"
kill "$pid"
wait "$pid" || true
pid=""

# 仅拦截清单移动，在重命名前或完成后向构建脚本发送 TERM。
rm bin/codesign
cat >bin/mv <<'SH'
#!/bin/bash
set -e
if [[ "${!#}" != HoverNib.app.sha256 ]]; then exec /bin/mv "$@"; fi
if [[ "$INTERRUPT" == after ]]; then
    /bin/mv "$@"
else
    # A 已装入应用、尚未移走清单。此时启动 B，必须在生成资源前被发布锁挡住。
    cd ..
    if PATH="$CLEAN_PATH" Scripts/build.sh >overlap.log 2>&1; then echo "误允许并发发布"; exit 1; fi
    grep -q '发布锁' overlap.log || { cat overlap.log; exit 1; }
fi
kill -TERM "$PPID"
SH
chmod +x bin/mv
interrupt_publish() {
    local result=0
    CLEAN_PATH="$PATH" INTERRUPT="$1" PATH="$work/bin:$PATH" Scripts/build.sh >interrupt.log 2>&1 || result=$?
    [[ "$result" == 130 ]] || { cat interrupt.log; exit 1; }
    [[ ! -e "dist/$release_lock" ]]
    codesign --verify --strict "$app"
}
cp -R dist saved-dist
sed -i '' 's/fixture-v2/fixture-v3/' "$src"
interrupt_publish before
diff -r saved-dist dist
echo "通过：阻止并发发布，清单移走前中断恢复原包和原清单并解锁"
interrupt_publish after
LC_ALL=C grep -aFq 'HoverNib-offline-fixture-v3' "$exe"
release_is_current "$app"
echo "通过：清单移走后中断仍保留新包和匹配的清单"

# 记录打包脚本的实际参数，只用 ad-hoc 完成签名，验签仍交给系统。
rm bin/mv
cat >bin/codesign <<'SH'
#!/bin/bash
set -eu
if [[ "$1" == --verify ]]; then exec /usr/bin/codesign "$@"; fi
[[ $# == 4 && "$1" == --force && "$2" == --sign && "$4" == .hover-build.*/HoverNib.app ]]
printf '%s\n' "$3" >> "$SIGN_LOG"
exec /usr/bin/codesign --force --sign - "$4"
SH
chmod +x bin/codesign
check_signing() {
    local expected="$1" other="$2"
    : >sign.log
    SIGN_LOG="$work/sign.log" PATH="$work/bin:$PATH" Scripts/build.sh >build.log 2>&1 || { cat build.log; exit 1; }
    [[ "$(<sign.log)" == "$expected" ]] || { echo "签名身份不符，预期 $expected"; cat sign.log; exit 1; }
    release_is_current "$app"
    if SIGN_IDENTITY="$other" release_is_current "$app"; then echo "切换签名身份后误用旧包"; exit 1; fi
}
check_signing - ExampleSign
SIGN_IDENTITY=ExampleSign check_signing ExampleSign -
SIGN_IDENTITY="Example Sign" check_signing "Example Sign" ExampleSign
SIGN_IDENTITY="" check_signing - ExampleSign
release_is_current "$app"
SIGN_IDENTITY=- release_is_current "$app"
echo "通过：默认、空串和自定义签名参数，切换签名身份时不复用旧包"

: >sign.log
if SIGN_IDENTITY=$' \t\n' SIGN_LOG="$work/sign.log" PATH="$work/bin:$PATH" Scripts/build.sh >build.log 2>&1; then
    echo "误接受纯空白签名身份"; exit 1
fi
grep -q 'SIGN_IDENTITY.*空白' build.log || { cat build.log; exit 1; }
[[ ! -s sign.log && ! -e "dist/$release_lock" ]]
release_is_current "$app"
echo "通过：纯空白签名身份在签名前报错，保留原包和清单"

# 在验签入口模拟另一构建刚完成发布。两包都用 ad-hoc，另设签名标识让二进制摘要不同。
mv "$app" next.app
mv "$app.sha256" next.sha256
cp -R next.app "$app"
codesign --force --sign - --identifier app.hovernib.check.swap "$app"
[[ "$(binary_hash "$exe")" != "$(binary_hash next.app/Contents/MacOS/HoverNib)" ]]
cat >bin/codesign <<'SH'
#!/bin/bash
set -eu
app="$PWD/dist/HoverNib.app"
[[ "$1" == --verify && "$2" == --strict && "$3" == "$app" ]]
if [[ -d next.app ]]; then
    mv "$app" previous.app
    mv next.app "$app"
    mv next.sha256 "$app.sha256"
fi
exec /usr/bin/codesign "$@"
SH
chmod +x bin/codesign
reject_release_swap() {
    echo "$(SIGN_IDENTITY=ExampleSign build_input_hash) $(binary_hash "$exe")" >"$app.sha256"
    SIGN_IDENTITY=ExampleSign release_is_current "$app"
    if SIGN_IDENTITY=ExampleSign PATH="$work/bin:$PATH" Scripts/performance.sh --idle >swap.log 2>&1; then
        cat swap.log; echo "误采样并发替换的发行包"; exit 1
    fi
    grep -q '发行包或清单已变化' swap.log || { cat swap.log; exit 1; }
    if grep -q 'Release 第' swap.log; then echo "换包后仍启动采样"; exit 1; fi
    release_is_current "$app"
}
reject_release_swap

# 编译采样器期间仅替换清单，二进制摘要不变，每轮启动前也要拒绝不同签名身份。
cp "$app.sha256" next.sha256
printf '%s\n' '#!/bin/bash' 'mv next.sha256 dist/HoverNib.app.sha256' >bin/swiftc
chmod +x bin/swiftc
reject_release_swap
echo "通过：验签时换包或启动前只换签名清单均停止采样"

# 首次快照和验签成功后，模拟摘要工具输出正确结果才报错。不得继续编译采样器。
printf '%s\n' '#!/bin/bash' '/usr/bin/codesign "$@" && touch verified' >bin/codesign
cat >bin/shasum <<'SH'
#!/bin/bash
set -eo pipefail
if [[ ! -f verified ]]; then exec /usr/bin/shasum "$@"; fi
/usr/bin/shasum "$@" | tee emitted.sha256
exit 73
SH
printf '%s\n' '#!/bin/bash' 'touch unexpected-compile' 'exit 74' >bin/swiftc
chmod +x bin/{codesign,shasum,swiftc}
result=0
PATH="$work/bin:$PATH" Scripts/performance.sh --idle >hash-failure.log 2>&1 || result=$?
expected_hash="$(binary_hash "$exe")" || exit 1
read -r emitted_hash _ <emitted.sha256 || exit 1
[[ "$emitted_hash" == "$expected_hash" && "$result" == 1 && ! -e unexpected-compile ]] ||
    { cat hash-failure.log; echo "未在摘要命令失败后停止采样"; exit 1; }
grep -q '发行包或清单已变化' hash-failure.log || { cat hash-failure.log; exit 1; }
echo "通过：摘要正确但命令失败时，验签后停止且未启动采样"

# 只在临时脚本中插入目录交换。用 B 启动，恢复 A 校验摘要，再换回原 B 供 lsof 查验。
[[ "$(dwarfdump --uuid "$exe" | awk '{print $2}')" == "$(dwarfdump --uuid previous.app/Contents/MacOS/HoverNib | awk '{print $2}')" ]]
awk '
    /echo "\$tag 第/ || /if ! require_same_release/ || /^            image=/ {
        print "mv dist/HoverNib.app spare.app; mv previous.app dist/HoverNib.app; mv spare.app previous.app"
    }
    /measure_idle Release/ {sub(/ 3 0$/, " 1 0")}
    {print}
' Scripts/performance.sh >Scripts/roundtrip.sh
if bash Scripts/roundtrip.sh --idle >roundtrip.log 2>&1; then
    cat roundtrip.log; echo "往返换包后误采信同 UUID 的另一个文件"; exit 1
fi
grep -q '运行实例与磁盘版本不同或无法核实' roundtrip.log || { cat roundtrip.log; exit 1; }
manifest="$(<"$app.sha256")" || exit 1
inputs="$(build_input_hash)" || exit 1
previous_hash="$(binary_hash previous.app/Contents/MacOS/HoverNib)" || exit 1
[[ "$manifest" == "$inputs $previous_hash" ]]
echo "通过：往返换包后拒绝同 UUID、不同文件对象的映射"
