#!/usr/bin/env bash
# S5 Rust 卸载。所有操作在完整读取脚本后才开始，交互从 SSH 终端读取。
set -euo pipefail
umask 077

die() { printf '已停止  %s\n' "$*" >&2; exit 1; }
cancel() { echo '已取消，未更改节点。'; exit 0; }
ask() {
  printf '%s' "$1" >&2
  IFS= read -r reply <&3 || cancel
}
check_path() {
  [[ ! -L "$1" && "$(realpath -m -- "$1")" == "$1" ]] || die "路径异常或存在符号链接 $1"
}
# 仅删除本节点明确使用的文件，附加文件和挂载目录不递归清理。
remove_files() {
  local item
  for item in "$@"; do
    [[ -e "$item" || -L "$item" ]] || continue
    [[ -f "$item" || -L "$item" ]] || die "不是常规文件，请检查 $item"
    rm -f -- "$item"
  done
}
remove_empty() {
  local dir
  for dir in "$@"; do
    if [[ -d "$dir" ]]; then rmdir -- "$dir" 2>/dev/null || echo "保留非空或挂载目录 $dir"; fi
  done
}

readonly title='S5 Rust' service='socks-agent-rs' home='/opt/socks-agent-rs'
readonly unit="$service.service" unitfile="/etc/systemd/system/$service.service"
readonly data="$home/data"
installed=0
keep_unit=0
check_service() {
  local state
  state="$(systemctl show "$unit" -p LoadState -p FragmentPath -p ActiveState -p WorkingDirectory -p ExecStart)" ||
    grep -Fxq 'LoadState=not-found' <<<"$state" || die "无法确认 $unit 的状态，请检查 systemd"
  if [[ ! -e "$unitfile" && ! -L "$unitfile" ]]; then
    grep -Fxq 'LoadState=not-found' <<<"$state" && grep -Fxq 'ActiveState=inactive' <<<"$state" ||
      die "存在其他路径的服务或仍在运行的进程，请检查 $unit"
    installed=0
    return
  fi
  check_path "$unitfile"
  [[ -f "$unitfile" ]] && grep -Fxq "WorkingDirectory=$home" "$unitfile" &&
    grep -Fxq "ExecStart=$launch" "$unitfile" &&
    grep -Fxq "LoadState=loaded" <<<"$state" &&
    grep -Fxq "FragmentPath=$unitfile" <<<"$state" &&
    grep -Fxq "WorkingDirectory=$home" <<<"$state" &&
    grep -Fq "path=$exe " <<<"$state" && grep -Fq "argv[]=$launch " <<<"$state" || die "服务路径或启动命令不匹配，拒绝卸载 $unit"
  installed=1
}
check_layout() {
  local p
  for p in "$home" "$home/bin" "$data" "$config" "$exe"; do check_path "$p"; done
  check_service
  if [[ ! -e "$home" && "$installed" == 0 ]]; then
    echo "未发现 $title 的默认安装，未做更改。"
    exit 0
  fi
  [[ -f "$config" ]] || die "缺少节点配置 $config"
  if (( !installed )); then
    local other
    for other in /etc/systemd/system/*.service; do
      if [[ -f "$other" ]] && grep -Fxq "WorkingDirectory=$home" "$other"; then
        die "检测到自定义服务 $other，请先核对安装路径"
      fi
    done
  fi
  check_config
}

stop_node() {
  if (( installed )); then
    systemctl stop "$unit"
    local status
    status="$(systemctl show -p ActiveState --value "$unit")"
    [[ "$status" == inactive || "$status" == failed ]] || die "服务仍在运行，保留文件"
    systemctl disable "$unit"
  fi
  # 另有手工启动的实例时，不应在进程运行中移除文件。
  local process
  for process in /proc/[0-9]*/exe; do
    if [[ "$process" -ef "$exe" || "$process" -ef "$exe.bak" ]]; then
      die "仍有节点进程运行，请核对 $process 后再试，保留节点文件"
    fi
  done
  if (( installed && !keep_unit )); then
    remove_files "$unitfile"
    systemctl daemon-reload
  fi
}

