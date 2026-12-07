#!/usr/bin/env bash
# 版本号抢占（claim）与落地（land）—— 多会话 / 多 Agent 并行时避免抢同一个 tag。
#
# 用法：
#   ./scripts/version-claim.sh claim v1.2.3 --topic "主题一句话"   # 抢号，成功即登记进注册表
#   ./scripts/version-claim.sh claim v1.2.3 --docs --topic "…"     # 抢「纯文档号段」的号（tag 为 docs-v1.2.3）
#   ./scripts/version-claim.sh claim v1.2.3 --if-free --topic "…"  # 只在这个号空着时才抢，否则自动取下一个
#   ./scripts/version-claim.sh next                                 # 只看下一个可用的功能号，不占
#   ./scripts/version-claim.sh next --docs                          # 只看下一个可用的文档号
#   ./scripts/version-claim.sh land v1.2.3                          # 落地：标记 landed 并写入 tag 提交（记 HEAD）
#   ./scripts/version-claim.sh land docs-v1.2.3                     # 文档号段落地（唯一键就是 tag 名）
#   ./scripts/version-claim.sh land v1.2.3 --at v1.2.3              # 已经先打了 tag：把登记改到 tag 指向的提交
#   ./scripts/version-claim.sh release v1.2.3                       # 弃号：标 aborted，号仍永久作废
#   ./scripts/version-claim.sh check                                # 校验注册表与 git tag 是否一致
#   ./scripts/version-claim.sh list                                 # 列出注册表全部占用
#
# 两个号段：功能 `vX.Y.Z` 与纯文档 `docs-vX.Y.Z` **各自独立计数，互不占用对方的号**。
# 唯一键是「号段 + 版本」的组合，渲染成 tag 名（`v1.2.5` / `docs-v1.2.5`）——
# 所以两个号段的同名版本可以同时存在。
#
# 为什么需要它：
#   tag 是全局唯一的，但"想到用哪个号"是各会话独立决定的。两个并行会话各自决定
#   v1.2.3，第二个必然撞 tag——而撞的时候往往代码已经写完、文档已归档，返工代价最大。
#   所以把"占号"提前到动工之前，并把抢占结果推到共享远端：谁先推上去谁拿到号。
#
# 为什么不用 worktree 解决：
#   worktree 只隔离工作区与索引，**refs 是共享的**（同一个 .git）。实测：A worktree
#   建了 tag，B worktree 立刻可见并报 "already exists"。worktree 能让两个会话互不
#   干扰地改文件，但挡不住它们占同一个号。真正的仲裁点是"先登记并推送到共享远端"。
#
# 竞态怎么保证：
#   不 checkout、不动工作区，用临时 index 构造一个"只改注册表一个文件"的提交，
#   再 push 到远端主分支。push 的 non-fast-forward 检查就是 CAS：基于同一父提交的
#   第二个推送会被拒，脚本据"rejected"重读远端、合并他人登记、重试。
#
# 退出码：0 成功；1 冲突/状态不符；2 参数错误。
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

REGISTRY="docs/versions/registry.md"
BRANCH="${VERSION_CLAIM_BRANCH:-main}"
REMOTE="${VERSION_CLAIM_REMOTE:-origin}"
MAX_TRY="${VERSION_CLAIM_RETRIES:-5}"

# SSH 卡死要有上界，否则一个挂起的 fetch 会让整条命令挂几分钟
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4}"

err()  { echo "error: $*" >&2; exit 2; }   # 参数/用法错误
die()  { echo "error: $*" >&2; exit 1; }   # 状态冲突
say()  { echo "  $*"; }
ok()   { echo "  ✓ $*"; }

usage() { awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "${BASH_SOURCE[0]}"; }

# ---------------------------------------------------------------- 注册表读写
# 注册表是一张 Markdown 表格，每行一次占号：
#   | 版本 | 号段 | 状态 | 主题 | 负责人 | 占号时间 | tag 提交 |
# 状态：claimed（开发中）/ landed（已打 tag）/ aborted（弃号，号仍作废）
#
# 号段（section）与版本号（version）是**两个独立的维度**：
#   版本列存 `v1.2.5`，号段列存 `v` 或 `docs-v`。
# 唯一键是二者的组合，渲染成 tag 名：
#   号段=v      + 版本=v1.2.5 → v1.2.5
#   号段=docs-v + 版本=v1.2.5 → docs-v1.2.5
# 所以 v1.2.5 与 docs-v1.2.5 可以**同时存在**，这正是模板
# `versions/registry.md` §二「两个号段各自独立计数，互不占用对方的号」的含义。
#
# 早期实现只用版本号当唯一键：docs 行在表里看不出与功能行的区别（版本列一样），
# `docs-v1.2.5` 想占 `v1.2.5` 会被判"已被占用"，而 land 之后 check 又找不到
# `refs/tags/v1.2.5` —— 唯一键设计错了，两个号段机制等于不存在。
VERSION_RE='^v?[0-9]+\.[0-9]+\.[0-9]+$'
DOCS_VER_RE='^docs-v[0-9]+\.[0-9]+\.[0-9]+$'

