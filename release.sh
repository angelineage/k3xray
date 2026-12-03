#!/usr/bin/env bash
# k3xray 一键发布脚本（参照 k3clash-plugin/release.sh）
#
#   ./release.sh                 # 发布 CHANGELOG 中最新版本
#   ./release.sh 0.5.6           # 指定版本
#   ./release.sh --dry-run       # 只检查已有 Release 与附件，不创建/不上传
#
# 前置：~/.curlrc 含 ssl-no-revoke；git credential helper 里有 github.com 的 PAT；
#       core.sshCommand 走 K3 SOCKS 隧道（push 用，本脚本只管 Release）。

set -euo pipefail
cd "$(dirname "$0")"
export PYTHONIOENCODING=utf-8

# PROXY 显式置空（PROXY=""）表示本机直连 GitHub；未设置时走默认代理
PROXY="${PROXY-socks5h://192.168.50.1:7890}"
OWNER="${OWNER:-angelineage}"
REPO="${REPO:-k3xray}"
DRY_RUN=0
VER_ARG=""

for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) echo "未知选项: $arg" >&2; exit 1 ;;
        *) [ -z "$VER_ARG" ] || { echo "只能指定一个版本" >&2; exit 1; }; VER_ARG="$arg" ;;
    esac
done

VER="${VER_ARG:-$(grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' CHANGELOG.txt | tail -1)}"
TAG="v$VER"
PKG="k3xray-offline-install-$VER.tar.gz"
TARBALL="dist/$PKG"

echo "==> 发布目标 $OWNER/$REPO $TAG"
[ -f "$TARBALL" ] || { echo "缺少安装包: $TARBALL" >&2; exit 1; }
grep -q "$VER" CHANGELOG.txt || { echo "CHANGELOG 里没有 $VER" >&2; exit 1; }

# token 来源优先级：GITHUB_TOKEN 环境变量 → git credential helper。
# GCM 在部分控制台弹账号选择/确认时可能崩溃（「字符串绑定无效」），用环境变量绕过。
TOKEN="${GITHUB_TOKEN:-}"
if [ -z "$TOKEN" ]; then
    TOKEN="$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null \
             | awk -F= '/^password=/{print substr($0,10)}')"
fi
[ -n "$TOKEN" ] || { echo "拿不到 GitHub token（设置 GITHUB_TOKEN，或检查 git credential helper）" >&2; exit 1; }
trap 'unset TOKEN' EXIT

api() { curl -sS --ssl-no-revoke -m 40 -x "$PROXY" -H "Authorization: token $TOKEN" "$@"; }
json_id() { python -c 'import sys,json; d=json.loads(sys.stdin.buffer.read().decode("utf-8","replace")); print(d.get("id",""))'; }

# 发行说明：从 CHANGELOG 取对应 M 段落。
# JSON 必须经文件传给 curl——Windows Python 往管道写会把 \n 转成 \r\n，
# 命令替换剥掉 \n 后残留尾部 \r，GitHub 的 JSON 解析器会报
# 400 "Problems parsing JSON"（本地 json.loads 宽容、看不出来）。
BODY_FILE="dist/.release-body.json"
python - "$VER" "$BODY_FILE" <<'PY'
import sys, json, re
ver, path = sys.argv[1], sys.argv[2]
lines = open("CHANGELOG.txt", encoding="utf-8").read().splitlines()
start = next((i for i, l in enumerate(lines) if ver in l and l.startswith("M")), None)
if start is None:
    notes = "见仓库 CHANGELOG.txt"
else:
    end = next((i for i in range(start + 1, len(lines)) if re.match(r'^M\d+\s', lines[i])), len(lines))
    notes = "\n".join(lines[start + 1:end]).strip()
body = ("## K3 Xray %s\n\nKoolshare 梅林（RT-AC3100 / K3，armv7l）Xray 插件。\n\n"
        "### 本版变更\n%s\n\n"
        "### 安装\n软件中心 → 离线安装 → 上传 `%s`。\n安装保留已有节点、订阅与规则快照。\n\n"
        "### 说明\n- 端口 10082~10087 为内部端口，客户端只需填 SOCKS 端口 7890\n"
        "- 与 K3 Clash 互斥：冲突插件运行时总开关置灰\n") % (ver, notes, "k3xray-offline-install-" + ver + ".tar.gz")
payload = {"tag_name": "v" + ver, "name": "v" + ver, "body": body,
           "draft": False, "prerelease": False}
with open(path, "w", encoding="utf-8", newline="\n") as f:
    json.dump(payload, f, ensure_ascii=False)
PY
# 发送前严格校验（尾部杂质也算失败）
python - "$BODY_FILE" <<'PY'
import json, sys
raw = open(sys.argv[1], "rb").read().decode("utf-8").strip()
json.loads(raw)
PY
echo "  发行说明 JSON 已生成并校验：$BODY_FILE"

REL=$(api "https://api.github.com/repos/$OWNER/$REPO/releases/tags/$TAG")
RID=$(printf '%s' "$REL" | json_id 2>/dev/null || true)
if [ -z "$RID" ]; then
    if [ "$DRY_RUN" = 1 ]; then
        echo "  DRY-RUN: 将创建 Release $TAG"
        exit 0
    fi
    REL=$(api -H 'Content-Type: application/json' --data-binary @"$BODY_FILE" \
          "https://api.github.com/repos/$OWNER/$REPO/releases")
    RID=$(printf '%s' "$REL" | json_id 2>/dev/null || true)
    [ -n "$RID" ] || { echo "创建 Release 失败: $(printf '%s' "$REL" | head -c 200)" >&2; exit 1; }
    echo "  Release 已创建 (id=$RID)"
else
    echo "  复用已有 Release (id=$RID)"
fi

AID=$(api "https://api.github.com/repos/$OWNER/$REPO/releases/$RID/assets" \
      | python -c '
import sys, json
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
print(next((a["id"] for a in d if a.get("name") == "'"$PKG"'"), ""))
' 2>/dev/null || true)
if [ -n "$AID" ]; then
    if [ "$DRY_RUN" = 1 ]; then
        echo "  DRY-RUN: 将替换同名附件 $PKG"
        exit 0
    fi
    api -X DELETE "https://api.github.com/repos/$OWNER/$REPO/releases/$RID/assets/$AID" >/dev/null
    echo "  已删除旧附件"
fi
[ "$DRY_RUN" = 1 ] && { echo "  DRY-RUN: 将上传 $TARBALL"; exit 0; }

UP=$(curl -sS --ssl-no-revoke -m 300 -x "$PROXY" -H "Authorization: token $TOKEN" \
     -H 'Content-Type: application/gzip' --data-binary "@$TARBALL" \
     "https://uploads.github.com/repos/$OWNER/$REPO/releases/$RID/assets?name=$PKG")
printf '%s' "$UP" | python -c '
import sys, json
d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
if "message" in d and "browser_download_url" not in d:
    print("  ✗ 上传失败:", d["message"]); raise SystemExit(1)
print("  ✓ 附件:", d.get("name"), d.get("size"), "bytes")
print("  ✓", d.get("browser_download_url"))
' || { echo "附件上传失败" >&2; exit 1; }
unset TOKEN

echo "==> 发布完成"
echo "  Release: https://github.com/$OWNER/$REPO/releases/tag/$TAG"
echo "  sha256: $(sha256sum "$TARBALL" | cut -d' ' -f1)"