legacy=0
if [[ -f "$home/agent.env" && ! -e "$home/config.yaml" ]]; then
  legacy=1
  readonly config="$home/agent.env" exe="$home/socks-node-agent"
else
  readonly config="$home/config.yaml" exe="$home/bin/socks-node-agent"
fi
readonly launch="$exe"
readonly xrfile=/usr/local/etc/xray/config.json
readonly drop=/etc/systemd/system/xray.service.d/99-socks-agent-rs.conf
stop_core=0
# 仅读取安装器生成的路径和服务名。绝不 source 配置文件。
setting() {
  local value
  if (( legacy )); then value="$(sed -n "s/^$1=//p" "$config")"
  else value="$(sed -n "s/^$1:[[:space:]]*//p" "$config")"
  fi
  case "$value" in
    \"*\"|\'*\') value="${value:1:-1}" ;;
  esac
  printf '%s' "$value"
}
check_config() {
  [[ "$(setting AGENT_SERVICE)" == "$service" && "$(setting AGENT_HOME)" == "$home" &&
     "$(setting AGENT_DATA_DIR)" == "$data" ]] || die "配置中的节点名称、目录或数据路径不匹配"
  [[ ! -L "$data/disabled.service" && ! -L "$data/upgrade.lock" ]] || die "服务备份或锁文件异常"
  if (( legacy && installed )); then
    grep -Fxq "EnvironmentFile=$config" "$unitfile" || die '旧版服务配置文件路径异常'
  fi
  if systemctl is-active --quiet socks-agent-rs-upgrade.service; then die '节点正在升级，请稍后再试'; fi
}
dedicated_core() {
  [[ "$(setting XRAY_SERVICE)" == xray && "$(setting XRAY_CONFIG)" == "$xrfile" &&
     -f "$xrfile" && ! -L "$xrfile" && -f "$drop" && ! -L "$drop" &&
     ! -f "$home/rolled-back" && ! -f "$data/rolled-back" ]] || return 1
  grep -q '^# socks-agent install.sh:' "$drop" || return 1
  systemctl is-active --quiet socks-agent.service && return 1
  local start
  start="$(systemctl show xray.service -p ExecStart --value)" || return 1
  [[ "$start" == *"path=$(setting XRAY_BIN) "* && "$start" == *" $xrfile "* ]] || return 1
  grep -Fq '"HandlerService"' "$xrfile" && grep -Fq '"StatsService"' "$xrfile" &&
    grep -Fq '"dokodemo-door"' "$xrfile" && grep -Fq '"outboundTag":"block"' "$xrfile"
}
choose_core() {
  if dedicated_core; then
    echo '检测到独立的 xray.service。其他业务共用此内核时请直接回车保留。'
    if [[ "$mode" == 2 ]]; then
      echo "如确认专用，还将清除含代理凭据的 $xrfile 和本节点的 Xray 服务参数。"
    fi
    ask '仅当 Xray 专供本节点使用时输入 XRAY 同时停用，回车保留  '
    case "$reply" in
      XRAY) stop_core=1 ;;
      '') ;;
      *) cancel ;;
    esac
  fi
  if (( !stop_core )); then
    echo '将保留独立 Xray 服务及配置，原代理可能继续可用，内核配置仍可能含有密钥。'
  fi
}
uninstall_node() {
  if [[ -d "$data" ]]; then
    command -v flock >/dev/null || die "请安装 util-linux 后重试"
    exec 4>>"$data/upgrade.lock"
    flock -n 4 || die '升级或卸载正在进行中'
  fi
  if (( stop_core )); then
    dedicated_core || die 'Xray 配置发生变化，取消操作'
    check_path "$xrfile"
    check_path "$drop"
  fi
  if [[ "$mode" == 1 && "$installed" == 1 ]]; then
    if (( legacy )); then
      # 2.1 的迁移器直接读取旧服务文件，disabled.service 只支持新版目录。
      keep_unit=1
    else
      [[ -d "$data" && ! -d "$data/disabled.service" ]] || die '服务备份路径异常，无法保留重装所需的文件'
      install -m600 "$unitfile" "$data/disabled.service"
    fi
  fi
  stop_node
  if (( stop_core )); then
    systemctl disable --now xray.service
    [[ "$(systemctl show xray.service -p ActiveState --value)" =~ ^(inactive|failed)$ ]] ||
      die 'Xray 尚未停止，保留数据'
    if [[ "$mode" == 2 ]]; then
      remove_files "$xrfile" "$drop"
      systemctl daemon-reload
    fi
    echo '已停用专用 Xray 服务。'
  fi
  if [[ "$mode" == 1 ]]; then
    if (( keep_unit )); then echo "已停止并禁用旧版服务，保留 $unitfile 供安装器迁移。"
    else echo "已卸载 $title 服务。"; fi
    echo "配置、数据和重装所需的程序保留在 $home/。"
    return
  fi
  local f suffix
  for f in socks-node-agent ops.sh rollback.sh uninstall.sh diagnose.sh agent.env VERSION; do
    remove_files "$home/$f" "$home/$f.prev" "$home/$f.next"
  done
  remove_files "$home/bin/socks-node-agent" "$home/bin/socks-node-agent.bak" "$home/config.yaml" "$home/config.yaml.next"
  for f in node-rs.db agent.db; do
    for suffix in '' -shm -wal -journal; do remove_files "$data/$f$suffix"; done
  done
  for f in legacy.path xray.before-rust xray-rs.conf.saved rolled-back migration.failed; do
    remove_files "$home/$f" "$data/$f"
  done
  remove_files "$data"/{disabled.service,upgrade.lock,settings.json,SHARED_SOCKS.txt,firewall-ips,v2-config.backup,v2-config.previous,tls.crt,tls.key}
  remove_empty "$home/bin" "$data" "$home"
  echo '已清除 S5 Rust 节点程序、配置、账号和数据库。旧 Python 节点和外部内核程序保留。'
}