# 由号段与版本拼出唯一键（也就是 tag 名）
key_of() {
  local section="$1" ver="$2"
  ver="v${ver#v}"
  if [ "$section" = "docs-v" ]; then printf 'docs-%s' "$ver"; else printf '%s' "$ver"; fi
}

# 把唯一键（可能是 `docs-v1.2.5`）拆成纯版本 `1.2.5`。
# registry_versions 返回的是 tag 名形式，算下一个号时必须先剥掉 docs- 前缀，
# 否则 `docs-v1.2.5` 会被当成 major=docs 而算出垃圾号。
_strip_key() {
  local k="$1"
  k="${k#docs-}"
  printf '%s' "${k#v}"
}

# 版本号排序键（用于算下一个号）：补齐到 5 位，避免字符串比较出 10 < 9
vkey() {
  local v="$1"
  v="${v#v}"
  printf '%03d%03d%03d' "$(echo "$v" | cut -d. -f1)" "$(echo "$v" | cut -d. -f2)" "$(echo "$v" | cut -d. -f3)"
}

# 读取注册表里"已用过的唯一键"，每行一个（`v1.2.5` 或 `docs-v1.2.5`）。
#
# 唯一键由「版本列 + 号段列」拼成，不是版本列本身——否则两个号段会被当成一个池子。
# 号段列取到非 `v`/`docs-v` 的值时（手工写错、列错位）按 `v` 处理并留给 check 报，
# 这里不静默丢弃：丢掉一行等于放它再被占一次。
registry_versions() {
  local text="$1"
  printf '%s\n' "$text" \
    | awk -F'|' '
        /^[[:space:]]*\|/ {
          v = $2; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
          s = $3; gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
          if (v ~ /^v?[0-9]+\.[0-9]+\.[0-9]+$/) {
            if (s == "docs-v") print "docs-" v
            else print v
          }
        }' \
    | sort -u
}

# 取某唯一键在注册表里的状态（claimed/landed/aborted）；没有则输出空。
# $2 接受 `v1.2.5` / `docs-v1.2.5` 两种写法（tag 名形式）。
registry_status() {
  local text="$1" want="$2"
  printf '%s\n' "$text" \
    | awk -F'|' -v want="$want" '
        /^[[:space:]]*\|/ {
          v = $2; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
          s = $3; gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
          key = (s == "docs-v") ? "docs-" v : v
          if (key == want) { st = $4; gsub(/^[[:space:]]+|[[:space:]]+$/, "", st); print st; exit }
        }'
}

# 取某唯一键在注册表里的完整行号（用于原地改写状态）
registry_line_no() {
  local text="$1" want="$2"
  printf '%s\n' "$text" | awk -F'|' -v want="$want" '
    /^[[:space:]]*\|/ {
      v = $2; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      s = $3; gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
      key = (s == "docs-v") ? "docs-" v : v
      if (key == want) { print NR; exit }
    }'
}

# 把注册表里某版本的状态列改成 $3
registry_set_status() {
  local text="$1" want="$2" newst="$3" ln
  ln="$(registry_line_no "$text" "$want")"
  [ -n "$ln" ] || die "注册表里找不到 ${want}"
  # 只替换第 4 个字段的内容，保留原来的 | 分隔符与缩进。
  # 早期实现用赋值重建字段，连分隔符一起丢了，
  # 整行变成没有竖线的纯文本，表格被破坏、后续解析全废。
  printf '%s\n' "$text" | awk -v ln="$ln" -v newst="$newst" '
    NR == ln {
      # awk 用竖线作分隔符时字段编号：f[1] 为空（行首竖线），f[2]=版本 f[3]=号段 f[4]=状态 f[5]=主题
      # f[6]=负责人 f[7]=占号时间 f[8]=tag 提交，f[9] 为行尾竖线之后（空）
      n = split($0, f, "|")
      if (n >= 8) {
        lead = f[4]; sub(/[^[:space:]].*$/, "", lead)   # 保留状态列原有的前导空白
        trail = f[4]; sub(/^.*[^[:space:]]/, "", trail) # 保留尾部空白
        f[4] = lead newst trail
        line = f[1]
        for (i = 2; i <= n; i++) line = line "|" f[i]
        print line
        next
      }
    }
    { print }
  '
}

