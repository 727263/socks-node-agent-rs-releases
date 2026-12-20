#!/usr/bin/env bash
# 自包含的公开安装入口。版本与校验值由打包程序生成。
set -euo pipefail

main() {
  local version='2.0.0' repo='727263/socks-node-agent-rs-releases'
  local arch expected pkg verify=0 cmd
  case "${1:-}" in
    --help|-h)
      echo "SOCKS5 节点 v$version"
      echo "安装或更新    bash install.sh [--kernel official|xui]"
      echo "仅下载并校验  bash install.sh --verify"
      echo "全新安装默认创建机器人 1，端口 20000 至 30000，管理端口 9100。"
      return ;;
    --verify) verify=1; shift; [[ $# -eq 0 ]] || { echo "--verify 请单独使用" >&2; exit 2; } ;;
  esac
  [[ "$(uname -s)" == Linux ]] || { echo "仅支持 Linux" >&2; exit 1; }
  if (( !verify )); then
    [[ "$(id -u)" == 0 ]] || { echo "请以 root 身份运行" >&2; exit 1; }
    command -v systemctl >/dev/null || { echo "需要 systemd 服务管理器" >&2; exit 1; }
  fi
  case "$(uname -m)" in
    x86_64) arch=x86_64; expected='94009016958560754885ce7fe7b5407583ca7236e7ab041357d42dbac9fe37e1' ;;
    aarch64) arch=aarch64; expected='fd7f868a20da22d96c67dfe17f7f6bf793358b628f1508e5b79482c0277fe059' ;;
    *) echo "请使用 AMD64 或 ARM64 Linux 服务器" >&2; exit 1 ;;
  esac
  for cmd in curl tar gzip sha256sum mktemp; do
    command -v "$cmd" >/dev/null || { echo "系统缺少 $cmd，请安装后重试" >&2; exit 1; }
  done
  pkg="socks-node-agent-rs-linux-$arch.tar.gz"
  work="$(mktemp -d)"
  trap 'rm -rf -- "$work"' EXIT
  cd "$work"
  echo "正在下载 SOCKS5 节点 v$version（$arch）"
  curl -q -fsSL --proto '=https' --retry 2 --connect-timeout 15 --max-time 120 \
    "https://github.com/$repo/releases/download/v$version/$pkg" -o "$pkg"
  printf '%s  %s\n' "$expected" "$pkg" | sha256sum -c - || { echo "安装包校验失败，已停止" >&2; exit 1; }
  tar -xzf "$pkg" socks-node-agent VERSION install.sh ops.sh rollback.sh diagnose.sh uninstall.sh
  [[ "$(cat VERSION)" == "$version" ]] || { echo "版本不一致" >&2; exit 1; }
  for cmd in install.sh ops.sh rollback.sh diagnose.sh uninstall.sh; do bash -n "$cmd"; done
  if ((verify)); then
    echo "v$version 安装包和脚本校验通过，未安装或修改服务。"
    return
  fi
  bash "$work/install.sh" "$@"
}

main "$@"
