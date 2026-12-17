#!/usr/bin/env bash
# 把 pocket-harness-ohos 的本地工具链嫁接到 swai：
#   1) sources:  pocket/native/iec (IEC 执行核 + HAR) + pocket/native/terminal (libvterm + terminal_napi)
#   2) runtime:  从 pocket-harness-ohos 发布 HAP 里提取预编译命令库 (libs/arm64-v8a/*.so)
#                与 rawfile 运行时 (rawfile/tools/...)
#   3) config:   entry/oh-package.json5 增加 libiec_server(HAR) 本地依赖
# 在 GitHub Actions 里跑（runner 拉 GitHub 资源稳定）。
set -euo pipefail

PHO_TAG="${PHO_TAG:-v0.2.2.1}"
PHO_REPO="https://github.com/snoworwind/pocket-harness-ohos.git"
PHO_DIR="${PHO_DIR:-/tmp/pho}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "[graft] swai root: $ROOT  pho tag: $PHO_TAG"

# 1) sources
if [ -d "$PHO_DIR/.git" ]; then
  git -C "$PHO_DIR" fetch --depth 1 origin "refs/tags/$PHO_TAG:refs/tags/$PHO_TAG" || true
  git -C "$PHO_DIR" checkout -q "$PHO_TAG"
else
  git clone --depth 1 --branch "$PHO_TAG" "$PHO_REPO" "$PHO_DIR"
fi
mkdir -p pocket/native
rm -rf pocket/native/iec pocket/native/terminal
cp -a "$PHO_DIR/native/iec" pocket/native/iec
cp -a "$PHO_DIR/native/terminal" pocket/native/terminal
echo "[graft] copied sources: $(find pocket/native -type f | wc -l) files"

# 2) runtime from release HAP
HAP="/tmp/pho_release.hap"
if [ ! -s "$HAP" ]; then
  ver="${PHO_TAG#v}"
  curl -fL --retry 4 --retry-all-errors -o "$HAP" \
    "https://github.com/snoworwind/pocket-harness-ohos/releases/download/${PHO_TAG}/PocketHarness-${ver}-arm64-unsigned.hap"
fi
echo "[graft] release HAP: $(stat -c%s "$HAP") bytes"
rm -rf /tmp/pho_unzip && mkdir -p /tmp/pho_unzip
unzip -q "$HAP" -d /tmp/pho_unzip
echo "[graft] HAP top-level:"; ls /tmp/pho_unzip | head -20

mkdir -p entry/libs/arm64-v8a
nso=0
while IFS= read -r f; do
  base="$(basename "$f")"
  # 这三个由 HAR(libiec_server) 从源码编出，不能再拷一份（会报 Duplicated files in module entry）
  case "$base" in
    libiec_server.so|libdsh_terminal.so|libncploader.so) continue ;;
    # swai 自己的 libnode.so 由 tools/fetch_deps.mjs 下载（deps.json 校验 sha256），
    # pocket 工具链的 node 库改名为 libpocket_node.so，避免同名覆盖
    libnode.so) base="libpocket_node.so" ;;
  esac
  cp -v "$f" "entry/libs/arm64-v8a/$base" >/dev/null
  nso=$((nso+1))
done < <(find /tmp/pho_unzip -type f -path '*/libs/arm64-v8a/*' | sort)
echo "[graft] copied $nso files into entry/libs/arm64-v8a"

# rawfile runtime: 把 HAP 里的 rawfile 目录全部并入 swai 的 rawfile (取第一个找到的)
RF="$(find /tmp/pho_unzip -type d -name rawfile | head -1 || true)"
if [ -n "$RF" ] && [ -d "$RF/tools" ]; then
  mkdir -p entry/src/main/resources/rawfile/tools
  cp -a "$RF/tools/." entry/src/main/resources/rawfile/tools/
  echo "[graft] merged rawfile tools from $RF: $(du -sh entry/src/main/resources/rawfile/tools | cut -f1)"
  ls entry/src/main/resources/rawfile/tools | head -20
  # 清单里的 libnode.so 指向改名的 libpocket_node.so
  python3 - <<'PYM'