# 在注册表表格末尾追加一行。表格最后一行是数据行时直接跟；否则先补表头。
# 若表格里还残留模板的 TODO 占位行（| <!-- TODO: vX.Y.Z --> | ...），用它替换掉——
# 否则第一行真实数据会排在占位行后面，看起来像是占位行也占了一个号。
registry_append() {
  local text="$1" row="$2"
  # 必须锚定到「占用表」：表头含「占号时间」的那一张。
  # 早期实现找"文档里最后一个表格行"，结果把新行追加到了文末的『推荐姿势表』后面
  # （第 80 行），占用表根本没更新——list/check 读不到，等于没占号。
  printf '%s\n' "$text" | awk -v row="$row" '
    { lines[NR] = $0 }

    END {
      hdr = 0
      for (i = 1; i <= NR; i++) {
        if (lines[i] ~ /^[[:space:]]*\|/ && lines[i] ~ /占号时间/) { hdr = i; break }
      }

      if (hdr == 0) {
        # 没有占用表：文末补一张
        for (i = 1; i <= NR; i++) print lines[i]
        print ""
        print "| 版本 | 号段 | 状态 | 主题 | 负责人 | 占号时间 | tag 提交 |"
        print "|---|---|---|---|---|---|---|"
        print row
        exit
      }

      # 从表头往下找这张表的数据行区间：[hdr, tblend]
      tblend = hdr
      for (i = hdr + 1; i <= NR; i++) {
        if (lines[i] ~ /^[[:space:]]*\|/) tblend = i
        else break
      }

      # 表内若有模板 TODO 占位行，就地替换
      todo = 0
      for (i = hdr; i <= tblend; i++) {
        if (lines[i] ~ /<!--[[:space:]]*TODO/) { todo = i; break }
      }

      for (i = 1; i <= NR; i++) {
        if (i == todo) { print row; continue }
        print lines[i]
        if (i == tblend && todo == 0) print row
      }
    }
  '
}

# ---------------------------------------------------------------- git 工具
# 远端当前的分支提交。拿不到就报错——没有共享远端就没有仲裁，不能假装能抢。
#
# 关键：读到的 sha 必须先把对象 fetch 下来，否则后续 read-tree / show 会因
# "not a valid object" 失败。并发场景下这个洞很致命：A 刚推了新提交，B 从
# ls-remote 拿到新 sha 但本地没有该对象，于是每次都失败、盲重试到上限，
# 表现为"并发太密集"——实际是缺一句 fetch。
remote_head() {
  local out sha
  out="$(git ls-remote "$REMOTE" "refs/heads/${BRANCH}" 2>/dev/null || true)"
  sha="$(printf '%s' "$out" | awk '{ print $1; exit }')"
  [ -n "$sha" ] || return 0
  # 对象不在本地就抓下来（--depth 1 足够：我们只需要 tip 的树）
  if ! git cat-file -e "${sha}^{commit}" 2>/dev/null; then
    git fetch -q "$REMOTE" "+refs/heads/${BRANCH}:refs/remotes/${REMOTE}/${BRANCH}" --depth 1 2>/dev/null \
      || git fetch -q "$REMOTE" "refs/heads/${BRANCH}" 2>/dev/null || true
  fi
  printf '%s' "$sha"
}

# 读远端某个文件的内容（不经工作区）。用 origin/<branch>:<path> 形式。
remote_file() {
  local rev="$1" path="$2"
  git show "${rev}:${path}" 2>/dev/null || true
}

# 确定提交身份；没配置时给个可用的默认（CI 与干净机器常见）
ensure_identity() {
  git config user.email >/dev/null 2>&1 || git config user.email "agent@localhost"
  git config user.name  >/dev/null 2>&1 || git config user.name  "agent"
}

# 构造一个「只改注册表」的提交，不碰工作区、不切分支。
# 原理：临时 index 从父提交读出整棵树，仅覆盖注册表这一个 blob，
# 再 commit-tree 出一个新提交。工作区的未提交改动完全不参与。
commit_registry() {
  local parent="$1" content="$2" msg="$3" tmpidx blob tree commit
  tmpidx="$(mktemp "${TMPDIR:-/tmp}/vcidx.XXXXXX")"
  rm -f "$tmpidx"            # git read-tree 要求目标不存在或是合法 index
  blob="$(printf '%s\n' "$content" | git hash-object -w --stdin)"
  GIT_INDEX_FILE="$tmpidx" git read-tree "$parent" 2>/dev/null \
    || die "读不到父提交 $(printf '%s' "$parent" | cut -c1-12) 的树（对象缺失？先 git fetch ${REMOTE}）"
  GIT_INDEX_FILE="$tmpidx" git update-index --add --cacheinfo "100644,${blob},${REGISTRY}"
  tree="$(GIT_INDEX_FILE="$tmpidx" git write-tree)"
  rm -f "$tmpidx"
  commit="$(git commit-tree "$tree" -p "$parent" -m "$msg")"
  printf '%s' "$commit"
}

