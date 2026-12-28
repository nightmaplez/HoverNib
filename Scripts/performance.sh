#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=C
if [[ -L Scripts || -L Scripts/build-inputs.sh ]]; then echo "构建脚本不能是符号链接" >&2; exit 1; fi
source Scripts/build-inputs.sh
check_release_paths "$PWD/dist"
check_build_inputs Scripts/{performance.sh,Performance,Probe.swift}
if [[ -L .build || -L .build/performance ]]; then echo "采样目录不能是符号链接" >&2; exit 1; fi

mode="${1:-quick}"
scenarios=()
case "$mode" in
    quick|--idle|--baseline|--stress|--soak|--full|--live|--live-soak) ;;
    --split) scenarios=(drawing text ime mixed) ;;
    --drawing|--text|--ime|--mixed) scenarios=("${mode#--}") ;;
    *) echo "用法：Scripts/performance.sh [--split|--drawing|--text|--ime|--mixed|--idle|--baseline|--stress|--soak|--full|--live|--live-soak]" >&2; exit 2 ;;
esac
[[ $# -le 1 ]] || { echo "只接受一个模式参数" >&2; exit 2; }

mkdir -p .build/performance
out="$(mktemp -d "$PWD/.build/performance/$(date +%Y%m%d-%H%M%S).XXXXXX")"
work="$out/work"
mkdir -p "$work"
pid=""
owned=0
stop_process() {
    if [[ -n "$pid" && "$owned" == 1 ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    fi
    pid=""
    owned=0
}
cleanup() {
    stop_process
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP

release_pid() {
    # 先匹配实际文件，兼容别名路径。旧包已被替换时，再按启动路径找出仍在运行的旧实例。
    local mapped
    mapped="$(/usr/sbin/lsof -nP -a -c HoverNib -d txt -t "$exe" 2>/dev/null || true)"
    if [[ -n "$mapped" ]]; then
        printf '%s\n' "${mapped%%$'\n'*}"
        return
    fi
    ps -axo pid=,comm= | awk -v exe="$exe" '
        {id=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); gsub(/\/+/, "/")}
        !found && $0==exe {found=id}
        END {if(found) print found}'
}

{
    sw_vers
    sysctl -n machdep.cpu.brand_string hw.memsize hw.pagesize
    swift --version 2>&1
} >"$out/environment.txt"
echo "原始 CSV 和诊断报告保存在 $out"
if (( ${#scenarios[@]} == 0 )); then
    echo "容量显示为 MiB，阈值按十进制 30 MB / 80 MB 严格比较。CPU 使用进程区间时间差。"
fi

flags=(-swift-version 6 -O -whole-module-optimization -parse-as-library
       -target "$(uname -m)-apple-macosx14.0" -Xlinker -dead_strip)
diag=Scripts/Performance

# 不保存对象内容。leaks 检出系统循环也会返回非零，保留原文及退出码。
profile_process() {
    local name="$out/$1" code=0
    ps -p "$pid" -o pid,etime,time,%cpu,rss >"$name.ps"
    vmmap -w "$pid" >"$name.vmmap" 2>&1
    awk -f "$diag/Regions.awk" "$name.vmmap" >"$name.regions" || echo "未识别区域格式，详见 $name.vmmap"
    footprint -w -f bytes "$pid" >"$name.footprint" 2>&1
    heap --noContent "$pid" >"$name.heap" 2>&1
    leaks --noContent "$pid" >"$name.leaks" 2>&1 || code=$?
    echo "leaks 退出码 $code，详见 $name.leaks"
    grep -m 1 'leaks for' "$name.leaks" || { tail -6 "$name.leaks"; return 1; }
    sample "$pid" 1 10 -file "$name.sample" >"$name.sample.log" 2>&1
}

# 对照与探针在临时目录独立生成、单独签名，不覆盖已签名的应用。
make_bundle() {
    local tag="$1"
    shift
    local contents="$work/$tag.app/Contents"
    mkdir -p "$contents/"{MacOS,Resources}
    cp Assets/Info.plist "$contents/"
    plutil -replace CFBundleIdentifier -string "app.hovernib.measure.$tag" "$contents/Info.plist"
    cp Assets/Brand/{AppIcon.icns,About.png,About@2x.png} "$contents/Resources/"
    swiftc "${flags[@]}" "$@" -o "$contents/MacOS/HoverNib"
    strip -x "$contents/MacOS/HoverNib"
    codesign --force --sign - "$work/$tag.app"
    codesign --verify --strict "$work/$tag.app"
}

# 验签和编译采样器期间可能完成另一轮发布。只接受最初核对过的输入、签名身份和二进制。
require_same_release() {
    local actual_hash
    if [[ -e "dist/$release_lock" || ! -x "$exe" || ! -f "$app.sha256" ||
          "$(<"$app.sha256")" != "$expected_manifest" ]] ||
       ! actual_hash="$(binary_hash "$exe")" || [[ "$actual_hash" != "$disk_hash" ]]; then
        echo "发行包或清单已变化，或检测到发布锁，停止采样" >&2
        return 1
    fi
}

measure_idle() {
    local tag="$1" binary="$2" runs="$3" extended="$4" i
    local existing=""
    if [[ "$tag" == Release ]]; then
        existing="$(release_pid)"
        if [[ -n "$existing" ]]; then
            echo "发现正在运行的发行包 PID $existing，仅作热态观察，不能算作冷启动。不会关闭此进程。"
            tag=Running
            runs=1
        fi
    fi
    for ((i=1;i<=runs;i++)); do
        local times=(0.5 1 4 5 6 7 8 9)
        if [[ "$extended" == 1 && "$i" == 1 ]]; then times+=(30 60 180); fi
        if [[ "$tag" == Release || "$tag" == Running ]]; then require_same_release; fi
        echo "$tag 第 $i / $runs 次，采样至 ${times[${#times[@]}-1]} 秒"
        if [[ -z "$existing" ]]; then
            "$binary" >"$out/$tag-$i.log" 2>&1 &
            pid=$!
            owned=1
        else
            pid="$existing"
        fi
        "$work/idle" "$pid" "${times[@]}" >"$out/$tag-$i.csv" || { tail -4 "$out/$tag-$i.csv"; return 1; }
        if [[ "$tag" == Release || "$tag" == Running ]]; then
            if ! require_same_release; then
                mv "$out/$tag-$i.csv" "$out/Unverified-$i.csv"
                return 1
            fi
            # 重签可保留 UUID。逐个比对 lsof 的设备号和 inode，不能仅凭当前路径认定是原文件。
            local image
            image="$(awk -F, 'NR==2 {print toupper($15)}' "$out/$tag-$i.csv")"
            if [[ -z "$image" || "$image" != "$disk_uuid" || "$pid" == "$previous_pid" ]] ||
               ! /usr/sbin/lsof -nP -a -p "$pid" -d txt -FDi "$exe" 2>/dev/null |
                   awk '/^f/{dev=""} /^D/{dev=$0} /^i/{print dev ":" $0}' | grep -Fqix "$disk_file_id"; then
                mv "$out/$tag-$i.csv" "$out/Unverified-$i.csv"
                echo "Unverified-$i pid $pid image_uuid $image" >>"$out/environment.txt"
                echo "运行实例与磁盘版本不同或无法核实。保留独立样本，不计入当前发行包数据。" >&2
                [[ "$tag" == Running ]] || return 1
                tag=Unverified
            else
                echo "$tag-$i pid $pid image_uuid $image sha256 $disk_hash" >>"$out/environment.txt"
            fi
        fi
        ps -p "$pid" -o pid,etime,time,%cpu,rss >"$out/$tag-$i.ps"
        if [[ "$extended" == 1 && "$i" == 1 ]]; then profile_process "$tag-180"; fi
        stop_process
    done
    awk -F, -v name="$tag" -v runs="$runs" '
        $1==4 {cpu=$12; wall=$13; if($14>maxWait) maxWait=$14}
        $1>=4 && $1<9 && $1!="seconds" {rss+=$3; fp+=$5; n++}
        $1==9 {used+=100*($12-cpu)/($13-wall); intervals++}
        $1==30 || $1==60 || $1==180 {
            printf "%s %3d s  RSS %.2f  footprint %.2f  external %.2f  compressed %.2f MiB\n",name,$1,$3/1048576,$5/1048576,$8/1048576,$9/1048576
        }
        END {
            if(n!=5*runs || intervals!=runs) exit 1
            printf "%s 均值  CPU %.4f%%  RSS %.2f  physical footprint %.2f MiB\n",name,used/intervals,rss/n/1048576,fp/n/1048576
            printf "采样器等待应用完成启动的最长时间 %.2f 秒（不计入待机 CPU）\n",maxWait
            if(name=="Release" || name=="Running") {
                printf "%s CPU %s，RSS %s\n",(name=="Release"?"待机":"仅本次热态"),(used/intervals<0.5?"达标":"超标"),(rss/n<30000000?"达标":"超标")
            }
        }' "$out/$tag"-*.csv
}

run_probe() {
    local tag="$1" label="$2" fifo="$work/events" log="$out/$2.csv"
    shift 2
    mkfifo "$fifo"
    "$work/$tag.app/Contents/MacOS/HoverNib" "$@" >"$fifo" 2>"$out/$label.log" &
    pid=$!
    owned=1
    while IFS= read -r line; do
        printf '%s\n' "$line" >>"$log"
        case "$line" in
            '# '*|测量中止*) echo "$line" ;;
            stationary,*) if [[ "$mode" == --full || "$mode" == --soak ]]; then profile_process "$label-active"; fi ;;
            settled,*) if [[ "$mode" == --full || "$mode" == --soak ]]; then profile_process "$label-end"; fi ;;
        esac
    done <"$fifo"
    rm "$fifo"
    local result=0 child="$pid"
    wait "$pid" || result=$?
    pid=""
    owned=0
    if [[ "$result" != 0 ]]; then tail -10 "$out/$label.log"; return "$result"; fi
    if (( ${#scenarios[@]} )); then
        # settled 的第 3、5 列是进程累计峰值。第 2、4 列是回收后的当前值。
        awk -F, -v name="$label" -v child="$child" '
            NF==20 && $1=="idle" {coldRSS=$2; coldFP=$4; coldExternal=$7}
            NF==20 && $1=="open-1" {openExternal=$7}
            NF==20 && $1=="settled" {rss=$3; fp=$5}
            /^# 已验证/ {ok=1}
            END {
                if(!ok || coldRSS<=0 || coldFP<=0 || coldExternal=="" || openExternal=="" || rss<coldRSS || fp<coldFP) {
                    print name " 内存采样不完整或峰值异常" >"/dev/stderr"
                    exit 1
                }
                printf "%s,%d,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f\n",name,child,
                    coldRSS,rss,rss-coldRSS,coldFP,fp,fp-coldFP,coldExternal,openExternal,openExternal-coldExternal
            }' "$log" >>"$work/summary.csv"
        return
    fi
    awk -F, -v name="$label" '
        /^closed-|^settled,|^after15,|^heavy,|^ellipses-50,/ {
            printf "%-12s RSS %6.2f  footprint %5.2f  堆 %5.2f MiB  窗口 %d  FD %d  线程 %d  端口 %d\n",$1,$2/1048576,$4/1048576,$11/1048576,$13,$18,$19,$20
        }
        NF==20 && $1!="phase" {rss=$3; fp=$5}
        /^# 已验证/ {ok=1}
        END {
            if(!ok || rss<=0 || fp<=0) exit 1
            printf "%s 探针峰值  RSS %.2f  physical footprint %.2f MiB",name,rss/1048576,fp/1048576
            if(name=="Live") printf "  [RSS %s]",(rss<80000000?"达标":"超标")
            else printf "  [不用于发行包达标判断]"
            print ""
        }' "$log"
}

compare_scenarios() {
    local scenario binary="$work/Isolated.app/Contents/MacOS/HoverNib"
    make_bundle Isolated -D ISOLATED "${sources[@]}"
    dwarfdump --uuid "$binary" | awk 'NR==1{print "probe_uuid",toupper($2)}' >>"$out/environment.txt"
    shasum -a 256 "$binary" | awk '{print "probe_sha256",$1}' >>"$out/environment.txt"
    echo "scenario,pid,idleRSS,peakRSS,deltaRSS,idleFootprint,peakFootprint,deltaFootprint,idleExternal,openExternal,deltaExternal" >"$work/summary.csv"
    # 每次 run_probe 都等待子进程退出。同一二进制独立冷启动，内核峰值不会沿用上一场景。
    for scenario in "${scenarios[@]}"; do
        echo "隔离探针单轮 $scenario"
        run_probe Isolated "$scenario" 1 "--scenario=$scenario"
    done
    mv "$work/summary.csv" "$out/summary.csv"
    echo "单轮隔离探针对比（MiB），不用于发行包达标判断。summary.csv 保留原始字节。"
    echo "RSS 与 physical footprint（FP）取冷态、进程峰值及差值。external 取 open-1 与冷态之差。"
    awk -F, '
        BEGIN {print "scenario      PID   RSS cold      peak     delta    FP cold      peak     delta   external Δ"}
        NR>1 {printf "%-10s %6d  %9.2f %9.2f %+9.2f  %9.2f %9.2f %+9.2f %+12.2f\n",
                     $1,$2,$3/1048576,$4/1048576,$5/1048576,$6/1048576,$7/1048576,$8/1048576,$11/1048576}
    ' "$out/summary.csv"
}

# 只有采集发行包待机指标的模式才核验或重建 dist 中的应用。
if [[ "$mode" == quick || "$mode" == --idle || "$mode" == --baseline || "$mode" == --full ]]; then
    if [[ -e "dist/$release_lock" ]]; then
        echo "发布锁存在，停止采样" >&2
        exit 1
    fi
    app="$PWD/dist/HoverNib.app"
    exe="$app/Contents/MacOS/HoverNib"
    previous_pid=""
    if ! snapshot="$(current_release_snapshot "$app")"; then
        previous_pid="$(release_pid)"
        Scripts/build.sh
        snapshot="$(current_release_snapshot "$app")" || { echo "重建后发行包与当前输入或清单不符，停止采样" >&2; exit 1; }
    fi
    disk_file_id="${snapshot%% *}"
    expected_manifest="${snapshot#* }"
    disk_hash="${expected_manifest##* }"
    codesign --verify --strict "$app"
    require_same_release
    disk_uuid="$(dwarfdump --uuid "$exe" | awk 'NR==1{print toupper($2)}')"
    {
        echo "disk_uuid $disk_uuid"
        echo "disk_sha256 $disk_hash"
        echo "pid_before_rebuild ${previous_pid:-none}"
        find "$app" -type f -exec stat -f '%z' {} + | awk '{s+=$1} END{ print "bundle_bytes",s }'
    } >>"$out/environment.txt"

    swiftc "${flags[@]}" "$diag/Measurement.swift" "$diag/Idle.swift" -o "$work/idle"
    if [[ "$mode" == --baseline || "$mode" == --full ]]; then
        make_bundle Empty "$diag/Control.swift"
        make_bundle Status -D STATUS "$diag/Control.swift"
        make_bundle Text -D STATUS -D TEXT "$diag/Control.swift"
        for tag in Empty Status Text; do
            measure_idle "$tag" "$work/$tag.app/Contents/MacOS/HoverNib" 5 1
        done
        measure_idle Release "$exe" 5 1
    else
        measure_idle Release "$exe" 3 0
    fi
fi

sources=()
for file in Sources/HoverNib/*.swift; do
    [[ "$file" == */main.swift ]] || sources+=("$file")
done
sources+=(Scripts/Probe.swift "$diag/"{DesktopSafety,Load,Resources,Measurement}.swift)
if (( ${#scenarios[@]} )); then
    compare_scenarios
    exit 0
fi
case "$mode" in
    quick|--stress|--soak|--full)
        make_bundle Isolated -D ISOLATED "${sources[@]}"
        if [[ "$mode" == --full || "$mode" == --soak ]]; then
            run_probe Isolated Cycles 300 --soak --profile
            run_probe Isolated Load 1 --heavy --profile
        elif [[ "$mode" == --stress ]]; then
            run_probe Isolated Cycles 300
            run_probe Isolated Load 1 --heavy
        else
            run_probe Isolated Cycles 100
        fi
        ;;
    --live|--live-soak)
        echo "即将显示真实标注浮层，有输入立即退出。仅在无人操作的桌面运行。"
        make_bundle Live "${sources[@]}"
        if [[ "$mode" == --live-soak ]]; then run_probe Live Live 1 --soak
        else run_probe Live Live 12; fi
        ;;
esac