p = 'entry/src/main/resources/rawfile/tools/runtime-manifest.json'
s = open(p, encoding='utf-8').read()
n = s.count('"libnode.so"')
if n:
    s = s.replace('"libnode.so"', '"libpocket_node.so"')
    open(p, 'w', encoding='utf-8').write(s)
print('[graft] patched runtime-manifest.json libnode.so -> libpocket_node.so:', n)
PYM
else
  echo "[graft] ⚠️ no rawfile/tools dir in HAP"; find /tmp/pho_unzip -maxdepth 3 -type d | head -30
fi

# rawfile/harmony: node 预加载补丁(fetch-polyfill.cjs / runtime-preload.cjs)、openssl.cnf、extra-ca.pem
# 这些被 LocalToolchain 落盘到运行时目录，NODE_OPTIONS / OPENSSL_CONF 依赖它们
if [ -n "$RF" ] && [ -d "$RF/harmony" ]; then
  mkdir -p entry/src/main/resources/rawfile/harmony
  cp -a "$RF/harmony/." entry/src/main/resources/rawfile/harmony/
  echo "[graft] merged rawfile/harmony: $(ls entry/src/main/resources/rawfile/harmony | tr '\n' ' ')"
fi
# rawfile/agents: 内置 AGENTS.md 与技能（不覆盖 swai 已有的同名文件）
if [ -n "$RF" ] && [ -d "$RF/agents" ]; then
  mkdir -p entry/src/main/resources/rawfile/agents
  cp -an "$RF/agents/." entry/src/main/resources/rawfile/agents/ 2>/dev/null || true
  echo "[graft] merged rawfile/agents (no-clobber)"
fi

# 3) HAR dependency (idempotent)
python3 - <<'PY'
import json
p = 'entry/oh-package.json5'
s = open(p, encoding='utf-8').read()
dep = '"iec": "file:../pocket/native/iec/platform/ohos/har"'
if "'iec'" not in s and 'libiec_server' not in s:
    s = s.replace('"dependencies": {', '"dependencies": {\n    ' + dep + ',', 1)
    open(p, 'w', encoding='utf-8').write(s)
    print('[graft] added iec HAR dep to entry/oh-package.json5')
else:
    print('[graft] iec HAR dep already present')
PY

# 4) 根 build-profile.json5 增加 iec 模块 (HAR 必须作为 module 注册才能被 ohmUrl 解析)
python3 - <<'PY2'
import re
p = 'build-profile.json5'
s = open(p, encoding='utf-8').read()
if '"iec"' not in s:
    idx = s.rindex(']')
    entry = ',\n    {\n      "name": "iec",\n      "srcPath": "./pocket/native/iec/platform/ohos/har"\n    }\n  '
    s = s[:idx].rstrip() + entry + s[idx:]
    open(p, 'w', encoding='utf-8').write(s)
    print('[graft] registered iec module in build-profile.json5')
else:
    print('[graft] iec module already registered')
PY2

# 5) 校验：runtime-manifest.json 里每个命令的 library 都要能在 entry/libs/arm64-v8a 找到；
#    解包所需的 rawfile 归档/补丁也必须齐。缺任何一个直接失败，不进打包。
python3 - <<'PYV'
import json, os, sys
libs = set(os.listdir('entry/libs/arm64-v8a'))
m = json.load(open('entry/src/main/resources/rawfile/tools/runtime-manifest.json', encoding='utf-8'))
need = sorted(set(c['library'] for c in m['commands']))
missing = [x for x in need if x not in libs]
print('[graft] manifest libraries:', len(need), 'missing:', missing)
rf = 'entry/src/main/resources/rawfile'
must = ['tools/official-engine.tar.gz', 'tools/npm.tar.gz', 'tools/python-stdlib.tar', 'tools/vim-runtime.tar.gz',
        'harmony/runtime-preload.cjs', 'harmony/fetch-polyfill.cjs', 'harmony/openssl.cnf']
missing_rf = [x for x in must if not os.path.exists(os.path.join(rf, x))]
print('[graft] rawfile missing:', missing_rf)
print('[graft] libnode.so present:', 'libnode.so' in libs, ' libpocket_node.so present:', 'libpocket_node.so' in libs)
if missing or missing_rf:
    sys.exit('[graft] placement check FAILED')
print('[graft] placement check OK')
PYV

echo "[graft] done"