# 尝试把提交推到远端分支；成功返回 0，被拒返回 1（并留下拒绝原因在 $PUSH_OUT）
PUSH_OUT=""
try_push() {
  local commit="$1" out rc
  set +e
  out="$(git push "$REMOTE" "${commit}:refs/heads/${BRANCH}" 2>&1)"
  rc=$?
  set -e
  PUSH_OUT="$out"
  return $rc
}

# 是否是"远端已前进"这种可重试的拒绝（区别于权限/网络错误）
is_stale_reject() {
  printf '%s' "$PUSH_OUT" | grep -qE 'non-fast-forward|fetch first|rejected'
}

# ---------------------------------------------------------------- 子命令
cmd_list() {
  local rev text
  rev="$(remote_head)"
  if [ -n "$rev" ]; then text="$(remote_file "$rev" "$REGISTRY")"; else text=""; fi
  if [ -z "$text" ] && [ -f "$REGISTRY" ]; then text="$(cat "$REGISTRY")"; fi
  if [ -z "$text" ]; then say "注册表还是空的（$REGISTRY）"; return 0; fi
  # 只打印"占用表"那一张：表头含「占号时间」的表格。注册表文档里还有号段说明表、
  # 推荐姿势表等，全都打出来会让人以为那些也是占用记录。
  printf '%s\n' "$text" | awk '
    # 表格连续行：以 | 开头，或（表格已开始时的）分隔行
    /^[[:space:]]*\|/ {
      if (!intable) {
        if ($0 ~ /占号时间/) { intable = 1; print }
      } else {
        print
      }
      next
    }
    # 一旦遇到非表格行，整张表结束（表内不存在空行）
    { if (intable) { intable = 0; print "" } }
  '
}

# 计算下一个未占用的号：在给定大版本内递增 patch。
#
# $4 是号段（`v` / `docs-v`）。**必须按号段分别算**——「两个号段各自独立计数」
# 的含义就是 docs 号占掉 `docs-v1.2.5` 之后，功能号段的 `v1.2.5` 仍然空着。
# 早期实现不看号段，`next` 会被 docs 行的号顶上去，功能号白跳一格。
next_version() {
  local text="$1" major="$2" minor="$3" section="${4:-v}"
  local used maxp v ma mi pa
  used="$(registry_versions "$text")"
  maxp=-1
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    # 只统计本号段：docs-v1.2.5 属于 docs 池，不占 v 池的号
    case "$section" in
      docs-v) case "$k" in docs-*) : ;; *) continue ;; esac ;;
      *)      case "$k" in docs-*) continue ;; *) : ;; esac ;;
    esac
    v="$(_strip_key "$k")"
    ma="$(echo "$v" | cut -d. -f1)"; mi="$(echo "$v" | cut -d. -f2)"; pa="$(echo "$v" | cut -d. -f3)"
    if [ "$ma" = "$major" ] && [ "$mi" = "$minor" ]; then
      [ "$pa" -gt "$maxp" ] && maxp="$pa"
    fi
  done <<EOF
$used
EOF
  printf 'v%s.%s.%s' "$major" "$minor" "$((maxp + 1))"
}

# 从现有版本号推断主线大版本（取最大的 major.minor，同样按号段分别推断）
guess_line() {
  local text="$1" section="${2:-v}" used k v ma mi best_ma=0 best_mi=0
  used="$(registry_versions "$text")"
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    case "$section" in
      docs-v) case "$k" in docs-*) : ;; *) continue ;; esac ;;
      *)      case "$k" in docs-*) continue ;; *) : ;; esac ;;
    esac
    v="$(_strip_key "$k")"
    ma="$(echo "$v" | cut -d. -f1)"; mi="$(echo "$v" | cut -d. -f2)"
    if [ "$ma" -gt "$best_ma" ] || { [ "$ma" -eq "$best_ma" ] && [ "$mi" -gt "$best_mi" ]; }; then
      best_ma="$ma"; best_mi="$mi"
    fi
  done <<EOF
$used
EOF
  printf '%s %s' "$best_ma" "$best_mi"
}

require_registry() {
  [ -f "$REGISTRY" ] || die "找不到注册表：${REGISTRY}（先跑 init 生成骨架，或手工创建）"
}