main() {
  case "${1:-}" in
    -h|--help) echo "用法  bash uninstall.sh [--dry-run]  仅处理 $title 默认安装，--dry-run 只检查。"; return ;;
    ''|--dry-run) ;;
    *) die "不支持此参数，请使用 --help" ;;
  esac
  (( $# <= 1 )) || die "参数过多"
  [[ "$(uname -s)" == Linux && "$(id -u)" == 0 ]] || die "请在 Linux 服务器上以 root 运行"
  check_layout
  printf '\n%s 节点卸载\n服务  %s\n目录  %s\n' "$title" "$unit" "$home"
  if (( !installed )); then echo '服务已移除，仅检测到本地文件。'; fi
  echo '卸载会影响本节点接入的所有机器人。不会修改防火墙、限速规则或云安全组。'
  echo '保留模式会留下重装所需的程序和配置，旧 Python 节点始终保留。'
  if (( legacy )); then echo 'v2.0.0 保留模式将停用服务并保留旧服务文件，供重装时升级。'; fi
  if dedicated_core; then echo '可选择同时停用专用 Xray。保留它时，原代理可能继续可用。'
  else echo '未识别到可单独处理的专用 Xray，外部内核及其配置将保留，原代理可能继续可用。'; fi
  if [[ "${1:-}" == --dry-run ]]; then echo '检查完成，未执行卸载。'; return; fi
  if ! { exec 3</dev/tty; } 2>/dev/null; then die "需要交互终端，请通过 SSH 登录后运行"; fi
  printf '\n  1) 卸载并保留配置和用户数据（默认）\n  2) 卸载并永久删除本节点配置和用户数据\n  0) 取消\n\n'
  ask '请选择 [1]  '
  case "$reply" in
    1|'') mode=1 ;;
    2) mode=2 ;;
    *) cancel ;;
  esac
  choose_core
  if [[ "$mode" == 2 ]]; then
    echo "即将永久删除 $title 的所有本地机器人配置、访问令牌、代理账号、密钥和流量记录。"
    ask '此操作不可撤销，请输入大写 DELETE 确认，其他输入取消  '
    [[ "$reply" == DELETE ]] || cancel
  fi
  # 交互期间可能进行了升级或更换了服务，停服前再次核对。
  local was_installed="$installed"
  check_layout
  [[ "$installed" == "$was_installed" ]] || die "服务状态已改变，请重新运行脚本"
  uninstall_node
}

main "$@"