# 远端不可用作仲裁点时，报错要说清「你属于哪种情况、下一步做什么」。
# 原本只有一句「远程 origin 上没有分支 main」，而新项目刚 `git init` 时
# 连 origin 都没配——用户看到这句话只会以为脚本坏了，实际上是他还没推过。
# 两种情况修法完全不同（配远端 vs 先推送），必须分开讲。
remote_hint() {
  if ! git remote get-url "$REMOTE" >/dev/null 2>&1; then
    die "拿不到远端 ${REMOTE} 的 ${BRANCH} 分支，而这个 git 仓库还没有配名为 ${REMOTE} 的远端。

占号靠「谁先推到共享远端」来仲裁，没有远端就没有仲裁点。两种走法：

  A. 单人开发、暂时不需要占号 —— 直接跳过占号，用 tag 记版本即可。
     占号的唯一价值是防止多个会话抢同一个号；一个人顺序开发不会冲突。

  B. 要用占号 —— 先建远端并推上去（GitHub 建空仓库，然后）：
       git remote add ${REMOTE} <你的仓库地址>
       git push -u ${REMOTE} ${BRANCH}
     之后再跑 claim 就能占据仲裁点了。"
  fi
  die "远端 ${REMOTE} 上没有 ${BRANCH} 分支，占号无法仲裁。

远端已经配好，但 ${BRANCH} 还没推上去。先推一次：

  git push -u ${REMOTE} ${BRANCH}

推完再跑 claim。注意：只在本地改注册表等于没占号——别人看不见。"
}

cmd_claim() {
  local want="" topic="" iffree=0 section="v"
  [ $# -ge 1 ] || err "claim 需要版本号，如 claim v1.2.3"
  want="$1"; shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --topic) [ $# -ge 2 ] || err "--topic 需要内容"; topic="$2"; shift 2 ;;
      --if-free) iffree=1; shift ;;
      --docs) section="docs-v"; shift ;;   # 纯文档号段：docs-vX.Y.Z
      *) err "claim 未知参数 $1" ;;
    esac
  done
  # 允许直接写 `docs-v1.2.3` 而不用另加 --docs：两种写法等价。
  # 不接这一种的话，人从 tag 名复制过来的号会被 regex 拒掉，读起来像"号写错了"。
  case "$want" in
    docs-v*) section="docs-v"; want="v${want#docs-v}" ;;
  esac
  printf '%s' "$want" | grep -Eq "$VERSION_RE" || err "版本号须形如 vX.Y.Z 或 docs-vX.Y.Z（当前：${want}）"
  want="v${want#v}"
  # key 是唯一键，也是最终 tag 名：功能号 `v1.2.5`、文档号 `docs-v1.2.5`
  local key
  key="$(key_of "$section" "$want")"
  [ -n "$topic" ] || topic="（未填主题）"

  require_registry
  ensure_identity

  local rev text status attempt=0 commit msg
  rev="$(remote_head)"
  [ -n "$rev" ] || remote_hint

  while [ "$attempt" -lt "$MAX_TRY" ]; do
    attempt=$((attempt + 1))
    # 每轮都重取远端 tip 与注册表内容：抢号是并发写入，任何缓存的快照都可能已过期。
    rev="$(remote_head)"
    [ -n "$rev" ] || remote_hint
    text="$(remote_file "$rev" "$REGISTRY")"
    [ -n "$text" ] || text="$(cat "$REGISTRY")"

    status="$(registry_status "$text" "$key")"
    if [ -n "$status" ]; then
      if [ "$iffree" = "1" ]; then
        # 自动取下一个可用号（**同一号段内**递增；docs 号占掉的号不影响功能号池）
        local line ma mi
        line="$(guess_line "$text" "$section")"; ma="${line%% *}"; mi="${line##* }"
        [ "$ma" = "0" ] && { ma=1; mi=0; }
        want="$(next_version "$text" "$ma" "$mi" "$section")"
        key="$(key_of "$section" "$want")"
        say "该号已被占用（状态 ${status}），改用 ${key}"
        # 重新读一次远端再判断：算出的新号可能刚被别人抢走
        rev="$(remote_head)"; text="$(remote_file "$rev" "$REGISTRY")"
        [ -n "$text" ] || text="$(cat "$REGISTRY")"
        if [ -n "$(registry_status "$text" "$key")" ]; then
          say "新号 ${key} 也已被占，重试"; continue
        fi
      else
        die "${key} 已被占用（状态：${status}）。版本号不可复用——换一个号，或用 --if-free 自动取下一个，或用 release ${key} 弃号"
      fi
    fi

    # 与真实 tag 交叉校验：注册表可能被手工改漏，tag 是既成事实
    if git rev-parse -q --verify "refs/tags/${key}" >/dev/null 2>&1; then
      die "本地已存在 tag ${key}，不能再用这个号（注册表可能漏登记，请先 check）"
    fi

    msg="claim ${key}: ${topic}"

    # 行格式：| 版本 | 号段 | 状态 | 主题 | 负责人 | 占号时间 | tag 提交 |
    # 版本列只写 `vX.Y.Z`，号段列区分 v / docs-v——合成唯一键是这两列的事，
    # 不把 `docs-` 写进版本列，否则 registry_versions 拼 key 时会变成 `docs-docs-v1.2.5`。
    local who when row
    who="$(git config user.name 2>/dev/null || echo agent)"
    when="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    row="| ${want} | ${section} | claimed | ${topic} | ${who} | ${when} | — |"
    local newtext
    newtext="$(registry_append "$text" "$row")"

    commit="$(commit_registry "$rev" "$newtext" "$msg")"
    if try_push "$commit"; then
      # 不写回本地工作区文件。
      # 原因：占号提交是直接推到远端的（绕过了本地 HEAD），本地工作区里的注册表
      # 仍是旧内容。若在这里覆盖它，会凭空造出一个"未提交改动"，让用户每次 claim
      # 之后都要处理一个莫名其妙的 diff，还可能连带别人的未提交改动一起被覆盖。
      # 正确姿势是让用户在下一次 pull / fetch 时自然同步；为了让 check 与 next 立刻
      # 看到最新占用，这里只刷新本地的 origin/<branch> 引用。
      git fetch -q "$REMOTE" "$BRANCH" 2>/dev/null || true
      ok "抢占成功：${key}（提交 $(git rev-parse --short "$commit") 已推到 ${REMOTE}/${BRANCH}）"
      say "本地工作区的注册表仍是旧内容——下次 git pull 后即可看到本行；"
      say "主题: ${topic}"
      say "接下来：在本 worktree / 分支上开发，完成后再 land ${key}"
      return 0
    fi

    if is_stale_reject; then
      # 别人先推了 → 重读远端，再判断这个号是否已被人拿走
      say "远端已前进（他人先占），重读注册表后重试（第 ${attempt}/${MAX_TRY} 次）"
      rev="$(remote_head)"
      continue
    fi
    # 非"远端已前进"的失败一律当成真错误报出来，不要混进重试。
    # 曾经把"对象缺失（缺 fetch）"也归进重试，结果只看到"并发太密集"，
    # 真正的原因被掩盖了五次。
    die "推送失败：$(printf '%s' "$PUSH_OUT" | tail -2)"
  done
  die "连续 ${MAX_TRY} 次抢占失败（并发太密集）。稍后重试，或手工挑一个更大的号"
}

cmd_next() {
  local text rev line ma mi v section="v"
  # next 支持 --docs：两个号段各自计数，所以"下一个号"必须先确定问的是哪个池子。
  # 不给参数时默认功能号段（最常见），并把它印在输出里，避免有人把 docs 池的号
  # 当成功能号用。
  while [ $# -gt 0 ]; do
    case "$1" in
      --docs) section="docs-v"; shift ;;
      *) err "next 未知参数 $1" ;;
    esac
  done
  require_registry
  rev="$(remote_head)"
  if [ -n "$rev" ]; then text="$(remote_file "$rev" "$REGISTRY")"; else text=""; fi
  [ -n "$text" ] || text="$(cat "$REGISTRY")"
  line="$(guess_line "$text" "$section")"; ma="${line%% *}"; mi="${line##* }"
  [ "$ma" = "0" ] && { ma=1; mi=0; }
  v="$(next_version "$text" "$ma" "$mi" "$section")"
  printf '%s\n' "$(key_of "$section" "$v")"
}

cmd_land() {
  # $1 是唯一键（`v1.2.5` 或 `docs-v1.2.5`），就是 tag 名。
  # 不再自己拼 `v${1#v}`——那样 `docs-v1.2.5` 会被拼成 `v1.2.5`，
  # 于是 land 去改功能号那一行（存在的话）或者报"未登记"（不存在时）。
  local want="$1" text rev status ln commit short at=""
  case "$want" in
    docs-v*) : ;;                 # 已带前缀，原样用
    *) want="v${want#v}" ;;
  esac
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --at) [ $# -ge 2 ] || err "--at 需要提交（如 HEAD 或 sha）"; at="$2"; shift 2 ;;
      *) err "land 未知参数 $1" ;;
    esac
  done
  require_registry
  ensure_identity
  rev="$(remote_head)"
  [ -n "$rev" ] || remote_hint
  text="$(remote_file "$rev" "$REGISTRY")"
  [ -n "$text" ] || text="$(cat "$REGISTRY")"
  status="$(registry_status "$text" "$want")"
  [ -n "$status" ] || die "${want} 未在注册表中登记，不能直接落地。先 claim ${want}"
  [ "$status" = "claimed" ] || die "${want} 当前状态是 ${status}，只有 claimed 才能 land"

  # 记录"这次发版对应哪段代码"。默认取 HEAD，但**必须在提交改动之后、打 tag 之前跑**：
  # 先 land 再 commit 会把改动之前的提交记进去，事后从注册表反查就会指错。
  # 所以支持 --at 显式指定，并在已存在同名 tag 时校验两者是否一致。
  if [ -n "$at" ]; then
    short="$(git rev-parse --short "$at" 2>/dev/null)" \
      || die "--at 解析不到提交：${at}"
  else
    short="$(git rev-parse --short HEAD)"
  fi
  if git rev-parse -q --verify "refs/tags/${want}" >/dev/null 2>&1; then
    local tagsha
    tagsha="$(git rev-parse --short "${want}^{commit}" 2>/dev/null || true)"
    if [ -n "$tagsha" ] && [ "$tagsha" != "$short" ]; then
      say "⚠️ 已存在 tag ${want} 指向 ${tagsha}，与将要登记的 ${short} 不一致——"
      say "   如果 tag 已经打好了，用 land ${want} --at ${want} 重新登记到 tag 指向的提交。"
    fi
  fi
  text="$(registry_set_status "$text" "$want" landed)"
  ln="$(registry_line_no "$text" "$want")"
  # 同样按字段逐段重建，绝不能直接给 $8 赋值——那样会丢掉竖线分隔符（同 registry_set_status 的坑）
  text="$(printf '%s\n' "$text" | awk -v ln="$ln" -v short="$short" '
    NR == ln {
      n = split($0, f, "|")
      if (n >= 8) {
        lead = f[8]; sub(/[^[:space:]].*$/, "", lead)
        trail = f[8]; sub(/^.*[^[:space:]]/, "", trail)
        f[8] = lead short trail
        line = f[1]
        for (i = 2; i <= n; i++) line = line "|" f[i]
        print line
        next
      }
    }
    { print }')"
  commit="$(commit_registry "$rev" "$text" "land ${want} @ ${short}")"
  try_push "$commit" || die "落地登记推送失败：$(printf '%s' "$PUSH_OUT" | tail -2)"
  git fetch -q "$REMOTE" "$BRANCH" 2>/dev/null || true   # 同 claim：只在远端登记，不动工作区
  ok "已登记落地：${want} → ${short}"
  say "接着按 S6.5 打 tag：./scripts/release.sh ${want}（本仓库为 repo-vX.Y.Z）"
  say "顺序提醒：**先提交改动，再 land，最后打 tag**。若已经先打了 tag，"
  say "     用 land ${want} --at ${want} 把登记改到 tag 实际指向的提交。"
}

cmd_release() {
  local want="$1" text rev status commit
  # 同 land：唯一键就是 tag 名，`docs-v1.2.5` 不能被改写成 `v1.2.5`
  case "$want" in
    docs-v*) : ;;
    *) want="v${want#v}" ;;
  esac
  require_registry
  ensure_identity
  rev="$(remote_head)"
  [ -n "$rev" ] || remote_hint
  text="$(remote_file "$rev" "$REGISTRY")"
  [ -n "$text" ] || text="$(cat "$REGISTRY")"
  status="$(registry_status "$text" "$want")"
  [ -n "$status" ] || die "${want} 未登记"
  [ "$status" = "claimed" ] || die "${want} 状态是 ${status}，只有 claimed 才能弃号"
  text="$(registry_set_status "$text" "$want" aborted)"
  commit="$(commit_registry "$rev" "$text" "release ${want} (aborted)")"
  try_push "$commit" || die "弃号登记推送失败：$(printf '%s' "$PUSH_OUT" | tail -2)"
  git fetch -q "$REMOTE" "$BRANCH" 2>/dev/null || true
  ok "已弃号：${want}（号仍永久作废，不会回收给他人）"
}

# 一致性检查：注册表 vs 真实 tag vs 规划/实现文档
cmd_check() {
  local text rev bad=0 v status
  require_registry
  rev="$(remote_head)"
  if [ -n "$rev" ]; then text="$(remote_file "$rev" "$REGISTRY")"; else text=""; fi
  [ -n "$text" ] || text="$(cat "$REGISTRY")"

  # 1. 注册表内重复行（唯一键 = 号段 + 版本，所以 v1.2.5 与 docs-v1.2.5 不算重复）
  local dup
  dup="$(registry_versions "$text" | sort | uniq -d)"
  if [ -n "$dup" ]; then
    echo "  ✗ 注册表内版本号重复：$(printf '%s' "$dup" | tr '\n' ' ')"; bad=$((bad + 1))
  else
    ok "注册表内无重复版本号（按号段分别计）"
  fi

  # 2. landed 是否真的有 tag；claimed 是否已经有 tag（有 tag 却没登记落地 = 漏了一步）
  #    $v 是唯一键（可能带 docs- 前缀），也正是应当存在的 tag 名。
  while IFS= read -r v; do
    [ -n "$v" ] || continue
    status="$(registry_status "$text" "$v")"
    case "$status" in
      landed)
        if git rev-parse -q --verify "refs/tags/${v}" >/dev/null 2>&1; then
          :
        else
          echo "  ✗ ${v} 标记 landed 但找不到同名 tag（tag 可能没推，或号记错了）"; bad=$((bad + 1))
        fi ;;
      claimed)
        if git rev-parse -q --verify "refs/tags/${v}" >/dev/null 2>&1; then
          echo "  ! ${v} 仍是 claimed，但已存在同名 tag（应补 land ${v}）"
        fi ;;
      aborted)
        if git rev-parse -q --verify "refs/tags/${v}" >/dev/null 2>&1; then
          echo "  ✗ ${v} 标记 aborted，却存在同名 tag（弃号又被用了）"; bad=$((bad + 1))
        fi ;;
      *) echo "  ✗ ${v} 状态字段无法识别：${status}"; bad=$((bad + 1)) ;;
    esac
  done <<EOF
$(registry_versions "$text")
EOF

  # 3. 有 tag 但注册表没登记（历史遗留，或绕过脚本直接 tag）
  #    两个号段的 tag 都要列——只列 `v[0-9]*` 会让 docs 号段的漏登记永远查不出来。
  local t
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    if ! registry_versions "$text" | grep -qx "$t"; then
      echo "  ! tag ${t} 未登记进注册表（历史遗留可接受，新版本应走 claim）"
    fi
  done <<EOF
$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' 'docs-v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)
EOF

  if [ "$bad" -eq 0 ]; then
    ok "注册表与 tag 一致"
    return 0
  fi
  echo "  ${bad} 处不一致" >&2
  return 1
}

# 建 worktree：把"占号 + 独立开发空间"合成一步，避免并行会话互相踩工作区。
cmd_worktree() {
  local want="" topic="" base
  [ $# -ge 1 ] || err "worktree 需要版本号，如 worktree v1.2.3（或 docs-v1.2.3）"
  # 保留 docs- 前缀：worktree 目录名与分支名都用唯一键，
  # 否则 docs 号段的 worktree 会和功能号段的同名，两个池子又撞在一起。
  case "$1" in
    docs-v*) want="$1" ;;
    *) want="v${1#v}" ;;
  esac
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --topic) [ $# -ge 2 ] || err "--topic 需要内容"; topic="$2"; shift 2 ;;
      *) err "worktree 未知参数 $1" ;;
    esac
  done
  local dir="../$(basename "$REPO_ROOT")-${want}"
  base="$(remote_head)"; [ -n "$base" ] || base="$(git rev-parse HEAD)"
  if [ -d "$dir" ]; then
    ok "worktree 已存在：${dir}（直接用它即可）"
    return 0
  fi
  git fetch -q "$REMOTE" "$BRANCH" 2>/dev/null || true
  git worktree add -q "$dir" -b "ver/${want}" "$base" 2>/dev/null \
    || die "建 worktree 失败（分支 ver/${want} 是否已存在？）"
  ok "已建独立开发空间：${dir}（分支 ver/${want}，基于 $(git rev-parse --short "$base")）"
  say "⚠️ worktree 之间 refs 是共享的：在里面建 tag，别处立刻可见。"
  say "   所以仍需先 claim 再动手，worktree 只隔离工作区，不隔离 tag 命名空间。"
}

# ---------------------------------------------------------------- 入口
[ $# -ge 1 ] || { usage; exit 2; }
SUB="$1"; shift
case "$SUB" in
  -h|--help|help) usage; exit 0 ;;
  claim)    cmd_claim "$@" ;;
  next)     cmd_next "$@" ;;
  land)     [ $# -ge 1 ] || err "land 需要版本号"; cmd_land "$@" ;;   # 必须转发全部参数，否则 --at 被丢掉
  release)  [ $# -ge 1 ] || err "release 需要版本号"; cmd_release "$1" ;;
  check)    cmd_check ;;
  list)     cmd_list ;;
  worktree) cmd_worktree "$@" ;;
  *) err "未知子命令 ${SUB}（可用：claim / next / land / release / check / list / worktree）" ;;
esac