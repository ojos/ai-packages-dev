#!/usr/bin/env bash
# bootstrap.sh — devcontainer 雛形のワンショット生成スクリプト（単体動作）
# 目的: 新規作業ディレクトリに1コマンドで devcontainer 雛形を生成する
# 使用方法:
#   curl -sSL https://github.com/ojos/devcontainer-bootstrap/releases/latest/download/bootstrap.sh \
#     -o bootstrap.sh && bash bootstrap.sh --project-name myapp --languages node,go --with-aws
set -euo pipefail

# 同階層の ai-playbook チェックアウトを探すために解決する。curl で単体取得された
# 場合は同階層が存在しないため、--playbook-from の指定が必須になる。
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PROJECT_NAME=""
OUTPUT_DIR=""
LANGUAGES=()
# --with-* で選択された装備（cloud / AI ツール / リモート機構）の集合。空既定。
# 例: aws gcp cloudflare claude gemini copilot copilot-review。has_with で参照する。
# 判定は完全一致なので、copilot-review を足しても copilot の判定には影響しない。
WITH_SET=()
# --without-<名前> で打ち消された装備の集合。--upgrade が記録した集合から外す。
WITHOUT_SET=()
# --upgrade で、外す前の集合（記録 + 明示）。外したフラグが生成していたファイルの特定に使う。
UPGRADE_PREV_WITH=()
FORCE="false"
DRY_RUN="false"
MANAGE_GITIGNORE="true"
GITIGNORE_TARGETS=""
# .env.example の SECOND_OPINION_ENGINE に記入するエンジン（空なら選んだエンジンから決める）。
SECOND_OPINION_ENGINE_OPT=""
SECOND_OPINION_ENGINE_EXPLICIT="false"
# --claude-remote-control: ~/.claude/settings.json へ remoteControlAtStartup=true をマージする
# 処理を install-ai-tools.sh に生成する（オプトイン。既定は生成しない）。
CLAUDE_REMOTE_CONTROL="false"
CLAUDE_REMOTE_CONTROL_EXPLICIT="false"
# --no-claude-remote-control: --upgrade で ORIGIN の記録を引き継がず、外して生成する。
NO_CLAUDE_REMOTE_CONTROL="false"
# --no-update-check: 生成物の scripts/update-check.sh（DCB と ai-playbook の新しい版の確認）を、
# 動かさない記録（ORIGIN の input:update-check=off）にする。既定は有効。--update-check は、
# --upgrade で記録した off を外して有効に戻す。
UPDATE_CHECK_OFF="false"
UPDATE_CHECK_ON_EXPLICIT="false"
NO_UPDATE_CHECK_EXPLICIT="false"
# --upgrade: 記録した入力で生成し直し、手を入れていないファイルだけ新しい版へ更新する。
# 引数で明示されたものだけを記録の入力より優先するため、明示の有無を別に持つ。
UPGRADE="false"
# --upgrade --baseline-from <dir>: 旧い版で生成した結果のディレクトリ。ORIGIN に hash: の記録が無い
# ファイルを、ここの同じ相対パスの内容と照合する（実行の仕方であり、ORIGIN には記録しない）。
BASELINE_FROM=""
BASELINE_FROM_SET="false"
MANAGE_GITIGNORE_EXPLICIT="false"
GITIGNORE_TARGETS_EXPLICIT="false"
# upgrade の結果の集計。UPGRADE_HASHES は「相対パス<TAB>新しい版のハッシュ」の行
# （温存したファイルにも新しい版のハッシュを記録するため、現物ではなくこちらを ORIGIN へ書く）。
UPGRADE_HASHES=""
UPGRADE_LEFTOVER=""
# --upgrade が「雛形が変わっておらず、現物 = accepted:」として温存した相対パスの一覧（改行区切り）。
# ORIGIN の accepted: 行（取り込み済みの記録）は、これらのパスの分だけを引き継ぐ。許可の一覧に
# するのは、更新・新規作成・up-to-date・.dcb-new など、ほかのどの分岐でも古い記録を残さないため
# （落とす側を列挙すると、分岐を足したときに漏れて古い記録が生き残る）。
UPGRADE_ACCEPT_KEEP=""
# --upgrade が今回 .dcb-new を置いた（または置き直した）相対パスの一覧（改行区切り）。ORIGIN の
# pending: 行（取り込み待ちの記録）はこのパスの分だけを書く。取り込み待ちでなくなったもの
# （現物 = 新しい版、更新済み、生成対象から外れた）の記録を、列挙せずに落とすため。
UPGRADE_PENDING=""
# --accept <path>...: 手を入れたファイルを取り込み済みとして ORIGIN へ記録する（3 つ目の動作）。
ACCEPT="false"
ACCEPT_PATHS=()
# --absent <path>... / --no-absent <path>...: 生成物を意図して置かない記録（ORIGIN の absent: 行）を
# 付ける・外す（--accept と並ぶ動作）。
ABSENT="false"
ABSENT_PATHS=()
NO_ABSENT="false"
NO_ABSENT_PATHS=()
# --upgrade が「absent: の記録どおり、現物が無いので生成しなかった」相対パスの一覧（改行区切り）。
# ORIGIN の absent: 行はこのパスの分だけを引き継ぐ（accepted: と同じ許可の一覧方式）。
UPGRADE_ABSENT_KEEP=""
# 旧 ORIGIN の absent: のうち、hash: も持つパスの一覧（改行で囲む。--upgrade の開始時に 1 度だけ読む）。
UPGRADE_ABSENT_RECORDED=""
PLAYBOOK_CONFLICT_POLICY_EXPLICIT="false"

BASE_IMAGE_OVERRIDE=""
BASE_IMAGE=""
GITIGNORE_BEGIN="# >>> devcontainer-bootstrap managed section >>>"
GITIGNORE_END="# <<< devcontainer-bootstrap managed section <<<"
GITIGNORE_REPO_RAW_BASE="https://raw.githubusercontent.com/github/gitignore/main"

WITH_PLAYBOOK=""
PLAYBOOK_FROM=""
PLAYBOOK_VERSION=""
PLAYBOOK_CONFLICT_POLICY="skip"
PLAYBOOK_REL_ROOT=".ai-playbook"
PLAYBOOK_DIR=""
PLAYBOOK_TMP_ROOT=""

# DCB 自身の版。生成物の由来記録（下記 ORIGIN_REL_PATH の `version=`）へ書き出す。
#
# バージョンの正本は公開するタグそのもので、正本の写しは計 5 箇所ある
# （README.md の 3 箇所 + bootstrap.sh と doctor.sh のこの行。
# docs/release/RELEASE_EXECUTION_RUNBOOK.md「バージョンの正本」節を参照）。
# リリース準備のたびに 5 箇所すべてを同時に更新すること。doctor.sh 側にも
# 同じリテラルを持つ（doctor.sh は curl で単体取得されうるため、bootstrap.sh を
# 参照できない）。両者が食い違うと doctor.sh の「上流が更新されている」判定が
# 自分自身の版を誤って報告するため、tests/test-origin-record.sh が bootstrap.sh /
# doctor.sh の 2 箇所間の一致を、tests/test-dcb-version-anchors.sh が
# RUNBOOK の記載件数と scripts/release-packages.sh の照合件数の一致を、
# それぞれ機械照合する。
DCB_VERSION="v0.25.1"

# 生成物の由来記録の置き場。.ai-playbook/VERSION と同じ「取り込み側が生成する
# 機械可読 key=value の記録」の流儀に揃える。.ai-playbook/
# 配下に置かないのは、あちらは規範専用の記録（VERSION）が既に機能しており、
# 二重に記録すると片方だけ更新されたときにどちらが正本か読めなくなるため。
# .devcontainer/ は常に生成される唯一のディレクトリなので、常時生成物の置き場に選ぶ。
ORIGIN_REL_PATH=".devcontainer/ORIGIN"

# 既存ファイルを温存（skip）した絶対パスの一覧（改行区切り）。write_file /
# apply_file_with_policy の両方が書き込みをせず温存したときに積む。
# write_origin_record が「今回の実行で確実に生成されたか」を判定するために使う
# （記録を消して 1 ファイルだけ改造し --force なしで再実行すると、
# 改造後の内容がそのまま「変化なし」として記録されていた）。
SKIPPED_DESTS=""

usage() {
  # 1 行目は呼び出しに使われたパスをそのまま示す。開発リポジトリでは
  # packages/devcontainer-bootstrap/bootstrap.sh、公開配布物ではリポジトリ直下と
  # 配置が異なるため、固定パスではどちらか一方でしか解決しない。
  # 以降の本文は $PWD をリテラルで含むため、ヒアドキュメントは引用符付きのまま保つ。
  printf 'usage: bash %s [options]\n\n' "$0"
  cat <<'EOF'
options:
  --project-name <name>       Project name for devcontainer display name (required)
  --languages <csv>           Language runtimes (CSV: node,go,python,php,rust,ruby) (required)
  --with-aws                  Install AWS CLI + Terraform (feature/extension)
  --with-gcp                  Install Google Cloud CLI + Terraform (feature/extension)
  --with-cloudflare           Install wrangler + cloudflared + Terraform (feature/extension;
                              wrangler is installed with npm, so the node feature is added)
  --with-claude               Install Claude Code CLI + extension (persisted)
  --with-gemini               Install Gemini CLI + extension (persisted)
  --with-antigravity          Install Antigravity CLI (agy; OAuth only, persisted)
  --with-codex                Install Codex CLI (ChatGPT OAuth or API key; persisted)
  --with-copilot              Install GitHub Copilot CLI + extensions (persisted)
  --with-copilot-review       Place the remote review-gate workflows only
                              (requires rules placement; no local tooling)
  --without-<name>            Counterpart of each --with-<name> above (aws, gcp, cloudflare,
                              claude, gemini, antigravity, codex, copilot, copilot-review).
                              With --upgrade, removes it from the recorded set and deletes
                              the files only it generated, if unmodified (modified ones
                              are kept and reported; --dry-run prints plan: remove).
                              Without --upgrade it is the same as not passing --with-<name>.
                              Passing both for one name is an error.
  --output-dir <path>         Output directory (default: $PWD/<project-name>)
  --base-image <image>        Override auto-selected devcontainer base image
  --dry-run                   Show planned outputs without writing files
  --force                     Overwrite existing files
  --upgrade                   Regenerate from the inputs recorded in .devcontainer/ORIGIN
                              (output dir defaults to $PWD). Files you have not touched
                              are updated; edited files are kept and the new version is
                              written beside them as <path>.dcb-new. Arguments you pass
                              override the recorded inputs. Not combinable with --force;
                              --dry-run prints the plan only. Exit: 0 all applied,
                              2 some <path>.dcb-new left, 1 failure.
  --baseline-from <dir>       With --upgrade only: a directory holding what an older version
                              generated. A file with no hash: record whose content equals the
                              same relative path under <dir> is treated as untouched and
                              updated. <dir> is only read; symlinks under it never match.
  --accept <path>...          Record edited files as accepted in .devcontainer/ORIGIN
                              (output dir defaults to $PWD). Use it after merging the
                              package's changes by hand: doctor.sh then treats the file as
                              accepted instead of reporting it as changed. Each path needs a
                              hash: record, an existing file and no <path>.dcb-new beside it;
                              otherwise nothing is written. Not combinable with generation
                              options or --upgrade; --output-dir and --dry-run are allowed.
  --absent <path>...          Record generated files you intentionally do not keep as
                              absent in .devcontainer/ORIGIN (output dir defaults to $PWD).
                              --upgrade then does not create them and doctor.sh does not
                              report them missing. Each path needs a hash: record, no file
                              on disk, and must not be a gate/verification file (the paths
                              listed in the README); otherwise nothing is written. Not
                              combinable with generation options or --upgrade.
  --no-absent <path>...       Remove the absent record; the next --upgrade creates the file.
  --no-gitignore              管理対象の .gitignore セクションを更新しない
  --gitignore-targets <csv>   Additional template names to use (e.g. VisualStudioCode,JetBrains)
  --second-opinion-engine <gemini|antigravity|codex>
                              Engine written into SECOND_OPINION_ENGINE of .env.example.
                              Requires --with-<engine> and at least one of --with-antigravity
                              / --with-codex (otherwise the entry is not generated). Unknown
                              or unselected values stop before anything is written.
                              Recorded in ORIGIN and kept by --upgrade.
  --claude-remote-control     Opt in: generated install-ai-tools.sh merges
                              remoteControlAtStartup=true into ~/.claude/settings.json
                              when the key is absent (an existing value, including false,
                              is kept). Requires --with-claude; otherwise stops before
                              anything is written. Recorded in ORIGIN and kept by --upgrade.
  --no-claude-remote-control  With --upgrade: drop the recorded --claude-remote-control and
                              regenerate without it (the key already written to
                              ~/.claude/settings.json is not removed). Alone at generation
                              time it equals leaving the option out. Not combinable with
                              --claude-remote-control.
  --no-update-check           Record input:update-check=off in ORIGIN: the generated
                              scripts/update-check.sh (checks for a newer stable
                              devcontainer-bootstrap / ai-playbook at attach time and
                              asks to follow with --upgrade in an interactive shell)
                              then does nothing. Kept by --upgrade. The check is on by
                              default; UPDATE_CHECK=off in .env also stops it.
  --update-check              With --upgrade: drop a recorded --no-update-check (turn the
                              check back on). Alone it equals leaving the option out.
                              Not combinable with --no-update-check.
  --with-playbook             Install shared AI rules (ai-playbook) and entry files
  --without-playbook          Do not install shared AI rules
  --playbook-from <path|url>  Playbook source (directory path or archive URL)
  --playbook-version <tag>    Shorthand for the ojos/ai-playbook tag tarball
                              (mutually exclusive with --playbook-from)
  --playbook-conflict-policy <skip|overwrite|prompt>
                              Policy when a rules file already exists (default: skip)
  -h, --help                  Show help

notes:
  Cloud/AI tooling is opt-in via --with-* flags (no --mode). Terraform is
  bundled automatically when --with-aws, --with-gcp or --with-cloudflare is
  given (once).
  AI CLIs are installed only when their --with flag is present (no token-based
  auto-install); each --with AI tool also adds its VS Code extension and
  persists its config across rebuilds.

  Local tooling and the remote review mechanism are separate flags.
  --with-copilot wires only the local side (CLI, extensions, persisted config);
  --with-copilot-review places only the remote workflows. The latter requires a
  rules placement (--with-playbook / --playbook-version / --playbook-from),
  because those workflow templates are owned by the rules package; without one
  the run stops before writing any file.

  Credentials are never injected from the host. remoteEnv carries only
  LOCAL_WORKSPACE_FOLDER; authenticate inside the container (gh auth login,
  claude /login, ...). Those logins survive a rebuild: gh is always persisted
  (gh-storage), and aws / gcloud / wrangler / cloudflared and the config dirs
  of the AI CLIs are
  persisted in named volumes when their --with-* flag is given.
  Project-scoped values such as GEMINI_API_KEY belong in the project .env,
  which scripts/load-project-env.sh reads.

  Shared AI rules are maintained in a separate repository. This script places
  them into the generated project; it is a distribution mechanism, not the
  source of truth.
EOF
}

# >>> dcb-origin-io（試験が sed で切り出して読み込む。外側の変数に依存させないこと）
#
# ORIGIN の値の符号化。1 行 1 値の key=value 形式を保つため、値の中の改行・復帰・
# % だけを %0A / %0D / %25 へ置き換える。カンマ・空白・= はそのまま書く（読み出しは
# 「最初の = までがキー」なので値に = があっても壊れない。空白は行頭行末も含めて保つ）。
dcb_origin_encode() {
  local v="$1" pct='%' nl=$'\n' cr=$'\r'
  v="${v//"$pct"/%25}"
  v="${v//"$nl"/%0A}"
  v="${v//"$cr"/%0D}"
  printf '%s' "$v"
}

dcb_origin_decode() {
  local v="$1" pct='%' nl=$'\n' cr=$'\r'
  v="${v//%0A/$nl}"
  v="${v//%0D/$cr}"
  v="${v//%25/$pct}"
  printf '%s' "$v"
}

# key=<符号化した値> を 1 行出力する。
dcb_origin_line() {
  printf '%s=%s\n' "$1" "$(dcb_origin_encode "$2")"
}

# ORIGIN から key（接頭辞を含む完全名。例: input:project-name）の値を復号して出す。
# 無ければ 1 を返す（値が空の行は 0 で空を出す。「無い」と「空」を区別する）。
dcb_origin_get() {
  local file="$1" key="$2" raw
  raw="$(awk -v k="$key=" 'index($0, k) == 1 { print substr($0, length(k) + 1); found = 1; exit } END { exit !found }' "$file")" || return 1
  dcb_origin_decode "$raw"
}

# ORIGIN から、生成結果を左右する入力を取り出して ORIGIN_IN_* へ入れる（--upgrade が
# 同じ入力で生成し直すために使う）。入力の記録が無い古い ORIGIN、または必須の行が
# 欠けている ORIGIN では 1 を返す（その場合 ORIGIN_IN_* は信用しないこと）。
#
# ORIGIN_IN_BASE_IMAGE は mode が override のときだけ値を持つ（auto の値は生成時の
# 環境の選択結果で、再現すべき入力ではない）。ORIGIN_IN_PLAYBOOK_REF は source が
# tag / url で、かつ記録した（秘密や相対パスになりうる値は記録しない）ときだけ値を持つ。
# ORIGIN_IN_* は呼び出し側（--upgrade と試験）が読むので、ここでは未使用に見える。
# shellcheck disable=SC2034
dcb_origin_load_inputs() {
  local file="$1" mode
  ORIGIN_IN_PROJECT_NAME="" ORIGIN_IN_LANGUAGES="" ORIGIN_IN_FLAGS=""
  ORIGIN_IN_BASE_IMAGE_MODE="" ORIGIN_IN_BASE_IMAGE=""
  ORIGIN_IN_MANAGE_GITIGNORE="" ORIGIN_IN_GITIGNORE_TARGETS="" ORIGIN_IN_SECOND_OPINION_ENGINE="" ORIGIN_IN_CLAUDE_REMOTE_CONTROL="" ORIGIN_IN_CLAUDE_REMOTE_CONTROL_SET=""
  ORIGIN_IN_UPDATE_CHECK="" ORIGIN_IN_UPDATE_CHECK_SET=""
  ORIGIN_IN_PLAYBOOK="" ORIGIN_IN_PLAYBOOK_SOURCE="" ORIGIN_IN_PLAYBOOK_REF=""
  [[ -f "$file" ]] || return 1
  # 値が 1 でなければ、この版が読めない書式として 1 を返す（doctor.sh と揃える）。
  [[ "$(dcb_origin_get "$file" inputs-format)" == "1" ]] || return 1
  ORIGIN_IN_PROJECT_NAME="$(dcb_origin_get "$file" input:project-name)" || return 1
  ORIGIN_IN_LANGUAGES="$(dcb_origin_get "$file" input:languages)" || return 1
  ORIGIN_IN_FLAGS="$(dcb_origin_get "$file" flags)" || return 1
  mode="$(dcb_origin_get "$file" input:base-image-mode)" || return 1
  ORIGIN_IN_BASE_IMAGE_MODE="$mode"
  if [[ "$mode" == "override" ]]; then
    ORIGIN_IN_BASE_IMAGE="$(dcb_origin_get "$file" input:base-image)" || return 1
  fi
  ORIGIN_IN_MANAGE_GITIGNORE="$(dcb_origin_get "$file" input:manage-gitignore)" || return 1
  ORIGIN_IN_GITIGNORE_TARGETS="$(dcb_origin_get "$file" input:gitignore-targets)" || return 1
  # 任意の入力。古い ORIGIN や未指定のときは行が無いので、無いことを失敗にしない。
  ORIGIN_IN_SECOND_OPINION_ENGINE="$(dcb_origin_get "$file" input:second-opinion-engine)" || ORIGIN_IN_SECOND_OPINION_ENGINE=""
  # 行が無い（未指定・古い ORIGIN）と、値が空の行（破損）を区別するため、行の有無を別に持つ。
  if ORIGIN_IN_CLAUDE_REMOTE_CONTROL="$(dcb_origin_get "$file" input:claude-remote-control)"; then
    ORIGIN_IN_CLAUDE_REMOTE_CONTROL_SET="true"
  else
    ORIGIN_IN_CLAUDE_REMOTE_CONTROL=""
  fi
  # 同じく、行の有無（off を記録した ORIGIN だけが行を持つ）を別に持つ。
  if ORIGIN_IN_UPDATE_CHECK="$(dcb_origin_get "$file" input:update-check)"; then
    ORIGIN_IN_UPDATE_CHECK_SET="true"
  else
    ORIGIN_IN_UPDATE_CHECK=""
  fi
  ORIGIN_IN_PLAYBOOK="$(dcb_origin_get "$file" input:playbook)" || return 1
  if [[ "$ORIGIN_IN_PLAYBOOK" == "installed" ]]; then
    ORIGIN_IN_PLAYBOOK_SOURCE="$(dcb_origin_get "$file" input:playbook-source)" || return 1
    ORIGIN_IN_PLAYBOOK_REF="$(dcb_origin_get "$file" input:playbook-ref)" || ORIGIN_IN_PLAYBOOK_REF=""
  fi
  return 0
}
# <<< dcb-origin-io

# ファイルの sha256 を計算する。sha256sum は GNU coreutils 前提で macOS 既定には無い
# （shasum -a 256 を使う）。両方無い環境向けに openssl も試す。いずれも無ければ、
# 生成そのものは終わっているのに由来だけ記録できない中途半端な状態を隠さず落とす。
dcb_file_sha256() {
  local f="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$f" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$f" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$f" | awk '{print $NF}'
  else
    echo "error: sha256 を計算できるコマンドが見つかりません（sha256sum / shasum / openssl のいずれかが必要です）" >&2
    exit 1
  fi
}

# ── Claude Code 用の規則の生成（--with-claude）────────────────────────────────
#
# 規範の共通ルール（shared-ai-rules.md）は全文のまま正本に置き、Claude Code には
# 「常に効かせる部分」と「要る場面で載る部分」に分けて渡す。分け方は正本の見出しの
# 直前に置く印で決める（印の書式と意味は ai-playbook の README に書く）。
#
#   <!-- claude-rules: name=<題> paths=<glob>,<glob> -->
#
# 印は直後の見出し（# 〜 ######）の節に掛かる。範囲は、その見出しから、次の「同じか
# より上の階層」の見出しの手前まで（下位の見出しは含む）。印の無い範囲は常時で、
# ファイル冒頭の H1 も含む。同じ題の印が複数あれば、1 つの規則へ正本の順序でまとめる。
#
#   常時の範囲   -> .claude/rules/ai-playbook.md        （paths: なし＝起動時に必ず載る）
#   印の範囲     -> .claude/rules/ai-playbook-<題>.md   （paths: 付き）
#
# 条件付きの規則の本文へは @ の取り込みを入れない。paths: 付きの規則の中の @ は
# 起動時から載り、条件付きにならないため（正本の行は変えずに写すので、正本の本文に
# @ の取り込みがあれば、そのまま写る。正本側で書かない）。
#
# 生成は bash と awk だけで行う。DCB は .ai-playbook/ へ .md しか写さないため、
# 生成の道具を規範側に置いて配ることができない（生成の入口はこの bootstrap.sh）。
#
# 行の扱い: 印の行だけを落とし、ほかの正本の行は 1 行も変えず、ちょうど 1 つの
# ファイルへ、正本の順序で写す。各ファイルの先頭（frontmatter の後）には、生成物で
# ある旨と相対リンクの基準（.ai-playbook/ からの相対）を述べる断りの行を足す。条件付きの
# 規則には、親の見出しを示す行も足す。断りの行は CLAUDE_RULES_NOTICE_PREFIX で始め、本文との
# 間を空行で区切る（生成物の見分けは、この接頭辞で始まる先頭行から始める。tests/test-claude-rules.sh
# と DCB のテストが使う）。scripts/check-doc-links.sh は、断りの 1・2 行目の文面全体と、親の見出しの
# 行の書式（「> 親の見出し: 「」で始まり「」の一部」で終わる）まで照合する。文面を変えるときは
# check-doc-links.sh の照合も直す。食い違いは tests/test-check-doc-links.sh の「作り直したままの
# 生成物がすべて除外される」テストが捕まえる。
# 空行は正本のとおり写す。ただし各ファイルの末尾の空行だけは落とす（節の終わりの
# 空行が末尾に残ると、ファイルの末尾が空行で終わり git diff --check に掛かるため）。
# このため照合は、空行以外の行を厳密に（ちょうど 1 回・順序どおり）、空行は
# 「正本の部分列として現れる」ことで見る。
#
# 正本のファイル名。規範の内部のファイル名を DCB が知らない原則（tests/test-templates.sh が
# 検査する）の、この機能に限った例外で、名前を持つのはこの 1 行だけにする（ほかの箇所は
# この変数を使う）。
CLAUDE_RULES_SOURCE_NAME="shared-ai-rules.md"
# 生成物の断りの行の接頭辞。正本の名前を含めない（生成物の見分けを名前から切り離す）。
CLAUDE_RULES_NOTICE_PREFIX="> 生成物:"

# 使い方: dcb_claude_rules_awk <list|render> <正本> [出力ディレクトリ]
#   list    生成するファイル名（ai-playbook*.md）を、正本の登場順に 1 行ずつ出す。
#   render  出力ディレクトリへ書く（ディレクトリは呼び出し側が作る）。
# 印の書式の誤り・印の直後が見出しでない・同じ題で paths が食い違う、のいずれかで、
# 何も書かずに 1 を返す。
dcb_claude_rules_awk() {
  local mode="$1" src="$2" outdir="${3-}"
  awk -v mode="$mode" -v outdir="$outdir" -v notice_prefix="$CLAUDE_RULES_NOTICE_PREFIX" -v src_name="$CLAUDE_RULES_SOURCE_NAME" '
    function fail(msg) {
      printf "error: %s:%d: %s\n", FILENAME, NR, msg > "/dev/stderr"
      failed = 1
      exit 1
    }
    # 出力先のファイル（題 cur の範囲）を登録して番号を返す。登場順に番号を振る。
    function file_of(name) {
      if (!(name in idx)) { nfiles++; idx[name] = nfiles; names[nfiles] = name }
      return idx[name]
    }
    function emit(line,   f) {
      f = file_of(cur)
      n[f]++
      body[f, n[f]] = line
    }
    BEGIN { cur = ""; curlevel = 0; infence = 0; pend = 0; nfiles = 0; failed = 0; file_of("") }
    {
      line = $0
      sub(/\r$/, "", line)
      # 印。コードの囲みの中は対象にしない。
      # 印のつもりの行（大文字小文字を問わず「<!--」の後に空白が任意で claude-rule を含む行。
      # 行頭の空白や綴りの崩れも含む）は、厳密な書式でなければ誤りにする。黙って通すと、
      # 印が効かず、その節が常時へ入る。
      if (!infence && tolower(line) ~ /<!--[ \t]*claude-rule/) {
        if (line !~ /^<!-- claude-rules: name=[a-z0-9][a-z0-9-]* paths=[^[:space:]]+ -->$/) {
          fail("claude-rules の印の書式が不正です（行頭から <!-- claude-rules: name=<題> paths=<glob>,<glob> --> の形で書く。題は小文字・数字・ハイフン、paths にタブを含む空白類は使えない）")
        }
        if (pend) fail("印が続いています（印の直後は見出しでなければならない）")
        s = line
        sub(/^<!-- claude-rules: name=/, "", s)
        pname = s; sub(/ paths=.*$/, "", pname)
        ppaths = s; sub(/^[^ ]* paths=/, "", ppaths); sub(/ -->$/, "", ppaths)
        # paths は YAML の二重引用符の文字列へそのまま書く。引用符・バックスラッシュ・波括弧
        # （カンマで分けられない）と、空の要素（a,,b・先頭や末尾のカンマ）は使えない。
        if (ppaths ~ /[{}"\\]/ || ppaths ~ /(^,|,,|,$)/) {
          fail("paths に使えない文字または空の要素があります（引用符・バックスラッシュ・波括弧・空の要素は使えない）: " ppaths)
        }
        if (pname in pathsof && pathsof[pname] != ppaths) {
          fail("同じ題 " pname " の paths が食い違います（" pathsof[pname] " と " ppaths "）")
        }
        pathsof[pname] = ppaths
        pend = 1
        next
      }
      is_heading = 0
      # 見出し（CommonMark）: 行頭の字下げは 0〜3 個の空白まで（4 個以上はコードブロック）。
      if (!infence && line ~ /^ ? ? ?#+[ \t]/) {
        hl = line; sub(/^ +/, "", hl)
        match(hl, /^#+/)
        lvl = RLENGTH
        if (lvl <= 6) is_heading = 1
      }
      if (pend && !is_heading) fail("印の直後の行が見出しではありません")
      if (is_heading) {
        text = line; sub(/^ +#+[ \t]+/, "", text); sub(/^#+[ \t]+/, "", text); sub(/[ \t]+$/, "", text)
        if (pend) {
          # 印のある節の中に別の印（入れ子）は置けない。内側の節が終わったときに外側の残りが
          # 常時へ漏れる。同じ階層以上の見出しなら、外側の節はすでに終わっているので兄弟でよい。
          if (cur != "" && lvl > curlevel) {
            fail("印のある節（" cur "）の中に、別の印（" pname "）があります（入れ子の印は使えない。同じ題でも）")
          }
          # 親の見出し: 印の見出しより上の階層で、最も近い H2 以下の見出し。
          parent = ""
          for (k = lvl - 1; k >= 2; k--) if (k in ht && ht[k] != "") { parent = ht[k]; break }
          cur = pname; curlevel = lvl; pend = 0
          f = file_of(cur)
          if (parent != "" && !((f, parent) in seenp)) {
            seenp[f, parent] = 1
            np[f]++; parents[f, np[f]] = parent
          }
        } else if (cur != "" && lvl <= curlevel) {
          cur = ""
        }
        ht[lvl] = text
        for (k = lvl + 1; k <= 6; k++) ht[k] = ""
      }
      # 条件付きの規則へ写す本文に @ の取り込みがあれば失敗させる（paths: 付きの規則の @ は
      # 起動時から載り、条件付きにならない）。判定は tests/test-claude-rules.sh の check_no_import と
      # 同じ: バッククォートの中は除き、メールアドレスのように英数字などの直後の @ は数えない。
      if (cur != "") {
        t = line
        gsub(/`[^`]*`/, "", t)
        if (t ~ /(^|[^A-Za-z0-9_.+-])@[A-Za-z0-9_.\/~-]+/) {
          fail("条件付きの規則（" cur "）の本文に @ の取り込みがあります（バッククォートで囲むか、言い換える）: " line)
        }
      }
      # コードの囲み（CommonMark）: 開始の記号（` か ~）と長さを覚え、同じ記号で同じ長さ以上、
      # 後ろが空白だけの行でだけ閉じる。別の記号の行や、短い行は囲みの中の本文として扱う。
      if (line ~ /^ ? ? ?(```+|~~~+)/) {
        fl = line; sub(/^ +/, "", fl)
        fc = substr(fl, 1, 1)
        match(fl, /^(`+|~+)/)
        flen_now = RLENGTH
        rest = substr(fl, flen_now + 1)
        if (!infence) {
          # 開始。バッククォートの囲みの情報文字列にバッククォートは入らない（入るならインラインコード）。
          if (!(fc == "`" && index(rest, "`") > 0)) { infence = 1; fence_char = fc; fence_len = flen_now }
        } else if (fc == fence_char && flen_now >= fence_len && rest ~ /^[ \t]*$/) {
          infence = 0
        }
      }
      emit($0)
    }
    END {
      if (failed) exit 1
      if (pend) { printf "error: %s: 印の直後に見出しがありません\n", FILENAME > "/dev/stderr"; exit 1 }
      for (f = 1; f <= nfiles; f++) {
        # 本文が空白だけのファイルは作らない（常時の範囲が空のときなど）。
        last = 0
        for (i = n[f]; i >= 1; i--) if (body[f, i] !~ /^[ \t\r]*$/) { last = i; break }
        if (last == 0) continue
        fname = (names[f] == "") ? "ai-playbook.md" : "ai-playbook-" names[f] ".md"
        if (mode == "list") { print fname; continue }
        path = outdir "/" fname
        if (names[f] != "") {
          print "---" > path
          print "paths:" > path
          m = split(pathsof[names[f]], g, ",")
          for (j = 1; j <= m; j++) if (g[j] != "") print "  - \"" g[j] "\"" > path
          print "---" > path
          print "" > path
        }
        print notice_prefix " 正本 `.ai-playbook/" src_name "` から生成したものです。編集は正本へ行ってください（ここを直しても、作り直しで消えます）。" > path
        print "> 本文の相対リンクは、このファイルからではなく `.ai-playbook/` からの相対です。" > path
        if (np[f] > 0) {
          ptxt = ""
          for (j = 1; j <= np[f]; j++) ptxt = ptxt "「" parents[f, j] "」"
          print "> 親の見出し: " ptxt "の一部" > path
        }
        print "" > path
        for (i = 1; i <= last; i++) print body[f, i] > path
        close(path)
      }
    }
  ' "$src"
}

# 正本から、Claude Code 用の規則を出力ディレクトリへ生成する（--render-claude-rules の本体）。
# 出力ディレクトリは無ければ作る。失敗したら、何も書かずに 1 を返す。
dcb_render_claude_rules() {
  local src="$1" outdir="$2" tmp
  if [[ ! -f "$src" ]]; then
    echo "error: --render-claude-rules: 正本が見つかりません: $src" >&2
    return 1
  fi
  # render は誤りがあれば何も書かずに失敗するが、出力ディレクトリは先に作ることになる。
  # 印の誤りや衝突のときに空のディレクトリを残さないよう、検証（list）と衝突の検査を作る前に済ませる。
  local names f base
  names="$(dcb_claude_rules_awk list "$src")" || return 1
  dcb_claude_rules_conflicts "$outdir" "$names" || return 1
  mkdir -p "$outdir" || return 1
  # 出力先の中の一時ディレクトリへ生成してから、mv で置き換える。awk の書き込みはシンボリック
  # リンク・ハードリンクを辿り、1 つずつ書くので、途中で失敗すると一部だけ新しくなる。mv は
  # ディレクトリの項目を差し替えるので、リンクを辿らず、生成の失敗では出力先に何も残さない。
  tmp="$(mktemp -d "$outdir/.ai-playbook-render.XXXXXX")" || return 1
  if ! dcb_claude_rules_awk render "$src" "$tmp"; then
    rm -rf "$tmp"
    return 1
  fi
  # 生成のあいだに出力先が変わっていないかを、置き換えの直前にもう一度確かめる（検査と mv の
  # あいだの窓は残るが、生成にかかる時間ぶんの窓は閉じる）。
  if ! dcb_claude_rules_conflicts "$outdir" "$names"; then
    rm -rf "$tmp"
    return 1
  fi
  while IFS= read -r base; do
    [[ -n "$base" ]] || continue
    if ! mv -f "$tmp/$base" "$outdir/$base"; then
      rm -rf "$tmp"
      echo "error: --render-claude-rules: $base を置けませんでした。" >&2
      return 1
    fi
  done <<< "$names"
  rm -rf "$tmp"
  # 今回生成しなかった生成物（正本から題が消えた・変わったあとの古い規則）を消す。生成物かどうかは
  # 断りの行で見分け、断りの無い手書きの規則は消さない。消した名前は標準エラーへ出す（標準出力は
  # 生成した名前の一覧に保つ）。--upgrade の方針（報告だけで消さない）はここでは変えない。
  for f in "$outdir"/ai-playbook*.md; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    base="$(basename "$f")"
    printf '%s\n' "$names" | grep -x -F -- "$base" >/dev/null && continue
    if dcb_is_generated_rule "$f"; then
      rm -f "$f"
      echo "removed: $base" >&2
    fi
  done
  printf '%s\n' "$names"
}

# 出力先（$1）に、生成する名前（$2。1 行に 1 つ）と同名で上書きできないものがあるかを調べる。
# あれば理由つきで名前を標準エラーへ出し、1 を返す。上書きできないのは、シンボリックリンク・
# 通常のファイルでないもの・読めないもの・生成物の断りが無いもの（手書きの規則）と、スティッキー
# ビット付きのディレクトリにある、自分もディレクトリも所有していないもの（mv で置き換えられず、
# 一部だけ新しくなるため。ファイルかディレクトリの所有者なら置き換えられる）。
# --with-claude の検査（claude_rules_load）は ORIGIN の記録と中身の一致で見分けるので、判定を
# 共通にしない（こちらには ORIGIN が無く、断りで見分ける）。
dcb_claude_rules_conflicts() {
  local outdir="$1" names="$2" base f conflicts=""
  while IFS= read -r base; do
    [[ -n "$base" ]] || continue
    f="$outdir/$base"
    [[ -e "$f" || -L "$f" ]] || continue
    if [[ -L "$f" || ! -f "$f" ]]; then
      conflicts+="  $base（シンボリックリンクか、通常のファイルでない）"$'\n'
    elif [[ ! -r "$f" ]]; then
      conflicts+="  $base（読めないため、生成物か確かめられない）"$'\n'
    elif ! dcb_is_generated_rule "$f"; then
      conflicts+="  $base（生成物の断りが無い）"$'\n'
    elif [[ -k "$outdir" && ! -O "$f" && ! -O "$outdir" ]]; then
      conflicts+="  $base（スティッキービット付きのディレクトリにあり、ファイルもディレクトリも自分の所有でないので、置き換えられない）"$'\n'
    fi
  done <<< "$names"
  [[ -z "$conflicts" ]] && return 0
  echo "error: --render-claude-rules: 出力先に、上書きできない同名のものがあるため、何も書きません:" >&2
  printf '%s' "$conflicts" >&2
  return 1
}

# 規則のファイルが生成物か。frontmatter（あれば）の直後の最初の空でない行が、断りの接頭辞で
# 始まるときだけ真にする。
dcb_is_generated_rule() {
  awk -v p="$CLAUDE_RULES_NOTICE_PREFIX" 'BEGIN { r = 1 }
      NR == 1 && $0 == "---" { fm = 1; next }
      fm && $0 == "---" { fm = 0; next }
      fm || $0 ~ /^[ \t\r]*$/ { next }
      { if (index($0, p) == 1) r = 0; exit }
      END { exit r }' "$1"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --project-name)     PROJECT_NAME="$2"; shift 2 ;;
    --languages)        IFS=',' read -ra LANGUAGES <<< "$2"; shift 2 ;;
    --with-aws)         WITH_SET+=("aws"); shift ;;
    --with-gcp)         WITH_SET+=("gcp"); shift ;;
    # wrangler（Workers の CLI）と cloudflared（Tunnel）を 1 つのフラグで入れる。
    # wrangler には devcontainer feature が無いため npm で入れ、node feature を随伴させる
    # （node_feature_active）。cloudflared は feature で入れる（with_feature_path）。
    --with-cloudflare)  WITH_SET+=("cloudflare"); shift ;;
    --with-claude)      WITH_SET+=("claude"); shift ;;
    --with-gemini)      WITH_SET+=("gemini"); shift ;;
    # --with-gemini には束ねない。認証手段が違い（API キー / OAuth）、片方だけ
    # 使いたい構成が実在する。束ねると使わない CLI が必ず入る。永続 volume だけは
    # 共有する（agy は資格情報を ~/.gemini/antigravity-cli/ へ置くため）。
    --with-antigravity) WITH_SET+=("antigravity"); shift ;;
    # codex も npm 配布だが版の下限があり install_if_missing の同型に乗らない
    # （antigravity と同じ理由で独立フラグにする。下記 build_codex_block）。
    # 認証は OAuth（ChatGPT アカウント）または API キーで、永続 volume は専用に切る
    # （~/.codex。gemini / antigravity の ~/.gemini とは別の資格情報置き場のため）。
    --with-codex)        WITH_SET+=("codex"); shift ;;
    --with-copilot)     WITH_SET+=("copilot"); shift ;;
    # ローカル装備（--with-copilot）とは別のフラグにする。両者は性質が違い
    # （手元の開発ツール / リモートのレビュー機構）、片方だけ欲しい構成が実在する。
    # 1 つのフラグで束ねると「リモートのゲートだけ欲しい」を機構で表現できない。
    --with-copilot-review) WITH_SET+=("copilot-review"); shift ;;
    # --with-<名前> と対になる打ち消し。--upgrade では記録した集合から外し、外したフラグ
    # でだけ生成していたファイルのうち手を入れていないものを削除する（#444）。--upgrade
    # 以外では「付けない」と同じなので受け付けるだけで、既存のファイルには触れない。
    --without-aws)               WITHOUT_SET+=("aws"); shift ;;
    --without-gcp)               WITHOUT_SET+=("gcp"); shift ;;
    --without-cloudflare)        WITHOUT_SET+=("cloudflare"); shift ;;
    --without-claude)            WITHOUT_SET+=("claude"); shift ;;
    --without-gemini)            WITHOUT_SET+=("gemini"); shift ;;
    --without-antigravity)       WITHOUT_SET+=("antigravity"); shift ;;
    --without-codex)             WITHOUT_SET+=("codex"); shift ;;
    --without-copilot)           WITHOUT_SET+=("copilot"); shift ;;
    --without-copilot-review)    WITHOUT_SET+=("copilot-review"); shift ;;
    --output-dir)       OUTPUT_DIR="$2"; shift 2 ;;
    # 廃止フラグは黙殺せず、移行先を示して停止する。黙って無視すると
    # 「指定したのに注入されない」状態を作り、資格情報の所在をふたたび曖昧にする。
    --github-profiles|--gemini-key-env)
      echo "error: $1 は廃止されました（資格情報のホスト注入を撤去したため）。" >&2
      echo "       GitHub の認証はコンテナ内で 'gh auth login' を実行してください。" >&2
      echo "       GEMINI_API_KEY などのプロジェクト固有値は生成先の .env に置いてください" >&2
      echo "       （scripts/load-project-env.sh が読み込みます）。" >&2
      exit 1
      ;;
    --base-image)       BASE_IMAGE_OVERRIDE="$2"; shift 2 ;;
    --dry-run)          DRY_RUN="true"; shift ;;
    --force)            FORCE="true"; shift ;;
    --upgrade)          UPGRADE="true"; shift ;;
    --baseline-from)    BASELINE_FROM="${2-}"; BASELINE_FROM_SET="true"; shift 2 ;;
    # 取り込み済みの記録。後ろの "-" で始まらない引数をすべてパスとして受ける。
    --accept)
      ACCEPT="true"; shift
      while [[ $# -gt 0 && "$1" != -* ]]; do ACCEPT_PATHS+=("$1"); shift; done
      ;;
    --absent)
      ABSENT="true"; shift
      while [[ $# -gt 0 && "$1" != -* ]]; do ABSENT_PATHS+=("$1"); shift; done
      ;;
    --no-absent)
      NO_ABSENT="true"; shift
      while [[ $# -gt 0 && "$1" != -* ]]; do NO_ABSENT_PATHS+=("$1"); shift; done
      ;;
    --no-gitignore)     MANAGE_GITIGNORE="false"; MANAGE_GITIGNORE_EXPLICIT="true"; shift ;;
    --gitignore-targets)   GITIGNORE_TARGETS="$2"; GITIGNORE_TARGETS_EXPLICIT="true"; shift 2 ;;
    --second-opinion-engine)
      [[ $# -ge 2 ]] || { echo "error: --second-opinion-engine には値（gemini / antigravity / codex）が必要です。" >&2; exit 1; }
      SECOND_OPINION_ENGINE_OPT="$2"; SECOND_OPINION_ENGINE_EXPLICIT="true"; shift 2 ;;
    --claude-remote-control) CLAUDE_REMOTE_CONTROL="true"; CLAUDE_REMOTE_CONTROL_EXPLICIT="true"; shift ;;
    --no-claude-remote-control) NO_CLAUDE_REMOTE_CONTROL="true"; shift ;;
    --no-update-check) UPDATE_CHECK_OFF="true"; NO_UPDATE_CHECK_EXPLICIT="true"; shift ;;
    --update-check) UPDATE_CHECK_ON_EXPLICIT="true"; shift ;;
    --with-playbook)    WITH_PLAYBOOK="true"; shift ;;
    --without-playbook) WITH_PLAYBOOK="false"; shift ;;
    --playbook-from)    PLAYBOOK_FROM="$2"; shift 2 ;;
    --playbook-version) PLAYBOOK_VERSION="$2"; shift 2 ;;
    --playbook-conflict-policy) PLAYBOOK_CONFLICT_POLICY="$2"; PLAYBOOK_CONFLICT_POLICY_EXPLICIT="true"; shift 2 ;;
    # 生成の処理だけを行う入口（--with-claude の生成と同じ処理。このリポジトリのように
    # CLAUDE.md を手で書くプロジェクトが、規則を正本から作り直すために使う）。ほかの
    # 引数は見ずに、ここで終わる。
    --render-claude-rules)
      [[ $# -ge 3 ]] || { echo "error: --render-claude-rules には <正本> <出力ディレクトリ> の 2 つが必要です。" >&2; exit 1; }
      dcb_render_claude_rules "$2" "$3" || exit 1
      exit 0
      ;;
    -h|--help)          usage; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

# 同じ名前の --with- と --without- を同時に渡されたら、どちらを採るか決められないので
# 何も書かずに止める（指定の順序で勝敗を決めない）。
for w in ${WITHOUT_SET[@]+"${WITHOUT_SET[@]}"}; do
  for x in ${WITH_SET[@]+"${WITH_SET[@]}"}; do
    if [[ "$w" == "$x" ]]; then
      echo "error: --with-$w と --without-$w は同時に指定できません。" >&2
      exit 1
    fi
  done
done

# --upgrade は「手を入れたものを上書きしない」が前提。--force は「手を入れたものも
# 上書きする」なので、同時に指定すると意味が両立しない。片方優先にせず指定の時点で止める。
if [[ "$UPGRADE" == "true" && "$FORCE" == "true" ]]; then
  echo "error: --upgrade と --force は同時に指定できません。" >&2
  echo "       --upgrade は手を入れたファイルを上書きせず <path>.dcb-new を隣へ置きます。" >&2
  echo "       --force は手を入れたファイルも上書きするため、意味が両立しません。" >&2
  exit 1
fi

# --baseline-from は --upgrade の判定の入力。それ以外（生成・--accept・--force）と一緒では
# 使い道が無いので、何も書かずに止める。<dir> は書き込みの前に存在を確かめ、絶対パスへ直す。
if [[ "$BASELINE_FROM_SET" == "true" ]]; then
  if [[ "$UPGRADE" != "true" ]]; then
    echo "error: --baseline-from は --upgrade と一緒のときだけ指定できます。何も書かずに止めます。" >&2
    exit 1
  fi
  if [[ -z "$BASELINE_FROM" ]]; then
    echo "error: --baseline-from にはディレクトリが必要です（空の文字列は指定できません）。何も書かずに止めます。" >&2
    exit 1
  fi
  if [[ -L "$BASELINE_FROM" ]]; then
    echo "error: --baseline-from: $BASELINE_FROM はシンボリックリンクです。<dir> 側のリンクはたどらないので、実体のパスを渡してください。何も書かずに止めます。" >&2
    exit 1
  fi
  if [[ ! -d "$BASELINE_FROM" ]]; then
    echo "error: --baseline-from: $BASELINE_FROM は存在するディレクトリではありません。何も書かずに止めます。" >&2
    exit 1
  fi
  BASELINE_FROM="$(cd -P "$BASELINE_FROM" && pwd)"
  # 出力先そのものを指すと、記録の無い現物がすべて「一致」になり、手を入れたものも上書きされる。
  baseline_out="${OUTPUT_DIR:-$PWD}"
  if [[ -d "$baseline_out" && "$(cd -P "$baseline_out" && pwd)" == "$BASELINE_FROM" ]]; then
    echo "error: --baseline-from に出力先そのものは指定できません（現物と照合しても意味が無く、手を入れたファイルも上書きされます）。旧い版の生成結果を別のディレクトリへ作って渡してください。何も書かずに止めます。" >&2
    exit 1
  fi
fi

# --accept / --absent / --no-absent は、生成・--upgrade とは別の動作。生成の引数や --upgrade、
# 互いに混ぜると、何を書くのかが曖昧になるので、ORIGIN を書く前に止める。--output-dir と --dry-run
# だけは併用できる。
origin_action_conflict_check() { # <フラグ名>
  local label="$1" accept_conflict=""
  [[ -z "$PROJECT_NAME" ]] || accept_conflict="$accept_conflict --project-name"
  [[ ${#LANGUAGES[@]} -eq 0 ]] || accept_conflict="$accept_conflict --languages"
  [[ ${#WITH_SET[@]} -eq 0 ]] || accept_conflict="$accept_conflict --with-*"
  [[ ${#WITHOUT_SET[@]} -eq 0 ]] || accept_conflict="$accept_conflict --without-*"
  [[ -z "$BASE_IMAGE_OVERRIDE" ]] || accept_conflict="$accept_conflict --base-image"
  [[ "$FORCE" != "true" ]] || accept_conflict="$accept_conflict --force"
  [[ "$UPGRADE" != "true" ]] || accept_conflict="$accept_conflict --upgrade"
  [[ "$MANAGE_GITIGNORE_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --no-gitignore"
  [[ "$GITIGNORE_TARGETS_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --gitignore-targets"
  [[ "$SECOND_OPINION_ENGINE_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --second-opinion-engine"
  [[ "$CLAUDE_REMOTE_CONTROL_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --claude-remote-control"
  [[ "$NO_CLAUDE_REMOTE_CONTROL" != "true" ]] || accept_conflict="$accept_conflict --no-claude-remote-control"
  [[ "$NO_UPDATE_CHECK_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --no-update-check"
  [[ "$UPDATE_CHECK_ON_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --update-check"
  [[ -z "$WITH_PLAYBOOK" ]] || accept_conflict="$accept_conflict --with-playbook/--without-playbook"
  [[ -z "$PLAYBOOK_FROM" ]] || accept_conflict="$accept_conflict --playbook-from"
  [[ -z "$PLAYBOOK_VERSION" ]] || accept_conflict="$accept_conflict --playbook-version"
  [[ "$PLAYBOOK_CONFLICT_POLICY_EXPLICIT" != "true" ]] || accept_conflict="$accept_conflict --playbook-conflict-policy"
  [[ "$BASELINE_FROM_SET" != "true" ]] || accept_conflict="$accept_conflict --baseline-from"
  [[ "$label" == "--accept" || "$ACCEPT" != "true" ]] || accept_conflict="$accept_conflict --accept"
  [[ "$label" == "--absent" || "$ABSENT" != "true" ]] || accept_conflict="$accept_conflict --absent"
  [[ "$label" == "--no-absent" || "$NO_ABSENT" != "true" ]] || accept_conflict="$accept_conflict --no-absent"
  if [[ -n "$accept_conflict" ]]; then
    echo "error: $label は生成の引数や --upgrade と同時に指定できません（指定されたもの:$accept_conflict）。" >&2
    echo "       --output-dir と --dry-run だけが併用できます。何も書かずに止めます。" >&2
    exit 1
  fi
}
if [[ "$ACCEPT" == "true" ]]; then
  origin_action_conflict_check --accept
  if [[ ${#ACCEPT_PATHS[@]} -eq 0 ]]; then
    echo "error: --accept にはパスが 1 つ以上必要です（例: --accept .devcontainer/devcontainer.json）。" >&2
    exit 1
  fi
fi
if [[ "$ABSENT" == "true" ]]; then
  origin_action_conflict_check --absent
  if [[ ${#ABSENT_PATHS[@]} -eq 0 ]]; then
    echo "error: --absent にはパスが 1 つ以上必要です（例: --absent .devcontainer/compose.yaml）。" >&2
    exit 1
  fi
fi
if [[ "$NO_ABSENT" == "true" ]]; then
  origin_action_conflict_check --no-absent
  if [[ ${#NO_ABSENT_PATHS[@]} -eq 0 ]]; then
    echo "error: --no-absent にはパスが 1 つ以上必要です（例: --no-absent .devcontainer/compose.yaml）。" >&2
    exit 1
  fi
fi

# ── --accept: 取り込み済みの記録 ────────────────────────────────────────────
#
# 手を入れたファイルの現物のハッシュを、ORIGIN の accepted:<path>=<ハッシュ> として記録する。
# パッケージの指示どおりに手で取り込みを済ませたファイルは、記録（hash:）とは一致しない
# ままなので、doctor.sh は「変化した」と報告し続ける。取り込み済みの印を残す入口がここ。
# ORIGIN を書くのは bootstrap.sh だけという分担を保つため、doctor.sh には持たせない。
# version= と hash: は書き換えない（雛形の記録は、--upgrade が判定する基準のまま残す）。
#
# 受け付けるのは、hash: の記録があり、現物が通常ファイルで、<path>.dcb-new が残っていない
# パスだけ。1 つでも満たさなければ何も書かずに止める（全件を検査してから書く）。
# 現物が hash: と一致するパスは、accepted を外して「変更なし」と報告する。
# この位置（引数解析の直後）で動くため、後ろで定義される補助関数には頼らない。

# 利用者が渡したパスを、出力先からの相対パスへ整える（先頭の ./ と、出力先の絶対パスの接頭辞を外す）。
accept_normalize_path() {
  local p="$1"
  while [[ "$p" == ./* ]]; do p="${p#./}"; done
  p="${p#"$OUTPUT_DIR"/}"
  printf '%s' "$p"
}

# ORIGIN の行を書き換える共通の処理（--accept / --absent / --no-absent が共有する）。
#   $1 ORIGIN のパス  $2 落とす行の接頭辞（改行区切り。例: accepted:<path>=）  $3 末尾へ足す行（改行区切り）
# 中身だけを差し替える（cat > で、ORIGIN のモード・所有者を変えない）。
origin_rewrite() {
  local origin="$1" drops="$2" appends="$3" tmp line
  tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-origin-rewrite.XXXXXX")"
  # 一覧は改行を含むので -v ではなく環境変数で渡す（macOS の awk は -v の値の改行を拒む）。
  DCB_ORIGIN_DROPS="$drops" awk '
    BEGIN {
      n = split(ENVIRON["DCB_ORIGIN_DROPS"], a, "\n")
      for (i = 1; i <= n; i++) if (a[i] != "") drop[a[i]] = 1
    }
    {
      for (k in drop) if (index($0, k) == 1) next
      print
    }
  ' "$origin" > "$tmp"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    printf '%s\n' "$line" >> "$tmp"
  done <<EOF2
$appends
EOF2
  cat "$tmp" > "$origin"
  rm -f "$tmp"
}

# 出力先の中に ORIGIN の実体があるかを確かめ、書き込み先の ORIGIN を検査する。
# 問題があれば何も書かずに止める。
accept_guard_origin() { # <ORIGIN のパス> <呼び出し元のフラグ名>
  local origin="$1" label="${2:---accept}" real root
  if [[ ! -f "$origin" ]]; then
    echo "error: $label: $origin がありません（このディレクトリは DCB の生成物ではない、または記録が消えています）。" >&2
    exit 1
  fi
  real="$(cd -P "$(dirname "$origin")" 2>/dev/null && pwd -P)" || real=""
  root="$(cd -P "$OUTPUT_DIR" 2>/dev/null && pwd -P)" || root=""
  if [[ -L "$origin" || -z "$real" || -z "$root" || ( "$real" != "$root" && "$real" != "$root"/* ) ]]; then
    echo "error: $label: $origin が出力先の外を指しています（シンボリックリンク）。書き込まずに止めます。" >&2
    exit 1
  fi
}

accept_run() {
  local origin="$OUTPUT_DIR/$ORIGIN_REL_PATH" raw rel dest curh rec bad="" drops appends kind h real root
  local actions="" plan_prefix="" seen=$'\n'
  accept_guard_origin "$origin" --accept
  [[ "$DRY_RUN" == "true" ]] && plan_prefix="plan: "
  # 検査（何も書かない）。結果は actions へ「accept|unchanged<TAB>パス<TAB>ハッシュ」で積む。
  for raw in "${ACCEPT_PATHS[@]}"; do
    rel="$(accept_normalize_path "$raw")"
    dest="$OUTPUT_DIR/$rel"
    if [[ -z "$rel" ]]; then
      bad="$bad"$'\n'"  - '$raw': パスが空です"
      continue
    fi
    # 同じパスを重ねて渡しても、accepted: の行は 1 行にする。
    case "$seen" in *$'\n'"$rel"$'\n'*) continue ;; esac
    seen="$seen$rel"$'\n'
    if ! rec="$(dcb_origin_get "$origin" "hash:$rel" 2>/dev/null)"; then
      bad="$bad"$'\n'"  - $rel: ORIGIN に hash: の記録がありません（DCB が生成したファイルではありません）"
      continue
    fi
    if [[ -L "$dest" || ! -f "$dest" ]]; then
      bad="$bad"$'\n'"  - $rel: 現物が通常のファイルとして存在しません"
      continue
    fi
    # 親ディレクトリがリンクで出力先の外を指していれば拒む（--upgrade と同じ判定）。外の
    # ファイルのハッシュを、生成先の取り込み済みとして記録しないため。
    real="$(cd -P "$(dirname "$dest")" 2>/dev/null && pwd -P)" || real=""
    root="$(cd -P "$OUTPUT_DIR" 2>/dev/null && pwd -P)" || root=""
    if [[ -z "$real" || -z "$root" || ( "$real" != "$root" && "$real" != "$root"/* ) ]]; then
      bad="$bad"$'\n'"  - $rel: 親ディレクトリが出力先の外を指しています（シンボリックリンク）"
      continue
    fi
    if [[ -e "$dest.dcb-new" || -L "$dest.dcb-new" ]]; then
      bad="$bad"$'\n'"  - $rel: $rel.dcb-new が残っています（先に新しい版との差分を取り込み、.dcb-new を消してください）"
      continue
    fi
    curh="$(dcb_file_sha256 "$dest")"
    if [[ "$curh" == "$rec" ]]; then
      actions="${actions}unchanged"$'\t'"${rel}"$'\t'"${curh}"$'\n'
    else
      actions="${actions}accept"$'\t'"${rel}"$'\t'"${curh}"$'\n'
    fi
  done
  if [[ -n "$bad" ]]; then
    echo "error: --accept: 取り込み済みにできないパスがあります。何も書かずに止めます:$bad" >&2
    exit 1
  fi

  while IFS=$'\t' read -r kind rel h; do
    [[ -n "$kind" ]] || continue
    if [[ "$kind" == "accept" ]]; then
      echo "${plan_prefix}accept: $rel ($h)"
    else
      echo "${plan_prefix}unchanged: $rel (現物は hash: の記録と一致しています。accepted は不要なので外します)"
    fi
  done <<EOF2
$actions
EOF2
  if [[ "$DRY_RUN" == "true" ]]; then
    echo "[bootstrap] dry-run: no files were written"
    return 0
  fi

  # 書き直す。対象パスの既存の accepted: 行と pending: 行（取り込み待ちの記録）を落とし、accept のぶんを末尾へ足す。
  drops="" appends=""
  while IFS=$'\t' read -r kind rel h; do
    [[ -n "$kind" ]] || continue
    drops="${drops}accepted:${rel}="$'\n'"pending:${rel}="$'\n'
    [[ "$kind" == "accept" ]] && appends="${appends}accepted:$rel=$h"$'\n'
  done <<EOF2
$actions
EOF2
  origin_rewrite "$origin" "$drops" "$appends"
  echo "write: $origin"
}

if [[ "$ACCEPT" == "true" ]]; then
  [[ -n "$OUTPUT_DIR" ]] || OUTPUT_DIR="$PWD"
  accept_run
  exit 0
fi

# ── --absent / --no-absent: 生成物を意図して置かない記録 ──────────────────────
#
# 生成先が意図して置かない生成物を、ORIGIN の absent:<path>=1 として記録する。記録があると、
# --upgrade は現物が無いそのファイルを「新しい版で増えた」として作り直さず（記録を引き継ぐ）、
# doctor.sh は recorded in origin but missing にしない。
# 「生成物である」の判定は、ORIGIN の hash: の記録に基づく（--accept と同じ。生成時に決まる一覧は
# 構成の選択に依るため、記録済みの hash: が今回の構成の生成対象の写しになる）。hash: は書き換えず、
# 記録した値のまま残す（--no-absent の後の --upgrade が通常どおり判定できる）。
# ゲート・検証・承認の機構を担うファイルは外せない（下の一覧。README と tests/test-absent.sh が機械照合する）。
# 1 つでも条件を満たさなければ何も書かずに止める（全件を検査してから書く）。

# 外せない（absent: にできない）ファイルの一覧（単一の定義）。doctor.sh も同じ一覧を持つ。
absent_forbidden_rel_paths() {
  printf '%s\n' \
    '.github/workflows/verify.yml' \
    '.github/workflows/identity-guard.yml' \
    'scripts/verify.sh' \
    'scripts/acceptance.sh' \
    'scripts/loop-gate.sh' \
    'scripts/verify-commit-identity.sh' \
    'scripts/verify-commit-identity-selftest.sh' \
    'scripts/confirm-merge-hook.sh' \
    '.claude/settings.json' \
    '.github/workflows/second-opinion-gate.yml' \
    '.devcontainer/devcontainer.json'
}

absent_run() {
  local origin="$OUTPUT_DIR/$ORIGIN_REL_PATH" raw rel dest bad="" drops="" appends="" kind seen=$'\n' actions="" plan_prefix="" real root ancestor
  local paths=() label
  if [[ "$ABSENT" == "true" ]]; then
    label="--absent"; paths=("${ABSENT_PATHS[@]}")
  else
    label="--no-absent"; paths=("${NO_ABSENT_PATHS[@]}")
  fi
  accept_guard_origin "$origin" "$label"
  [[ "$DRY_RUN" == "true" ]] && plan_prefix="plan: "
  for raw in "${paths[@]}"; do
    rel="$(accept_normalize_path "$raw")"
    dest="$OUTPUT_DIR/$rel"
    if [[ -z "$rel" ]]; then
      bad="$bad"$'\n'"  - '$raw': パスが空です"
      continue
    fi
    case "$seen" in *$'\n'"$rel"$'\n'*) continue ;; esac
    seen="$seen$rel"$'\n'
    if [[ "$ABSENT" == "true" ]]; then
      if ! dcb_origin_get "$origin" "hash:$rel" >/dev/null 2>&1; then
        bad="$bad"$'\n'"  - $rel: ORIGIN に hash: の記録がありません（今回の構成の生成物ではありません）"
        continue
      fi
      if absent_forbidden_rel_paths | grep -Fx -- "$rel" >/dev/null; then
        bad="$bad"$'\n'"  - $rel: ゲート・検証・承認の機構を担うファイルなので、absent: にできません"
        continue
      fi
      if [[ -e "$dest" || -L "$dest" ]]; then
        bad="$bad"$'\n'"  - $rel: 現物があります（先に消してから記録してください。記録と現物を食い違わせないためです）"
        continue
      fi
      # 親ディレクトリごと消していることがあるので、実在する最も近い祖先で実体を確かめる。
      ancestor="$(dirname "$dest")"
      while [[ ! -d "$ancestor" && "$ancestor" != "/" && "$ancestor" != "." ]]; do ancestor="$(dirname "$ancestor")"; done
      real="$(cd -P "$ancestor" 2>/dev/null && pwd -P)" || real=""
      root="$(cd -P "$OUTPUT_DIR" 2>/dev/null && pwd -P)" || root=""
      if [[ -z "$real" || -z "$root" || ( "$real" != "$root" && "$real" != "$root"/* ) ]]; then
        bad="$bad"$'\n'"  - $rel: 親ディレクトリが出力先の外を指しているか、解決できません（シンボリックリンクの疑い）"
        continue
      fi
      kind="absent"
    else
      if ! dcb_origin_get "$origin" "absent:$rel" >/dev/null 2>&1; then
        bad="$bad"$'\n'"  - $rel: ORIGIN に absent: の記録がありません"
        continue
      fi
      kind="unabsent"
    fi
    actions="${actions}${kind}"$'\t'"${rel}"$'\n'
  done
  if [[ -n "$bad" ]]; then
    echo "error: $label: 記録できないパスがあります。何も書かずに止めます:$bad" >&2
    exit 1
  fi

  while IFS=$'\t' read -r kind rel; do
    [[ -n "$kind" ]] || continue
    if [[ "$kind" == "absent" ]]; then
      echo "${plan_prefix}absent: $rel (--upgrade は作り直しません)"
      if [[ -e "$OUTPUT_DIR/$rel.dcb-new" || -L "$OUTPUT_DIR/$rel.dcb-new" ]]; then
        echo "note: $rel.dcb-new が残っています。不要なら消してください（--upgrade の取り込み待ちの報告に残り続けます）" >&2
      fi
    else
      echo "${plan_prefix}unabsent: $rel (次の --upgrade で生成します)"
    fi
  done <<EOF2
$actions
EOF2
  if [[ "$DRY_RUN" == "true" ]]; then
    echo "[bootstrap] dry-run: no files were written"
    return 0
  fi

  # 書き直す。対象パスの既存の absent: 行を落とし、--absent のときは accepted: / pending: も落として
  # （置かないファイルに取り込み済み・取り込み待ちの記録は残さない）、absent: を末尾へ足す。
  while IFS=$'\t' read -r kind rel; do
    [[ -n "$kind" ]] || continue
    drops="${drops}absent:${rel}="$'\n'
    if [[ "$kind" == "absent" ]]; then
      drops="${drops}accepted:${rel}="$'\n'"pending:${rel}="$'\n'
      appends="${appends}absent:$rel=1"$'\n'
    fi
  done <<EOF2
$actions
EOF2
  origin_rewrite "$origin" "$drops" "$appends"
  echo "write: $origin"
}

if [[ "$ABSENT" == "true" || "$NO_ABSENT" == "true" ]]; then
  [[ -n "$OUTPUT_DIR" ]] || OUTPUT_DIR="$PWD"
  absent_run
  exit 0
fi

# ── 検証 ───────────────────────────────────────────────────────────────

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "error: required command not found: $1" >&2; exit 1; }
}
require_cmd jq
require_cmd perl
require_cmd awk
require_cmd sed
require_cmd curl

# --upgrade の入力の決定。ORIGIN に記録した入力を読み、引数で明示されたものだけを上書きする。
# 規則:
#   project-name / languages / base-image / gitignore-targets / second-opinion-engine  明示があればそれ、無ければ記録
#   --claude-remote-control  明示があれば true、無ければ記録（記録が true のときだけ true）
#   --with-*   記録した集合へ明示分を足す。--without-<名前> は、足したあとの集合から外す
#   --no-gitignore  明示があれば false、無ければ記録
#   規範  --playbook-from / --playbook-version の明示は取得元ごと置き換える。
#         --without-playbook は none。それ以外は記録の取得元を再現する
#         （local と ref の無い url は再現できないので --playbook-from の明示を求めて止める）
# 記録が読めない（古い ORIGIN・ORIGIN が無い）ときは記録を一切使わず、引数の明示を求める。
upgrade_merge_inputs() {
  local origin="$OUTPUT_DIR/$ORIGIN_REL_PATH" flag rest
  local src_explicit="false"
  [[ -n "$PLAYBOOK_FROM" || -n "$PLAYBOOK_VERSION" ]] && src_explicit="true"

  if ! dcb_origin_load_inputs "$origin"; then
    # 必須の引数がそろっていれば、案内だけ出して続ける（正しい使い方なので error: は付けない）。
    if [[ -n "$PROJECT_NAME" && ${#LANGUAGES[@]} -gt 0 ]]; then
      echo "note: --upgrade: $origin に生成時の入力の記録が無いため、明示した引数で生成し、記録し直します。" >&2
      return 0
    fi
    if [[ -f "$origin" ]]; then
      echo "error: --upgrade: $origin に生成時の入力の記録がありません（古い版の記録、または欠落）。" >&2
    else
      echo "error: --upgrade: $origin がありません（このディレクトリは DCB の生成物ではない、または記録が消えています）。" >&2
    fi
    echo "       記録から入力を再現できないため、生成時と同じ引数を明示してください:" >&2
    echo "         --project-name <name> --languages <csv>（必須）" >&2
    echo "         --with-*（使っていたもの） --base-image --no-gitignore --gitignore-targets --second-opinion-engine --claude-remote-control --no-update-check" >&2
    echo "         --with-playbook / --playbook-version <tag> / --playbook-from <path|url>（規範を置いていたもの）" >&2
    echo "       出力先は --output-dir で指定します（既定は現在のディレクトリ）。明示した引数で生成し、記録し直します。" >&2
    exit 1
  fi

  [[ -n "$PROJECT_NAME" ]] || PROJECT_NAME="$ORIGIN_IN_PROJECT_NAME"
  if [[ ${#LANGUAGES[@]} -eq 0 ]]; then
    IFS=',' read -ra LANGUAGES <<< "$ORIGIN_IN_LANGUAGES"
  fi
  if [[ -n "$ORIGIN_IN_FLAGS" ]]; then
    IFS=',' read -ra rest <<< "$ORIGIN_IN_FLAGS"
    for flag in "${rest[@]}"; do
      [[ -n "$flag" ]] && WITH_SET+=("$flag")
    done
  fi
  if [[ -z "$BASE_IMAGE_OVERRIDE" && "$ORIGIN_IN_BASE_IMAGE_MODE" == "override" ]]; then
    BASE_IMAGE_OVERRIDE="$ORIGIN_IN_BASE_IMAGE"
  fi
  if [[ "$MANAGE_GITIGNORE_EXPLICIT" != "true" ]]; then
    MANAGE_GITIGNORE="$ORIGIN_IN_MANAGE_GITIGNORE"
  fi
  if [[ "$GITIGNORE_TARGETS_EXPLICIT" != "true" ]]; then
    GITIGNORE_TARGETS="$ORIGIN_IN_GITIGNORE_TARGETS"
  fi
  if [[ "$SECOND_OPINION_ENGINE_EXPLICIT" != "true" ]]; then
    SECOND_OPINION_ENGINE_OPT="$ORIGIN_IN_SECOND_OPINION_ENGINE"
  fi
  # 引き継ぐのは、明示も --no-claude-remote-control も無いときだけ。記録が true 以外なら
  # ORIGIN の破損として止める（黙って未指定として扱うと、次の生成で行が消える）。
  if [[ "$CLAUDE_REMOTE_CONTROL_EXPLICIT" != "true" && "$NO_CLAUDE_REMOTE_CONTROL" != "true" && "$ORIGIN_IN_CLAUDE_REMOTE_CONTROL_SET" == "true" ]]; then
    if [[ "$ORIGIN_IN_CLAUDE_REMOTE_CONTROL" != "true" ]]; then
      echo "error: ORIGIN の input:claude-remote-control の値が不正です（$ORIGIN_IN_CLAUDE_REMOTE_CONTROL。true のはず）。ORIGIN の破損の可能性があるため止めます。記録を外すなら --no-claude-remote-control を指定してください。" >&2
      exit 1
    fi
    CLAUDE_REMOTE_CONTROL="true"
  fi
  # 引き継ぐのは、--update-check も --no-update-check も無いときだけ。記録は off だけが書かれるので、
  # off 以外は ORIGIN の破損として止める。
  if [[ "$UPDATE_CHECK_ON_EXPLICIT" != "true" && "$NO_UPDATE_CHECK_EXPLICIT" != "true" && "$ORIGIN_IN_UPDATE_CHECK_SET" == "true" ]]; then
    if [[ "$ORIGIN_IN_UPDATE_CHECK" != "off" ]]; then
      echo "error: ORIGIN の input:update-check の値が不正です（$ORIGIN_IN_UPDATE_CHECK。off のはず）。ORIGIN の破損の可能性があるため止めます。記録を外すなら --update-check を指定してください。" >&2
      exit 1
    fi
    UPDATE_CHECK_OFF="true"
  fi

  if [[ "$src_explicit" == "true" || "$WITH_PLAYBOOK" == "false" ]]; then
    : # 明示された取得元（または明示の opt-out）をそのまま使う
  elif [[ "$ORIGIN_IN_PLAYBOOK" == "installed" ]]; then
    case "$ORIGIN_IN_PLAYBOOK_SOURCE" in
      tag)      PLAYBOOK_VERSION="$ORIGIN_IN_PLAYBOOK_REF" ;;
      adjacent) WITH_PLAYBOOK="true" ;;
      url)
        if [[ -n "$ORIGIN_IN_PLAYBOOK_REF" ]]; then
          PLAYBOOK_FROM="$ORIGIN_IN_PLAYBOOK_REF"
        fi
        ;;
    esac
    if [[ "$ORIGIN_IN_PLAYBOOK_SOURCE" == "local" || ( "$ORIGIN_IN_PLAYBOOK_SOURCE" == "url" && -z "$ORIGIN_IN_PLAYBOOK_REF" ) ]]; then
      echo "error: --upgrade: 規範の取得元（$ORIGIN_IN_PLAYBOOK_SOURCE）は記録から再現できません。" >&2
      echo "       ローカルのパスや、@ ? # を含む URL は記録していません。--playbook-from <path|url> で取得元を明示してください。" >&2
      exit 1
    fi
  elif [[ "$WITH_PLAYBOOK" != "true" ]]; then
    WITH_PLAYBOOK="false"
  fi
  return 0
}

# 旧 ORIGIN の absent: を 1 度だけ読み、UPGRADE_ABSENT_RECORDED へ持つ。hash: の無い absent: は
# 生成物でないパスの記録（壊れた記録）なので引き継がず、警告して捨てる。
upgrade_load_absent() {
  local origin="$OUTPUT_DIR/$ORIGIN_REL_PATH" kind rel
  UPGRADE_ABSENT_RECORDED=$'\n'
  [[ -f "$origin" ]] || return 0
  while IFS=$'\t' read -r kind rel; do
    [[ -n "$kind" ]] || continue
    if [[ "$kind" == "ok" ]]; then
      UPGRADE_ABSENT_RECORDED="${UPGRADE_ABSENT_RECORDED}${rel}"$'\n'
    else
      echo "warn: --upgrade: ORIGIN の absent:$rel には対応する hash: が無い（生成物でない）ため、引き継がずに捨てます。" >&2
    fi
  done < <(awk '
    /^hash:/ { l = substr($0, 6); sub(/=[^=]*$/, "", l); h[l] = 1; next }
    /^absent:/ { l = substr($0, 8); sub(/=[^=]*$/, "", l); a[++n] = l }
    END { for (i = 1; i <= n; i++) printf "%s\t%s\n", (a[i] in h) ? "ok" : "bad", a[i] }
  ' "$origin")
}

if [[ "$UPGRADE" == "true" ]]; then
  # 出力先の既定は現在のディレクトリ（生成先の中で実行する想定）。--project-name から
  # $PWD/<name> を導くと、記録から読む名前と出力先の関係が循環する。
  [[ -n "$OUTPUT_DIR" ]] || OUTPUT_DIR="$PWD"
  upgrade_merge_inputs
  upgrade_load_absent
  # 外す前の集合を残してから、--without-<名前> の分を外す（同名の --with- との同時指定は検査で除いてある）。
  UPGRADE_PREV_WITH=(${WITH_SET[@]+"${WITH_SET[@]}"})
  if [[ ${#WITHOUT_SET[@]} -gt 0 ]]; then
    kept=()
    for w in ${WITH_SET[@]+"${WITH_SET[@]}"}; do
      drop="false"
      for x in "${WITHOUT_SET[@]}"; do [[ "$w" == "$x" ]] && drop="true"; done
      [[ "$drop" == "true" ]] || kept+=("$w")
    done
    WITH_SET=(${kept[@]+"${kept[@]}"})
  fi
fi

[[ -n "$PROJECT_NAME" ]] || { echo "error: --project-name is required" >&2; usage; exit 1; }
# プロジェクト名は compose のマウントパス・workspaceFolder・sed 置換に流れるため、
# それらを壊す文字を拒否する（| & は sed、: は compose の volume 記法、/ \ はパス、
# " は生成 JSON の文字列リテラル）。
if [[ "$PROJECT_NAME" == *['|&:/\"']* ]]; then
  echo "error: --project-name must not contain any of: | & : / \\ \"" >&2
  exit 1
fi
[[ ${#LANGUAGES[@]} -gt 0 ]] || { echo "error: --languages is required" >&2; usage; exit 1; }

for i in "${!LANGUAGES[@]}"; do
  LANGUAGES[i]=$(echo "${LANGUAGES[i]}" | xargs)
done
for lang in "${LANGUAGES[@]}"; do
  case "$lang" in
    node|go|python|php|rust|ruby) ;;
    *) echo "error: unsupported language: $lang (supported: node, go, python, php, rust, ruby)" >&2; exit 1 ;;
  esac
done
# --with-* で選択された装備に含まれるか。has_language と対になる述語。
# --second-opinion-engine の検証（下）が使うため、ここ（引数解析の直後）で定義する。
# WITH_SET は空になり得るため、未束縛展開を避けて空配列を安全に扱う。
has_with() {
  local target="$1" w
  for w in ${WITH_SET[@]+"${WITH_SET[@]}"}; do [[ "$w" == "$target" ]] && return 0; done
  return 1
}

# --second-opinion-engine は、生成の前（何も書く前）に検証する。
# 利用者が明示した値が不正なら止める。--upgrade で ORIGIN から引き継いだ値は、
# 未知の値なら ORIGIN の破損として止め、選んでいない・記入欄が出ない構成のために
# 使えなくなっただけなら、警告して空に戻す（そうしないと --without-<エンジン> のあと
# どの引数でも --upgrade が通らなくなる）。空文字の明示は値の誤りとして止める。
if [[ "$SECOND_OPINION_ENGINE_EXPLICIT" == "true" && -z "$SECOND_OPINION_ENGINE_OPT" ]]; then
  echo "error: --second-opinion-engine には gemini / antigravity / codex のいずれかが必要です。" >&2
  exit 1
fi
if [[ -n "$SECOND_OPINION_ENGINE_OPT" ]]; then
  if [[ "$SECOND_OPINION_ENGINE_EXPLICIT" == "true" ]]; then
    soe_label="--second-opinion-engine $SECOND_OPINION_ENGINE_OPT"
  else
    soe_label="ORIGIN の input:second-opinion-engine=$SECOND_OPINION_ENGINE_OPT"
  fi
  case "$SECOND_OPINION_ENGINE_OPT" in
    gemini|antigravity|codex) ;;
    *)
      if [[ "$SECOND_OPINION_ENGINE_EXPLICIT" == "true" ]]; then
        echo "error: --second-opinion-engine must be one of: gemini, antigravity, codex（指定: $SECOND_OPINION_ENGINE_OPT）" >&2
      else
        echo "error: ORIGIN の input:second-opinion-engine の値が不正です（$SECOND_OPINION_ENGINE_OPT。gemini / antigravity / codex のいずれかのはず）。ORIGIN の破損の可能性があるため止めます。" >&2
      fi
      exit 1
      ;;
  esac
  soe_problem=""
  if ! has_with gemini && ! has_with antigravity && ! has_with codex; then
    soe_problem="--with-gemini も --with-antigravity も --with-codex も選んでいない構成では、.env.example に SECOND_OPINION_ENGINE の記入欄を出さず、指定の行き先がありません"
  elif ! has_with "$SECOND_OPINION_ENGINE_OPT"; then
    soe_problem="--with-$SECOND_OPINION_ENGINE_OPT で選んでいないエンジンは指定できません"
  fi
  if [[ -n "$soe_problem" ]]; then
    if [[ "$SECOND_OPINION_ENGINE_EXPLICIT" == "true" ]]; then
      echo "error: $soe_label: $soe_problem。" >&2
      exit 1
    fi
    echo "warning: $soe_label は、今回の構成では使えません（$soe_problem）。ORIGIN の記録を外し、指定が無いときの決め方に戻します。" >&2
    SECOND_OPINION_ENGINE_OPT=""
  fi
fi
if [[ "$CLAUDE_REMOTE_CONTROL_EXPLICIT" == "true" && "$NO_CLAUDE_REMOTE_CONTROL" == "true" ]]; then
  echo "error: --claude-remote-control と --no-claude-remote-control は同時に指定できません。" >&2
  exit 1
fi
if [[ "$UPDATE_CHECK_ON_EXPLICIT" == "true" && "$NO_UPDATE_CHECK_EXPLICIT" == "true" ]]; then
  echo "error: --update-check と --no-update-check は同時に指定できません。" >&2
  exit 1
fi
# --claude-remote-control は、生成の前（何も書く前）に検証する。~/.claude/settings.json を
# 書くのは Claude Code を導入する構成だけなので、--with-claude が要る。--upgrade で
# 記録から引き継いだ値は、--without-claude で行き先が無くなっただけなら警告して外す
# （そうしないと --without-claude のあと --upgrade が通らなくなる）。
if [[ "$CLAUDE_REMOTE_CONTROL" == "true" ]] && ! has_with claude; then
  if [[ "$CLAUDE_REMOTE_CONTROL_EXPLICIT" == "true" ]]; then
    echo "error: --claude-remote-control には --with-claude が必要です（Claude Code を導入しない構成では、設定を書く行き先がありません）。" >&2
    exit 1
  fi
  if [[ "$DRY_RUN" == "true" ]]; then crc_verb="外すことになります（--dry-run のため書き込みません）"; else crc_verb="外します"; fi
  echo "warning: ORIGIN の input:claude-remote-control=true は、今回の構成では使えません（--with-claude を選んでいません）。ORIGIN の記録を$crc_verb。" >&2
  CLAUDE_REMOTE_CONTROL="false"
fi
case "$PLAYBOOK_CONFLICT_POLICY" in
  skip|overwrite|prompt) ;;
  *) echo "error: --playbook-conflict-policy must be one of: skip, overwrite, prompt" >&2; exit 1 ;;
esac

# --playbook-version は既定ソース ojos/ai-playbook のタグ tarball への糖衣。
# 版だけで指定でき、長い archive URL を打たずに済む。任意ソース（別 owner・
# ディレクトリ・任意 URL）は従来どおり --playbook-from を使う。両者は排他:
# 同時指定は「どちらのソースか」が曖昧になるため、片方優先ではなくエラーにする。
if [[ -n "$PLAYBOOK_VERSION" ]]; then
  if [[ -n "$PLAYBOOK_FROM" ]]; then
    echo "error: --playbook-version と --playbook-from は同時に指定できません" >&2
    exit 1
  fi
  PLAYBOOK_FROM="https://github.com/ojos/ai-playbook/archive/refs/tags/${PLAYBOOK_VERSION}.tar.gz"
  # 展開結果を明示する（テスト・利用者確認のため。ネットワーク取得の前に出す）。
  echo "[bootstrap] playbook-version=$PLAYBOOK_VERSION -> $PLAYBOOK_FROM"
fi

[[ -z "$OUTPUT_DIR" ]] && OUTPUT_DIR="$PWD/$PROJECT_NAME"

# Docker サーバーのプラットフォームに基づいてベースイメージを選択する（安全なフォールバック付き）
detect_server_platform() {
  local platform
  if command -v docker >/dev/null 2>&1; then
    platform="$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}' 2>/dev/null || true)"
    if [[ -n "$platform" && "$platform" == */* ]]; then
      printf '%s\n' "$platform"
      return 0
    fi
  fi
  # ブートストラップ中に docker へアクセスできない環境向けのフォールバック。
  printf '%s\n' "linux/amd64"
}

image_supports_platform() {
  local image="$1"
  local os="$2"
  local arch="$3"
  local manifest

  manifest="$(docker manifest inspect "$image" 2>/dev/null || true)"
  [[ -n "$manifest" ]] || return 1

  printf '%s' "$manifest" | grep "\"os\": \"$os\"" >/dev/null || return 1
  printf '%s' "$manifest" | grep "\"architecture\": \"$arch\"" >/dev/null || return 1
  return 0
}

# ベースイメージの候補は版の名前（コードネーム）で固定する。`base:ubuntu` /
# `base:debian` のような浮動タグは、上流が指す版を無告知で進める。上流が
# フロートの指す先を 26.04 へ進めたことで、26.04 に無い apt-key を使う feature
# （gcloud CLI など）の導入が exit 127 で落ちた実績があり、版の名前へ固定することで
# 生成物が上流の都合で追随しないようにする。
#
# Ubuntu は noble（24.04 LTS）。Debian は着手時点で `base:debian` が指す先
# （trixie=13）を実際に --with-gcp 付きで devcontainer build し、同じ apt-key
# 欠落で exit 127 になることを確認した。1 つ前の安定版 bookworm（12）は apt-key を
# 持ち、同じ構成でビルドが通ることも確認済みのため、こちらを候補にした。版を
# 上げるときは、features がすべて新しい版で入ることを確かめてから候補を
# 差し替えること（浮動タグが指す先が壊れていても、固定した候補まで無条件には
# 追随しない）。
BASE_IMAGE_CANDIDATES="mcr.microsoft.com/devcontainers/base:noble mcr.microsoft.com/devcontainers/base:bookworm"

select_base_image() {
  local platform os arch
  local image

  if [[ -n "$BASE_IMAGE_OVERRIDE" ]]; then
    BASE_IMAGE="$BASE_IMAGE_OVERRIDE"
    echo "[bootstrap] base-image=override:$BASE_IMAGE"
    return 0
  fi

  platform="$(detect_server_platform)"
  os="${platform%/*}"
  arch="${platform#*/}"

  if command -v docker >/dev/null 2>&1; then
    for image in $BASE_IMAGE_CANDIDATES; do
      if image_supports_platform "$image" "$os" "$arch"; then
        BASE_IMAGE="$image"
        echo "[bootstrap] base-image=auto:$BASE_IMAGE ($os/$arch)"
        return 0
      fi
    done
  fi

  BASE_IMAGE="${BASE_IMAGE_CANDIDATES%% *}"
  echo "[bootstrap] WARN: no compatible manifest check result; fallback base-image=$BASE_IMAGE ($os/$arch)" >&2
}

select_base_image

# ── 組み込みテンプレート（bash 3 互換） ─────────────────────────────────

# プロジェクトが所有・編集するファイルの一覧（単一の定義。ORIGIN の owned: 行の元）。
# README が「プロジェクトが所有・編集」と書くファイルと一致させる
# （tests/test-owned-list.sh が機械照合する）。生成対象に無いものは記録しない。
project_owned_rel_paths() {
  printf '%s\n' \
    'scripts/acceptance.sh' \
    'scripts/acceptance-remote.sh'
}

# 配布する衛生検査（acceptance.sh の雛形が呼ぶ検査）の相対パス一覧。単一の定義。
# 同じ一覧を doctor.sh（HYGIENE_CHECKS。単体で取得されうるため自前で持つ）と README が
# 書き写している。雛形の呼び出しを含めた四者の一致は tests/test-hygiene-wiring.sh が
# 機械照合する。ここを変えたら雛形（scripts/acceptance.sh）・doctor.sh・README も変えること。
hygiene_check_rel_paths() {
  printf '%s\n' \
    'scripts/check-control-chars.sh' \
    'scripts/check-table-breaks.sh' \
    'scripts/check-doc-links.sh' \
    'scripts/check-shell-portability.sh'
}

# --upgrade の終わりに、衛生検査が acceptance.sh から参照されているかを見て、未配線なら
# 配線を促す案内を出す（終了コードは変えない。doctor.sh の WARN と同じ判定）。
# 判定はファイル名の出現で行う。コメントにファイル名と理由を書けば、意図して呼ばない
# 検査として扱われ、案内は出ない。acceptance.sh が無いときは判定しない。
upgrade_report_unwired_checks() {
  local acceptance="$OUTPUT_DIR/scripts/acceptance.sh" rel name unwired=""
  [[ -f "$acceptance" ]] || return 0
  while IFS= read -r rel; do
    [[ -f "$OUTPUT_DIR/$rel" ]] || continue
    name="${rel##*/}"
    if ! command grep -F -- "$name" "$acceptance" >/dev/null 2>&1; then
      unwired="${unwired}  bash ${rel}"$'\n'
    fi
  done < <(hygiene_check_rel_paths)
  [[ -n "$unwired" ]] || return 0
  echo "[bootstrap] upgrade: 配布した検査が scripts/acceptance.sh から呼ばれていません（置かれただけで、効いていません）。" >&2
  echo "[bootstrap] upgrade: acceptance.sh はプロジェクトの所有物なので、自動では配線しません。次の行を、ran_any の判定（受け入れ条件が未定義の失敗）の手前へ足してください:" >&2
  printf '%s' "$unwired" >&2
  echo "[bootstrap] upgrade: 意図して呼ばない検査は、acceptance.sh にファイル名と理由をコメントで書くと、この案内は出ません。" >&2
}

# 生成する相対パス一覧。mode を廃したため単一の集合。
template_rel_paths() {
  printf '%s\n' \
    '.env.example' \
    '.devcontainer/compose.yaml' \
    '.devcontainer/devcontainer.json' \
    '.github/workflows/identity-guard.yml' \
    '.github/workflows/verify.yml' \
    'scripts/acceptance.sh' \
    'scripts/check-control-chars.sh' \
    'scripts/check-doc-links.sh' \
    'scripts/check-git-config.sh' \
    'scripts/check-no-secrets.sh' \
    'scripts/check-shell-portability.sh' \
    'scripts/check-table-breaks.sh' \
    'scripts/fix-mount-owner.sh' \
    'scripts/install-ai-tools.sh' \
    'scripts/load-project-env.sh' \
    'scripts/loop-gate.sh' \
    'scripts/on-attach.sh' \
    'scripts/post-rebuild-check.sh' \
    'scripts/session-ledger.sh' \
    'scripts/setup-git-identity.sh' \
    'scripts/update-check.sh' \
    'scripts/verify-commit-identity.sh' \
    'scripts/verify-commit-identity-selftest.sh' \
    'scripts/verify.sh'
}

# --with-* の選択に応じて書き出すテンプレートの相対パス。
# 無条件のものは template_rel_paths() が持つ。両者を分けるのは、
# tests/test-template-mirror.sh が「生成対象の全件」を抽出するとき、
# 条件付きのものを取りこぼさないようにするため（あちらは 2 つの関数の本体を
# 別々の書式で読む。1 つの関数へ混ぜると、条件行を抽出できず分類漏れが素通りする）。
#
# 判定は has_with に依るが、この関数の定義位置は has_with より前でよい。呼び出しは
# 書き出し直前（メイン処理）で、そこでは両方とも定義済みになっている。
#
# 条件は if 文で書く。`has_with aws || has_with gcp && printf ...` の形は、bash では
# || と && が同じ優先順位・左結合なので条件の意味自体は等価だが（実測）、どちらも
# 偽のとき関数の終了ステータスが 1 になる。呼び出し側は下記のとおり
# `{ template_rel_paths; conditional_template_rel_paths; } | sort` で集めており、
# bootstrap.sh は set -euo pipefail なので pipefail がこの 1 をパイプライン全体の
# 失敗へ持ち上げ、**装備を選んでいない構成で bootstrap がその場で停止する**
# （実測: 何も出力しないまま終了コード 1）。if 文は条件が偽でも 0 を返すため起きない。
conditional_template_rel_paths() {
  # 外部層の受け入れ条件は、外部状態を持つ構成だけへ配る。cloud 装備を選んでいない
  # 構成へ空の雛形を配ると、使わないファイルを消す作業をさせることになる。
  if has_with aws || has_with gcp || has_with cloudflare; then
    printf '%s\n' 'scripts/acceptance-remote.sh'
  fi
  # 依存の同期検査は npm の記録を読む。node を選んでいない構成へ配っても、常に
  # 「対象が無い」で飛ばすだけのスクリプトが scripts/ に並ぶ。
  if has_language "node"; then
    printf '%s\n' 'scripts/check-deps-installed.sh'
  fi
  # マージ確認フック・セッション協調フックとその配線先、セッションの宛先名の自動付与
  # （claude-session-wrapper.sh）と一覧・宛先の解決（session-peers.sh）は Claude 実行環境の
  # 機構なので --with-claude に従う。
  # .claude/.gitignore は settings.local.json の除外を .claude/ の中で閉じるために配る
  # （生成先の .gitignore 管理セクションへ .claude/ 固有の行を書かないため）。
  if has_with claude; then
    printf '%s\n' \
      '.claude/.gitignore' \
      '.claude/settings.json' \
      'scripts/claude-session-wrapper.sh' \
      'scripts/confirm-merge-hook.sh' \
      'scripts/session-coord-hook.sh' \
      'scripts/session-peers.sh'
  fi
}

get_template_content() {
  local rel="$1"
  case "$rel" in
    '.env.example')
      # プロジェクト固有値の唯一の供給元。ホストからの注入は行わないため、
      # 利用者はこの雛形を .env へ複製して埋める。
      cat <<'TMPL'
# プロジェクト固有の値。.env へ複製して使う（.env は追跡しない）。
#
# ホスト OS の環境変数はコンテナへ注入されない。devcontainer.json の remoteEnv は
# 作業ディレクトリの受け渡し（LOCAL_WORKSPACE_FOLDER）だけを担う。ここに書いた値が
# 唯一の供給元になり、「どの資格情報を使っているか」がファイルとして目に見える。
#
# 認証そのもの（cloud / AI CLI）はコンテナ内で行う。ログイン状態は named volume に
# 残るため、rebuild しても消えない。トークンをこのファイルへ書き写す必要はない。
# 例外は GitHub（gh）だけで、理由は下の GH_TOKEN の項に書く。
__GEMINI_API_KEY_LINES__
__SECOND_OPINION_ENGINE_LINES__

# 新しい版の確認（scripts/update-check.sh）。devcontainer-bootstrap と ai-playbook の新しい安定版が
# あれば、接続時に通知を 1 行出し、対話のシェルで「追従しますか？ [y/N]」と聞く（y なら
# bootstrap.sh --upgrade で追従し、差分を作業ツリーに残して止める。コミット・push・PR はしない）。
# 問い合わせは 1 日 1 回、認証なし。既定は有効。止めるには次の行の # を外す（環境変数で
# UPDATE_CHECK=off を設定しても止まる。環境の値・コマンドで明示した値が .env より優先される）。
# 生成時に --no-update-check を付けると、ORIGIN に記録して --upgrade でも引き継ぐ。
# UPDATE_CHECK=off

# GitHub の PAT（personal access token）。gh がこの名前を直接読む。
#
# 空にすると従来どおり、コンテナ内の `gh auth login` で保存した OAuth トークン
# （~/.config/gh/hosts.yml）が使われる。PAT を持たない利用者はこのまま空でよい。
#
# ただし GITHUB_TOKEN も未設定（または空）であることが条件。gh は
# GH_TOKEN -> GITHUB_TOKEN の順に環境変数を読み、空文字だけを読み飛ばす
# （gh 2.96.0 で実測）。GITHUB_TOKEN に値があると、GH_TOKEN を空にしても
# 保存済み認証へは戻らず GITHUB_TOKEN が使われる。GITHUB_TOKEN は恒久的に
# 設定しないこと。空の GH_TOKEN は GITHUB_TOKEN に対する盾にならない。
#
# ここへ PAT を書き写すのは、gh の OAuth App に「ユーザー × アプリ × scope あたり
# 10 トークン」の上限があるため。上限に達した状態でどこかの環境が認証すると、
# GitHub が既存のトークンを 1 本破棄する（理由コード max_for_app）。溜まる単位は
# 環境ではなく認証の回数で、`gh auth login` も `gh auth refresh` も自分の古い枠を
# 返さない。失効に気づいた環境が再認証し、それがまた別の環境を殺す形で連鎖する。
# これは実運用のセキュリティログで、理由コード max_for_app として確定している。
# PAT は OAuth App の認可ではないため、この枠の外にある。
#
# gh 自身が読む名前をそのまま使う。GIT_IDENTITY_* が別名なのと方針が逆に見えるが、
# 理由が違う。git は自身が読む名前（GIT_AUTHOR_EMAIL 等）を環境へ置くと
# user.useConfigOnly の保護が無効になるため別名にしている。gh には、環境変数を
# 置くことで無効化される保護が無い。別名にしても受け渡しの仕掛けが増えるだけになる。
#
# 設定しているあいだ `gh auth login` は効かなくなる（env が優先される）。これは
# 制約ではなく安全装置として扱う。うっかり再認証して他環境のトークンを殺す事故が
# 構造的に起きなくなる。設定中は login を実行しないこと。実行しても使われないまま
# OAuth トークンが 1 本発行され、上限に達していれば他環境の 1 本が消えるだけになる。
GH_TOKEN=

# git のコミット identity。scripts/setup-git-identity.sh が local へ適用する。
#
# GIT_AUTHOR_NAME / GIT_AUTHOR_EMAIL という名前を使わないのは、それが git 自身の読む
# 環境変数だから。環境に置くと local 設定を持たないリポジトリでも identity が解決でき、
# user.useConfigOnly による保護（未設定なら commit を止める）が無効になる。
GIT_IDENTITY_NAME=
GIT_IDENTITY_EMAIL=
__SESSION_HOST_LABEL_LINES__
TMPL
      ;;
    '.devcontainer/compose.yaml')
      # 永続 volume は構成に応じて条件配線する（__VOLUME_MOUNTS__ /
      # __VOLUME_SECTION__ を render_content が置換）。gh は常時、cloud と AI ツールは
      # 選択時のみ。docker socket は常に明示。
      # codex のサンドボックスの緩和（securityOpt）は compose.yaml に置かず、devcontainer.json 側に置く（#543）。
      cat <<'TMPL'
services:
  app:
    # 版の名前（コードネーム）で固定している。浮動タグ（ubuntu / debian / latest /
    # タグ無し）へ戻さないこと。版を上げるときは、features がすべて新しい版で
    # 入ることを確かめてから変えること。
    image: __BASE_IMAGE__
    volumes:
      - ..:/workspaces/__PROJECT_NAME__:cached
      # docker-outside-of-docker feature 用（compose 利用時は feature 側の mounts が適用されないため明示）
      - /var/run/docker.sock:/var/run/docker-host.sock
__VOLUME_MOUNTS__
    command: sleep infinity
    # PID 1 を Docker の組み込みの init にして、孤児になったプロセスを回収させる。
    # sleep は子を回収しないため、これが無いと、コンテナの中で親を失ったプロセス
    # （シェル・git・テストの子など）がゾンビとして溜まり続け、数日でプロセス数の
    # 上限に達する。そうなると docker exec（エディタの接続）もコンテナ内のセッションも
    # 止まる。消さないこと。効かせるにはコンテナの作り直しが要る。
    init: true
__VOLUME_SECTION__
TMPL
      ;;
    '.devcontainer/devcontainer.json')
      # docker はリッチさ（buildx + compose-switch）を全生成物で標準化。
      # cloud（aws/gcp/cloudflare/terraform）と cloud/AI の VS Code 拡張は --with-* に応じて
      # 条件配線する（__IF_WITH_*__ / __WITH_EXTENSIONS__ を render_content が処理）。
      # 条件行は末尾カンマ付きで置き、write_file の perl 除去 + jq 整形で末尾カンマを畳む。
      # 静的解析器 shellcheck は ripgrep / tmux と同じく常時同梱する（--with-* を増やさない）。
      # この生成物が配る scripts/* は言語やフラグに依らず必ずシェルスクリプトであり、
      # 受け入れ条件の雛形（scripts/acceptance.sh）が静的解析を前提にできる価値が、
      # feature 1 つぶんのビルド時間を上回る。
      cat <<'TMPL'
{
  "name": "__PROJECT_NAME__",
  "dockerComposeFile": "compose.yaml",
  "service": "app",
  "workspaceFolder": "/workspaces/__PROJECT_NAME__",
  "shutdownAction": "stopCompose",
__SECURITY_OPT__
  "features": {
    "ghcr.io/devcontainers/features/common-utils:1": {
      "configureZsh": true
    },
    "ghcr.io/devcontainers/features/docker-outside-of-docker:1": {
      "version": "latest",
      "moby": false,
      "dockerDashComposeVersion": "latest",
      "installDockerComposeSwitch": true,
      "installDockerBuildx": true
    },
    "ghcr.io/devcontainers-extra/features/ripgrep:1": {},
    "ghcr.io/devcontainers-extra/features/shellcheck:1": {},
    "ghcr.io/devcontainers-extra/features/tmux-apt-get:1": {},
    "ghcr.io/devcontainers/features/github-cli:1": {},
    "__IF_RUNTIME_NODE__": "ghcr.io/devcontainers/features/node:1",
    "__IF_RUNTIME_GO__": "ghcr.io/devcontainers/features/go:1",
    "__IF_RUNTIME_PYTHON__": "ghcr.io/devcontainers/features/python:1",
    "__IF_RUNTIME_PHP__": "ghcr.io/devcontainers/features/php:1",
    "__IF_RUNTIME_RUST__": "ghcr.io/devcontainers/features/rust:1",
    "__IF_RUNTIME_RUBY__": "ghcr.io/devcontainers/features/ruby:1",
    "__IF_WITH_AWS__": "ghcr.io/devcontainers/features/aws-cli:1",
    "__IF_WITH_GCP__": "ghcr.io/dhoeric/features/google-cloud-cli:1",
    "__IF_WITH_CLOUDFLARE__": "ghcr.io/devcontainers-extra/features/cloudflared:1",
    "__IF_WITH_TERRAFORM__": "ghcr.io/devcontainers/features/terraform:1"
  },
  "remoteEnv": {
    "LOCAL_WORKSPACE_FOLDER": "${localWorkspaceFolder}"
  },
__ON_CREATE_COMMAND__
  "postCreateCommand": "bash scripts/fix-mount-owner.sh && bash scripts/install-ai-tools.sh",
  "postAttachCommand": "bash scripts/on-attach.sh",
  "customizations": {
    "vscode": {
      "extensions": [
__LANGUAGE_EXTENSIONS__
__WITH_EXTENSIONS__
        "ms-azuretools.vscode-containers"
      ],
__VSCODE_SETTINGS__
    }
  }
}
TMPL
      ;;
    '.github/workflows/identity-guard.yml')
      # コミット identity の検証ゲート。判定は scripts/verify-commit-identity.sh に置き、
      # ワークフローはそれを呼ぶだけ（CI と手元で同じコードを走らせる）。許可 author email は
      # リポジトリ変数 vars.ALLOWED_AUTHOR_EMAILS を env 経由でスクリプトへ渡す（固有 email を
      # 生成物に焼き込まない）。pull_request と push(main) の 2 系統を張る。
      cat <<'TMPL'
name: identity-guard

# コミット identity の検証ゲート。
#
# git identity の適用漏れにより、別アカウントの identity のコミットが main に
# 直接入り、GitHub の Contributors に意図しないアカウントが現れる事故を防ぐ。
# 適用漏れそのものは scripts/setup-git-identity.sh が塞ぎ、ここはその検知層。
#
# 判定ロジックは scripts/verify-commit-identity.sh に置く。CI と手元で同じ
# コードを走らせ、push 前にローカルで先に落とせるようにするため。
#
# 許可 author email は生成物に焼き込まず、リポジトリ変数から渡す:
#   利用側リポジトリの Settings > Secrets and variables > Actions > Variables に
#   ALLOWED_AUTHOR_EMAILS を作成し、許可する author email を設定する
#   （複数はカンマまたは空白区切り。例: "you@example.com"）。
#
# 2 系統を張る:
#   - pull_request: PR に含まれる全コミットを検査する（通常経路）
#   - push(main):   main の全履歴を検査する（PR を経由しない直接 push を捕捉）
#                   直接 push こそが混入の原因なので、こちらを省略しない。

on:
  pull_request:
    types: [opened, synchronize, reopened]
  push:
    branches: [main]

permissions:
  contents: read

jobs:
  verify-commit-identity:
    runs-on: ${{ vars.ACTIONS_RUNS_ON || 'ubuntu-latest' }}
    steps:
      - uses: actions/checkout@v7
        with:
          # 範囲指定で履歴を辿るため全履歴が要る。
          fetch-depth: 0

      # 判定そのものが壊れていないかを、仕込みのリポジトリで先に確かめる。
      # 本物の履歴だけでは、落ちるべき形も「何でも通る」状態も見えないため。
      - name: Identity selftest
        run: bash scripts/verify-commit-identity-selftest.sh

      - name: Verify commit identity
        env:
          # 固有 email を焼き込まず、リポジトリ変数から許可 author email を渡す。
          ALLOWED_AUTHOR_EMAILS: ${{ vars.ALLOWED_AUTHOR_EMAILS }}
          EVENT_NAME: ${{ github.event_name }}
          BASE_SHA: ${{ github.event.pull_request.base.sha }}
          HEAD_SHA: ${{ github.event.pull_request.head.sha }}
        run: |
          if [ "$EVENT_NAME" = "pull_request" ]; then
            bash scripts/verify-commit-identity.sh "${BASE_SHA}..${HEAD_SHA}"
          else
            bash scripts/verify-commit-identity.sh --full
          fi
TMPL
      ;;
    '.github/workflows/verify.yml')
      # 受け入れ検証（scripts/verify.sh）を CI で回すゲート。判定は verify.sh /
      # acceptance.sh 側に置き、ワークフローは段取りだけを持つ（identity-guard.yml と
      # 同じ方針）。言語ランタイムやツールの導入は持たない。何が必要かは acceptance.sh が
      # 何を検査するかに従属し、プロジェクトごとに違うため、位置だけをコメントで示す。
      cat <<'TMPL'
name: verify

# 受け入れ検証（scripts/verify.sh）を CI で回すゲート。
#
# verify.sh / loop-gate.sh は手元で走らせる前提の実行体で、回し忘れても何も
# 起きない。ローカル事前ゲートを通していない PR は、受け入れ条件を満たさないまま
# レビューへ届く。ゲートを整備しても実行を忘れられるなら、守られている外観だけが
# 残る。ここが担うのは判定ではなく「実行されること」の側である。
#
# 判定ロジックはこのファイルへ書き写さない。scripts/verify.sh を呼ぶだけにして、
# 手元と CI が同じコードで判定するようにする。書き写すと、手元で緑・CI で赤に
# なったときにどちらが正しいのかを決められなくなる。
#
# 2 系統を張る:
#   - pull_request: マージ前に落とす（通常経路）
#   - push(main):   PR を経由しない直接 push と、マージ後の統合状態を検査する。
#                   並列に進む PR は互いの変更を見ないまま緑になるため、統合して
#                   初めて壊れる組み合わせがある。こちらを省略しない。

on:
  pull_request:
    types: [opened, synchronize, reopened]
  push:
    branches: [main]

permissions:
  contents: read

# 同じ PR への連続 push で古い実行を積み残さない。
#
# main では取り消さない。push(main) が見ているのはマージ後の統合状態そのもので、
# 続く push で前の実行を消すと「どのコミットから壊れたか」を追えなくなる。
# pull_request では最新の head だけが関心の対象なので取り消す。
#
# 取り消さないことと直列化しないことは別の要求である。push 側のグループ鍵に
# github.ref を使うと、main への push はどのコミットでも同じ ref
# （refs/heads/main）になるため、cancel-in-progress: false と組み合わさって
# 「取り消されない代わりに同じグループで直列にキュー待ちする」状態になる。
# 連続してマージしたときに後続の実行が待たされ、統合状態を素早く追うという
# 目的に反する。github.sha を使い、push はコミットごとに別グループへ分ける
# ことで、取り消しも待ちも起きないようにする。
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.sha }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

jobs:
  verify:
    runs-on: ${{ vars.ACTIONS_RUNS_ON || 'ubuntu-latest' }}

    # fork からの PR の扱い: この雛形はスキップしない。
    #
    # scripts/verify.sh 自体は Secrets を必要とせず、permissions: contents: read で
    # 足りる。これは fork からの PR に既に与えられている権限であり、走らせられない
    # 理由が無い。スキップすれば、最も検証が要る外部からの変更にだけゲートが
    # 掛からなくなる。スキップの根拠は「その権限では実行できない」ことに限り、
    # 「赤くなりうるから」では外さない。
    #
    # ただし fork からの PR には Secrets もリポジトリ変数（vars）も渡らない。
    # scripts/acceptance.sh へ vars / Secrets に依存する検査を足すと、その検査は
    # fork からの PR でだけ供給元を失う。fail-closed な検査であれば常に赤くなり、
    # 赤が定常状態のゲートは誰も見なくなる。足す側で次のどちらかを選ぶこと。
    #   - 供給元を要する検査を acceptance.sh へ入れず、それ専用のワークフローに
    #     置く（例: 許可 author email を要するコミット identity の検査）。
    #   - fork からの PR を受け付けないリポジトリなら、次の 1 行を有効にする。
    #
    # 条件は fork の真偽で書く。よく使われる
    # `head.repo.full_name == github.repository` の形は、push では
    # github.event.pull_request が無く左辺が空になるため、push(main) の系統まで
    # 丸ごとスキップされる（あちらの形が成り立つのは pull_request だけを契機に
    # 持つワークフロー）。
    # if: github.event.pull_request.head.repo.fork != true

    steps:
      - uses: actions/checkout@v7
        with:
          # 全履歴・全 ref を取る。
          #
          # 既定（fetch-depth: 1）は対象の ref 1 本を深さ 1 で取るだけで、既定
          # ブランチの追跡枝（origin/main）が作られない。ここで起きるのは「範囲が
          # 解決できずに落ちる」ことではなく、範囲を HEAD の全履歴へ落としたうえで、
          # その全履歴が 1 コミットしか無い状態で通過することである。落ちるなら
          # 気づけるが、これは偽の緑になる。
          #
          # 実測（許可外 author を 1 件含む 2 コミットの PR に対する identity 検証）:
          #   深さ 1 -> 検査対象 1 件 / exit 0 で通過
          #   全履歴 -> 検査対象 2 件 / exit 1 で検出
          #
          # acceptance.sh へ履歴を見る検査を足した時点でこの差が効くため、雛形の
          # 側で全履歴を取っておく。
          fetch-depth: 0

      # ── プロジェクトの前提はここへ足す ──────────────────────────────────────
      #
      # 言語ランタイムの用意・ツール（静的解析器など）の導入・依存のインストールは
      # この雛形が持たない。何が必要かは scripts/acceptance.sh が何を検査するかに
      # 従属し、プロジェクトごとに違う。雛形が中途半端に決め打つと、使わない手順を
      # 毎回消す作業をさせることになる。
      #
      # 例（そのまま貼らず、実態に合わせて書く）:
      #   - uses: actions/setup-node@v7
      #     with:
      #       node-version: '24'
      #   - run: npm ci
      #   - run: sudo apt-get update && sudo apt-get install -y shellcheck

      - name: Verify acceptance
        env:
          # CI には .env が無いため、リポジトリ変数がここでの唯一の供給元になる。
          # acceptance.sh が許可 author email を要する検査を持つ構成のために渡す。
          # 要らない構成では空のまま渡り、何も起きない。
          #   利用側リポジトリの Settings > Secrets and variables > Actions >
          #   Variables に ALLOWED_AUTHOR_EMAILS を作成する
          #   （複数はカンマまたは空白区切り。例: "you@example.com"）。
          ALLOWED_AUTHOR_EMAILS: ${{ vars.ALLOWED_AUTHOR_EMAILS }}
        run: bash scripts/verify.sh
TMPL
      ;;
    'scripts/install-ai-tools.sh')
      # 選択された AI CLI のみを無条件に導入する（--with-* による明示 opt-in）。
      # トークン有無での自動インストールは行わない。__AI_INSTALL_LINES__ は
      # render_content が選択 AI ツール分の install 行に置換する（未選択なら空）。
      # 永続 volume の所有権修復は fix-mount-owner.sh が postCreate の先頭で行う。
      #
      # 雛形の地の文へ装備名を列挙しないこと。ヒアドキュメント内は構成によらず
      # そのまま生成物へ入るため、列挙すると選ばれていない装備の名前が残る。
      # 「そのフラグを指定しなければ関連する記述が 1 行も入らない」を、テストが
      # 生成物ツリー全体の grep で検査している（test-antigravity.sh）。
      cat <<'TMPL'
#!/usr/bin/env bash
# 選択された AI CLI ツールを導入する（生成時に --with-* で選ばれたものだけ）。
set -euo pipefail

# 版の比較。`sort -V` は BSD 系に無い版があるので使わない。3 つの数へ分けて
# 桁ごとに比べる。
#
# 読めない綴りは「古い」として扱う（fail-closed）。入れ替えは冪等で副作用が
# 小さい一方、読めないまま通すと、要件を満たさない CLI で回り続けることになる。
# プレリリースの印（"2.1.314-beta.1" の "-beta.1"）が付いた版は、同じ番号の正式版
# より前のものなので、番号が下限と同じなら「古い」とする。
ai_cli_version_is_old() {
  local have="$1" want="$2"
  awk -v have="$have" -v want="$want" '
    function num(s, part) { split(s, a, "."); return a[part] + 0 }
    BEGIN {
      if (have !~ /^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$/) { exit 0 }   # 読めない → 古い扱い
      pre = (have ~ /-/); sub(/-.*$/, "", have)
      for (i = 1; i <= 3; i++) {
        h = num(have, i); w = num(want, i)
        if (h > w) { exit 1 }
        if (h < w) { exit 0 }
      }
      exit pre ? 0 : 1
    }'
}

# CLI の `--version` の出力から、版の綴りを取り出す。出力は CLI ごとに
# "2.1.296 (名前)" や "名前 0.162.1" のように違い、"v1.3.5" や "0.66.0-preview.1"
# の形もありうるので、最初に現れる数の 3 つ組を、プレリリースの印ごと取る
# （前置の v は落とす。印は ai_cli_version_is_old が見る）。
# 取れなければ空を返す（呼び出し側が古い扱いにする）。
# `--version` が非 0 で終わったときは、出力に数字があっても版として読まない
# （"Node.js 22.0.0 is required" のようなエラーの数字を、CLI の版と取り違えないため）。
# 出力に違う版が 2 つ以上あるとき（"New version 2.2.0 available" のような知らせが
# 混じるなど）も、どれが CLI 自身の版か決められないので、読めない扱いにする。
ai_cli_version() {
  local out vers
  out="$("$1" --version 2>/dev/null)" || return 0
  vers="$(printf '%s\n' "$out" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?' | sort -u)" || true
  case "$vers" in *$'\n'*) return 0 ;; esac
  printf '%s' "$vers"
}

# npm 配布の CLI を導入する。第 3 引数に版の下限を渡すと、在るときも版を見る。
#
# 下限が無ければ「PATH に在れば飛ばす」だけ。下限があるときは、古い版が先に入って
# いる環境が更新されず黙って残ることを避けるため、下限未満なら @latest で入れ替え、
# 入れたあとも下限未満なら失敗にする。入れ替えるときは、名前・今の版・下限を出す。
install_if_missing() {
  local cmd="$1"
  local pkg="$2"
  local min="${3:-}"
  local have=""
  if command -v "$cmd" >/dev/null 2>&1; then
    if [[ -z "$min" ]]; then
      echo "[install-ai-tools] $cmd already installed, skipping"
      return 0
    fi
    have="$(ai_cli_version "$cmd")"
    if ! ai_cli_version_is_old "$have" "$min"; then
      echo "[install-ai-tools] $cmd ${have} already installed (>= $min), skipping"
      return 0
    fi
    echo "[install-ai-tools] $cmd ${have:-（版を読めません）} は $min 未満です。入れ替えます ..."
  else
    echo "[install-ai-tools] installing $pkg ..."
  fi

  if [[ -z "$min" ]]; then
    npm install -g "$pkg" || return 1
    echo "[install-ai-tools] $cmd installed: $(command -v "$cmd")"
    return 0
  fi

  # 呼び出し側が `|| ...` で包んでも set -e が効かなくなるので、失敗は明示で返す。
  npm install -g "${pkg}@latest" || return 1
  # 入れ替える前の場所をシェルが覚えていると、古い本体を読み直してしまう。
  hash -r
  have="$(ai_cli_version "$cmd")"
  if ai_cli_version_is_old "$have" "$min"; then
    echo "[install-ai-tools] error: 導入後も $cmd の版が $min 未満です（実際: ${have:-不明}、$(command -v "$cmd" || echo 'PATH に無い')）" >&2
    echo "                   npm の導入先（$(npm prefix -g 2>/dev/null || echo '不明')/bin）より前に別の $cmd があるか、導入先が PATH に無い可能性があります。" >&2
    return 1
  fi
  echo "[install-ai-tools] $cmd installed: $(command -v "$cmd") (${have})"
}

__AGY_FUNCTION_LINES__
__CODEX_FUNCTION_LINES__
__CLAUDE_FUNCTION_LINES__
__AI_INSTALL_LINES__
echo "[install-ai-tools] done"
TMPL
      ;;
    'scripts/fix-mount-owner.sh')
      # 永続 volume のマウント先の所有権を remoteUser へ戻す。postCreate の先頭で
      # 走らせ、CLI 導入やログインより前に書き込み可能にする。
      # __MOUNT_OWNER_LINES__ は render_content が対象ディレクトリ分の行へ置換する。
      cat <<'TMPL'
#!/usr/bin/env bash
# fix-mount-owner.sh — 永続 named volume のマウント先を remoteUser 所有へ戻す。
#
# 空の named volume を初回マウントすると、マウントポイントは Docker デーモン
# （root）により root:root 所有で作られる。remoteUser が書き込めず、
# `gh auth login` や AI CLI のログインが Permission denied で落ちる。
#
# 対象は AI ツールに限らない。gh / aws / gcloud の認証ディレクトリも永続化する。
# ネストしたマウント先（~/.config/gh、~/.config/gcloud）は親 ~/.config が
# 先に root:root で作られる経路があるため、親も対象に含める。
#
# 終了コードは常に 0。ここで落ちると postCreate が止まり、CLI 導入まで到達しない。
# 「認証はできないが環境は立ち上がる」ほうが、原因の切り分けができるぶん実害が小さい。
# 失敗は WARN として標準エラーへ出す（握りつぶさない）。
set -uo pipefail

log()  { echo "[fix-mount-owner] $*"; }
warn() { echo "[fix-mount-owner] WARN: $*" >&2; }

# sudo は -n（非対話）で使う。パスワードを要求する環境で -n を落とすと、
# postCreate が入力待ちのまま固まり、原因が見えない形で rebuild が終わらなくなる。
sudo_chown() {
  local recursive="$1" target="$2"
  if ! command -v sudo >/dev/null 2>&1; then
    warn "sudo not available; cannot fix owner of $target"
    return 1
  fi
  if [[ "$recursive" == "recursive" ]]; then
    sudo -n chown -R "$(id -un):$(id -gn)" "$target" 2>/dev/null
  else
    sudo -n chown "$(id -un):$(id -gn)" "$target" 2>/dev/null
  fi
}

owned_by_me() {
  local owner
  owner="$(stat -c %U "$1" 2>/dev/null || stat -f %Su "$1" 2>/dev/null || echo '')"
  [[ "$owner" == "$(id -un)" ]]
}

# 親ディレクトリは非再帰で直す。~/.config 配下には他ツールの設定も入るため、
# 再帰 chown で無関係なファイルの所有権まで書き換えない。
fix_parent() {
  local parent="$1"
  [[ -d "$parent" ]] || return 0
  # $HOME 自身と / は対象外。ここを再帰的に遡ると影響範囲が読めなくなる。
  [[ "$parent" != "$HOME" && "$parent" != "/" ]] || return 0
  owned_by_me "$parent" && return 0
  if sudo_chown shallow "$parent"; then
    log "fixed owner of $parent (non-recursive)"
  else
    warn "failed to fix owner of $parent"
  fi
}

fix_mount() {
  local dir="$1"
  # マウントされていないディレクトリは触らない。
  if [[ ! -d "$dir" ]]; then
    log "$dir does not exist, skipping"
    return 0
  fi
  fix_parent "$(dirname "$dir")"
  # 既に現ユーザー所有なら再帰 chown を避ける（冪等・不要な再帰 I/O 回避）。
  if owned_by_me "$dir"; then
    log "$dir already owned by $(id -un), skipping"
    return 0
  fi
  if sudo_chown recursive "$dir"; then
    log "fixed owner of $dir -> $(id -un):$(id -gn)"
  else
    warn "failed to fix owner of $dir"
  fi
}

__MOUNT_OWNER_LINES__
log "done"
exit 0
TMPL
      ;;
    'scripts/load-project-env.sh')
      # プロジェクト .env を「ホスト由来の環境変数（remoteEnv）より優先」で読み込む。
      # 実行ではなく source して使う。source せず KEY=VALUE のみ安全にパースするため、
      # 壊れた .env が対話シェルの初期化ごと落とす事故を防ぐ。CWD 非依存でスクリプト位置から
      # ルートを解決し、bash / zsh の双方でソース中ファイルのパスを解決する。
      cat <<'TMPL'
#!/usr/bin/env bash
# load-project-env.sh — プロジェクト固有の .env を「ホスト由来の環境変数より優先」で読み込む。
#
# 目的: devcontainer の remoteEnv がホスト OS の環境変数（GEMINI_API_KEY 等）を
#       コンテナへ注入する構造は維持したまま、本プロジェクトのみ .env の値を上書き優先する。
#
# 使い方: 実行ではなく source して使う。
#   . scripts/load-project-env.sh
#
# 設計:
#   - 対象 .env はスクリプト自身の位置から解決する（CWD 非依存・パス非ハードコード）。
#     scripts/ の 1 階層上をルートとみなす。別ディレクトリ名でクローンしても追随し、
#     別リポジトリへ cd 済みのシェルから source しても誤検出しない（rc 側は絶対パスを注入）。
#     PROJECT_ENV_FILE で明示的に差し替え可能。
#   - .env は source せず安全にパースする（KEY=VALUE のみ export、任意コードは実行しない）。
#     これにより、壊れた .env が対話シェルの初期化ごと落とす事故を防ぐ。
#   - CRLF・=前後や値前後の空白など、実務的な .env の揺れを吸収する。
#   - UPDATE_CHECK だけは .env の値で上書きしない（環境の値・コマンドで明示した値を優先する）。
#     読み飛ばすのは常にで、合図の変数は無い。.env の UPDATE_CHECK を知りたい update-check.sh は、
#     __load_project_env_value UPDATE_CHECK で値だけを標準出力へ受け取る（変数は変えない）。
#   - __load_project_env_value KEY: .env の KEY の値（後勝ち）を標準出力へ返す。見つかれば 0、
#     無ければ 1。解釈は読み込み本体と同じ処理を共有する（引数に KEY を渡した __load_project_env）。
#
# 冪等: 複数回 source しても安全。.env が無ければ何もしない。

__load_project_env() {
  local project_root env_file line key val src
  # 引数があれば値の取得モード: その KEY の値を標準出力へ返すだけで、何も export しない。
  local want_key="${1-}" result="" found=1
  # ソース中ファイルのパスを bash / zsh 双方で解決する。zsh には BASH_SOURCE が無いため
  # ${BASH_SOURCE[0]} は空になり CWD 依存へ化ける。実行シェルを判定して回避する。
  if [ -n "${BASH_VERSION:-}" ]; then
    src="${BASH_SOURCE[0]}"
  elif [ -n "${ZSH_VERSION:-}" ]; then
    # zsh: 現在ソース中ファイルの絶対/相対パス。
    # この展開は zsh 固有で bash には無い。shellcheck は bash として解析するため
    # 構文エラー（SC2296）に見えるが、この行へ到達するのは ZSH_VERSION が立つ
    # zsh のときだけで、bash では評価されない。注記が無いと、scripts/ を静的解析に
    # 掛ける受け入れ条件を持つプロジェクトが、配布物のせいで赤になる。
    # shellcheck disable=SC2296
    src="${(%):-%x}"
  else
    src="$0"
  fi
  # スクリプト位置から解決（scripts/ の 1 階層上がルート）。CWD にもパスにも依存しない。
  project_root="$(cd "$(dirname "$src")/.." && pwd)"
  env_file="${PROJECT_ENV_FILE:-$project_root/.env}"

  # git worktree から実行された場合はメインの作業コピーの .env へ回り込む。
  # worktree は追跡ファイルしか持たず、.gitignore された .env は複製されない。
  # プロジェクト規約は並列実装に worktree 分離を機構で要求するため、ここで .env を
  # 引けないと worktree 側でローカルゲート（identity 検査を含む）が使えなくなる。
  # --git-common-dir はメインリポジトリの .git を指すので、その親がメインの作業コピー。
  # PROJECT_ENV_FILE で明示された場合は回り込まない（明示指定を上書きしないため）。
  if [[ -z "${PROJECT_ENV_FILE:-}" && ! -f "$env_file" ]] && command -v git >/dev/null 2>&1; then
    local common_dir main_root
    if common_dir="$(git -C "$project_root" rev-parse --git-common-dir 2>/dev/null)" && [[ -n "$common_dir" ]]; then
      case "$common_dir" in
        /*) ;;
        *) common_dir="$project_root/$common_dir" ;;
      esac
      if main_root="$(cd "$common_dir/.." 2>/dev/null && pwd)" && [[ -f "$main_root/.env" ]]; then
        env_file="$main_root/.env"
      fi
    fi
  fi

  if [[ ! -f "$env_file" ]]; then
    [[ -z "$want_key" ]] || return 1
    return 0
  fi

  while IFS= read -r line || [[ -n "$line" ]]; do
    # CRLF 対策: Windows ホストでクローンされた .env の CR を除去。
    line="${line//$'\r'/}"
    # 行の前後の空白を除去し、空行・コメント行はスキップ。
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    # 先頭の `export` 記法を許容。区切りがスペース以外（タブ等）でも剥がせるよう、
    # まず `export` 文字列だけを落としてから先頭空白をトリムする。
    if [[ "$line" == export[[:space:]]* ]]; then
      line="${line#export}"
      line="${line#"${line%%[![:space:]]*}"}"
    fi
    # KEY=VALUE 形式でなければスキップ。
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"
    val="${line#*=}"
    # キー前後の空白を除去し、正当な識別子だけを対象にする（KEY = VALUE を許容）。
    key="${key//[[:space:]]/}"
    [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
    # 値の前後の空白を除去（KEY= VALUE / KEY =VALUE 等）。クォート内の空白は後段で保持。
    val="${val#"${val%%[![:space:]]*}"}"
    val="${val%"${val##*[![:space:]]}"}"
    # 値を囲む対のクォートがあれば外す（dotenv 慣習）。
    if [[ ${#val} -ge 2 && "$val" == \"*\" ]]; then
      val="${val:1:${#val}-2}"
    elif [[ ${#val} -ge 2 && "$val" == \'*\' ]]; then
      val="${val:1:${#val}-2}"
    fi
    # 値の取得モード: 変数は変えず、後勝ちで値だけを控える。
    if [[ -n "$want_key" ]]; then
      if [[ "$key" == "$want_key" ]]; then result="$val"; found=0; fi
      continue
    fi
    # UPDATE_CHECK は上書きしない（シェルの値は、環境の値か、コマンドで明示した値のまま）。
    # 「明示した値」と「.env が上書きした値」を後から推測しなくて済むようにするため。
    [[ "$key" != UPDATE_CHECK ]] || continue
    # 後勝ちで既存の環境変数（remoteEnv 由来のホスト値）を上書きする。
    export "$key=$val"
  done < "$env_file"
  if [[ -n "$want_key" ]]; then
    printf '%s' "$result"
    return "$found"
  fi
  return 0
}

# .env の KEY の値だけを標準出力へ返す（変数は変えない。見つかれば 0、無ければ 1）。
__load_project_env_value() {
  __load_project_env "$1"
}

__load_project_env
TMPL
      ;;
    'scripts/on-attach.sh')
      # 対話シェルへ .env autoload を配線する（rc 注入は冪等・マーカー判定・絶対パス参照）。
      # HELPER はスクリプト自身の位置から解決し、起動時 CWD に依存しない。
      cat <<'TMPL'
#!/usr/bin/env bash
set -euo pipefail

# スクリプト自身の位置から解決する（起動時 CWD に依存しない）。scripts/ 直下に
# load-project-env.sh / setup-git-identity.sh が並ぶ。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER="$HERE/load-project-env.sh"

# Claude Code の起動役を、作業ツリーの外の固定パスへ設置する（冪等）。
#
# VS Code の設定 claudeCode.claudeProcessWrapper は、この起動役を指す。作業ツリーの
# scripts/claude-session-wrapper.sh を直接指すと、そのファイルが無いブランチへ切り替えた
# だけで Claude Code が一切起動しなくなるため、作業ツリーの外に置いた極小の sh を挟む。
# 起動役は、ラッパーが実行可能ならそれを exec し、無ければ何もせずに引数をそのまま exec する。
# 起動役の内容は作業ツリーに依存しない固定の内容にする（共通のパスを複数の作業ツリーから
# 設置しても内容が変わらず、互いを上書きしない）。作業ツリーは起動したときの cwd から
# git rev-parse --show-toplevel で求め、その scripts/claude-session-wrapper.sh を呼ぶ。
# ラッパーを配っていない構成（--with-claude なし）では何もしない。
# 設置先は CLAUDE_SESSION_LAUNCHER で変えられる（試験用）。失敗しても on-attach は落とさない。
# `--install-launcher` で起動役の設置だけを行える。v0.19.0 の devcontainer.json の
# onCreateCommand が呼ぶため、後方互換として残す。いまの onCreateCommand は、このスクリプトを
# 呼ばずに同じ中身を直接書き出す（on-attach.sh の版に左右されないため）。動きは同じではなく、
# onCreateCommand はラッパーの有無によらず設置し、ここはラッパーが無ければ設置しない。
# 起動役の中身の正本は下の LAUNCHER ヒアドキュメント（1 か所）。devcontainer.json の
# onCreateCommand へは、bootstrap.sh の claude_launcher_lines がここから取り出して書き出す。
install_claude_session_launcher() {
  local wrapper dest dir content current tmp
  wrapper="$(cd "$HERE/.." && pwd)/scripts/claude-session-wrapper.sh"
  [[ -f "$wrapper" ]] || return 0
  dest="${CLAUDE_SESSION_LAUNCHER:-$HOME/.local/bin/claude-session-launcher}"
  content="$(cat <<'LAUNCHER'
#!/bin/sh
# Claude Code の起動役。コンテナの作成時と接続時に設置される。手で編集しない（書き直される）。
# 起動したときの cwd の作業ツリーのラッパーが実行可能ならそれを、求められない・無いときは
# 引数をそのまま exec する。
t="$(git rev-parse --show-toplevel 2>/dev/null)" || t=""
if [ -n "$t" ] && [ -x "$t/scripts/claude-session-wrapper.sh" ]; then
  exec "$t/scripts/claude-session-wrapper.sh" "$@"
fi
exec "$@"
LAUNCHER
)"
  current="$(cat "$dest" 2>/dev/null || true)"
  if [[ "$current" == "$content" && -x "$dest" ]]; then
    return 0
  fi
  dir="$(dirname "$dest")"
  tmp="$dest.on-attach.tmp"
  if mkdir -p "$dir" 2>/dev/null \
    && printf '%s\n' "$content" >"$tmp" 2>/dev/null \
    && chmod 755 "$tmp" 2>/dev/null \
    && mv "$tmp" "$dest" 2>/dev/null; then
    echo "[on-attach] installed Claude Code launcher: $dest"
  else
    rm -f "$tmp" 2>/dev/null || true
    echo "[on-attach] WARN: Claude Code の起動役を設置できませんでした: $dest" >&2
  fi
}
if [[ "${1:-}" == "--install-launcher" ]]; then
  install_claude_session_launcher
  exit 0
fi

echo "[on-attach] bootstrap active"

# このスクリプト自身にもプロジェクト .env を効かせる。
#
# 下の rc 注入は「これから開く対話シェル」にしか効かず、bash で実行される
# on-attach.sh 自身には届かない。読まないと .env のキー（GH_TOKEN 等）が常に
# 空に見え、PAT を設定している利用者を「未認証」と誤認して 'gh auth login' を
# 案内してしまう。ローダーは source 専用・冪等で、.env が無ければ何もしない。
if [[ -f "$HELPER" ]]; then
  # shellcheck source=/dev/null
  . "$HELPER"
fi

# git identity の無害化。VS Code の dev.containers.copyGitConfig がリビルドのたびに
# ホストの ~/.gitconfig をコンテナへコピーし直すため、接続のたびに再適用する。
# 失敗しても on-attach 全体は落とさない。identity が未適用でも、未指定のまま
# コミットしようとすれば git 自身が exit 128 で止めるため、ここで打ち切る理由がない。
# `if ! ...` で捕捉するため setup-git-identity.sh が非ゼロで終了しても on-attach は 0 のまま。
if ! bash "$HERE/setup-git-identity.sh"; then
  echo "[on-attach] WARN: git identity の適用に失敗しました。" >&2
  # CWD に依存しないよう絶対パスで案内する（そのままコピペして実行できる形）。
  echo "[on-attach] WARN: 手動確認: bash $HERE/setup-git-identity.sh --check" >&2
fi

# 対話シェルでプロジェクト .env を自動 override 読み込みするための rc 注入（冪等）。
# これにより、ターミナルから起動する CLI（gemini 等）やスクリプトにも .env の値が効く。
inject_env_autoload() {
  local rc="$1"
  local marker="# >>> project .env autoload >>>"
  # rc が無いベースイメージでも autoload を効かせるため、存在しなければ作成する
  # （touch は既存ファイルを切り詰めない）。zsh 未導入環境で作られても無害（誰も読まない）。
  [[ -f "$rc" ]] || touch "$rc"
  grep -qF "$marker" "$rc" && return 0
  {
    echo ""
    echo "$marker"
    # パスは printf %q で引用する（$(...) などを含むパスが rc の起動時にコマンドにならないように）。
    printf '%s\n' "if [[ -f $(printf '%q' "$HELPER") ]]; then . $(printf '%q' "$HELPER"); fi"
    echo "# <<< project .env autoload <<<"
  } >> "$rc"
  echo "[on-attach] injected project .env autoload into $rc"
}
inject_env_autoload "$HOME/.bashrc"
inject_env_autoload "$HOME/.zshrc"

# 新しい版の確認（update-check.sh）の問いかけを、対話シェルの rc へ注入する（冪等）。
# 端末が付いている対話のシェルで、今いるディレクトリがこのプロジェクトの中のときだけ聞く
# （AI エージェント・CI・スクリプトのシェルでは何も出ない）。印はプロジェクトごと
# （同じコンテナの 2 つ目のプロジェクトも注入される）。update-check.sh が無い構成では何もしない。
UPDATE_CHECK_SCRIPT="$HERE/update-check.sh"
UPDATE_CHECK_PROJECT="$(cd "$HERE/.." && pwd)"
# パスは rc にシェルの語として書かれるので、printf %q で引用する（空白・引用符・$(...) を含むパスが
# 対話シェルの起動時にコマンドとして解釈されないように。印のコメントの行も同じ）。
inject_update_check_prompt() {
  local rc="$1" q_proj q_script marker
  [[ -f "$UPDATE_CHECK_SCRIPT" ]] || return 0
  q_proj="$(printf '%q' "$UPDATE_CHECK_PROJECT")"
  q_script="$(printf '%q' "$UPDATE_CHECK_SCRIPT")"
  marker="# >>> dcb update check: $q_proj >>>"
  [[ -f "$rc" ]] || touch "$rc"
  grep -qxF -- "$marker" "$rc" && return 0
  {
    echo ""
    printf '%s\n' "$marker"
    printf '%s\n' "case \"\$-\" in *i*) case \"\$PWD/\" in $q_proj/*) if [ -t 0 ] && [ -t 1 ] && [ -f $q_script ]; then bash $q_script prompt || true; fi ;; esac ;; esac"
    echo "# <<< dcb update check <<<"
  } >> "$rc"
  echo "[on-attach] injected update check prompt into $rc"
}
inject_update_check_prompt "$HOME/.bashrc"
inject_update_check_prompt "$HOME/.zshrc"

# ホストの Docker 資格情報ヘルパーを打ち消す。
#
# VS Code の dev.containers.dockerCredentialHelper は、接続のたびにコンテナの
# ~/.docker/config.json へ credsStore を書き込む。これが残っていると、コンテナ内の
# docker login/pull がホスト OS のキーチェーンへ問い合わせ、ホスト側の資格情報を
# 黙って使う。remoteEnv を絞ってもこの経路は塞がらないため、接続ごとに打ち消す。
#
# 接続順序の都合で VS Code の書き込みに負ける場合があるため、これは多層防御の 1 枚に
# すぎない。確実に塞ぐにはホスト側で dev.containers.dockerCredentialHelper: false を
# 設定する（README 参照）。
strip_docker_creds_store() {
  local cfg="$HOME/.docker/config.json"
  [[ -f "$cfg" ]] || return 0
  if ! command -v jq >/dev/null 2>&1; then
    echo "[on-attach] WARN: jq が無いため $cfg の credsStore を除去できません。" >&2
    return 0
  fi
  # credsStore / credHelpers のどちらも対象にする。前者はレジストリ横断、後者は
  # レジストリ個別にホストのヘルパーを指す。
  if ! jq -e 'has("credsStore") or has("credHelpers")' "$cfg" >/dev/null 2>&1; then
    return 0
  fi
  local tmp="$cfg.on-attach.tmp"
  if jq 'del(.credsStore, .credHelpers)' "$cfg" > "$tmp" 2>/dev/null && mv "$tmp" "$cfg"; then
    echo "[on-attach] removed credsStore/credHelpers from $cfg"
  else
    rm -f "$tmp"
    echo "[on-attach] WARN: $cfg の credsStore を除去できませんでした。" >&2
  fi
}
strip_docker_creds_store

# 起動役の設置（定義は冒頭）。
install_claude_session_launcher

# gh の認証状態を確認する。
#
# 判定は「いま実際に使われている資格情報が有効か」だけに絞る（--active）。環境変数の
# トークンと hosts.yml の保存済み認証は共存しうるため、--active を付けないと gh は
# 両方を並べて報告し、使っていない側が無効なだけで exit=1 になる。
GH_AUTH_TIMEOUT_SECS=10

# gh が資格情報として読む環境変数のうち、いま効いているものの名前を返す（無ければ空）。
#
# gh は GH_TOKEN → GITHUB_TOKEN の順に読み、空文字は読み飛ばして次へ落ちる
# （gh 2.96.0 で実測。GH_TOKEN= だけなら保存済み認証、GH_TOKEN= かつ
# GITHUB_TOKEN=<値> なら GITHUB_TOKEN が使われる）。空文字を未設定と同じに扱うのは、
# この gh 側の境界へ合わせるため。GITHUB_TOKEN を見落とすと、実際は環境変数で
# 認証しているのに「保存済み認証を使用」と報告し、失敗時には 'gh auth login' を
# 案内してしまう。
gh_active_env_token_var() {
  if [[ -n "${GH_TOKEN:-}" ]]; then
    printf 'GH_TOKEN'
  elif [[ -n "${GITHUB_TOKEN:-}" ]]; then
    printf 'GITHUB_TOKEN'
  fi
}

check_gh_auth() {
  local rc=0 env_var
  env_var="$(gh_active_env_token_var)"

  # 応答が返らないまま接続処理を止め続けない。timeout が無い環境では打ち切れない
  # ため、その場合だけ素で呼ぶ（124 の分岐へは入らなくなる）。
  if command -v timeout >/dev/null 2>&1; then
    timeout "$GH_AUTH_TIMEOUT_SECS" gh auth status --active >/dev/null 2>&1 || rc=$?
  else
    gh auth status --active >/dev/null 2>&1 || rc=$?
  fi

  if [[ "$rc" -eq 0 ]]; then
    if [[ -n "$env_var" ]]; then
      echo "[on-attach] gh auth OK ($env_var の値を使用)"
    else
      echo "[on-attach] gh auth OK (コンテナ内の保存済み認証を使用)"
    fi
    # GITHUB_TOKEN は供給元として想定していない。設定されていると、保存済み認証も
    # .env の GH_TOKEN も黙って上書きされる。動いているうちに知らせる。
    if [[ "$env_var" == "GITHUB_TOKEN" ]]; then
      echo "[on-attach] WARN: GITHUB_TOKEN が保存済み認証より優先されています。恒久的に設定しないでください（空にすれば GH_TOKEN か保存済み認証へ戻ります）。" >&2
    fi
    return 0
  fi

  # ここで「到達できない」とも「認証が無効」とも断定しない。
  #
  # gh の出力では両者を区別できないことを実測している。プロキシ経由でしか外へ出られ
  # ない状態を作って `gh auth status --active` を走らせると、到達できていないだけでも
  # "The token in GH_TOKEN is invalid." と言う。
  #
  # 到達性を自前で測る案（bash の /dev/tcp で 443 へ直接つなぐ）は採らなかった。測れる
  # のは直接経路だけで、gh が使うのはプロキシ経路である。プロキシ経由でしか外へ出られ
  # ない環境では直接接続が塞がれ、gh は疎通しているのに「到達できません」と誤判定する。
  # 逆に直接は開いていてプロキシ設定だけが壊れている環境では、「到達できています」と
  # 誤判定して無効な断定を返す。配布物は網構成を知り得ないため、断定できないものを
  # 断定しない側へ寄せる。
  #
  # 打ち切り（timeout の exit 124）だけは観測できた事実なので、分けて報告する。
  if [[ "$rc" -eq 124 ]]; then
    echo "[on-attach] WARN: gh の認証確認が ${GH_AUTH_TIMEOUT_SECS} 秒で完了しませんでした。認証は判定していません（ネットワークへ到達できていない可能性があります）。" >&2
  else
    echo "[on-attach] WARN: gh の認証を確認できませんでした。認証は判定していません（資格情報が無効か、GitHub へ到達できていない可能性があります）。" >&2
  fi

  if [[ -n "$env_var" ]]; then
    # 環境変数で認証しているあいだは 'gh auth login' を案内しない。
    #
    # gh 2.96.0 で実測: 値が設定されているあいだ、gh はログインを拒否する
    # （--with-token / --web のいずれでも "The value of the <VAR> environment
    # variable is being used for authentication." で終了し、通信もしない）。
    # 危ないのはその先で、拒否メッセージ（"first clear the value from the
    # environment"）に従って値を空にしてログインすると、OAuth トークンの上限枠を
    # 1 つ消費する。上限に達していれば GitHub が既存のトークンを 1 本破棄する
    # （理由コード max_for_app）。ここで案内すると、その手順へ誘導することになる。
    echo "[on-attach] WARN: $env_var が設定されています。gh はこの値を保存済み認証より優先します。'gh auth login' は実行しないでください（gh 自身も値が設定されているあいだはログインを拒否します）。値を空にしてログインすると OAuth トークンの上限枠を 1 つ消費し、上限に達していれば他環境の認証が 1 本失効します。" >&2
    echo "[on-attach] WARN: $env_var の値（有効期限・権限・値の取り違え）と、ネットワークへ出られるかを確認してください。" >&2
  else
    echo "[on-attach] WARN: 未認証であれば、コンテナ内で 'gh auth login' を実行してください。ホストのトークンは注入されません。" >&2
  fi
}

if command -v gh >/dev/null 2>&1; then
  check_gh_auth
fi

# DCB と ai-playbook の新しい安定版があれば、通知の 1 行を出す（聞かない）。1 日 1 回、失敗は
# 黙って通す（短いタイムアウト）。止め方は --no-update-check か UPDATE_CHECK=off。
if [[ -f "$UPDATE_CHECK_SCRIPT" ]]; then
  bash "$UPDATE_CHECK_SCRIPT" notify || true
fi
TMPL
      ;;
    'scripts/update-check.sh')
      # DCB と ai-playbook の新しい安定版の確認と、対話のシェルでの追従（--upgrade）。
      # on-attach.sh が notify を、対話シェルの rc が prompt を呼ぶ。止め方は ORIGIN の
      # input:update-check=off（--no-update-check）と、環境変数 UPDATE_CHECK=off。
      cat <<'TMPL'
#!/usr/bin/env bash
# update-check.sh — devcontainer-bootstrap（DCB）と ai-playbook の新しい安定版を知らせ、
# 対話のシェルで yes と答えたときだけ、bootstrap.sh --upgrade で追従する。
#
# サブコマンド:
#   notify   on-attach.sh が呼ぶ。1 日 1 回だけ最新の安定版を問い合わせ（認証なし）、新しい版が
#            あれば通知を 1 行だけ出す。聞かない。失敗は黙って通す。
#   prompt   対話のシェルの rc が呼ぶ。端末が付いているときだけ、キャッシュを読んで
#            「追従しますか？ [y/N]」と聞く。ネットワークには出ない。
#   upgrade  最新を問い合わせ、新しい版があれば追従する（prompt の y と同じ処理）。
#
# 追従の処理: 新しい bootstrap.sh と SHA256SUMS を取得して照合し、既定ブランチの上なら作業用の
# ブランチを切ってから、ORIGIN を引き継ぐ --upgrade を流す。差分を作業ツリーに残して止め、
# 変わったファイルと次の手順を出す。コミット・push・PR はしない。ブランチを切る前に台帳
# （session-ledger.sh）で、同じ作業ツリーの git の登録が他のセッションに無いかを確かめ、あれば
# 何も変えずに止める。実行のあいだは自分の git の登録を持ち、終わったら（失敗でも）解放する。
# 台帳の不具合は警告して通す（fail-open）。
#
# 何もしない条件（黙って 0 で終わる）:
#   - 環境変数 UPDATE_CHECK が off（0 / false / no / disabled も同じ）
#   - ORIGIN（.devcontainer/ORIGIN）が無い、または input:update-check=off が記録されている
#   - ORIGIN の version= が vX.Y.Z の形でない（リリースから取得した版ではない）
#   - 端末が付いていない（prompt のみ。notify は標準出力へ 1 行出すだけで、聞かない）
#
# 問い合わせは 1 日 1 回。**取得をすべて終えた日だけ**その日の印（checked）を書く。どの部品の取得が
# どんな理由（通信ができない・HTTP のエラー・形の不一致・CHANGELOG.md の取得の失敗）で失敗した日も、
# 印を書かず、次の接続で取り直す。失敗した部品の前の日のキャッシュは消す。オフラインのマシンでは
# 接続のたびに問い合わせる（最大 2 秒）。
#
# キャッシュ: ${XDG_CACHE_HOME:-~/.cache}/dcb-update-check/<プロジェクトごとの鍵>/ 。コミットしない。
# 試験用の上書き: UPDATE_CHECK_CACHE_DIR（キャッシュ）/ UPDATE_CHECK_TODAY（今日の日付）/
# UPDATE_CHECK_ASSUME_TTY=1（端末が付いている扱い。標準入力から答えを読む）。
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
ORIGIN="$ROOT/.devcontainer/ORIGIN"
HELPER="$HERE/load-project-env.sh"

# 配布元のリポジトリ。ai-playbook は、ORIGIN に記録した取得元の URL に owner があればそれを使う。
DCB_SLUG="ojos/devcontainer-bootstrap"
PB_DEFAULT_SLUG="ojos/ai-playbook"
LOG_PREFIX="[update-check]"

# .env を読み込む（ローダーは source 専用・冪等。無ければ何もしない）。HTTPS_PROXY や GIT_IDENTITY_* など、
# curl や子の bootstrap.sh --upgrade が使う値を届けるため、UPDATE_CHECK の有無によらず常に読む。
# ローダーは UPDATE_CHECK を常に読み飛ばすので、読み込みは UPDATE_CHECK の優先順位を変えない。
if [[ -f "$HELPER" ]]; then
  # shellcheck source=/dev/null
  . "$HELPER" 2>/dev/null || true
fi
# UPDATE_CHECK の優先順位: UPDATE_CHECK に値（空でない）があればそれを採る（環境の値、またはコマンドで
# 明示した値）。無いときだけ、ローダーの値取得の関数で .env の UPDATE_CHECK を読む（読み方はローダーと
# 同じ。変数は変えない）。値の比較による推測はしない。
if [[ -z "${UPDATE_CHECK-}" ]] && declare -F __load_project_env_value >/dev/null 2>&1; then
  ENV_UPDATE_CHECK="$(__load_project_env_value UPDATE_CHECK 2>/dev/null)" || ENV_UPDATE_CHECK=""
  if [[ -n "$ENV_UPDATE_CHECK" ]]; then
    UPDATE_CHECK="$ENV_UPDATE_CHECK"
  fi
fi

# UPDATE_CHECK が止める値なら 0 を返す（止めない値なら 1）。
disabled_by_env() {
  case "$(printf '%s' "${UPDATE_CHECK:-}" | tr '[:upper:]' '[:lower:]')" in
    off|0|false|no|disabled) return 0 ;;
  esac
  return 1
}

# ORIGIN の値を 1 つ出す（無ければ 1）。値の符号化は、このスクリプトが読む範囲では不要。
origin_get() {
  [[ -f "$ORIGIN" ]] || return 1
  awk -v k="$1=" 'index($0, k) == 1 { print substr($0, length(k) + 1); found = 1; exit } END { exit !found }' "$ORIGIN"
}

# vX.Y.Z の形かを判定する。
is_semver() {
  [[ "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

# 版 $1 が版 $2 より古ければ 0。どちらかが vX.Y.Z でなければ 1（比べられないので新しいとは言わない）。
ver_lt() {
  local a="$1" b="$2" i
  is_semver "$a" && is_semver "$b" || return 1
  a="${a#v}"; b="${b#v}"
  local -a pa pb
  IFS=. read -r -a pa <<< "$a"
  IFS=. read -r -a pb <<< "$b"
  for i in 0 1 2; do
    if (( 10#${pa[$i]} < 10#${pb[$i]} )); then return 0; fi
    if (( 10#${pa[$i]} > 10#${pb[$i]} )); then return 1; fi
  done
  return 1
}

CUR_DCB="" CUR_PB="" PB_SLUG="$PB_DEFAULT_SLUG"
# PB_KIND: 規範の取得元の種類（tag / url）。PB_REPRO: 取得した bootstrap.sh で生成を再現できるか（ok / no）。
PB_KIND="" PB_REPRO="ok"

# ORIGIN から、今の版を読む。DCB の版が読めなければ 1（何もしない）。
load_origin() {
  local v src ref
  [[ -f "$ORIGIN" ]] || return 1
  v="$(origin_get version)" || return 1
  is_semver "$v" || return 1
  CUR_DCB="$v"
  CUR_PB="" PB_SLUG="$PB_DEFAULT_SLUG" PB_KIND="" PB_REPRO="ok"
  if [[ "$(origin_get input:playbook 2>/dev/null)" == "installed" ]]; then
    src="$(origin_get input:playbook-source 2>/dev/null)" || src=""
    ref="$(origin_get input:playbook-ref 2>/dev/null)" || ref=""
    case "$src" in
      tag)
        if is_semver "$ref"; then CUR_PB="$ref"; PB_KIND="tag"; fi
        ;;
      url)
        # リリースのタグの tarball の URL だけを、リリースから取得した版として扱う。
        if [[ "$ref" =~ ^https://github\.com/([A-Za-z0-9_.-]+)/ai-playbook/archive/refs/tags/(v[0-9]+\.[0-9]+\.[0-9]+)\.tar\.gz$ ]]; then
          PB_SLUG="${BASH_REMATCH[1]}/ai-playbook"
          CUR_PB="${BASH_REMATCH[2]}"
          PB_KIND="url"
        elif [[ -z "$ref" ]]; then
          PB_REPRO="no"
        fi
        ;;
      adjacent|local)
        PB_REPRO="no"
        ;;
    esac
  fi
  return 0
}

# ORIGIN が無効化を記録していれば 0。
disabled_by_origin() {
  local v
  v="$(origin_get input:update-check 2>/dev/null)" || return 1
  [[ "$v" == "off" ]]
}

comp_cur()   { case "$1" in dcb) printf '%s' "$CUR_DCB" ;; playbook) printf '%s' "$CUR_PB" ;; esac; }
comp_repo()  { case "$1" in dcb) printf 'devcontainer-bootstrap' ;; playbook) printf 'ai-playbook' ;; esac; }
comp_slug()  { case "$1" in dcb) printf '%s' "$DCB_SLUG" ;; playbook) printf '%s' "$PB_SLUG" ;; esac; }

# キャッシュの置き場所。プロジェクトごとに分ける（1 つのコンテナに複数のプロジェクトがありうる）。
cache_dir() {
  local key
  if [[ -n "${UPDATE_CHECK_CACHE_DIR:-}" ]]; then
    printf '%s' "$UPDATE_CHECK_CACHE_DIR"
    return 0
  fi
  key="$(printf '%s' "$ROOT" | cksum | awk '{ print $1 }')"
  printf '%s/dcb-update-check/%s' "${XDG_CACHE_HOME:-$HOME/.cache}" "$key"
}

# URL を取得して $2 へ書く。認証なし・短いタイムアウト。$3 は全体の秒数（既定 3）。
# https だけを許し、リダイレクト先も https に限る。失敗は curl の終了コード（curl が無ければ 127）。
fetch() {
  local url="$1" out="$2" max="${3:-3}"
  command -v curl >/dev/null 2>&1 || return 127
  curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 2 --max-time "$max" \
    -H 'Accept: application/vnd.github+json' -H 'User-Agent: dcb-update-check' \
    "$url" -o "$out" 2>/dev/null
}

# リリースの JSON から tag_name を 1 つ出す。
json_tag_name() {
  awk '
    match($0, /"tag_name"[ ]*:[ ]*"[^"]*"/) {
      s = substr($0, RSTART, RLENGTH)
      sub(/^"tag_name"[ ]*:[ ]*"/, "", s)
      sub(/"$/, "", s)
      print s
      exit
    }
  ' "$1"
}

# タグの一覧の JSON から、"name" の値をすべて出す（1 行に並んでいても読める）。
json_tag_names() {
  awk '
    {
      s = $0
      while (match(s, /"name"[ ]*:[ ]*"[^"]*"/)) {
        m = substr(s, RSTART, RLENGTH)
        s = substr(s, RSTART + RLENGTH)
        sub(/^"name"[ ]*:[ ]*"/, "", m)
        sub(/"$/, "", m)
        print m
      }
    }
  ' "$1"
}

# タグの一覧の JSON から、vX.Y.Z の形（プレリリースの形を除く）のうち最大の版を出す。無ければ何も出さない。
max_semver_tag() {
  local t best=""
  while IFS= read -r t; do
    is_semver "$t" || continue
    if [[ -z "$best" ]] || ver_lt "$best" "$t"; then best="$t"; fi
  done < <(json_tag_names "$1")
  printf '%s' "$best"
}

# ai-playbook の最新の版を、タグの一覧から取り、$LATEST_TAG へ入れる。
# GitHub の並びが semver の順である保証は無いので、100 件より多いときはページをたどる
# （100 件未満のページが来るまで。上限 10 ページ）。1 ページでも取得に失敗したら、その失敗を返す。
LATEST_TAG=""
fetch_latest_tag_from_tags() { # <slug> <作業ファイル>
  local slug="$1" out="$2" page=1 url cand best="" n rc
  LATEST_TAG=""
  while [[ $page -le 10 ]]; do
    url="https://api.github.com/repos/$slug/tags?per_page=100"
    [[ $page -eq 1 ]] || url="$url&page=$page"
    fetch "$url" "$out" 3
    rc=$?
    [[ $rc -eq 0 ]] || return "$rc"
    cand="$(max_semver_tag "$out")"
    if [[ -n "$cand" ]] && { [[ -z "$best" ]] || ver_lt "$best" "$cand"; }; then best="$cand"; fi
    n="$(json_tag_names "$out" | wc -l | tr -d ' ')"
    [[ "$n" -ge 100 ]] || break
    page=$((page + 1))
  done
  LATEST_TAG="$best"
  return 0
}

# 配布先の CHANGELOG.md から、「### 移行」の節を持つ版（「## vX.Y.Z」の節）を出す。
# リリースの本文は「Release vX.Y.Z」の 1 行でリリースノートを含まないため、CHANGELOG.md を読む。
changelog_migration_tags() {
  awk '
    /^## / { tag = ""; if ($2 ~ /^v[0-9]+\.[0-9]+\.[0-9]+/) { tag = $2; sub(/\r$/, "", tag) } }
    /^### 移行/ { if (tag != "") print tag }
  ' "$1"
}

# 通信ができない（名前を引けない・つながらない・時間切れ・curl が無い）ことを表す curl の終了コードか。
# このとき、残りの問い合わせは試さない（遅らせない）。HTTP の失敗などは、部品ごとの失敗として扱う。
is_offline_rc() {
  case "$1" in 6|7|28|127) return 0 ;; esac
  return 1
}

# 最新の安定版を問い合わせ、キャッシュへ書く。部品ごとの失敗は、もう片方の確認を止めない。
# 通信ができないと分かったときだけ、残りを試さない。
# 取得の結果は、いったん作業用のディレクトリへ集め、最後に rename で差し替える。
# 取得のあいだ、prompt は古い（または新しい）キャッシュを一貫して読める（先に消さない）。
# 今日の取得に失敗した部品・記録が無くなった部品の、前の日のキャッシュは使わない（最後に消す）。
# 「今日の印」(checked) は、取得をすべて終えたときだけ最後に書く。理由によらず、どれかの取得
# （最新の版・タグ・CHANGELOG.md）が失敗したときは書かず（次の notify で取り直す）、
# 取得できなかった部品の前の日のキャッシュを消す。
# 呼び出し側は排他（acquire_lock）を取ってから呼ぶ（並行する更新が、成功した側のキャッシュを消さないため）。
# $REFRESHED には、今回の呼び出しで最新の版を取得できた部品を入れる（"dcb playbook" の空白区切り）。
# 取得できなかった部品は、前の日・同じ日のキャッシュがあっても使わない（upgrade はこれで判断する）。
# 戻り値: 0 = 通信は通った / 1 = 通信ができずに抜けた、または作業用の場所を作れなかった。
# 最新の版の取得先は部品で分ける。DCB は Release の最新（releases/latest）、
# ai-playbook はタグだけを打って Release を作らないため、タグの一覧から vX.Y.Z の最大を取る。
# latest-<部品> は版だけの 1 行。migrations-<部品> は「<版>=<移行の節がある版の空白区切り>」で、
# 読む側は latest の版と一致するときだけ使う（rename は別々でも、組み合わせを読み違えない）。
# 第 1 引数が preserve なら、失敗しても既存のキャッシュと今日の印を消さない（upgrade は今回取得できた部品
# だけを使うので、古いキャッシュを使う心配が無い。直前に notify が取得した内容を消さないため）。
REFRESHED=""
refresh_cache() {
  local dir c cur slug tag t list rc offline="" failed="" today
  local keep="" drop="" preserve="${1-}"
  REFRESHED=""
  dir="$(cache_dir)"
  mkdir -p "$dir" 2>/dev/null || return 1
  # 中断で残った作業用のファイルのうち、1 日より古いものを片づける（動いている別の取得のものは残す）。
  find "$dir" -maxdepth 1 \( -name '.fetch.*' -o -name '.stage.*' \) -mmin +1440 -exec rm -rf {} + 2>/dev/null || true
  RC_TMP="$(mktemp "$dir/.fetch.XXXXXX" 2>/dev/null)" || { RC_TMP=""; return 1; }
  RC_STAGE="$(mktemp -d "$dir/.stage.XXXXXX" 2>/dev/null)" || { RC_STAGE=""; rm -f "$RC_TMP"; RC_TMP=""; return 1; }
  for c in dcb playbook; do
    cur="$(comp_cur "$c")"
    if [[ -z "$cur" || -n "$offline" ]]; then drop="$drop $c"; continue; fi
    slug="$(comp_slug "$c")"
    case "$c" in
      playbook) fetch_latest_tag_from_tags "$slug" "$RC_TMP"; rc=$? ;;
      *)        fetch "https://api.github.com/repos/$slug/releases/latest" "$RC_TMP" 3; rc=$? ;;
    esac
    if [[ $rc -ne 0 ]]; then
      if is_offline_rc "$rc"; then offline="yes"; fi
      failed="yes"
      drop="$drop $c"
      continue
    fi
    case "$c" in
      playbook) tag="$LATEST_TAG" ;;
      *)        tag="$(json_tag_name "$RC_TMP")" ;;
    esac
    # プレリリース・draft は latest に出ないはずだが、形の合わない値も取り込まない。
    if ! is_semver "$tag"; then failed="yes"; drop="$drop $c"; continue; fi
    if ! printf '%s\n' "$tag" > "$RC_STAGE/latest-$c" 2>/dev/null; then failed="yes"; drop="$drop $c"; continue; fi
    keep="$keep $c"
    # 新しいときだけ、飛び越える版のうち「移行」の節がある版を、最新のタグの CHANGELOG.md から調べる
    # （読めなければ印を消し、案内に留める）。
    if ver_lt "$cur" "$tag"; then
      fetch "https://raw.githubusercontent.com/$slug/$tag/CHANGELOG.md" "$RC_TMP" 5
      rc=$?
      if [[ $rc -eq 0 ]]; then
        list=""
        while IFS= read -r t; do
          [[ -n "$t" ]] || continue
          if ver_lt "$cur" "$t" && ! ver_lt "$tag" "$t"; then list="$list $t"; fi
        done < <(changelog_migration_tags "$RC_TMP")
        printf '%s=%s\n' "$tag" "${list# }" > "$RC_STAGE/migrations-$c" 2>/dev/null || rm -f "$RC_STAGE/migrations-$c"
      else
        # 取得の失敗として扱う（checked を書かない）。移行の印は作らず、案内に留める。
        failed="yes"
        if is_offline_rc "$rc"; then offline="yes"; fi
      fi
    fi
  done
  today="${UPDATE_CHECK_TODAY:-$(date +%Y-%m-%d)}"
  REFRESHED="${keep# }"
  # 差し替え。取得できた部品は rename で置き換え、消すべき部品だけを最後に消す。
  for c in $keep; do
    if [[ -f "$RC_STAGE/migrations-$c" ]]; then
      mv -f "$RC_STAGE/migrations-$c" "$dir/migrations-$c" 2>/dev/null || rm -f "$dir/migrations-$c"
    else
      rm -f "$dir/migrations-$c"
    fi
    mv -f "$RC_STAGE/latest-$c" "$dir/latest-$c" 2>/dev/null || rm -f "$dir/latest-$c"
  done
  for c in $drop; do
    [[ "$preserve" == preserve ]] || rm -f "$dir/latest-$c" "$dir/migrations-$c" 2>/dev/null
  done
  rm -rf "$RC_TMP" "$RC_STAGE"
  RC_TMP="" RC_STAGE=""
  # 失敗があった日は印を書かず、すでにある今日の印も消す（次の接続で取り直す）。同じ日に先に
  # 成功した notify の印が残ると、失敗で消した部品を、その日のうちに取り直さないため。
  # 前の日の印は、どのみち今日の取り直しを止めないので、そのままにする。
  if [[ -n "$offline" || -n "$failed" ]]; then
    if [[ "$preserve" != preserve && "$(cat "$dir/checked" 2>/dev/null)" == "$today" ]]; then rm -f "$dir/checked" 2>/dev/null; fi
    [[ -z "$offline" ]] || return 1
    return 0
  fi
  # 今日の印は、取得をすべて終えたあとに最後に書く。
  printf '%s\n' "$today" > "$dir/checked" 2>/dev/null || true
  return 0
}

# 追従の候補（今より新しく、N と答えていない版。引数があれば N の版も含める）を、
# "<部品>=<版>" の空白区切り（部品は dcb / playbook）で出す。読んだ版を一緒に返すので、
# 呼び出し側は latest-* を読み直さない（読み直すと、そのあいだに消える・替わることがある）。
pending_components() {
  local ignore_declined="${1:-}" dir c cur latest declined out=""
  dir="$(cache_dir)"
  for c in dcb playbook; do
    cur="$(comp_cur "$c")"
    [[ -n "$cur" && -f "$dir/latest-$c" ]] || continue
    latest="$(cat "$dir/latest-$c" 2>/dev/null)" || continue
    ver_lt "$cur" "$latest" || continue
    if [[ -z "$ignore_declined" ]]; then
      declined="$(cat "$dir/declined-$c" 2>/dev/null || true)"
      [[ "$declined" != "$latest" ]] || continue
    fi
    out="$out $c=$latest"
  done
  printf '%s' "${out# }"
}

# pending_components の出力から、部品の名前だけを "dcb playbook" の空白区切りで出す。
pend_names() {
  local t out=""
  for t in $1; do out="$out ${t%%=*}"; done
  printf '%s' "${out# }"
}

# 今日まだ問い合わせていなければ問い合わせ、追従の候補があれば通知を 1 行だけ出す（聞かない）。
cmd_notify() {
  local dir pend t c line="" cur latest today
  dir="$(cache_dir)"
  # 今日の日付は 1 度だけ求め、外側の確認とロックの後の読み直しで同じ値を使う（日付をまたいで食い違わないように）。
  today="${UPDATE_CHECK_TODAY:-$(date +%Y-%m-%d)}"
  if [[ "$(cat "$dir/checked" 2>/dev/null || true)" != "$today" ]]; then
    # 更新は更新用の排他（refresh-lock）を取って行う（待たずに試し、取れなければ飛ばす。checked を書かないので、
    # 次の接続で取り直す）。聞く側のロック（lock）は取らないので、prompt が問いかけ中でも更新でき、更新中でも
    # prompt は問いかけられる。飛ばすのは更新だけで、通知は出す（キャッシュを読んで知らせるだけで、
    # 更新は rename 差し替えなので、ほかの端末が更新・問いかけの最中でも一貫した状態を読める）。
    # ロックを取ったあとで checked を読み直す。ほかの notify が、こちらの確認とロックのあいだに更新を
    # 終えていれば、同じ日に取り直さない（取り直して失敗すると、相手が取得したキャッシュと今日の印を消すため）。
    if acquire_lock refresh-lock 8 \
      && [[ "$(cat "$dir/checked" 2>/dev/null || true)" != "$today" ]]; then
      refresh_cache || true
    fi
  fi
  pend="$(pending_components)"
  [[ -n "$pend" ]] || return 0
  for t in $pend; do
    c="${t%%=*}" latest="${t#*=}"
    cur="$(comp_cur "$c")"
    line="${line:+$line, }$(comp_repo "$c") $cur -> $latest"
  done
  echo "$LOG_PREFIX 新しい版があります: $line。対話のシェルで追従できます（bash scripts/update-check.sh upgrade でも追従できます）。止めるには UPDATE_CHECK=off（環境の値。無ければ .env の値）"
  return 0
}

# 端末が付いているか。
tty_ok() {
  [[ -n "${UPDATE_CHECK_ASSUME_TTY:-}" ]] && return 0
  [[ -t 0 && -t 1 ]]
}

# 排他を取る。複数の端末が同時に開いても、聞く・追従するのは 1 つだけにする。取れなければ 1。
# $1 はロックの名前（既定 lock。聞く・追従する側）、$2 は flock の fd。キャッシュの更新（refresh_cache）は
# 別の名前（refresh-lock）で排他する。更新のあいだに prompt が問いかけられなくなるのを避けるため
# （prompt は更新の rename 差し替えのおかげで、更新中でも一貫したキャッシュを読める）。
# flock があれば flock -n（プロセスの終了で解放される）。無ければロックのディレクトリで簡易に
# 排他する（持ち主の pid が消えていれば奪う）。UPDATE_CHECK_NO_FLOCK=1 は試験用。
LOCK_DIRS=()

# 追従のあいだの、作業ツリーでの git 操作の登録（共有の台帳。ai-playbook の「セッション間の協調」）。
# 追従は prepare_branch の git switch と --upgrade の書き込みで作業ツリーを変える。人の対話シェルから
# 走るため session-coord-hook.sh の対象外で、ここで自分から確かめる。台帳が無い・読み書きに失敗した
# ときは警告して通す（fail-open。台帳の不具合で追従を止めない）。止めるのは、同じ作業ツリーに
# 他のセッションの git の登録があるときだけ。
LEDGER_SCRIPT="$HERE/session-ledger.sh"
LEDGER_CALL="update-check-$$"
LEDGER_HELD=""
# 台帳を呼ぶ。台帳は呼び出しの cwd から置き場所（git の共通ディレクトリ）を決めるため、
# session-coord-hook.sh と同じく作業ツリー $ROOT へ移ってから呼ぶ（$HOME や別のリポジトリから
# 呼ばれても、違う台帳を見たり、LEDGER_SKIP で素通りしたりしない）。持ち主の PID はこのスクリプト
# 自身（$$）にする。端末を閉じる・強制終了で解放し損ねても、プロセスが消えれば登録は失効する
# （長く生きる祖先のプロセスを持ち主にすると、最大 8 時間ほかのセッションを止め続ける）。
ledger_run() {
  (cd "$ROOT" && SESSION_LEDGER_PID="$$" bash "$LEDGER_SCRIPT" "$@")
}
# 作業ツリー $ROOT の git の登録を確かめて、登録する。他のセッションの登録があれば案内を出して 1 を返す
# （何も変えない）。登録できたら LEDGER_HELD を立てる。
ledger_guard() {
  local out rc
  # git の作業ツリーでなければ、台帳の置き場所（git の共通ディレクトリ）が無い。確かめる対象も無い。
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  if [[ ! -f "$LEDGER_SCRIPT" ]]; then
    echo "$LOG_PREFIX 警告: $LEDGER_SCRIPT が無いため、台帳を確かめずに進めます。" >&2
    return 0
  fi
  # claim は内部で衝突を調べ、拒否なら登録せずに 3 を返す。別に check は呼ばない。
  out="$(ledger_run claim --call "$LEDGER_CALL" git "$ROOT" 2>&1)"; rc=$?
  if [[ $rc -eq 3 ]]; then
    echo "$LOG_PREFIX 同じ作業ツリー（$ROOT）で git を操作している、ほかのセッションの登録があります。ブランチを切らず、何も変えずに止めます。" >&2
    printf '%s\n' "$out" | sed 's/^/  /' >&2
    echo "$LOG_PREFIX 相手が終わって登録を解放してから、もう一度実行してください（拒否を迂回して通しません）。" >&2
    return 1
  fi
  if [[ $rc -ne 0 || "$out" == LEDGER_SKIP* ]]; then
    echo "$LOG_PREFIX 警告: 台帳を読み書きできませんでした（終了コード $rc）。台帳を確かめずに進めます。" >&2
    return 0
  fi
  LEDGER_HELD="yes"
  return 0
}
# ledger_guard で登録した git の登録を解放する（登録していなければ何もしない）。失敗の経路でも呼ぶ。
release_git_claim() {
  [[ -n "$LEDGER_HELD" ]] || return 0
  LEDGER_HELD=""
  ledger_run release --call "$LEDGER_CALL" git "$ROOT" >/dev/null 2>&1 \
    || echo "$LOG_PREFIX 警告: 台帳の git の登録を解放できませんでした（一定時間で失効します）。" >&2
  return 0
}

# refresh_cache の作業用のファイル。中断（Ctrl-C・接続の打ち切り）でも片づける。
RC_TMP="" RC_STAGE=""
# trap から呼ぶ（直接は呼ばない）。末尾を main "$@"; exit $? にしてから、shellcheck が
# 呼び出し元を見つけられず SC2329（info）を出すため抑える。
# shellcheck disable=SC2329
cleanup_exit() {
  local d
  release_git_claim
  for d in ${LOCK_DIRS[@]+"${LOCK_DIRS[@]}"}; do rm -rf "$d" 2>/dev/null; done
  [[ -z "$RC_TMP" ]] || rm -rf "$RC_TMP" 2>/dev/null
  [[ -z "$RC_STAGE" ]] || rm -rf "$RC_STAGE" 2>/dev/null
  return 0
}
trap cleanup_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# 端末を閉じたとき（SIGHUP）も、EXIT の後始末（台帳の登録の解放を含む）を通して抜ける。
trap 'exit 129' HUP
acquire_lock() {
  local name="${1:-lock}" fd="${2:-9}" dir pid
  dir="$(cache_dir)"
  mkdir -p "$dir" 2>/dev/null || return 1
  if [[ -z "${UPDATE_CHECK_NO_FLOCK:-}" ]] && command -v flock >/dev/null 2>&1; then
    # fd は 9（lock）か 8（refresh-lock）。
    case "$fd" in
      8) exec 8>"$dir/$name" ;;
      *) exec 9>"$dir/$name" ;;
    esac
    flock -n "$fd"
    return $?
  fi
  if ! mkdir "$dir/$name.d" 2>/dev/null; then
    pid="$(cat "$dir/$name.d/pid" 2>/dev/null || true)"
    if [[ -n "$pid" ]]; then
      # pid があって、そのプロセスが無いときだけ奪う。
      if kill -0 "$pid" 2>/dev/null; then
        return 1
      fi
    elif [[ -z "$(find "$dir/$name.d" -maxdepth 0 -mmin +1 2>/dev/null)" ]]; then
      # pid がまだ無い（作った直後で、書くまでのあいだ）。十分古くなるまでは持ち主ありとみなす。
      return 1
    fi
    # 奪うのは名前の変更で 1 つだけを成功させる（rm してから作り直すと、同時に奪いに来た端末が、
    # 先に奪った側の新しいロックまで消せるため）。変えた先の pid が、古いと判断したものと違えば
    # （判断のあとに別の端末が奪って作り直した）、そのロックは生きているので戻して諦める。
    mv "$dir/$name.d" "$dir/$name.d.stale.$$" 2>/dev/null || return 1
    if [[ "$(cat "$dir/$name.d.stale.$$/pid" 2>/dev/null || true)" != "$pid" ]]; then
      mv "$dir/$name.d.stale.$$" "$dir/$name.d" 2>/dev/null || rm -rf "$dir/$name.d.stale.$$"
      return 1
    fi
    rm -rf "$dir/$name.d.stale.$$"
    mkdir "$dir/$name.d" 2>/dev/null || return 1
  fi
  echo $$ > "$dir/$name.d/pid"
  LOCK_DIRS+=("$dir/$name.d")
  return 0
}

# 作業用のブランチの名前の元（追従する版から決める）。$1 = DCB の版（上げないなら空）、$2 = ai-playbook の版（同）。
# 問いかけ・手で呼ぶ upgrade の案内・prepare_branch が同じ名前を使うよう、決め方はここにだけ置く。
follow_branch_name() {
  local ver_dcb="$1" ver_pb="$2" bname
  if [[ -n "$ver_dcb" ]]; then
    bname="chore/update-dcb-$ver_dcb"
    [[ -z "$ver_pb" ]] || bname="$bname-playbook-$ver_pb"
  else
    bname="chore/update-playbook-$ver_pb"
  fi
  printf '%s' "$bname"
}

# 追従で作業用のブランチを切るかを決める（git は変えない）。結果:
#   BRANCH_PLAN     = make（切る）/ stay（今のブランチの上で追従する）/ none（git のブランチの上ではない）
#   BRANCH_PLAN_CUR = 今のブランチ
#   BRANCH_PLAN_WHY = 切る理由（make のとき）
# 既定ブランチの判断（origin/HEAD が無いときの扱い。#634）は、prepare_branch と問いかけで共有する。
BRANCH_PLAN="" BRANCH_PLAN_CUR="" BRANCH_PLAN_WHY=""
plan_branch() {
  local cur def
  BRANCH_PLAN="none" BRANCH_PLAN_CUR="" BRANCH_PLAN_WHY=""
  git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  cur="$(git -C "$ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 0
  BRANCH_PLAN_CUR="$cur"
  def="$(git -C "$ROOT" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)" || def=""
  def="${def#origin/}"
  # origin/HEAD が無ければ、既定ブランチを推定しない（main と master が両方あると取り違えるため。
  # リモートへ問い合わせて通信を増やすこともしない）。main / master のどちらかの上にいれば、
  # 作業用のブランチを切る。どちらも手元に無いときも、念のため切る
  # （切って困ることは無く、切らずに既定ブランチの作業ツリーへ差分を置くほうが困るため）。
  if [[ -z "$def" ]]; then
    local b has_default=""
    for b in main master; do
      if git -C "$ROOT" show-ref --verify --quiet "refs/heads/$b"; then has_default="yes"; fi
    done
    if [[ -n "$has_default" && "$cur" != main && "$cur" != master ]]; then BRANCH_PLAN="stay"; return 0; fi
    BRANCH_PLAN="make"
    if [[ -n "$has_default" ]]; then
      BRANCH_PLAN_WHY="origin/HEAD が無いため、main / master の上を既定ブランチの上とみなして"
    else
      BRANCH_PLAN_WHY="既定ブランチを判断できなかった（origin/HEAD も main / master も無い）ため、念のため"
    fi
  elif [[ "$cur" != "$def" ]]; then
    BRANCH_PLAN="stay"
  else
    BRANCH_PLAN="make"
    BRANCH_PLAN_WHY="既定ブランチ（$def）の上だったので"
  fi
  return 0
}

# 切るブランチの実際の名前（$1 = 名前の元。同名が既にあれば -2, -3 を付ける）。
unique_branch_name() {
  local want="$1" name n=1
  name="$want"
  while git -C "$ROOT" show-ref --verify --quiet "refs/heads/$name"; do
    n=$((n + 1)); name="$want-$n"
  done
  printf '%s' "$name"
}

# 追従で何が起きるかを 1 文で出す（作業ツリーのパスと、切るブランチ／追従するブランチ）。$1 = 名前の元。
branch_plan_text() {
  plan_branch
  case "$BRANCH_PLAN" in
    make) printf '作業ツリー %s で、作業用のブランチ %s を切って追従します' "$ROOT" "$(unique_branch_name "$1")" ;;
    stay) printf '作業ツリー %s で、今のブランチ %s の上で追従します' "$ROOT" "$BRANCH_PLAN_CUR" ;;
    *)    printf '作業ツリー %s で、ブランチは切らずに追従します（git のブランチの上ではありません）' "$ROOT" ;;
  esac
}

# 作業用のブランチを切る（既定ブランチの上にいるときだけ）。切ったら名前を $BRANCH_MADE へ、
# 元のブランチを $BRANCH_ORIG へ入れる。
BRANCH_MADE=""
BRANCH_ORIG=""
prepare_branch() {
  local want="$1" name
  plan_branch
  [[ "$BRANCH_PLAN" == make ]] || return 0
  name="$(unique_branch_name "$want")"
  if ! git -C "$ROOT" switch -c "$name" >/dev/null 2>&1; then
    echo "$LOG_PREFIX 作業用のブランチ $name を切れませんでした。何も変えずに止めます。" >&2
    return 1
  fi
  BRANCH_MADE="$name"
  BRANCH_ORIG="$BRANCH_PLAN_CUR"
  echo "$LOG_PREFIX ${BRANCH_PLAN_WHY}、作業用のブランチ $name を切りました。"
  return 0
}

# 切った作業用のブランチから元のブランチへ戻し、空のブランチを消す（失敗したときに残さない）。
restore_branch() {
  [[ -n "$BRANCH_MADE" ]] || return 0
  if git -C "$ROOT" switch -q "$BRANCH_ORIG" 2>/dev/null; then
    git -C "$ROOT" branch -D "$BRANCH_MADE" >/dev/null 2>&1 || true
    echo "$LOG_PREFIX 作業用のブランチ $BRANCH_MADE を消し、$BRANCH_ORIG へ戻しました。" >&2
  else
    echo "$LOG_PREFIX 元のブランチ $BRANCH_ORIG へ戻せませんでした。作業用のブランチ $BRANCH_MADE に居ます。" >&2
  fi
  BRANCH_MADE=""
}

# sha256 を計算する（GNU の sha256sum が無ければ shasum -a 256）。
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{ print $1 }'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    return 1
  fi
}

# 取得した bootstrap.sh では追従できない構成なら、その理由を出す（追従できるなら何も出さない）。
# 規範の取得元が adjacent / local / 記録のない url のとき、取得した bootstrap.sh は一時ディレクトリから
# 動くため、規範の置き場所を見つけられず --upgrade が必ず失敗する。
follow_blocker() {
  if [[ "$PB_REPRO" == "no" ]]; then
    echo "規範（ai-playbook）の取得元がリリースの版を指していない（adjacent / local / 記録のない url）ため、取得した bootstrap.sh からは生成を再現できません。手元の bootstrap.sh（規範の置き場所が見える場所のもの）で --upgrade してください。"
  fi
}

# 未追跡のファイル（.gitignore で除いたものを除く）の一覧を、$1 のファイルへ書く。名前は改行などを含みうるので、
# git ls-files -z の NUL 区切りで読み、%q で 1 行にして書く（同じ名前は同じ行になるので、集合の差・積は行で取れる）。
# git が失敗したら、空の一覧として扱わず 1 を返す（呼ぶ側が追従を止める）。
list_untracked() {
  local out="$1" raw="$1.raw" f
  git -C "$ROOT" ls-files -z --others --exclude-standard > "$raw" 2>/dev/null || { rm -f "$raw"; return 1; }
  while IFS= read -r -d '' f; do
    printf '%q\n' "$f"
  done < "$raw" > "$out" || { rm -f "$raw"; return 1; }
  rm -f "$raw"
  return 0
}

# ignore に一致する未追跡の *.dcb-new の一覧を、$1 のファイルへ書く（%q で 1 行ずつ）。list_untracked の一覧
# （--exclude-standard）には出ないものを、計画が無いときに --upgrade の前後で比べるために使う。
# --directory で、丸ごと ignore に一致するディレクトリ（node_modules/ など）の中へは降りない（重くしないため。
# 追従はそうした場所へ書かない）。そのディレクトリ自体の行（末尾が /）は数えない。
# git が失敗したら 1 を返す（呼ぶ側が、新しくできたファイルを特定できない扱いにする）。
list_ignored_dcb_new() {
  local out="$1" raw="$1.raw" f
  git -C "$ROOT" ls-files -z --others --ignored --exclude-standard --directory -- ':(glob)**/*.dcb-new' > "$raw" 2>/dev/null || { rm -f "$raw"; return 1; }
  while IFS= read -r -d '' f; do
    [[ "$f" == */ ]] || printf '%q\n' "$f"
  done < "$raw" > "$out" || { rm -f "$raw"; return 1; }
  rm -f "$raw"
  return 0
}

# パス $1（ROOT からの相対）が、作業ツリーに通常のファイルかリンクとして在り、かつ追跡していなければ 0。
# ignore に一致するかは問わない。ディレクトリは対象にしない（中のファイルだけが問題で、ディレクトリ自体は書き換えない）。
untracked_present() {
  [[ -L "$ROOT/$1" || -f "$ROOT/$1" ]] && ! git -C "$ROOT" ls-files --error-unmatch -- ":(literal)$1" >/dev/null 2>&1
}

# 追従で新しくできた、ignore に一致する未追跡のファイル（list_untracked の一覧には出ないもの）を、%q で 1 行ずつ出す。
# $1 = 計画（parse_plan_paths の出力。読めなかったときは空）、$2 = --upgrade の前の list_ignored_dcb_new の一覧。
# 計画があるときは、書き込み先（祖先を含まない）のうち、作業ツリーに通常のファイルかリンクとして在り、追跡していないもの。
# 書き込み先と同じ名前の未追跡のファイル（ignore に一致するものを含む）は --upgrade の前に止めているので、今在るものは
# 追従が書いたもの。計画が無いときは、ignore に一致する *.dcb-new の一覧を前後で比べる。読めなければ 1 を返す。
ignored_written() {
  local plan="$1" pre="$2" rp
  if [[ -n "$plan" && -s "$plan.leaf" ]]; then
    while IFS= read -r rp; do
      if untracked_present "$rp"; then printf '%q\n' "$rp"; fi
    done < <(sort -u "$plan.leaf")
    return 0
  fi
  [[ -f "$pre" ]] || return 1
  list_ignored_dcb_new "$pre.post" || return 1
  lines_not_in "$pre" "$pre.post"
}

# 集合の差（$2 のうち $1 に無い行）と積（$2 のうち $1 にある行）。awk の連想配列で、一度の走査で取る。
# $1 が空のファイルでも正しく動くよう、NR == FNR ではなく FILENAME で見分ける。
lines_not_in() { awk 'FILENAME == ARGV[1] { a[$0] = 1; next } !($0 in a)' "$1" "$2"; }
lines_in_both() { awk 'FILENAME == ARGV[1] { a[$0] = 1; next } ($0 in a)' "$1" "$2"; }

# 書き込む（または消す）パス $2（ROOT からの相対）と、その祖先（a/b/c なら a/b と a）を、$1 へ %q で 1 行ずつ足す。
# 祖先は、未追跡のシンボリックリンク（git ls-files --others が 1 エントリとして出す）を拾うため。
# 祖先は、作業ツリーの中でリンクになっていないかを確かめる元として、$1.anc へもそのまま 1 行ずつ足す。
# パスと祖先の全部は、存在を直接確かめる元として、$1.raw へもそのまま 1 行ずつ足す。
# パス（祖先を含まない）だけは、$1.leaf へもそのまま 1 行ずつ足す（失敗したときに、追従が書いたファイルを確かめる元）。
plan_emit() {
  local out="$1" d="$2"
  printf '%q\n' "$d" >> "$out"
  printf '%s\n' "$d" >> "$out.raw"
  printf '%s\n' "$d" >> "$out.leaf"
  while [[ "$d" == */* ]]; do
    d="${d%/*}"
    printf '%q\n' "$d" >> "$out"
    printf '%s\n' "$d" >> "$out.anc"
    printf '%s\n' "$d" >> "$out.raw"
  done
}

# --upgrade --dry-run の出力（$1）から、追従が書き込む（または消す）パスを集めて、$2 へ書く（%q で 1 行ずつ）。
# 数えるのは書き込みを伴う行だけ: create / update / keep ... -> <P>.dcb-new / remove と、.gitignore・ORIGIN の
# 書き換え。up-to-date と update は <P>.dcb-new を消すので、<P>.dcb-new も入れる。書き込まない行（up-to-date の P・
# absent・modified / owned / accepted (template unchanged)・keep (... no longer generated)・テンプレート名の行）は数えない。
# 行の読み方は、bootstrap.sh が出す既知の形ごとに厳密に決める。先頭（種類と理由）と末尾の注記は既知の文字列として落とし、
# 残りをパスとする（パスに " (" や " -> " があっても切らない）。.dcb-new の形は、末尾が " -> $ROOT/<同じパス>.dcb-new" で
# あることを確かめてから読む。どれにも当てはまらない行が 1 行でもあれば、読めない行を標準エラーへ出して 1 を返す
# （呼ぶ側が安全側で止める）。パスは $ROOT/ から始まる（--output-dir "$ROOT" で流すため）。
parse_plan_paths() {
  local in="$1" out="$2" line body rest p tail reason bad=0 n=0 known
  : > "$out"; : > "$out.anc"; : > "$out.raw"; : > "$out.leaf"
  while IFS= read -r line; do
    case "$line" in
      "plan: "*) ;;
      *) continue ;;
    esac
    body="${line#plan: }"
    known=""
    case "$body" in
      "github/gitignore templates = "*) known="yes" ;;
      "create $ROOT/"*)
        plan_emit "$out" "${body#"create $ROOT/"}"; n=$((n + 1)); known="yes" ;;
      "update $ROOT/"*)
        p="${body#"update $ROOT/"}"
        plan_emit "$out" "$p"; plan_emit "$out" "$p.dcb-new"; n=$((n + 1)); known="yes" ;;
      "update (baseline match) $ROOT/"*)
        p="${body#"update (baseline match) $ROOT/"}"
        plan_emit "$out" "$p"; plan_emit "$out" "$p.dcb-new"; n=$((n + 1)); known="yes" ;;
      "up-to-date $ROOT/"*)
        plan_emit "$out" "${body#"up-to-date $ROOT/"}.dcb-new"; n=$((n + 1)); known="yes" ;;
      "remove $ROOT/"*)
        plan_emit "$out" "${body#"remove $ROOT/"}"; n=$((n + 1)); known="yes" ;;
      "absent (recorded as intentionally absent) $ROOT/"*) known="yes" ;;
      "modified (template unchanged) $ROOT/"* | "owned (template unchanged) $ROOT/"* | "accepted (template unchanged) $ROOT/"*) known="yes" ;;
      "keep (modified, no longer generated) $ROOT/"*) known="yes" ;;
      "keep ("*)
        # keep (<理由>) <P> -> <P>.dcb-new
        for reason in "symlink or not a regular file" "modified, .dcb-new left" "modified" "no record"; do
          case "$body" in
            "keep ($reason) $ROOT/"*)
              rest="${body#"keep ($reason) $ROOT/"}"
              p="${rest%" -> $ROOT/"*}"
              tail="${rest#"$p -> $ROOT/"}"
              if [[ "$rest" != "$p" && "$tail" == "$p.dcb-new" ]]; then
                plan_emit "$out" "$p.dcb-new"; n=$((n + 1)); known="yes"
              fi
              break
              ;;
          esac
        done
        ;;
      "$ROOT/"*" (managed section update)")
        p="${body#"$ROOT"/}"
        plan_emit "$out" "${p% (managed section update)}"; n=$((n + 1)); known="yes" ;;
      "$ROOT/"*" (rewritten from the new version)")
        p="${body#"$ROOT"/}"
        plan_emit "$out" "${p% (rewritten from the new version)}"; n=$((n + 1)); known="yes" ;;
    esac
    if [[ -z "$known" ]]; then
      echo "読めない plan: の行: $line" >&2
      bad=1
    fi
  done < "$in"
  [[ $bad -eq 0 && $n -gt 0 ]]
}

# 未追跡の一覧（$1）が、追従が書く予定のパス（$2。parse_plan_paths の出力）と重なるかを確かめる。重ならなければ 0。
# 重なるなら、重なったパスを示して 1。
report_untracked_overlap() {
  local overlap anc links="" rp extra=""
  overlap="$(lines_in_both "$2" "$1")"
  # 未追跡の一覧は --exclude-standard で ignore 対象を除くので、ignore に一致する未追跡のファイル（例: CLAUDE.md.dcb-new）は
  # 一覧の照合では漏れる。一覧全体（node_modules/ のように数万件ありうる）を取り直さず、逆向きにも確かめる:
  # 書き込み先（と祖先）それぞれについて、untracked_present なら重なりとする。
  if [[ -s "$2.raw" ]]; then
    while IFS= read -r rp; do
      if untracked_present "$rp"; then
        extra="$extra$(printf '%q' "$rp")"$'\n'
      fi
    done < <(sort -u "$2.raw")
  fi
  if [[ -n "$extra" ]]; then
    overlap="$(printf '%s\n%s' "$overlap" "$extra" | sed '/^$/d' | sort -u)"
  fi
  # 書き込み先の祖先が、作業ツリーの中でシンボリックリンクなら（追跡しているかを問わず）、追従はリンクをたどって
  # 作業ツリーの外へ書きうる。
  if [[ -s "$2.anc" ]]; then
    while IFS= read -r anc; do
      [[ -L "$ROOT/$anc" ]] && links="$links$anc"$'\n'
    done < <(sort -u "$2.anc")
  fi
  if [[ -n "$links" ]]; then
    echo "$LOG_PREFIX 追従が書く予定のパスの祖先が、作業ツリーの中でシンボリックリンクになっているため、追従しません（リンクをたどって作業ツリーの外へ書きうるため）。リンク:" >&2
    printf '%s' "$links" | sed 's/^/  /' >&2
    echo "$LOG_PREFIX リンクを外すか、コミットか退避をしてからやり直してください。" >&2
    return 1
  fi
  [[ -n "$overlap" ]] || return 0
  echo "$LOG_PREFIX 追従が書く予定のパス（またはその祖先）と同じ名前の未追跡のファイルがあるため、追従しません（上書きや .dcb-new の置き換えで失うため）。重なったパス:" >&2
  printf '%s\n' "$overlap" | sed 's/^/  /' >&2
  echo "$LOG_PREFIX コミットか退避をしてからやり直してください。" >&2
  return 1
}

# 取得して照合した bootstrap.sh（$1）を --upgrade --dry-run で走らせ（何も書かない）、書く予定のパスを $2/plan.paths へ
# 集める。残りの引数は、追従に渡す規範の引数。標準エラーは $2/dry.err へ取る。失敗したときは、止めるときに示す文面（末尾の数行を含む）を
# $2/dry.fail へ書く（未追跡のファイルが無ければ止めないので、ここでは出さない）。
# 時間の上限は付けない（timeout が無い環境があるため）。dry-run は、規範の取得元によっては規範をもう一度取得しうる。
# 失敗した・終わりの印が無い・読めない行がある・パスが 1 つも取れないときは、書く予定のパスを知れないので 1 を返す。
run_dry_run_plan() {
  local bs="$1" work="$2" rc
  shift 2
  bash "$bs" --upgrade --dry-run --output-dir "$ROOT" "$@" > "$work/dry.out" 2> "$work/dry.err"
  rc=$?
  if [[ $rc -eq 0 ]] && grep -Fxq "[bootstrap] dry-run: no files were written" "$work/dry.out" \
    && parse_plan_paths "$work/dry.out" "$work/plan.paths" 2>> "$work/dry.err"; then
    return 0
  fi
  {
    echo "$LOG_PREFIX 追従が書く予定のパスを、--upgrade --dry-run の出力から読めませんでした（終了コード $rc）。追従と重なるかを判定できないため、安全側に倒し、未追跡のファイルがあるので追従しません（コミットか退避をしてからやり直してください）。"
    if [[ -s "$work/dry.err" ]]; then
      echo "$LOG_PREFIX dry-run の標準エラーの末尾:"
      tail -n 5 "$work/dry.err" | sed 's/^/  /'
    fi
  } > "$work/dry.fail"
  return 1
}

# 追従する。$1 は追従する部品（"dcb" "playbook" の空白区切り。聞いて y と答えたもの）。
# 失敗は 1（何も実行していないか、止めた理由を出している）。
# DCB を上げないとき（N と答えた・すでに最新・最新より新しい）は、今の版の bootstrap.sh を使い、
# 生成物の DCB の版を動かさない。
# $2 / $3 は、利用者に見せた DCB / ai-playbook の版。$4 が "prompt" のとき（prompt から呼ぶとき）は、
# キャッシュへ戻らず、その版だけで追従する（追従する部品の版が空なら止める）。
# prompt 以外（手で呼ぶ upgrade）は、キャッシュの最新を読む。
do_upgrade() {
  local want="$1" shown_dcb="${2:-}" shown_pb="${3:-}" from_prompt="${4:-}" dir latest_dcb="" latest_pb="" want_dcb="" want_pb="" use_tag blocker
  local work base wantbranch expected actual rc branch_hint changed written rmcmd f q in_tree dry_ok new_untracked new_unknown ign
  local -a pbargs
  pbargs=()
  dir="$(cache_dir)"
  load_origin || { echo "$LOG_PREFIX ORIGIN から今の版を読めないため、追従しません。" >&2; return 1; }
  case " $want " in *" dcb "*) want_dcb="yes" ;; esac
  case " $want " in *" playbook "*) want_pb="yes" ;; esac
  if [[ -z "$want_dcb" && -z "$want_pb" ]]; then
    echo "$LOG_PREFIX すでに最新です（devcontainer-bootstrap $CUR_DCB）。"
    return 0
  fi
  if [[ -n "$from_prompt" ]] && { [[ -n "$want_dcb" && -z "$shown_dcb" ]] || [[ -n "$want_pb" && -z "$shown_pb" ]]; }; then
    echo "$LOG_PREFIX 見せた版を特定できないため、追従しません。あとでもう一度試してください。" >&2
    return 1
  fi
  blocker="$(follow_blocker)"
  if [[ -n "$blocker" ]]; then
    echo "$LOG_PREFIX $blocker" >&2
    return 1
  fi
  use_tag="$CUR_DCB"
  if [[ -n "$want_dcb" ]]; then
    if [[ -n "$from_prompt" ]]; then latest_dcb="$shown_dcb"; else latest_dcb="$(cat "$dir/latest-dcb" 2>/dev/null)" || latest_dcb=""; fi
    is_semver "$latest_dcb" || { echo "$LOG_PREFIX 最新の版がまだ分かりません（問い合わせに失敗した）。あとでもう一度試してください。" >&2; return 1; }
    use_tag="$latest_dcb"
  fi
  if [[ -n "$want_pb" ]]; then
    if [[ -n "$from_prompt" ]]; then latest_pb="$shown_pb"; else latest_pb="$(cat "$dir/latest-playbook" 2>/dev/null)" || latest_pb=""; fi
    is_semver "$latest_pb" || { echo "$LOG_PREFIX ai-playbook の最新の版がまだ分かりません。あとでもう一度試してください。" >&2; return 1; }
    # 取得元の種類と、フォークの owner を保つ（--playbook-version は既定の配布元の URL に展開されるため）。
    case "$PB_KIND" in
      tag) pbargs=(--playbook-version "$latest_pb") ;;
      url) pbargs=(--playbook-from "https://github.com/$PB_SLUG/archive/refs/tags/$latest_pb.tar.gz") ;;
      *) echo "$LOG_PREFIX 規範の取得元を読めないため、追従しません。" >&2; return 1 ;;
    esac
  fi
  # 取得（最大 60 秒ずつ）の前に、台帳で他のセッションの git の登録を確かめる（あれば何も変えずに止める）。
  # 以降の失敗の経路では、登録を解放してから戻る。
  ledger_guard || return 1
  # 差分を読めるよう、追跡しているファイルに変更があるときは止める（追従の差分と混ざるため）。登録のあとで確かめる。
  # 先に確かめると、確かめてから登録するまでに別のセッションが書き込んで解放したとき、汚れたまま進む（#666）。
  # 未追跡のファイルは、ここでは止めない。追従が書く予定のパスと重なるときだけ止める（下の dry-run）。
  in_tree=""
  if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    in_tree="yes"
    if [[ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
      echo "$LOG_PREFIX 作業ツリーに未コミットの変更があるため、追従しません（差分が混ざるため）。コミットか退避をしてからやり直してください。" >&2
      release_git_claim
      return 1
    fi
  fi

  work="$(mktemp -d "${TMPDIR:-/tmp}/dcb-update-upgrade.XXXXXX" 2>/dev/null)" || { release_git_claim; return 1; }
  base="https://github.com/$DCB_SLUG/releases/download/$use_tag"
  if ! fetch "$base/bootstrap.sh" "$work/bootstrap.sh" 60 || ! fetch "$base/SHA256SUMS" "$work/SHA256SUMS" 60; then
    echo "$LOG_PREFIX $use_tag の bootstrap.sh か SHA256SUMS を取得できませんでした。何も変えずに止めます。" >&2
    release_git_claim
    rm -rf "$work"
    return 1
  fi
  expected="$(awk '$2 == "bootstrap.sh" || $2 == "*bootstrap.sh" { print $1; exit }' "$work/SHA256SUMS")"
  actual="$(sha256_of "$work/bootstrap.sh")" || actual=""
  if [[ -z "$expected" || -z "$actual" || "$expected" != "$actual" ]]; then
    echo "$LOG_PREFIX bootstrap.sh のハッシュが SHA256SUMS と一致しません（または照合できません）。実行せずに止めます。" >&2
    release_git_claim
    rm -rf "$work"
    return 1
  fi
  echo "$LOG_PREFIX bootstrap.sh $use_tag を取得し、SHA256SUMS と照合しました。"

  # 取得と照合のあと、ブランチを切る前に、dry-run を常に 1 回流す（git の作業ツリーのとき）。追従が書く予定のパスと、
  # 未追跡のファイルが重ならないかを確かめるため。一覧は、取得を待ったあとの今のもの。dry-run が読めなかったときは、
  # 未追跡のファイルがある場合だけ止める（無ければ従来どおり進め、--upgrade の直前の一覧で、あればそこで止める）。
  dry_ok=""
  if [[ -n "$in_tree" ]]; then
    if ! list_untracked "$work/untracked.dry"; then
      echo "$LOG_PREFIX 未追跡のファイルの一覧を git から読めませんでした。安全側に倒し、追従しません。" >&2
      release_git_claim
      rm -rf "$work"
      return 1
    fi
    if run_dry_run_plan "$work/bootstrap.sh" "$work" ${pbargs[@]+"${pbargs[@]}"}; then
      dry_ok="yes"
      if ! report_untracked_overlap "$work/untracked.dry" "$work/plan.paths"; then
        release_git_claim
        rm -rf "$work"
        return 1
      fi
    elif [[ -s "$work/untracked.dry" ]]; then
      cat "$work/dry.fail" >&2
      release_git_claim
      rm -rf "$work"
      return 1
    fi
  fi

  # 名前には、追従する部品の版だけを入れる（追従しない部品の最新版を入れると、問いかけで示した名前と食い違う）。
  wantbranch="$(follow_branch_name "${want_dcb:+$latest_dcb}" "${want_pb:+$latest_pb}")"
  # 問いかけを経ない（手で呼ぶ upgrade）ときは、追従を始める前に何が起きるかを 1 行出す。
  [[ -n "$from_prompt" ]] || echo "$LOG_PREFIX $(branch_plan_text "$wantbranch")。"
  if ! prepare_branch "$wantbranch"; then
    release_git_claim
    rm -rf "$work"
    return 1
  fi

  # --upgrade の直前の未追跡の一覧を控える。dry-run からここまでに増えたものも、重なりの判定から漏らさない
  # （dry-run は、ブランチを切る前に流した 1 回の結果を使い回す）。失敗のときの「新しくできたファイル」は、
  # この一覧との差にする（取得を待つあいだに別の端末で作ったファイルを、消す対象として案内しない）。
  if [[ -n "$in_tree" ]]; then
    if ! list_untracked "$work/untracked.pre"; then
      echo "$LOG_PREFIX 未追跡のファイルの一覧を git から読めませんでした。安全側に倒し、追従しません。" >&2
      restore_branch
      release_git_claim
      rm -rf "$work"
      return 1
    fi
    if [[ -z "$dry_ok" ]]; then
      if [[ -s "$work/untracked.pre" ]]; then
        cat "$work/dry.fail" >&2
        restore_branch
        release_git_claim
        rm -rf "$work"
        return 1
      fi
      # 計画が無いので、失敗したときに追従が書いた ignore に一致する .dcb-new を見分けられるよう、前の一覧を控える
      # （読めなければ控えない。失敗したときは、新しくできたファイルを特定できない扱いになる）。
      list_ignored_dcb_new "$work/ignored.pre" || rm -f "$work/ignored.pre"
    elif ! report_untracked_overlap "$work/untracked.pre" "$work/plan.paths"; then
      restore_branch
      release_git_claim
      rm -rf "$work"
      return 1
    fi
  fi

  echo "$LOG_PREFIX bootstrap.sh --upgrade を実行します。"
  bash "$work/bootstrap.sh" --upgrade --output-dir "$ROOT" ${pbargs[@]+"${pbargs[@]}"}
  rc=$?
  # 追従で新しくできた未追跡のファイル（--upgrade の直前の一覧に無いもの）。一覧を読めなければ new_unknown にする。
  # 失敗したときは、ignore に一致するもの（.env.* に一致する .env.example.dcb-new など）も足す。足さないと、それだけが
  # 書かれた状態で失敗したとき「何も書かれていない」と判断して元のブランチへ戻り、ファイルが案内なしに残る。
  new_untracked=""
  new_unknown=""
  if [[ -n "$in_tree" ]]; then
    if list_untracked "$work/untracked.post"; then
      new_untracked="$(lines_not_in "$work/untracked.pre" "$work/untracked.post")"
    else
      new_unknown="yes"
    fi
    if [[ $rc -ne 0 && $rc -ne 2 ]]; then
      if ign="$(ignored_written "${dry_ok:+$work/plan.paths}" "$work/ignored.pre")"; then
        # 並びを変えずに、まだ無いものだけを後ろへ足す（案内は先頭の 40 行で切るため）。
        if [[ -n "$ign" ]]; then
          printf '%s\n' "$new_untracked" | sed '/^$/d' > "$work/new.lst"
          printf '%s\n' "$ign" > "$work/ign.lst"
          new_untracked="$(cat "$work/new.lst"; lines_not_in "$work/new.lst" "$work/ign.lst")"
        fi
      else
        new_unknown="yes"
      fi
    fi
  fi
  rm -rf "$work"
  if [[ $rc -ne 0 && $rc -ne 2 ]]; then
    echo "$LOG_PREFIX --upgrade が失敗しました（終了コード $rc）。出力を確かめてください。" >&2
    # 途中で書かれたファイルを自動では戻さない（作業ツリー全体を戻すと、追従のあいだに別の端末で編集したものまで消しうるため）。
    # 何も書かれていなければ、切った作業用のブランチを消して元のブランチへ戻す。書かれていれば、作業用のブランチに留まり
    # （既定ブランチの作業ツリーを汚さない）、戻し方を案内する。
    # --upgrade の直前からあった未追跡ファイルは数えない（直前の一覧に無いものだけが、追従で書かれたもの）。
    written=""
    if [[ -n "$in_tree" ]]; then
      if [[ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null)" || -n "$new_untracked" || -n "$new_unknown" ]]; then written="yes"; fi
    fi
    if [[ -n "$written" ]]; then
      if [[ -n "$BRANCH_MADE" ]]; then
        echo "$LOG_PREFIX 途中で書かれたファイルがあるため、作業用のブランチ $BRANCH_MADE に留まります（$BRANCH_ORIG には戻していません）。" >&2
      else
        echo "$LOG_PREFIX 途中で書かれたファイルが、今のブランチの作業ツリーに残っています。" >&2
      fi
      echo "$LOG_PREFIX 差分を読んで、要らなければ、追跡しているファイルの変更は git restore . で戻してください。" >&2
      if [[ -n "$new_unknown" ]]; then
        echo "$LOG_PREFIX 追従で新しくできた未追跡のファイルを特定できませんでした。git status で確かめ、追従の前からあったものを消さないようにしてください。" >&2
      elif [[ -n "$new_untracked" ]]; then
        echo "$LOG_PREFIX 追従で新しくできた未追跡のファイル（追従の前からあった未追跡のファイルは含みません。git clean は、それらまで消すため使わないでください）:" >&2
        printf '%s\n' "$new_untracked" | sed -n '1,40p' | sed 's/^/  /' >&2
        [[ "$(printf '%s\n' "$new_untracked" | wc -l | tr -d ' ')" -le 40 ]] || echo "  （ほかにもあります。git status で確かめてください）" >&2
        # 一覧の各行は %q で引用してあり、追従先からの相対パス。今いるディレクトリに依らないよう、先に cd する。
        printf -v q '%q' "$ROOT"
        rmcmd="cd -- $q && rm --"
        while IFS= read -r f; do rmcmd="$rmcmd $f"; done < <(printf '%s\n' "$new_untracked" | sed -n '1,40p')
        echo "$LOG_PREFIX 追従のあいだに別の端末で作ったファイルも含まれうるので、消す前に一覧を確かめてください。" >&2
        echo "$LOG_PREFIX 要らなければ、上の一覧だけを消してください（消す前に内容を確かめる）: $rmcmd" >&2
      fi
      BRANCH_MADE=""
    else
      restore_branch
    fi
    release_git_claim
    return 1
  fi
  release_git_claim
  branch_hint=""
  [[ -z "$BRANCH_MADE" ]] || branch_hint="（作業用のブランチ $BRANCH_MADE に切り替え済みです）"
  if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    # --upgrade の直前からあった未追跡のファイルは出さない（追従で変わったものだけを示す）。
    changed="$({ git -C "$ROOT" status --short --untracked-files=no 2>/dev/null
      [[ -z "$new_untracked" ]] || printf '%s\n' "$new_untracked" | sed 's/^/?? /'; } | sed -n '1,40p')"
    echo "$LOG_PREFIX 追従の差分を作業ツリーに残しました。コミット・push・PR はしていません$branch_hint。"
    echo "変わったファイル:"
    if [[ -n "$changed" ]]; then printf '%s\n' "$changed" | sed 's/^/  /'; else echo "  （変わったファイルはありません）"; fi
  else
    echo "$LOG_PREFIX 追従の差分を残しました（git の作業ツリーではないため、変わったファイルの一覧は出しません）。"
  fi
  if [[ $rc -eq 2 ]]; then
    echo "  手を入れたファイルの隣に .dcb-new が置かれました。差分を見て取り込んでください（--upgrade の出力を参照）。"
  fi
  echo "次の手順:"
  echo "  1) 差分を読む（git diff。リリースノートの「移行」も読む）"
  echo "  2) bash scripts/verify.sh"
  echo "  3) コミットする"
  echo "  4) PR を作る"
  return 0
}

# 表示した部品 $1 の版（cmd_prompt の shown_<部品>）を、declined へ書く。キャッシュは読み直さない。
decline_shown() {
  local v="shown_$1" dir
  dir="$(cache_dir)"
  printf '%s\n' "${!v}" > "$dir/declined-$1" 2>/dev/null || true
}

# 端末で聞く。聞くのは表示した部品だけで、y で上げるのも、その部品だけ。
cmd_prompt() {
  local dir pend names t c cur latest mig mig_line n ans blocker
  local shown_dcb="" shown_playbook=""
  tty_ok || return 0
  # ほかの端末が聞いている・追従しているあいだは、この端末では聞かない。
  acquire_lock || return 0
  dir="$(cache_dir)"
  pend="$(pending_components)"
  [[ -n "$pend" ]] || return 0
  echo "$LOG_PREFIX 新しい版があります。"
  names="$(pend_names "$pend")"
  for t in $pend; do
    c="${t%%=*}" latest="${t#*=}"
    cur="$(comp_cur "$c")"
    # 見せた版を持つ。以後の declined への記録と追従は、キャッシュを読み直さずこの版を使う
    # （待っているあいだに、別の接続の notify が latest を書き換えうるため）。
    printf -v "shown_$c" '%s' "$latest"
    echo "  $(comp_repo "$c"): $cur -> $latest"
    # 移行の節の一覧は、見せた版のものだけを使う（別の版のものなら、案内に留める）。
    mig_line="$(cat "$dir/migrations-$c" 2>/dev/null)" || mig_line=""
    if [[ "$mig_line" == "$latest="* ]]; then
      mig="${mig_line#*=}"
      n="$(printf '%s\n' "$mig" | wc -w | tr -d ' ')"
      if [[ "$n" -ge 2 ]]; then
        echo "  [注意] 「移行」の節がある版を $n 個飛び越えます（$mig）。リリースノート（CHANGELOG.md）の「移行」を読んでから追従してください。"
      elif [[ "$n" -eq 1 ]]; then
        echo "  「移行」の節がある版: $mig"
      fi
    else
      echo "  リリースノート（移行の節）を読んでください: https://github.com/$(comp_slug "$c")/releases"
    fi
  done
  blocker="$(follow_blocker)"
  if [[ -n "$blocker" ]]; then
    # 自動では追従できない。案内を 1 回出し、この版のあいだは聞かない。
    echo "  [自動では追従できません] $blocker"
    for c in $names; do
      decline_shown "$c"
    done
    return 0
  fi
  # 追従する作業ツリーと、切る（または乗る）ブランチを問いかけの文に含める。名前は prepare_branch と同じ関数で決める。
  printf '%s。追従しますか？ [y/N] ' "$(branch_plan_text "$(follow_branch_name "$shown_dcb" "$shown_playbook")")"
  ans=""
  read -r ans || ans=""
  case "$ans" in
    y|Y|yes|YES|Yes)
      do_upgrade "$names" "$shown_dcb" "$shown_playbook" prompt || true
      ;;
    *)
      # N の版は、その版のあいだ聞かない。
      for c in $names; do
        decline_shown "$c"
      done
      echo "$LOG_PREFIX 追従しません。この版のあいだは聞きません（あとで追従するときは bash scripts/update-check.sh upgrade）。"
      ;;
  esac
  return 0
}

# 手で追従する。N と答えた版も含め、今より新しいものすべてを対象にする。
cmd_upgrade() {
  load_origin || { echo "$LOG_PREFIX ORIGIN から今の版を読めないため、追従しません。" >&2; return 1; }
  if ! acquire_lock; then
    echo "$LOG_PREFIX ほかの端末が聞いている、または追従しているため、追従しません。" >&2
    return 1
  fi
  if ! acquire_lock refresh-lock 8; then
    echo "$LOG_PREFIX ほかの端末が最新の版を問い合わせているため、追従しません。時間をおいて、もう一度実行してください。" >&2
    return 1
  fi
  # 取得の結果は部品ごとに見る。今回取得できた部品だけを対象にする（取得できなかった部品は、
  # 前の日・同じ日のキャッシュがあっても使わない）。どちらも取得できなければ、「すでに最新」と言わずに失敗で終える。
  refresh_cache preserve || true
  if [[ -z "$REFRESHED" ]]; then
    echo "$LOG_PREFIX 最新の版を取得できなかったため、追従するか判断できません（オフライン・GitHub の不調・API の制限）。時間をおいて、もう一度実行してください。" >&2
    return 1
  fi
  local c names="" skipped=""
  for c in $(pend_names "$(pending_components all)"); do
    case " $REFRESHED " in *" $c "*) names="$names $c" ;; esac
  done
  for c in dcb playbook; do
    [[ -n "$(comp_cur "$c")" ]] || continue
    case " $REFRESHED " in *" $c "*) ;; *) skipped="$skipped $(comp_repo "$c")" ;; esac
  done
  if [[ -n "$skipped" ]]; then
    echo "$LOG_PREFIX 最新の版を取得できなかったため、追従しません:${skipped}（時間をおいて、もう一度実行してください）。" >&2
    [[ -n "$names" ]] || return 1
  fi
  do_upgrade "${names# }"
}

main() {
  local sub="${1:-}"
  case "$sub" in
    notify|prompt)
      # 何もしない条件。起動・対話シェルの開始を止めないよう、失敗は黙って 0 で終わる。
      disabled_by_env && return 0
      load_origin || return 0
      disabled_by_origin && return 0
      if [[ "$sub" == "notify" ]]; then cmd_notify; else cmd_prompt; fi
      return 0
      ;;
    upgrade)
      cmd_upgrade
      return $?
      ;;
    *)
      echo "usage: bash scripts/update-check.sh <notify|prompt|upgrade>" >&2
      return 2
      ;;
  esac
}

# upgrade が走らせる bootstrap.sh --upgrade は、このファイルを一時ファイルへ書いて rename で
# 置き換える（走っている bash は古い inode を読み続けるので壊れない）。これが主な対策。
# 末尾の exit は防御で、戻った後にファイルを読み進めず main の戻り値で終わらせる
# （上流の issue 696）。
main "$@"; exit $?
TMPL
      ;;
    'scripts/setup-git-identity.sh')
      # identity 未指定のコミットを「黙って通す」経路を塞ぐ適用スクリプト。
      # .env の GIT_IDENTITY_NAME / GIT_IDENTITY_EMAIL を local へ適用し、global は
      # user.useConfigOnly=true + name/email 削除で無害化する。あわせて credential.helper
      # を gh へ固定し、上位スコープからの資格情報の供給を打ち切る。
      cat <<'TMPL'
#!/usr/bin/env bash
# setup-git-identity.sh — identity 未指定のコミットを「黙って通す」経路を塞ぐ
#
# 背景:
#   local 設定を持たないリポジトリは、git が黙って global の user.name/email へ
#   フォールバックしてコミットを通してしまう。リポジトリを新規作成した直後は
#   local 設定が存在しないため、そこが穴になる。これにより、別アカウントの
#   identity でコミットが main に入り、GitHub の Contributors に意図しない
#   アカウントが現れる事故が起きる。
#
#   コンテナの ~/.gitconfig は VS Code の dev.containers.copyGitConfig が
#   ホストの設定をコピーして生成する。リビルドのたびに再生成されるため、
#   一度きりの適用では戻る。接続のたびに再適用する前提で書く（on-attach から呼ぶ）。
#
#   なお .git/config (local) は workspace がホストの bind mount であるため
#   リビルドでは失われない。ここで local を扱うのは、消えた場合の復旧と、
#   このリポジトリで useConfigOnly の失敗に遭わせないための保険。
#
# 適用する内容:
#   1. global の user.name / user.email を削除する
#   2. global に user.useConfigOnly=true を立てる
#      → local 未設定のリポジトリでは commit が exit 128 で止まる。
#         黙って別名義になるより、止まって気づくほうがよい。
#   3. 当リポジトリの local へ identity を適用する
#      （.env の GIT_IDENTITY_NAME / GIT_IDENTITY_EMAIL を読む。
#       未設定なら local 適用は行わず WARN に留める）
#   4. global の credential.helper を「空 → !gh auth git-credential」に固定する
#      → 空文字を先に置くとヘルパー一覧がリセットされ、/etc/gitconfig 側や
#         エディタが注入したヘルパーが応答しなくなる。資格情報の供給元を
#         コンテナ内の gh だけに絞る。
#
# GIT_AUTHOR_NAME / GIT_AUTHOR_EMAIL という名前を .env に使わないのは、それが git 自身の
# 読む環境変数だから。環境に置くと local 未設定のリポジトリでも identity が解決でき、
# user.useConfigOnly による保護が無効になる（このガードが塞ぎたい穴そのもの）。
#
# このスクリプトは git config だけを触り、gh を呼ばない。接続のたびにネットワークを
# 叩くのは重く、オフラインでは失敗するため。認証（gh へのログイン）はコンテナ内で
# 利用者が明示的に行う。
#
# 使い方:
#   bash scripts/setup-git-identity.sh            # 適用
#   bash scripts/setup-git-identity.sh --check    # 検証
#
#   --check は「適用をもう一度実行して状態が変化しないこと」も併せて検証する
#   （冪等性と、credential セクションを壊していないことの確認を兼ねる）。
#
# 終了コード:
#   0 = IDENTITY_SETUP_OK / 1 = IDENTITY_SETUP_FAIL
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

# identity の供給元はプロジェクト .env に一本化する。on-attach から呼ばれる文脈では
# 対話シェルの rc は効かないため、ここで明示的にローダーを通す（存在しなければ素通り）。
NAME_VAR="GIT_IDENTITY_NAME"
EMAIL_VAR="GIT_IDENTITY_EMAIL"
if [[ -f "$HERE/load-project-env.sh" ]]; then
  # shellcheck source=/dev/null
  . "$HERE/load-project-env.sh"
fi
EXPECTED_NAME="${GIT_IDENTITY_NAME:-}"
EXPECTED_EMAIL="${GIT_IDENTITY_EMAIL:-}"

log() { echo "[git-identity] $*"; }
err() { echo "[git-identity] $*" >&2; }

# 一時ファイルはスクリプトスコープで持ち、EXIT で片付ける。
# RETURN トラップにすると main の復帰時にも発火し、local が解放済みの状態で
# 参照して set -u に殺される。
SNAPSHOT=""
TMP_SNAPSHOT=""
TMP_REPO=""
cleanup() {
  [[ -n "$SNAPSHOT" ]] && rm -f "$SNAPSHOT"
  [[ -n "$TMP_SNAPSHOT" ]] && rm -f "$TMP_SNAPSHOT"
  [[ -n "$TMP_REPO" ]] && rm -rf "$TMP_REPO"
  return 0
}
trap cleanup EXIT

# git が実際に書き込む global 設定ファイルの実体を git 自身に問い合わせる。
# ~/.gitconfig と XDG 配下のどちらが使われるかは環境で変わるため、決め打ちしない。
resolve_global_config() {
  local origin
  origin="$(git config --global --show-origin --get user.useConfigOnly 2>/dev/null | head -1 || true)"
  if [[ "$origin" == file:* ]]; then
    origin="${origin#file:}"
    printf '%s' "${origin%%$'\t'*}"
    return 0
  fi
  printf '%s' "${GIT_CONFIG_GLOBAL:-$HOME/.gitconfig}"
}

# 失敗は必ず return 1 で返す。
# この関数は `if ! apply` の条件文脈から呼ばれることがあり、その中では set -e が
# 無効化される。書き込み失敗を素通りさせると最後の log の終了コード 0 が返り、
# 「適用できていないのに成功」と報告してしまう。

# global の identity キーを削除する。--unset-all は該当キーが無いと exit 5 を返す
# （未設定は正常系）。それ以外の非ゼロは書き込み失敗として扱い、さらに削除後に
# 実際に空になったことを確認する。ここを `|| true` で握りつぶすと、権限・書き込み
# 失敗で削除できていないのに成功扱いになり得る。useConfigOnly=true 下でも明示設定
# された global identity は使われるため、残存すると local 未設定リポジトリで黙って
# 別名義コミットが通る（このガードが防ぎたい事故そのもの）。
unset_global_identity_key() {
  local key="$1" rc=0
  git config --global --unset-all "$key" || rc=$?
  if [[ "$rc" -ne 0 && "$rc" -ne 5 ]]; then
    err "ERROR: global の $key を削除できません (exit $rc)"
    return 1
  fi
  if [[ -n "$(git config --global --get "$key" 2>/dev/null || true)" ]]; then
    err "ERROR: global の $key が削除後も残っています"
    return 1
  fi
  return 0
}

# 資格情報の供給元を gh に絞る。
#
# git はヘルパーを定義順に試し、最初に応答したものを採用する。空文字を置くと
# それまでの一覧が破棄されるため、「空 → gh」の順で global に固定すると、
# /etc/gitconfig（system）側やエディタが注入したヘルパーが応答しなくなる。
# ここが緩いと、ホスト由来の資格情報が git credential fill から警告なく返る。
CRED_HELPER_GH='!gh auth git-credential'
pin_credential_helper() {
  local current
  current="$(git config --global --get-all credential.helper 2>/dev/null | tr '\n' '|' || true)"
  if [[ "$current" == "|${CRED_HELPER_GH}|" ]]; then
    return 0
  fi
  # --unset-all は該当キーが無いと exit 5 を返す（未設定は正常系）。
  local rc=0
  git config --global --unset-all credential.helper || rc=$?
  if [[ "$rc" -ne 0 && "$rc" -ne 5 ]]; then
    err "ERROR: global の credential.helper を削除できません (exit $rc)"
    return 1
  fi
  if ! git config --global --add credential.helper '' ||
    ! git config --global --add credential.helper "$CRED_HELPER_GH"; then
    err "ERROR: global の credential.helper を固定できません"
    return 1
  fi
  log "credential.helper を「空 → gh」に固定しました"
  return 0
}

apply() {
  # global の user.name / user.email を確実に削除する（削除失敗・残存を見逃さない）。
  if ! unset_global_identity_key user.name || ! unset_global_identity_key user.email; then
    return 1
  fi

  if ! git config --global user.useConfigOnly true; then
    err "ERROR: global 設定に user.useConfigOnly を書き込めません"
    return 1
  fi

  if ! pin_credential_helper; then
    return 1
  fi

  if [[ -n "$EXPECTED_NAME" && -n "$EXPECTED_EMAIL" ]]; then
    if ! git config --local user.name "$EXPECTED_NAME" ||
      ! git config --local user.email "$EXPECTED_EMAIL"; then
      err "ERROR: local 設定に identity を書き込めません"
      return 1
    fi
    log "local identity: $EXPECTED_NAME <$EXPECTED_EMAIL>"
  else
    # ここで落とさない。global の無害化は済んでおり、identity 未設定のまま
    # コミットしようとすれば git 自身が exit 128 で止める。
    err "WARN: $NAME_VAR / $EMAIL_VAR が未設定のため local identity を適用しません。"
    err "WARN: このリポジトリでコミットする前に、プロジェクトルートの .env へ設定してください:"
    err "WARN:   $NAME_VAR=<name>"
    err "WARN:   $EMAIL_VAR=<email>"
    err "WARN: 雛形は .env.example にあります。"
  fi

  log "global identity を無効化し user.useConfigOnly=true を設定しました"
}

# 期待どおりに identity が解決できない状態を作って、git が止まることを確かめる。
# GIT_AUTHOR_* / EMAIL が環境にあると git はそれを使うため、判定から除外する。
git_ident_without_env() {
  env -u GIT_AUTHOR_NAME -u GIT_AUTHOR_EMAIL \
      -u GIT_COMMITTER_NAME -u GIT_COMMITTER_EMAIL \
      -u EMAIL \
      git "$@"
}

check() {
  local failures=0
  local global_config ident

  global_config="$(resolve_global_config)"

  # 状態の検査を先に行う。適用を先に走らせると「未適用」を検出できなくなるため、
  # 冪等性の検査（apply を伴う）は最後に置く。
  SNAPSHOT="$(mktemp "${TMPDIR:-/tmp}/dcb-git-identity-snapshot.XXXXXX")"
  TMP_SNAPSHOT="$(mktemp "${TMPDIR:-/tmp}/dcb-git-identity-snapshot.XXXXXX")"
  cp "$global_config" "$SNAPSHOT" 2>/dev/null || : >"$SNAPSHOT"

  # 1) global に identity が残っていないこと。
  if [[ -z "$(git config --global --get user.name || true)" ]]; then
    log "OK  global user.name は未設定"
  else
    err "NG  global user.name が残っている: $(git config --global --get user.name)"
    failures=$((failures + 1))
  fi
  if [[ -z "$(git config --global --get user.email || true)" ]]; then
    log "OK  global user.email は未設定"
  else
    err "NG  global user.email が残っている: $(git config --global --get user.email)"
    failures=$((failures + 1))
  fi

  # 2) 未指定コミットを失敗させる設定が効いていること。
  if [[ "$(git config --global --get user.useConfigOnly || true)" == "true" ]]; then
    log "OK  user.useConfigOnly=true"
  else
    err "NG  user.useConfigOnly が true でない"
    failures=$((failures + 1))
  fi

  # 3) 当リポジトリの local identity。
  if [[ -n "$EXPECTED_EMAIL" ]]; then
    if [[ "$(git config --local --get user.email || true)" == "$EXPECTED_EMAIL" ]]; then
      log "OK  local user.email = $EXPECTED_EMAIL"
    else
      err "NG  local user.email が $EXPECTED_EMAIL でない: $(git config --local --get user.email || echo '<unset>')"
      failures=$((failures + 1))
    fi
  else
    log "SKIP $EMAIL_VAR 未設定のため local identity の検査を省略"
  fi

  # 4) 当リポジトリでは identity が解決できること。
  if ident="$(git_ident_without_env var GIT_AUTHOR_IDENT 2>/dev/null)"; then
    log "OK  当リポジトリの author: ${ident% * *}"
  else
    if [[ -n "$EXPECTED_EMAIL" ]]; then
      err "NG  当リポジトリで author identity を解決できない"
      failures=$((failures + 1))
    else
      log "SKIP local identity 未適用のため author 解決の検査を省略"
    fi
  fi

  # 5) local 設定を持たないリポジトリでは identity 解決が失敗すること。
  #    これが本題。黙って global へ落ちないことを確かめる。
  TMP_REPO="$(mktemp -d "${TMPDIR:-/tmp}/dcb-git-identity-repo.XXXXXX")"
  git init -q "$TMP_REPO"
  if (cd "$TMP_REPO" && git_ident_without_env var GIT_AUTHOR_IDENT >/dev/null 2>&1); then
    err "NG  local 未設定のリポジトリで author identity が解決できてしまう"
    err "NG  → 未設定のままコミットが通る。黙ったフォールバックが塞がっていない。"
    failures=$((failures + 1))
  else
    log "OK  local 未設定のリポジトリでは author identity 解決が失敗する"
  fi
  rm -rf "$TMP_REPO"
  TMP_REPO=""

  # 6) global の credential.helper が「空 → gh」に固定されていること。
  #    空文字が先頭に無いと、system（/etc/gitconfig）側のヘルパーが先に応答し、
  #    ホスト由来の資格情報が返り得る。
  local helpers
  helpers="$(git config --global --get-all credential.helper 2>/dev/null | tr '\n' '|' || true)"
  if [[ "$helpers" == "|${CRED_HELPER_GH}|" ]]; then
    log "OK  global credential.helper は「空 → gh」"
  else
    err "NG  global credential.helper が「空 → gh」でない: ${helpers:-<unset>}"
    failures=$((failures + 1))
  fi

  # 7) local 設定を持たないリポジトリで、資格情報の供給元が gh だけであること。
  #    ここが本題。設定を持たない新規リポジトリでも、上位スコープのヘルパーが
  #    生き残っていないことを、実際に一時リポジトリを作って確かめる。
  #    git は空文字で一覧をリセットするため、最後の空要素より後ろだけが実効値になる。
  TMP_REPO="$(mktemp -d "${TMPDIR:-/tmp}/dcb-git-identity-repo.XXXXXX")"
  git init -q "$TMP_REPO"
  local effective
  # 末尾の `|| true` は if-then-else の代用（A && B || C）ではない。ヘルパーが
  # 1 件も無ければ git config が非ゼロを返すため、空文字を得るための既定値として
  # 置いている。A が真でも C が走ってよく、set -e 下で検査自体を落とさないための
  # ものなので、SC2015 の想定する誤用には当たらない。
  # shellcheck disable=SC2015
  effective="$(cd "$TMP_REPO" && git config --get-all credential.helper 2>/dev/null \
    | awk '$0 == "" { n = 0; next } { v[++n] = $0 } END { for (i = 1; i <= n; i++) print v[i] }' \
    | tr '\n' '|' || true)"
  if [[ "$effective" == "${CRED_HELPER_GH}|" ]]; then
    log "OK  local 未設定のリポジトリでも資格情報の供給元は gh のみ"
  else
    err "NG  local 未設定のリポジトリで gh 以外の供給元が残っている: ${effective:-<none>}"
    err "NG  → ホスト由来の資格情報が git credential fill から返り得る。"
    failures=$((failures + 1))
  fi
  rm -rf "$TMP_REPO"
  TMP_REPO=""

  # 7.5) system スコープ（/etc/gitconfig 等）に置かれた credential.helper を
  #      可視化する。判定には影響させない。
  #
  #      6) は global、7) は実効値しか見ないため、system に何が置かれていても
  #      どちらの出力にも現れない。遮断そのものは成立している（global 先頭の
  #      空文字が一覧をリセットするため system の helper は実効値から外れ、
  #      それは 7) が一時リポジトリで実測済み）。ここで見たいのは遮断の可否では
  #      なく、「自分たちが置いた覚えのないヘルパーが system にある」という
  #      事実そのもの。
  #
  #      分かるのは存在の有無だけで、誰がいつ置いたかはこの検査から判定できない。
  #      そのため出力は「検出」に留め、原因を断定しない。
  #
  #      失敗させない理由: 置く側が接続のたびに書き戻す構成では常時検出され
  #      続けるため、失敗にすると常時赤になる。恒常的な赤は「赤を無視する習慣」
  #      を生み、警告より悪い状態を作る。判定は変えず事実だけを出す。
  #
  #      プレフィクスは log に一元化する（直書きすると log の書式を変えたときに
  #      この行だけが取り残される）。
  #
  #      検出は 1 つの文字列の空判定ではなく、行数で数える。`helper = `（空文字）
  #      だけが置かれている場合、--get-all は空行 1 件を返すが、コマンド置換は
  #      末尾改行を落とすため「1 件ある」と「0 件」が区別できない。キーがあるのに
  #      「無い」と報告するのは、この検査が唯一報告すべきことを取り違えた状態。
  local -a system_helpers=()
  local system_helper
  # git config は該当キーが無いと非ゼロを返す（未設定は正常系）。ここは検出の
  # 有無を見るだけなので、空として受け取る（set -e 下で検査自体を落とさないため）。
  while IFS= read -r system_helper; do
    system_helpers+=("$system_helper")
  done < <(git config --system --get-all credential.helper 2>/dev/null || true)
  if [[ "${#system_helpers[@]}" -gt 0 ]]; then
    log "INFO system スコープに credential.helper があります（実効値からは外れています。上記 7) を参照）:"
    for system_helper in "${system_helpers[@]}"; do
      log "INFO   ${system_helper:-<空文字>}"
    done
    log "INFO 誰がいつ置いたかはこの検査では判定できません。検出のみで、判定には影響させません。"
  else
    log "OK  system スコープに credential.helper は無い"
  fi

  # 8) 冪等性。
  #    適用をもう一度走らせ、global 設定ファイルが 1 バイトも変わらないことを見る。
  #
  #    この検査は apply を伴う。未適用の状態で走らせると「失敗を報告しながら
  #    裏で直してしまう」ことになり、次回の --check が通って問題が見えなくなる。
  #    先行する検査が落ちている場合は、意味を持たないので実行しない。
  if [[ "$failures" -gt 0 ]]; then
    log "SKIP 冪等性検査（先行する検査が失敗しているため。まず適用してください）"
  else
    # apply の失敗を握りつぶすと、何も書き換わらないので cmp が一致し、
    # 「再適用できないのに冪等 OK」という誤った判定になる。失敗は失敗として扱う。
    if ! apply >/dev/null 2>&1; then
      err "NG  再適用に失敗した（apply が非ゼロ終了）"
      failures=$((failures + 1))
    else
      cp "$global_config" "$TMP_SNAPSHOT" 2>/dev/null || : >"$TMP_SNAPSHOT"
      if cmp -s "$SNAPSHOT" "$TMP_SNAPSHOT"; then
        log "OK  冪等: 再適用で $global_config は変化しない（credential セクションを含む）"
      else
        err "NG  冪等性なし: 再適用で $global_config が変化した"
        diff -u "$SNAPSHOT" "$TMP_SNAPSHOT" >&2 || true
        failures=$((failures + 1))
      fi
    fi
  fi

  if [[ "$failures" -gt 0 ]]; then
    err "$failures 件の検査に失敗しました。"
    echo "IDENTITY_SETUP_FAIL"
    return 1
  fi

  echo "IDENTITY_SETUP_OK"
  return 0
}

main() {
  case "${1-}" in
    --check) check ;;
    "") apply ;;
    -h | --help)
      # 先頭コメントブロックをそのままヘルプとして出す（行番号を決め打ちしない）。
      awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "${BASH_SOURCE[0]}"
      ;;
    *)
      err "error: unknown option: $1"
      exit 1
      ;;
  esac
}

main "$@"
TMPL
      ;;
    'scripts/verify-commit-identity.sh')
      # コミット履歴の identity 検証ゲート。CI（identity-guard.yml）と手元で共用する。
      # author は email のみで判定。許可 email は env ALLOWED_AUTHOR_EMAILS（CI は
      # リポジトリ変数から渡す）→ 無ければ .env の GIT_IDENTITY_EMAIL の順で解決する。
      cat <<'TMPL'
#!/usr/bin/env bash
# verify-commit-identity.sh — コミット identity の検証ゲート
#
# コミットの author / committer / Co-Authored-By に、許可外の identity が
# 混入していないことを検証する。GitHub の Contributors は既定ブランチの
# コミット author（email）で集計されるため、email で判定する。
#
# 背景:
#   git identity の適用漏れにより、別アカウントの identity のコミットが
#   main に直接入り、Contributors に意図しないアカウントが現れる事故が起きる。
#   setup-git-identity.sh が適用漏れ（穴）を塞ぎ、このスクリプトが検知層になる。
#
# 名前ではなく email のみで判定する:
#   同じアカウントでも表記が揺れる（ローカル profile と GitHub の squash merge で
#   name が異なる）。名前で判定すると表記揺れで落ちるだけで、アカウントの
#   取り違えは防げない。
#
# 許可 email の与え方:
#   author の許可 email は次の順で解決する。固有 email はスクリプトに焼き込まない。
#     1. 環境変数 ALLOWED_AUTHOR_EMAILS（カンマ/空白区切り）。
#        CI はリポジトリ変数（vars.ALLOWED_AUTHOR_EMAILS）を env 経由で渡す。
#     2. 未設定なら .env の GIT_IDENTITY_EMAIL（コンテナ内の唯一の供給元）。
#   どちらでも解決できなければ「検査対象が無いので通過」にせず、fail-closed で落とす。
#   committer には常に noreply@github.com を、Co-Authored-By には加えて
#   noreply@anthropic.com を許可する（GitHub 上の squash merge / web UI コミットの
#   committer、および AI コーディング規約の trailer に対応）。
#   committer が noreply@github.com のコミットに限り、author と Co-Authored-By の
#   <login>@users.noreply.github.com も許可する（is_github_authored。マージした人と
#   PR の作者が違う squash merge で GitHub が Co-authored-by を足す形に対応。判定の
#   自己試験は scripts/verify-commit-identity-selftest.sh）。
#
# 使い方:
#   bash scripts/verify-commit-identity.sh                # origin/main..HEAD
#   bash scripts/verify-commit-identity.sh <range>        # 任意の範囲
#   bash scripts/verify-commit-identity.sh --full         # HEAD の全履歴
#
# --full は HEAD の全履歴であって git rev-list --all ではない。--all は
# refs/original/（filter-branch のバックアップ）や全 remote-tracking ブランチ
# まで拾い、検査対象がチェックアウト環境ごとにぶれる。
#
# 終了コード:
#   0 = IDENTITY_PASS（許可外の identity なし）
#   1 = IDENTITY_FAIL（許可外の identity を検出、または範囲/許可 email が解決できない）
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

ALLOWED_AUTHOR_EMAILS_ARR=()
ALLOWED_COMMITTER_EMAILS_ARR=()
ALLOWED_COAUTHOR_EMAILS_ARR=()

# author の許可 email を解決する。env ALLOWED_AUTHOR_EMAILS を最優先し、
# 無ければ .env の GIT_IDENTITY_EMAIL を使う（CI では .env が無いため前者だけが効く）。
resolve_allowed_author_emails() {
  local raw="${ALLOWED_AUTHOR_EMAILS:-}"
  if [[ -z "$raw" ]]; then
    # 環境に値があっても必ずローダーを通す。load-project-env.sh は .env を後勝ちで
    # 上書きする契約であり、「.env が唯一の供給元」を保つには常に通す必要がある。
    # 未設定のときだけ読むと、シェルへ手で export した古い値が .env に勝つ。
    if [[ -f "$HERE/load-project-env.sh" ]]; then
      # shellcheck source=/dev/null
      . "$HERE/load-project-env.sh"
    fi
    raw="${GIT_IDENTITY_EMAIL:-}"
  fi
  # カンマ区切りも空白区切りも受ける。
  printf '%s' "${raw//,/ }"
}

init_allowlists() {
  local resolved
  resolved="$(resolve_allowed_author_emails)"
  # 単語分割だけを行い、パス名展開は行わせない。クォートなしの配列代入
  # （ARR=($resolved)）は分割と同時に glob 展開もするため、許可 email に
  # '*' や '?' が含まれると、許可リストが「検査対象リポジトリにどのファイルが
  # 存在するか」で変わる。検知層の判定が検査対象の中身に左右されるのは、
  # fail-closed 設計の意味を失わせる。here-string は末尾に改行を付けるので
  # set -e 下でも read は 0 を返し、空文字なら空配列になって下の検査に落ちる。
  read -r -a ALLOWED_AUTHOR_EMAILS_ARR <<<"$resolved"

  if [[ "${#ALLOWED_AUTHOR_EMAILS_ARR[@]}" -eq 0 ]]; then
    echo "[identity] 許可 author email が解決できません。" >&2
    echo "[identity] CI はリポジトリ変数 ALLOWED_AUTHOR_EMAILS を、コンテナは .env の GIT_IDENTITY_EMAIL を設定してください。" >&2
    echo "IDENTITY_FAIL"
    exit 1
  fi

  # committer は squash merge / web UI の noreply@github.com を許可。
  ALLOWED_COMMITTER_EMAILS_ARR=("${ALLOWED_AUTHOR_EMAILS_ARR[@]}" "noreply@github.com")
  # Co-Authored-By は加えて AI コーディング規約の trailer を許可。
  ALLOWED_COAUTHOR_EMAILS_ARR=("${ALLOWED_AUTHOR_EMAILS_ARR[@]}" "noreply@github.com" "noreply@anthropic.com")
}

# 許可エントリは既定で完全一致。加えて "@example.com" / "*@example.com" の形だけを
# ドメイン一括許可として解釈する。
#
# ドメイン形に限定するのは、任意の glob を許すと設定ミスの '*' 1 文字で全 email が
# 通り、検知層が黙って無効化されるため。形を限定しておけば、書き間違えても影響範囲は
# そのドメインに閉じる。'*' 単体はどちらの形にも当たらず、何も許可しない。
#
# 大文字小文字は区別する（既存の完全一致と同じ扱い）。git の email は通常小文字で、
# ここだけ緩めると判定基準が 2 種類になる。
is_allowed() {
  local needle="$1"
  shift
  local candidate domain
  for candidate in "$@"; do
    [[ "$needle" == "$candidate" ]] && return 0

    case "$candidate" in
      '*@'*) domain="${candidate#\*}" ;;
      '@'*)  domain="$candidate" ;;
      *)     continue ;;
    esac
    # ローカル部が 1 文字以上あることを要求する。"@example.com" という email
    # そのものを許可しないため。
    #
    # あわせてローカル部に @ が無いことを要求する。末尾一致だけで見ると
    # "attacker@untrusted.com@example.com" のような @ を 2 つ持つ email が
    # 通る。git は author email を検証しないため、この形は実際に作れる。
    [[ "$needle" == ?*"$domain" && "${needle%"$domain"}" != *@* ]] && return 0
  done
  return 1
}

# GitHub 上の操作（PR のマージ、web UI での編集）で作られたコミットかを判定する。
#
# GitHub 側で「メールアドレスを非公開にする」を有効にしていると、これらのコミットの
# author は <login>@users.noreply.github.com（または <id>+<login>@...）になる。
# committer は常に noreply@github.com。ローカルの identity 適用漏れとは発生経路が
# 別で、許可リストに個別の email を足して回っても、メンバーが増えるたびに同じ穴が開く。
#
# 許可は「committer が noreply@github.com であること」に縛る。ただし committer / author の
# email はどちらもローカルで自由に設定できるメタデータなので、この縛りは偽装を
# 防がない（ローカルで作ったコミットでも、この 2 つを GitHub の形に設定すれば通る）。
# 縛る目的は、ローカルの identity 適用漏れ（別アカウントの email の混入）が、この許可で
# 通ってしまう範囲を狭めることに限る。意図的な偽装への対策は、書き込み権限の管理と、
# 必要なら署名の検証（GitHub の verified な web-flow の署名）が担う。
#
# トレードオフ: リポジトリへの書き込み権限を持つアカウントであれば、その GitHub
# アカウントが Contributors に現れることを許容する。この検知層が塞ぐのはローカルの
# identity 適用漏れ（別アカウントの個人 email の混入）であり、誰に書き込み権限を
# 与えるかはリポジトリ側の責務として切り分ける。
is_github_authored() {
  local author="$1" committer="$2"
  [[ "$committer" == "noreply@github.com" ]] || return 1
  # ローカル部が 1 文字以上あり、かつ @ を含まないことを要求する（ドメイン許可と
  # 同じ判定。末尾一致だけだと x@evil.com@users.noreply.github.com が通る）。
  [[ "$author" == ?*"@users.noreply.github.com" ]] || return 1
  [[ "${author%"@users.noreply.github.com"}" != *@* ]] || return 1
  return 0
}

resolve_range() {
  local arg="${1-}"

  if [[ "$arg" == "--full" ]]; then
    printf '%s' "HEAD"
    return 0
  fi

  if [[ -n "$arg" ]]; then
    printf '%s' "$arg"
    return 0
  fi

  # 既定は origin/main からの差分。取得できない場合のみ全履歴へ落とす。
  # 「範囲が解決できないので何も検査しない」を通過扱いにしない。
  if git rev-parse --verify --quiet origin/main >/dev/null; then
    printf '%s' "origin/main..HEAD"
    return 0
  fi

  printf '%s' "HEAD"
}

main() {
  init_allowlists

  local range
  range="$(resolve_range "${1-}")"

  # 全コミットを git log 1 回で取り出す。コミットごとにプロセスを起動すると、
  # main への全履歴検査が履歴の長さに比例して遅くなり、いずれ CI が
  # タイムアウトする。
  #
  # レコード区切りは制御文字を使う。コミットメッセージの subject や
  # co-author 名に現れないため、区切り文字の衝突を考えなくてよい。
  #   \x1d = レコード終端 / \x1f = フィールド区切り / \x1e = co-author 区切り
  local fmt='%H%x1f%ae%x1f%ce%x1f%s%x1f%(trailers:key=Co-Authored-By,valueonly,separator=%x1e)%x1d'

  local records
  if ! records="$(git log --format="$fmt" "$range" 2>/dev/null)"; then
    echo "[identity] 範囲を解決できません: $range" >&2
    echo "IDENTITY_FAIL"
    exit 1
  fi

  if [[ -z "$records" ]]; then
    echo "[identity] 検査対象のコミットがありません（範囲: $range）"
    # 判定は通過のまま変えない（push 前のゲートとしては、これから push するコミットが
    # 無いだけである）。ただ、何も検査していないことを読み取れるよう、push 済みの
    # 履歴を確かめる手段を示す（#442）。全履歴（HEAD）で空なら案内しても意味が無い。
    if [[ "$range" != "HEAD" ]]; then
      echo "[identity] この範囲では何も検査していません。push 済みの履歴まで確かめるなら: bash scripts/verify-commit-identity.sh --full"
    fi
    echo "IDENTITY_PASS"
    exit 0
  fi

  local checked=0
  local violations=0
  local record sha author_email committer_email subject coauthors
  local coauthor coauthor_email

  while IFS= read -r -d $'\x1d' record; do
    # git log はコミットごとに改行を挟むため、レコード先頭の改行を落とす。
    record="${record#$'\n'}"
    [[ -n "$record" ]] || continue
    checked=$((checked + 1))

    IFS=$'\x1f' read -r sha author_email committer_email subject coauthors <<<"$record"

    if ! is_allowed "$author_email" "${ALLOWED_AUTHOR_EMAILS_ARR[@]}" \
      && ! is_github_authored "$author_email" "$committer_email"; then
      echo "[identity] NG ${sha:0:8} author=<${author_email}> — ${subject}" >&2
      violations=$((violations + 1))
    fi

    if ! is_allowed "$committer_email" "${ALLOWED_COMMITTER_EMAILS_ARR[@]}"; then
      echo "[identity] NG ${sha:0:8} committer=<${committer_email}> — ${subject}" >&2
      violations=$((violations + 1))
    fi

    # co-author が無いコミットが大半なので、空なら走査自体を飛ばす。
    # ヒアストリングは末尾に改行を足すため、素通しすると空文字が
    # 「不正形式の co-author 行」として誤検出される。
    [[ -n "${coauthors//[[:space:]]/}" ]] || continue

    while IFS= read -r -d $'\x1e' coauthor || [[ -n "$coauthor" ]]; do
      # 前後の空白（ヒアストリング由来の改行を含む）を落とす。
      coauthor="${coauthor#"${coauthor%%[![:space:]]*}"}"
      coauthor="${coauthor%"${coauthor##*[![:space:]]}"}"
      [[ -n "$coauthor" ]] || continue
      # "Name <email>" から email を取り出す。<> が無い行は不正形式として弾く。
      if [[ "$coauthor" != *"<"*">"* ]]; then
        echo "[identity] NG ${sha:0:8} co-author 行が不正形式です: ${coauthor}" >&2
        violations=$((violations + 1))
        continue
      fi
      coauthor_email="${coauthor##*<}"
      coauthor_email="${coauthor_email%>*}"
      # GitHub は squash merge で、マージした人と PR の作者が違うと作者を
      # Co-authored-by に足す（マージの瞬間に付くため、PR の検査では見えず、
      # push(main) の全履歴検査だけが拾う）。author と同じ is_github_authored で
      # 許可する。committer を縛っても email はローカルで設定できるため、偽装は
      # 防がない（上の is_github_authored の説明と同じ。適用漏れの検出が目的）。
      if ! is_allowed "$coauthor_email" "${ALLOWED_COAUTHOR_EMAILS_ARR[@]}" \
        && ! is_github_authored "$coauthor_email" "$committer_email"; then
        echo "[identity] NG ${sha:0:8} co-author=<${coauthor_email}> — ${subject}" >&2
        violations=$((violations + 1))
      fi
    done <<<"$coauthors"
  done <<<"$records"

  echo "[identity] 検査したコミット: ${checked}（範囲: ${range}）"

  if [[ "$violations" -gt 0 ]]; then
    echo "[identity] 許可外の identity を ${violations} 件検出しました。" >&2
    echo "[identity] 対処: bash scripts/setup-git-identity.sh で local identity を適用し、" >&2
    echo "[identity] 該当コミットを git rebase で author ごと作り直してください。" >&2
    echo "IDENTITY_FAIL"
    exit 1
  fi

  echo "IDENTITY_PASS"
  exit 0
}

main "$@"
TMPL
      ;;
    'scripts/verify-commit-identity-selftest.sh')
      # verify-commit-identity.sh の判定そのものが壊れていないかを、仕込みの
      # リポジトリで確かめる自己試験。identity-guard.yml は判定ロジックへ
      # scripts/verify-commit-identity.sh を呼ぶだけだが、本物の履歴だけでは
      # 「落ちるべき形」がほとんど現れない。GitHub が squash merge で足す
      # Co-authored-by は push(main) の全履歴検査で初めて赤になり、PR の検査
      # （マージ前）では見えない。逆に許可を広げすぎて「何でも通る」になっても、
      # 本物の履歴だけでは気づけない。1 コミットだけの仕込みのリポジトリを
      # 場合ごとに作り、通る/落ちるの両方を機械で固定する。
      cat <<'TMPL'
#!/usr/bin/env bash
# verify-commit-identity-selftest.sh — commit identity の検証ゲートが、通すべき形を
# 通し、落とすべき形を落とすことを、仕込みのリポジトリで確かめる。
#
# ## なぜ要るのか
#
# **本物の main を検査しても、落ちるべき形はほとんど現れない。** GitHub は squash
# merge で、マージした人と PR の作者が違うと（例: 別の人が書いた PR を自分が
# マージする）、マージの瞬間に作者の Co-authored-by を足す。これは PR の検査
# （マージ前）では見えず、push(main) の全履歴検査で初めて赤になる。逆に、許可を
# 広げた結果「何でも通る」になっても、本物の履歴だけでは気づけない。
#
# そこで 1 コミットだけの仕込みのリポジトリを場合ごとに作り、判定スクリプトを
# そこへ写して `--full` で回す（判定スクリプトは自分の置き場所のリポジトリへ
# cd するため）。
#
# ## 何を見るか
#
# - 通る: 許可 email の author / GitHub の squash merge（committer=noreply@github.com）で
#   noreply 形の author・co-author を持つコミット / AI の trailer
# - 落ちる: ローカルで作ったコミット（committer が許可 email）の co-author が
#   noreply 形式 / @ を 2 つ持つ noreply 形式 / 許可外の個人 email の
#   co-author・author
#
# 使い方:
#   bash scripts/verify-commit-identity-selftest.sh
#
# 終了コード: 0 = IDENTITY_SELFTEST_PASS / 1 = どれかの場合が期待と違う
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/verify-commit-identity-selftest.XXXXXX")"
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

readonly ME='me@example.com'
readonly GH='noreply@github.com'
readonly BOT='12345+someone@users.noreply.github.com'

failures=0
n=0

# check <名前> <期待の終了コード> <author email> <committer email> [co-author email...]
check() {
  local name="$1" want="$2" author="$3" committer="$4"
  shift 4
  n=$((n + 1))
  local repo="$tmp/repo-$n"
  mkdir -p "$repo/scripts"
  cp "$HERE/verify-commit-identity.sh" "$repo/scripts/"
  git -C "$repo" init -q
  local msg="case: ${name}" email
  if [[ "$#" -gt 0 ]]; then
    msg+=$'\n'
    for email in "$@"; do
      msg+=$'\n'"Co-authored-by: someone <${email}>"
    done
  fi
  GIT_AUTHOR_NAME=a GIT_AUTHOR_EMAIL="$author" \
    GIT_COMMITTER_NAME=c GIT_COMMITTER_EMAIL="$committer" \
    git -C "$repo" commit -q --allow-empty -m "$msg"

  local got=0 out
  out="$(ALLOWED_AUTHOR_EMAILS="$ME" bash "$repo/scripts/verify-commit-identity.sh" --full 2>&1)" || got=$?
  if [[ "$got" -ne "$want" ]]; then
    echo "[identity-selftest] FAIL: ${name}: 終了コード ${got}（期待 ${want}）"
    printf '%s\n' "$out" | sed 's/^/    /'
    failures=$((failures + 1))
    return 0
  fi
  echo "[identity-selftest] ok: ${name}"
}

# 通る
check "許可 email の author と committer" 0 "$ME" "$ME"
check "AI の trailer" 0 "$ME" "$ME" "noreply@anthropic.com"
check "squash merge の committer" 0 "$ME" "$GH"
check "GitHub 由来の author を squash merge（co-author も同じ形）" 0 "$BOT" "$GH" "$BOT"
check "人の PR を別の人が squash merge" 0 "$ME" "$GH" "67890+other@users.noreply.github.com"

# 落ちる
check "ローカルのコミットに noreply 形式の co-author" 1 "$ME" "$ME" "$BOT"
check "@ を 2 つ持つ noreply 形式の co-author" 1 "$ME" "$GH" "x@evil.com@users.noreply.github.com"
check "ローカル部が空の noreply 形式の co-author" 1 "$ME" "$GH" "@users.noreply.github.com"
check "許可外の個人 email の co-author" 1 "$ME" "$GH" "other@example.org"
check "許可外の個人 email の author" 1 "other@example.org" "$GH"
check "ローカルのコミットに noreply 形式の author" 1 "$BOT" "$ME"

if [[ "$failures" -gt 0 ]]; then
  echo "[identity-selftest] ${failures} / ${n} 件が期待と違います。"
  echo "IDENTITY_SELFTEST_FAIL"
  exit 1
fi
echo "[identity-selftest] ${n} 件すべて期待どおり。"
echo "IDENTITY_SELFTEST_PASS"
TMPL
      ;;
    'scripts/post-rebuild-check.sh')
      # 基本コマンド + 選択言語（__RUNTIME_CHECK_LINES__）+ 選択装備
      # （__WITH_CHECK_LINES__: 選択した cloud/AI ツールの CLI）+ 永続 volume の
      # 実マウント（__VOLUME_CHECK_LINES__）を検査する。
      cat <<'TMPL'
#!/usr/bin/env bash
set -euo pipefail
echo "[check] bootstrap checks"
for cmd in bash jq gh docker rg; do
  command -v "$cmd" >/dev/null 2>&1 && echo "[check] $cmd OK" || echo "[check] $cmd missing"
done

# 認証状態を保持するディレクトリが named volume として実際にマウントされているかを見る。
# 定義したのにマウントされていない状態（compose の編集ミス、devcontainer.json が別
# サービスを指している等）は、CLI が入っていて動くぶん気づきにくく、rebuild のたびに
# 静かにログインが消える形で表面化する。
#
# /proc/mounts を引くのは、mountpoint コマンドが無いベースイメージがあるため。
# 判定できない環境（/proc/mounts を読めない等）は「不明」として素通りさせる。
check_mounted() {
  local dir="$1" vol="$2"
  if [[ ! -r /proc/mounts ]]; then
    echo "[check] $vol unknown (cannot read /proc/mounts)"
    return 0
  fi
  if awk -v d="$dir" '$2 == d { found = 1 } END { exit found ? 0 : 1 }' /proc/mounts; then
    echo "[check] $vol mounted at $dir"
  else
    echo "[check] WARN: $vol not mounted at $dir (認証状態は rebuild で失われます)" >&2
  fi
}
__VOLUME_CHECK_LINES__
__RUNTIME_CHECK_LINES__
__WITH_CHECK_LINES__
TMPL
      ;;
    'scripts/verify.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# verify.sh — ループコーディングの接地信号（受け入れ条件の機械ゲート）
#
# プロジェクトが宣言した受け入れ条件（acceptance）を非対話で実行し、
# 一意な通過信号を返す。AI エージェントの反復（実装 → 検証 → 修正 → …）が
# 「緑」を判定するための、迂回できない決定的な信号を供給する。
#
# このスクリプトは単体で動作し、外部パッケージの導入を前提にしない。
#
# 使い方:
#   bash scripts/verify.sh
#
# 受け入れ条件の定義:
#   既定で scripts/acceptance.sh を実行する。VERIFY_ACCEPTANCE で差し替え可能。
#
# 規範由来の検査:
#   受け入れ条件の手前で scripts/check-no-secrets.sh（機密混入検査）を実行する。
#   acceptance.sh 側へ置かないのは、あちらがプロジェクトの所有物で、受け入れ条件を
#   書き足すたびに触られるため。規範由来の検査をそこへ置くと消える経路ができる。
#   不在なら失敗させる（検査が成立していないことを合格にしない）。
#
# 終了コード:
#   0 = VERIFY_PASS（受け入れ条件を満たす）
#   1 = VERIFY_FAIL（未達、受け入れ条件が未定義、または機密の混入）
set -euo pipefail

# 受け入れ検証とテストコマンド（package.json / go.mod / Cargo.toml 等の検出）は
# プロジェクトルート基準で実行する。scripts/ は生成先プロジェクト直下にあるため、
# スクリプト位置の 1 階層上がルート。任意の作業ディレクトリから起動しても不変にする。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

ACCEPTANCE="${VERIFY_ACCEPTANCE:-scripts/acceptance.sh}"

if [[ ! -f "$ACCEPTANCE" ]]; then
  echo "[verify] acceptance not found: $ACCEPTANCE" >&2
  echo "[verify] 受け入れ条件が未定義です。実行可能な検証を用意してください。" >&2
  echo "VERIFY_FAIL"
  exit 1
fi

# 機密混入検査。受け入れ条件より前に置く。機密が混入した状態で長い受け入れ検証を
# 回しても直すべきことは変わらないため、安い検査から落として反復を短くする。
SECRETS_CHECK="$HERE/check-no-secrets.sh"

if [[ ! -f "$SECRETS_CHECK" ]]; then
  echo "[verify] secret scan not found: $SECRETS_CHECK" >&2
  echo "[verify] 機密混入検査が配置されていません。検査が成立しないため失敗させます。" >&2
  echo "VERIFY_FAIL"
  exit 1
fi

echo "[verify] running secret scan: scripts/check-no-secrets.sh"
if ! bash "$SECRETS_CHECK"; then
  echo "[verify] 機密混入検査に失敗しました" >&2
  echo "VERIFY_FAIL"
  exit 1
fi

echo "[verify] running acceptance: $ACCEPTANCE"
if bash "$ACCEPTANCE"; then
  echo "VERIFY_PASS"
  exit 0
fi

echo "[verify] acceptance not satisfied" >&2
echo "VERIFY_FAIL"
exit 1
TMPL
      ;;
    'scripts/check-no-secrets.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-no-secrets.sh — 機密混入の検知ゲート（共通規範「機密をコミットしない」の機械化）
#
# 位置づけ:
#   判定はこのスクリプトが持ち、scripts/verify.sh と CI は呼ぶだけ。
#   scripts/verify-commit-identity.sh と同じ形にそろえる。
#
#   受け入れ条件の雛形（scripts/acceptance.sh）へ書かない理由: あちらは
#   プロジェクトが所有・編集する設計であり、受け入れ条件を書き足すたびに触られる。
#   規範由来の検査をそこへ置くと、書き換えのたびに検査が消える経路ができる。
#   verify.sh から直接呼べば、その経路を作らずに済む。
#
# 検査は 4 つ:
#
#   1. 追跡前（git status --porcelain -z）
#      追跡対象へ入る「前」に落とす。誤ってコミットしてからでは、削除コミットでは
#      漏洩は解消しない（履歴からの除去と、当該資格情報の失効・再発行が必要になる）。
#      列挙は NUL 区切り（#263）。パス名に改行を含むファイルも 1 レコードのまま
#      崩れずに読める（後述）。
#
#   2. 追跡済み（git ls-files -z）
#      CI で落とす。checkout 直後の作業ツリーはクリーンで 1. の出力が空になるため、
#      追跡前の検査だけでは CI は「何も検査していない状態」で合格する。CI が
#      本来捕まえたいのは機密を含んだままの PR、すなわち追跡済みの状態である。
#      両方あって初めて、どちらの経路でも機密が既定ブランチへ入らない。
#      こちらも列挙は NUL 区切り（#263）。
#
#   3. .env.example に機密の値が入っていないこと
#      機密でない設定既定値は共有する意味があるため、キー名で対象を絞る。
#
#   4. .env と .env.example のキー整合
#      .env が唯一の供給元で、.env.example はその雛形。
#
# 検査が成立していないことを合格にしない:
#   git 管理外での実行、git コマンド自体の失敗、追跡ファイル 0 件は、いずれも
#   「機密が無い」ことを意味しない。空の出力を「該当なし」と読むと、検査して
#   いないのに合格になる。これらはすべて失敗として扱う。
#
# 出力に機密の値を出さない:
#   検出時に出すのはパスとキー名だけで、値は決して出力しない（共通規範
#   「ログ・issue 本文・相談記録・PR 説明に機密を含めない」）。
#
# 終了コード:
#   0 = SECRETS_PASS
#   1 = SECRETS_FAIL（機密の混入、または検査が成立しなかった）
set -euo pipefail

# ロケールを C に固定する。
#
# #263 以前は「判定の解析」（追跡前が git add --dry-run の人間向け出力
# add '<path>' を解析していたため、翻訳されるとパターンに一致しなくなる）も
# 固定の理由だった。追跡前・追跡済みとも git status --porcelain -z /
# git ls-files -z の機械可読出力（ステータス文字とパスのみで、翻訳される
# メッセージ文字列を含まない）へ置き換えたため、この理由は無くなった
# （依存を外したのでここに書く）。
#
# 残る理由（並びの比較）: キー整合は sort / comm で集合差を取る。GNU sort の照合順は
#   ロケールで変わり（実測: C では MYVAR < MY_VAR、en_US.utf8 では MY_VAR < MYVAR）、
#   両辺が別の照合順で並ぶと comm は "not in sorted order" を警告しつつ終了コード 0 を
#   返し、誤った差集合をそのまま使わせる（実測: 存在しないキー AB が片側だけに
#   あると報告された）。両辺を同じ照合順に固定して依存そのものを切る。
export LC_ALL=C

# 検査はプロジェクトルート基準で行う。scripts/ は生成先プロジェクト直下にあるため、
# スクリプト位置の 1 階層上がルート。任意の作業ディレクトリから起動しても不変にする。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

ENV_EXAMPLE=".env.example"
LOADER="$HERE/load-project-env.sh"

VIOLATIONS=0

ng() {
  printf '[secrets] NG %s\n' "$1" >&2
  VIOLATIONS=$((VIOLATIONS + 1))
}

fatal() {
  printf '[secrets] %s\n' "$1" >&2
  echo "SECRETS_FAIL"
  exit 1
}

# git コマンドの stderr を一時退避する。追跡前 / 追跡済みのどちらの経路も、この
# 検査の主題は「検査が成立していないことを合格にしない」ことであり、成立しなかった
# 理由（index の破損・権限・パスの問題など）が読めないと主題と噛み合わない。
#
# 一方でこれらの git コマンドは成功時にも警告（embedded git repository・改行コード
# 等）を出しうるため、常時 stderr をそのまま出すと通常運用で毎回ノイズが出る。それは
# 「赤を無視する習慣」を作る経路であり、出力そのものが読まれなくなる。そのため
# 一時ファイルへ落とし、失敗したときだけ見せる。
#
# mktemp はテンプレート付きで呼ぶ。$$ 由来の予測可能な名前は使わない（同名を先に
# 置かれると書き込み先を乗っ取られる）。後始末は EXIT トラップで行う（この
# スクリプトはここより前で trap を張っていない）。
#
# GIT_STDERR に加え、追跡前 / 追跡済みそれぞれの列挙（NUL 区切り）も一時ファイルへ
# 落とす。bash の変数（"$(...)" によるコマンド置換）は NUL バイトを保持できず、
# 埋め込まれた NUL がそのまま消えてしまう（末尾の改行除去とは別の、bash 自体の
# 制約）。NUL 区切りのまま `while IFS= read -r -d '' ...` で読むには、変数ではなく
# ファイルとして経由させる必要がある。
#
# trap は 3 つの mktemp より「前」に張る。あとから張ると、2 つ目・3 つ目の mktemp が
# 失敗して fatal で抜けたときに、先に作られたファイルが消えずに残る（一時領域の
# 容量やファイル数の上限に当たった環境で起きる）。変数は空で先に宣言する。
#
# 削除は関数に置き、パスを必ず二重引用符で囲む。${VAR:+"$VAR"} を rm の引数へ
# 直接展開する形でも bash では引用が保たれる（実測: TMPDIR にスペースと * を
# 含めても巻き添え削除は起きなかった）が、展開結果が引用されるかどうかはシェルの
# 版ごとに確かめないと読み取れない。この雛形は任意の環境へ配布され、macOS の
# bash 3.2 でも動く必要があるため、確かめなくても読める形にする。
# -- を付けて、パスが rm のオプションとして解釈される経路も閉じる。
GIT_STDERR=""
PENDING_RAW=""
TRACKED_RAW=""
# trap から呼ぶため、静的解析からは呼び出しが見えない。
# shellcheck disable=SC2329
cleanup_temp_files() {
  [[ -n "$GIT_STDERR" ]] && rm -f -- "$GIT_STDERR"
  [[ -n "$PENDING_RAW" ]] && rm -f -- "$PENDING_RAW"
  [[ -n "$TRACKED_RAW" ]] && rm -f -- "$TRACKED_RAW"
  return 0
}
trap cleanup_temp_files EXIT
GIT_STDERR="$(mktemp "${TMPDIR:-/tmp}/check-no-secrets.XXXXXX")" || fatal "一時ファイルを作成できませんでした。stderr の退避が成立しません。"
PENDING_RAW="$(mktemp "${TMPDIR:-/tmp}/check-no-secrets-pending.XXXXXX")" || fatal "一時ファイルを作成できませんでした。追跡前の一覧が保存できません。"
TRACKED_RAW="$(mktemp "${TMPDIR:-/tmp}/check-no-secrets-tracked.XXXXXX")" || fatal "一時ファイルを作成できませんでした。追跡済みの一覧が保存できません。"

# 失敗したときだけ、退避しておいた git の stderr を見せる。正常時は無音のまま。
show_git_stderr_if_any() {
  if [[ -s "$GIT_STDERR" ]]; then
    printf '[secrets] git の出力:\n' >&2
    sed 's/^/    /' "$GIT_STDERR" >&2
  fi
}

# ── 機密とみなすパス ─────────────────────────────────────────────────────────
#
# 判定は 2 経路で同じパターンを使う。片方だけ末尾一致に絞ると、改名・退避ファイル
# （credentials.json.bak / terraform.tfstate-backup）が片側だけすり抜け、「経路が
# 違うだけで守る対象は同じ」という前提が崩れる。
#
# 各名前のうしろに ([-._~][^/]*)? を許すことで、その退避形まで 1 つの式で拾う。
# 境界を [-._~] に限るのは、無制限の後方一致にすると setup.environment.md や
# foo.keys のような無関係な名前まで拾ってしまうため。広すぎる検知層は「赤を無視する
# 習慣」を作り、検知層そのものを無力化する。
#
# 拡張子側は [^/]+ を前置きして、パス区切りをまたがせない。
#
# 接頭辞側（名前系トークンのみ）: credentials.json / client_secret /
# service[-_]account の 3 つに限り、うしろと同じ境界 ([^/]*[-._~])? を前へも許す。
# dev-credentials.json / prod-service-account.json / my-client_secret.json のように
# 環境名や用途名を前置きする運用が実際にあり、先頭固定のままだとこの形がすり抜ける。
# 境界を接尾辞側と同じ [-._~] に揃えるのは、無制限の前方一致にすると無関係な名前まで
# 拾ってしまうため（接尾辞側と同じ理由）。
#
# .env / .netrc / .pgpass / .git-credentials / id_(rsa|...) は対象外のまま先頭固定に
# 残す。これらは名前自体が短く、接頭辞を許すと foo.env のように無関係な名前（英単語
# environment 系）まで拾う経路が接尾辞側より太い。過検知は検知層そのものを無力化する
# ため、実際に接頭辞付き運用が確認された名前系トークンだけに絞る。
SECRET_PATH_RE='(^|/)(\.env|\.netrc|\.pgpass|\.git-credentials|id_(rsa|dsa|ecdsa|ed25519)|([^/]*[-._~])?(credentials\.json|client_secret|service[-_]account)|[^/]+\.(pem|key|p12|pfx|jks|keystore|kdbx|tfstate|tfvars))([-._~][^/]*)?$'

# 値を持たない雛形と公開鍵は共有が前提なので除外する（共通規範「共有するのは値の
# ない雛形のみ」/ .pub は公開鍵）。
#
# トレードオフ: 名前で判定するため、機密を .example という名前で置けばこの検査は
# すり抜ける。名前の検査だけでは中身は見られないので、配布する唯一の雛形である
# .env.example については下の「機密の値」検査を第 2 層として持つ。
SECRET_EXEMPT_RE='\.(example|sample|template|dist|pub)$'

# 1 パスが機密とみなす対象かどうかを判定する。
#
# grep へ渡さず bash の =~ で判定するのは、grep の終了コード（1 = 該当なし /
# 2 = エラー）をパイプライン越しに読み分けようとすると、エラーを「該当なし」と
# 取り違える経路ができるため。ここでは外部プロセスを一切挟まない。
is_secret_path() {
  local path="$1" base
  if [[ ! "$path" =~ $SECRET_PATH_RE ]]; then
    return 1
  fi
  base="${path##*/}"
  if [[ "$base" =~ $SECRET_EXEMPT_RE ]]; then
    return 1
  fi
  return 0
}

# ── 0. 検査が成立する状態か ──────────────────────────────────────────────────

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  printf '[secrets] git の作業ツリーではありません: %s\n' "$PWD" >&2
  printf '[secrets] 機密が無いことと、検査が成立していないことは別です。\n' >&2
  printf '[secrets] 対処: git init し、追跡対象を 1 件以上コミットしてから実行してください。\n' >&2
  fatal "検査が成立しないため失敗させます。"
fi

# ── 1. 追跡前（追跡対象へ入る前に落とす） ────────────────────────────────────
#
# #263 より前は git add --all --dry-run の人間向け出力（add '<path>'）を行単位で
# 解析していた。パス名に改行が含まれると、git はその改行をそのまま出力するため
# 1 パスが 2 行へ割れ、`add '<path>'` の行末アンカー一致が成立せず検知できな
# かった（実測: git 2.53.0 で追跡前・追跡済みとも SECRETS_PASS まで通過）。
#
# 塞ぎ方: 列挙そのものを NUL 区切りへ変える。git add --dry-run に -z は無いため、
# 同じ「index へまだ入っていない変更」を機械可読で返す git status --porcelain -z
# へ置き換える（出力書式の解析そのものが変わる。追跡済み側の ls-files -z と対で
# 読むこと）。
#
# --untracked-files=all: 既定（normal）は未追跡ディレクトリを "?? dir/" と 1 行に
# 畳んでしまい、配下の credentials.json が見えなくなる（実測）。add --dry-run は
# 元々ファイル単位で列挙していたため、同じ広さに戻す。
# --no-renames: 既定では index 側（ステージ済み）の改名が 1 レコード 2 パス
# （新パス\0旧パス\0）になり、NUL 区切りのままでは「次のレコード」との境界が
# 曖昧になる。無効化すると改名は旧パスの削除・新パスの追加という 2 レコードに
# 分かれ、1 レコード = 1 パスの前提が常に成り立つ（実測: 作業ツリー側の改名は
# 既定のままでも常にこの 2 レコード形であり、影響を受けない）。
# パス指定を `.` にしてルート配下へ限るのは、下の git ls-files と同じ広さに
# そろえるため（プロジェクトルートがリポジトリのサブディレクトリである構成でも、
# 2 経路の対象が食い違わないようにする）。
if ! git status --porcelain -z --untracked-files=all --no-renames -- . \
      >"$PENDING_RAW" 2>"$GIT_STDERR"; then
  show_git_stderr_if_any
  fatal "git status --porcelain -z に失敗しました。追跡前の検査が成立しません。"
fi

# 各レコードは "XY<space><path>" で、X が index 側・Y が作業ツリー側の 1 文字
# ステータス。数えるのは「これから git add --all で追跡対象へ入る変更」のみ:
#
#   Y が空白 … 作業ツリーに変更が無い（index 側だけの状態）。既に追跡済みなので
#              下の git ls-files -z が拾う。ここで重複計上しない。
#   Y = D    … 作業ツリーでの削除。git add --all は remove として扱い、削除は
#              追跡対象へ「入る」変更ではない（#263 以前の add --dry-run 版も
#              remove '<path>' 行を対象外にしていたのと同じ扱い）。
#   Y = !    … 無視対象。--ignored を渡していないため通常は現れないが、将来
#              オプションを増やしたときに備えて明示的に除外する。
#   それ以外（?? の未追跡や M・A・T・C 等の未ステージ変更）は対象に含める。
pending_count=0
while IFS= read -r -d '' pending_rec; do
  [[ -n "$pending_rec" ]] || continue
  pending_y="${pending_rec:1:1}"
  if [[ "$pending_y" == ' ' || "$pending_y" == 'D' || "$pending_y" == '!' ]]; then
    continue
  fi
  pending_path="${pending_rec:3}"
  pending_count=$((pending_count + 1))
  if is_secret_path "$pending_path"; then
    ng "追跡対象へ入ろうとしています: $pending_path"
  fi
done <"$PENDING_RAW"

# ── 2. 追跡済み（CI で落とす層） ─────────────────────────────────────────────
#
# -z で列挙する（#263）。ls-files -z / status --porcelain -z は core.quotePath の
# 設定に関わらずパスを一切引用・エスケープせず生バイト列のまま NUL 区切りで返す
# （実測: git 2.53.0、非 ASCII パスも 8 進エスケープされない）。#263 より前は
# newline 区切りの ls-files に -c core.quotePath=false を渡すことで同じ効果を
# 得ていたが、-z へ移ったことでその依存が外れたため、ここでは渡していない
# （依存を外したのでここに書く）。
if ! git ls-files -z -- . >"$TRACKED_RAW" 2>"$GIT_STDERR"; then
  show_git_stderr_if_any
  fatal "git ls-files に失敗しました。追跡済みの検査が成立しません。"
fi

if [[ ! -s "$TRACKED_RAW" ]]; then
  printf '[secrets] 追跡ファイルが 1 件もありません。\n' >&2
  printf '[secrets] 出力が空なのは「機密が無い」ではなく「検査していない」状態です。\n' >&2
  fatal "検査が成立しないため失敗させます。"
fi

tracked_count=0
while IFS= read -r -d '' tracked_path; do
  [[ -n "$tracked_path" ]] || continue
  tracked_count=$((tracked_count + 1))
  if is_secret_path "$tracked_path"; then
    ng "追跡対象に含まれています: $tracked_path"
  fi
done <"$TRACKED_RAW"

# ── .env / .env.example のキー抽出 ───────────────────────────────────────────
#
# 抽出をここへ書き直さず、ローダー（scripts/load-project-env.sh）自身に読ませる。
# 別に書くと「実際には読まれるのに検査からは見えないキー」が生まれ、下の機密値の
# 検査に穴が開く（CRLF・export 記法・KEY = VALUE・クォート囲みの揺れを吸収して
# いるのはローダーだけである）。
#
# env -i を通す理由: 対話シェルには on-attach.sh が .env の読み込みを注入する。
# 呼び出し元のシェルが既に .env を読んでいると、その値が「ファイルに書かれている」
# のと区別できない。最小の環境から始め、ソース前後で export 済みになった変数の差
# だけを取る。PATH / HOME / LC_ALL は落とすと外部コマンド（git / sort / comm）が
# 動かない、あるいは並びが揺れるため明示的に渡す。
#
# 制約: PATH のように最小環境にも存在する名前が .env にあると差分に現れない。
# 実運用の .env でその名前を使うことはなく、使えばローダーがシェルの PATH を
# 壊すので、検査の穴としては表面化しない。
#
# 第 1 引数 = 出力モード（keys = キー名 / valued = 値が空でないキー名）
# 第 2 引数 = ローダーの絶対パス
#
# valued モードでも値は出力しない。機密をログ・差分へ混入させないため、返すのは
# 「値が空でないキーの名前」だけである。
#
# 単一引用符は意図的。この文字列は子 bash が解釈するプログラムで、ここで展開させない。
#
# 子シェルも fail-closed にする（set -euo pipefail）。以前は set -e 系が無く、
# sort / comm が存在しない・失敗する環境でもキー抽出が空のまま exit 0 で完走して
# いた（実測: PATH から comm を外すと `comm: command not found` を stderr へ出し
# つつ空文字列を返し、rc=0 のまま抜ける）。呼び出し側は終了ステータスだけを見て
# いるため、この経路は検出できず、下の機密値検査が「何も検査せずに通る」状態に
# なっていた。git add / git ls-files の失敗は既に fail-closed にしており、内部で
# 扱いが割れていたのをそろえる。
#
# 副作用の確認（実測、git 2.53.0 / bash 5.x）:
#   - compgen -e は env -i でも PATH / HOME / LC_ALL を cns_probe() が明示的に
#     渡しているため常に非空で、pipefail で before="$(compgen -e | sort)" が
#     落ちることはない。
#   - . "$loader" || exit 3 の既存ガードは維持する。
#   - valued モードの ${!k} は compgen -e が返した「現に export 済みの名前」だけを
#     対象にするため、set -u 下でも未定義変数を参照しない。
#   - printf ... | while read ... の pipeline は、read が EOF で通常終了する分には
#     非 0 にならず、pipefail で落ちない。
#
# baseline モード: ローダーを読む「前」に既に export されている名前（PATH / HOME /
# LC_ALL に加え、bash が自動で export する PWD / SHLVL / _ など）をそのまま返す。
# comm -13 は「ローダー実行後に増えた」ものだけを差分として拾うため、この一覧に
# 含まれる名前は .env.example に書かれていても原理的に検出できない（下の空抽出
# ガードが使う。「制約: PATH のように…」の段落と対で読むこと）。keys / valued の
# 挙動は変えない。
#
# shellcheck disable=SC2016
CNS_PROBE='
  set -euo pipefail
  mode="$1"; loader="$2"
  before="$(compgen -e | sort)"
  if [ "$mode" = baseline ]; then
    printf "%s\n" "$before"
    exit 0
  fi
  . "$loader" || exit 3
  after="$(compgen -e | sort)"
  keys="$(comm -13 <(printf "%s\n" "$before") <(printf "%s\n" "$after"))"
  # ローダーは UPDATE_CHECK を読み飛ばす（変数が変わらず、差分に現れない）。.env / .env.example に
  # あるキーとして数えるため、ローダーの値取得の関数で読む。
  uc=""; uc_found=0
  if uc="$(__load_project_env_value UPDATE_CHECK)"; then
    uc_found=1
    if [ -n "$keys" ]; then keys="$keys
UPDATE_CHECK"; else keys="UPDATE_CHECK"; fi
  fi
  if [ "$mode" = keys ]; then
    printf "%s\n" "$keys"
    exit 0
  fi
  printf "%s\n" "$keys" | while IFS= read -r k; do
    [ -n "$k" ] || continue
    if [ "$k" = UPDATE_CHECK ] && [ "$uc_found" = 1 ]; then v="$uc"; else v="${!k}"; fi
    if [ -n "$v" ]; then printf "%s\n" "$k"; fi
  done
  exit 0
'

# $1 = モード / $2 = PROJECT_ENV_FILE へ渡す絶対パス（空ならローダー自身の解決に委ねる）
cns_probe() {
  local mode="$1" env_file="${2-}"
  if [[ -n "$env_file" ]]; then
    env -i PATH="$PATH" HOME="${HOME:-}" LC_ALL=C PROJECT_ENV_FILE="$env_file" \
      bash --noprofile --norc -c "$CNS_PROBE" cns-probe "$mode" "$LOADER"
  else
    # .env の場所はローダーに決めさせる。worktree から実行された場合にメインの
    # 作業コピーへ回り込む挙動まで含めて、実際に読まれるファイルを対象にする。
    env -i PATH="$PATH" HOME="${HOME:-}" LC_ALL=C \
      bash --noprofile --norc -c "$CNS_PROBE" cns-probe "$mode" "$LOADER"
  fi
}

if [[ ! -f "$LOADER" ]]; then
  fatal "$LOADER が見つかりません。.env 系の検査が成立しません。"
fi

if [[ ! -f "$ENV_EXAMPLE" ]]; then
  printf '[secrets] %s がありません。\n' "$ENV_EXAMPLE" >&2
  printf '[secrets] 値のない雛形は共通規範が要求する共有物です（値は各自が .env へ設定する）。\n' >&2
  fatal "検査が成立しないため失敗させます。"
fi

example_keys=""
if ! example_keys="$(cns_probe keys "$PWD/$ENV_EXAMPLE")"; then
  fatal "$ENV_EXAMPLE のキーを抽出できませんでした。"
fi

# 抽出そのものが「失敗はしていないが結果が空」になる経路を塞ぐ。CNS_PROBE の
# set -euo pipefail だけでは、非 0 で終わらずに空を返すケースまでは塞げない。
#
# 空の .env.example は正当（環境変数を使わないプロジェクトもある）ため、単純に
# 「空なら落とす」にはできない。KEY=... の形の行が 1 行以上あるのに抽出結果が
# 0 件なら、それは「値が無い」のではなく「抽出そのものが成立していない」ことを
# 意味するため、その場合だけ fatal で落とす……はずだったが、比較対象を素朴な
# 行数にすると誤検知する。CNS_PROBE は「ローダー実行前に既に export されている
# 名前」（baseline: PATH / HOME / LC_ALL や、bash が自動で export する PWD /
# SHLVL / _ など）を comm -13 で除外する構造上、.env.example がそういう名前だけで
# 構成されていると、行はあるのに抽出は原理的に 0 件になる（上の「制約: PATH の
# ように最小環境にも存在する名前が .env にあると差分に現れない」と同じ理由）。
# これは検査していないのではなく、検出できない対象を正しく除外した結果であり、
# fatal にしてはならない。そのため比較対象を「baseline に含まれないキー」だけに
# 絞る。
if [[ -z "$example_keys" ]]; then
  baseline_keys=""
  if ! baseline_keys="$(cns_probe baseline "")"; then
    fatal "ベースラインの環境変数一覧を取得できませんでした。空抽出の判定が成立しません。"
  fi

  # .env.example から KEY=... の行のキー名だけを取り出す（値・コメント・空行は
  # 無視する）。ローダーの正確な解析ルールとは別に、ここでは「fatal を出すか」の
  # 判定にのみ使う概算でよい。
  example_candidate_keys="$(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=.*/\2/p' "$ENV_EXAMPLE")"

  example_non_baseline_count="$(comm -23 \
    <(printf '%s\n' "$example_candidate_keys" | sort) \
    <(printf '%s\n' "$baseline_keys" | sort) \
    | grep -c '[^[:space:]]' || true)"

  if [[ "$example_non_baseline_count" -gt 0 ]]; then
    fatal "$ENV_EXAMPLE にベースライン外の KEY=... 行が $example_non_baseline_count 件あるのに抽出結果が 0 件でした。抽出が成立していない疑いがあります（検査していないことを合格にしない）。"
  fi
fi

# ── 3. .env.example に機密の値が入っていないこと ─────────────────────────────
#
# 機密でない設定既定値（例: 回数・モデル名）は雛形で共有する意味があるため、
# すべてのキーを空必須にはしない。機密を示す語を含むキーと identity キーだけを
# 対象にする。
#
# 部分一致で見る。語尾一致にすると AWS_SECRET_ACCESS_KEY_ID のような修飾付きが
# すり抜ける。PAT だけは PATH との衝突を避けて語境界（先頭か _ に挟まれる）を要求する。
SECRET_KEY_RE='SECRET|TOKEN|PASSWORD|PASSWD|CREDENTIAL|PRIVATE|KEY|AUTH|IDENTITY|(^|_)PAT(_|$)'

example_valued=""
if ! example_valued="$(cns_probe valued "$PWD/$ENV_EXAMPLE")"; then
  fatal "$ENV_EXAMPLE の値を検査できませんでした。"
fi

while IFS= read -r key; do
  [[ -n "$key" ]] || continue
  if printf '%s' "$key" | grep -Ei "$SECRET_KEY_RE" >/dev/null; then
    ng "$ENV_EXAMPLE に値が入っています（雛形はキー名だけを共有する）: $key"
  fi
done <<<"$example_valued"

# ── 4. .env と .env.example のキー整合 ───────────────────────────────────────
#
# .env が唯一の供給元で、.env.example はその雛形。.env にしか無いキーは、雛形が
# その設定項目を伝えていない状態で、他の環境が .env を作り直すと黙って欠ける。
#
# .env は追跡外なので、無い環境（CI）ではキーが 1 件も取れない。その場合はスキップ
# する（この検査に限り、issue の指定どおり「.env が無い環境ではスキップ」とする）。
env_keys=""
if ! env_keys="$(cns_probe keys "")"; then
  fatal ".env のキーを抽出できませんでした。"
fi

if [[ -z "$env_keys" ]]; then
  printf '[secrets] .env からキーを取得できないため、キー整合はスキップします（CI など .env が無い環境）。\n'
else
  # UPDATE_CHECK は .env だけにあっても数えない。ローダーは UPDATE_CHECK を読み飛ばすため（優先順位は
  # 環境の値 > .env）、雛形ではコメントの行（# UPDATE_CHECK=off）で案内する。コメントの行はキーに入らず、
  # 案内どおりに .env へ書くと整合検査が必ず「雛形に無い」と読んでしまう。
  only_env="$(comm -23 \
    <(printf '%s\n' "$env_keys" | sed '/^UPDATE_CHECK$/d' | sort) \
    <(printf '%s\n' "$example_keys" | sort))"
  only_example="$(comm -13 \
    <(printf '%s\n' "$env_keys" | sort) \
    <(printf '%s\n' "$example_keys" | sort))"

  # 値が空のキーは NOTICE に留めて通す。雛形から作り直しても欠けて困る値が無いため（雛形から
  # キーを消した版へ追従した直後に、.env に空の行が残っているだけでゲートを止めない）。
  env_valued=""
  if ! env_valued="$(cns_probe valued "")"; then
    fatal ".env の値を検査できませんでした。"
  fi
  only_env_valued="$(comm -12 \
    <(printf '%s\n' "$only_env" | sort) \
    <(printf '%s\n' "$env_valued" | sort))"
  only_env_empty="$(comm -23 \
    <(printf '%s\n' "$only_env" | sort) \
    <(printf '%s\n' "$env_valued" | sort))"

  while IFS= read -r key; do
    [[ -n "$key" ]] || continue
    ng ".env にあるキーが $ENV_EXAMPLE に無い（雛形から作り直した環境で黙って欠ける）: $key"
  done <<<"$only_env_valued"
  while IFS= read -r key; do
    [[ -n "$key" ]] || continue
    printf '[secrets] NOTICE .env にある値の空のキーが %s に無い（使っていなければ .env から消してよい）: %s\n' "$ENV_EXAMPLE" "$key"
  done <<<"$only_env_empty"

  # 逆向き（雛形にあって .env に無い）は失敗にしない。
  #
  # 判断と理由: 雛形へキーが増えた直後は、各環境の .env が追いつくまで必ずこの状態を
  # 通る。ここで落とすと、配布物の更新のたびに全利用者のローカルゲートが赤くなり、
  # 直す先が追跡ファイルではなく各人の手元になる。実測でもこのリポジトリが該当した
  # （#237 が .env.example へ GH_TOKEN を足した一方、手元の .env は 4 キーのまま）。
  # 一方でこの向きが実害になる経路（値が解決できない）は、それを必要とする検査が
  # それぞれ fail-closed で落とす（例: verify-commit-identity.sh の許可 email）。
  # 黙って無視はせず、事実として提示する。
  while IFS= read -r key; do
    [[ -n "$key" ]] || continue
    printf '[secrets] NOTICE %s にあるキーが .env に未設定です: %s\n' "$ENV_EXAMPLE" "$key"
  done <<<"$only_example"
fi

# ── 結果 ─────────────────────────────────────────────────────────────────────

printf '[secrets] 検査したパス: 追跡済み %s 件 / 追跡前 %s 件\n' \
  "$tracked_count" "$pending_count"

if [[ "$VIOLATIONS" -gt 0 ]]; then
  printf '[secrets] 機密の混入を %s 件検出しました。\n' "$VIOLATIONS" >&2
  printf '[secrets] 対処: 追跡前なら .gitignore へ加える。追跡済みなら git rm --cached で外し、\n' >&2
  printf '[secrets] 既にコミット済みなら履歴からの除去と、当該資格情報の失効・再発行まで行う\n' >&2
  printf '[secrets] （削除コミットでは漏洩は解消しません）。\n' >&2
  echo "SECRETS_FAIL"
  exit 1
fi

echo "SECRETS_PASS"
exit 0
TMPL
      ;;
    'scripts/check-git-config.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-git-config.sh — エージェントに任意のコードを実行させうる git の設定を検出して知らせる
#
# 位置づけ:
#   リポジトリ内の git の設定（.git/config と、それが includeIf などで読み込む先、および
#   worktree の設定）は、clone したリポジトリや、エージェントが書き換えうる設定ファイルの
#   一部である。ここへ core.fsmonitor などを仕込まれると、エージェントが git を呼んだ瞬間に
#   任意のコードが実行される（サンドボックスも承認も通らない）。このスクリプトは、そのような
#   キーが設定されていないかを**読み取りだけで**調べ、あれば知らせる。拒否はしない。
#
# 検出するキー（大文字小文字を区別しない）:
#   core.fsmonitor / core.hooksPath / core.sshCommand / core.askPass / core.gitProxy / core.editor
#   core.pager / pager.<コマンド> / core.alternateRefsCommand / interactive.diffFilter
#   sequence.editor / credential.helper / credential.<URL>.helper
#   gpg.program / gpg.<形式>.program / gpg.ssh.defaultKeyCommand
#   diff.external / diff.<名前>.textconv / diff.<名前>.command
#   filter.<名前>.clean / smudge / process
#   merge.<名前>.driver
#   mergetool.<名前>.cmd / mergetool.<名前>.path / difftool.<名前>.cmd / difftool.<名前>.path
#   trailer.<名前>.cmd / trailer.<名前>.command / submodule.<名前>.update / alias.<名前>
#   man.<名前>.cmd / man.<名前>.path / browser.<名前>.cmd / browser.<名前>.path / instaweb.httpd
#   protocol.ext.allow / protocol.allow
#   sendemail.sendmailcmd / tocmd / cccmd / headercmd / smtpserver と、それぞれの
#   sendemail.<識別名>.* の形
#   remote.<名前>.uploadpack / remote.<名前>.receivepack
#   （値で除くもの: core.fsmonitor と pager.<コマンド> は、値が確実に真偽値と言える形の
#   ときはコマンドではないので検出しない。submodule.<名前>.update と alias.<名前> は値が
#   「!」で始まるものだけ、sendemail の smtpserver は値に「/」を含むもの（プログラムの
#   パス）だけ、protocol.ext.allow と protocol.allow は never 以外のときだけ検出する）
#
# 範囲: local（--local。--includes で includeIf の先まで）と worktree（--worktree。
#   extensions.worktreeConfig があるときだけ）。global と system は対象にしない。
#
# 安全に調べる: `git config --list`・`git rev-parse`・`git cat-file` だけを使う。fsmonitor を
#   起動しうる git のコマンド（status / diff / ls-files など）は使わない。設定は NUL 区切り（-z）で
#   読む。値には改行を含められるので、行で分けると 1 つの値を別々の設定として読み違える。
#
# 許可の一覧: リポジトリの根の `.git-config-allow` の、**コミット済み（HEAD）の中身**。作業ツリーの
#   ファイルや、追跡していないファイルは読まない（差分にもレビューにも現れないまま、検査を
#   黙らせられるため）。textconv などのフィルターを通らないよう `git cat-file blob` で読む。
#   1 行が `キー=値` の完全一致
#   （キーは大文字小文字を区別しない。値は完全一致）。`#` から始まる行と空行は無視する。
#   husky が立てる core.hooksPath のように、正当に使っているものを黙らせるために使う。
#   値のないキーは `キー=`（右辺が空）と書く。照合はキーと値だけで、どのファイルの設定かは
#   見ない（取り込み先に同じキーと値を置かれても黙る。限界として README に書いている）。
#
# 使い方:
#   bash scripts/check-git-config.sh          検出（キー・値・設定のある場所）を標準出力へ出す
#   bash scripts/check-git-config.sh --hook   SessionStart のフック用。種類と件数だけを出し、何があっても 0 で終わる
#   bash scripts/check-git-config.sh --summary 種類と件数だけを出し、終了コードは通常どおり（doctor.sh が使う）
#
# --hook / --summary の出力は、エージェントの会話の文脈に入りうる（SessionStart、エージェントが
#   doctor.sh を実行したとき）。設定の値・<名前>・取り込み先の
#   パスは、設定を仕込んだ側が自由に書ける文字列なので、**文脈へ出さない**（指示に見える文を
#   値に仕込めば、フックの報告の体裁でエージェントへ届くため）。検出したキーの種類（決まった
#   表記）と件数だけを出し、詳細は手で実行して確かめるよう案内する。判定できなかったことも、
#   決まった文言で文脈へ出す（黙ると、問題が無い状態と区別できない）。
#
# 終了コード: 0 = 該当なし（またはすべて許可済み） / 1 = 検出 / 2 = 判定できない
# bash と git だけで動く（macOS の bash 3.2 でも動く。tr などの外部コマンドも使わない）。
#
# 限界: 引数なしの実行は、値と取り出し元をそのまま出す（人が確かめるため）。エージェントに
#   実行させると、その出力は文脈に入る。

set -uo pipefail

ALLOW_FILE_NAME=".git-config-allow"
SUMMARY=0
HOOK=0
case "${1:-}" in
  --hook) SUMMARY=1; HOOK=1 ;;
  --summary) SUMMARY=1 ;;
  "") ;;
  *)
    echo "usage: bash scripts/check-git-config.sh [--hook|--summary]" >&2
    exit 2
    ;;
esac

# キー（git config --list の表記。節名と変数名は小文字）から、検出の種類を決まった表記で
# 返す。対象でなければ何も出さない。<名前> の部分は仕込んだ側が書ける文字列なので、
# 種類の表記には含めない。
kind_of() {
  case "${1}" in
    core.fsmonitor | core.hookspath | core.sshcommand | core.askpass | core.gitproxy | core.editor | \
      core.pager | core.alternaterefscommand | gpg.ssh.defaultkeycommand | interactive.difffilter | \
      sequence.editor | credential.helper | gpg.program | diff.external)
      printf '%s' "${1}"
      ;;
    pager.*) printf 'pager.<コマンド>' ;;
    mergetool.*.path) printf 'mergetool.<名前>.path' ;;
    difftool.*.path) printf 'difftool.<名前>.path' ;;
    submodule.*.update) printf 'submodule.<名前>.update' ;;
    protocol.ext.allow | protocol.allow | sendemail.sendmailcmd | sendemail.tocmd | sendemail.cccmd)
      printf '%s' "${1}"
      ;;
    sendemail.headercmd | sendemail.smtpserver | instaweb.httpd) printf '%s' "${1}" ;;
    sendemail.*.headercmd) printf 'sendemail.<識別名>.headercmd' ;;
    sendemail.*.smtpserver) printf 'sendemail.<識別名>.smtpserver' ;;
    trailer.*.command) printf 'trailer.<名前>.command' ;;
    man.*.cmd) printf 'man.<名前>.cmd' ;;
    man.*.path) printf 'man.<名前>.path' ;;
    browser.*.cmd) printf 'browser.<名前>.cmd' ;;
    browser.*.path) printf 'browser.<名前>.path' ;;
    alias.*) printf 'alias.<名前>' ;;
    sendemail.*.sendmailcmd) printf 'sendemail.<識別名>.sendmailcmd' ;;
    sendemail.*.tocmd) printf 'sendemail.<識別名>.tocmd' ;;
    sendemail.*.cccmd) printf 'sendemail.<識別名>.cccmd' ;;
    mergetool.*.cmd) printf 'mergetool.<名前>.cmd' ;;
    difftool.*.cmd) printf 'difftool.<名前>.cmd' ;;
    trailer.*.cmd) printf 'trailer.<名前>.cmd' ;;
    credential.*.helper) printf 'credential.<URL>.helper' ;;
    gpg.*.program) printf 'gpg.<形式>.program' ;;
    diff.*.textconv) printf 'diff.<名前>.textconv' ;;
    diff.*.command) printf 'diff.<名前>.command' ;;
    filter.*.clean) printf 'filter.<名前>.clean' ;;
    filter.*.smudge) printf 'filter.<名前>.smudge' ;;
    filter.*.process) printf 'filter.<名前>.process' ;;
    merge.*.driver) printf 'merge.<名前>.driver' ;;
    remote.*.uploadpack) printf 'remote.<名前>.uploadpack' ;;
    remote.*.receivepack) printf 'remote.<名前>.receivepack' ;;
  esac
}

# 値が、確実に git の真偽値と言える形か（コマンドではない値）。true / false / yes / no /
# on / off / 空（大文字小文字を区別しない）と、先頭に 0 を付けない 10 進の整数（符号は - だけ、
# 9 桁まで。git は真偽値の整数を int で読むので、範囲を超える値はコマンドになる）だけを
# 真偽値とみなす。git の整数の読み方（先頭の空白・+・k / m / g・16 進・
# 8 進）には寄せない。08 のように git が整数として読めない値はコマンドとして実行される
# ため、読み方を真似て外すと見逃しになる。狭く取った分の誤検出（余計な警告）は許す。
is_git_bool() {
  local v="${1}" r=1
  shopt -s nocasematch
  case "$v" in true | false | yes | no | on | off | "") r=0 ;; esac
  shopt -u nocasematch
  [[ "$v" =~ ^-?(0|[1-9][0-9]{0,8})$ ]] && r=0
  return "$r"
}

# 許可の一覧（ALLOW_LINES。`キー=値` の改行区切り）に、キー（大文字小文字を区別しない）と
# 値（完全一致）が載っているか。
ALLOW_LINES=""
is_allowed() {
  local key="${1}" val="${2}" line akey aval r=1
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    akey="${line%%=*}"
    aval=""
    [[ "$line" == *=* ]] && aval="${line#*=}"
    [[ "$aval" == "$val" ]] || continue
    shopt -s nocasematch
    [[ "$akey" == "$key" ]] && r=0
    shopt -u nocasematch
    [[ "$r" -eq 0 ]] && break
  done <<<"$ALLOW_LINES"
  return "$r"
}

# 判定の本体。検出を標準出力へ出し（--hook / --summary では出さない）、終了コードを返す。
# 検出した種類を KINDS（重複なし、「, 」区切り）に、件数を FOUND に残す。
KINDS=""
FOUND=0
run_check() {
  if ! command -v git >/dev/null 2>&1; then
    echo "[check-git-config] git が見つかりません。判定できません。" >&2
    return 2
  fi
  local root
  if ! root="$(git rev-parse --show-toplevel 2>/dev/null)" || [[ -z "$root" ]]; then
    echo "[check-git-config] git のリポジトリではありません。判定できません。" >&2
    return 2
  fi
  # 読めるかを先に確かめる（下の -z の読み取りはプロセス置換なので、失敗を拾えない）。
  # 引数は下の読み取りとそろえる（--includes が無いと、取り込み先だけが壊れているときに
  # 確認だけが通り、読み取りの失敗が黙って「該当なし」になる）。
  if ! git config --local --list --includes >/dev/null 2>&1; then
    echo "[check-git-config] git の設定を読めませんでした。判定できません。" >&2
    return 2
  fi

  # 許可の一覧は、コミット済み（HEAD）の中身だけを読む。
  ALLOW_LINES=""
  if git cat-file -e "HEAD:${ALLOW_FILE_NAME}" 2>/dev/null; then
    local line
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      case "$line" in "" | "#"*) continue ;; esac
      ALLOW_LINES="${ALLOW_LINES}${line}"$'\n'
    done < <(git cat-file blob "HEAD:${ALLOW_FILE_NAME}" 2>/dev/null)
  fi

  local origin kv key val kind worktree=0 pass
  for pass in local worktree; do
    if [[ "$pass" == worktree ]]; then
      # extensions.worktreeConfig があるときだけ、local と別のファイル（config.worktree）を
      # 読む（値の真偽は git の読み方が広いので見ない）。無ければ --worktree は local と同じ
      # ものを読み直すだけなので、起動の経路で git を余計に起こさない。
      [[ "$worktree" -eq 1 ]] || break
      if ! git config --worktree --list --includes >/dev/null 2>&1; then
        echo "[check-git-config] worktree の git の設定を読めませんでした。判定できません。" >&2
        return 2
      fi
    fi
    # -z の形: <origin>NUL<key>LF<value>NUL（値の無いキーは <key>NUL）
    while IFS= read -r -d '' origin && IFS= read -r -d '' kv; do
      key="${kv%%$'\n'*}"
      val=""
      [[ "$kv" == *$'\n'* ]] && val="${kv#*$'\n'}"
      [[ "$key" == extensions.worktreeconfig ]] && worktree=1
      # git config --list は節名と変数名を小文字で出す（大文字小文字が残るのは
      # diff.<名前> などの <名前> だけ）。そのため照合は $key のままで足りる。
      kind="$(kind_of "$key")"
      [[ -n "$kind" ]] || continue
      # 値で対象外になるもの（コマンドを実行させない値）。
      case "$kind" in
        core.fsmonitor | 'pager.<コマンド>') is_git_bool "$val" && continue ;;
        'submodule.<名前>.update' | 'alias.<名前>') [[ "$val" == '!'* ]] || continue ;;
        sendemail.smtpserver | 'sendemail.<識別名>.smtpserver') [[ "$val" == */* ]] || continue ;;
        protocol.ext.allow) [[ "$val" == never ]] && continue ;;
        protocol.allow) [[ "$val" == never ]] && continue ;;
      esac
      is_allowed "$key" "$val" && continue
      # 重複は取り除かない。worktree の設定は local と別のファイルだけを読むので重ならず、
      # 改行を含められる値で重複を判定すると、値に別の設定の記録を埋め込んで、その設定を
      # 要約から消せてしまう。
      if [[ "$FOUND" -eq 0 && "$SUMMARY" -eq 0 ]]; then
        echo "[check-git-config] 任意のコードを実行させうる git の設定があります（エージェントが git を呼ぶと実行されうる）:"
      fi
      FOUND=$((FOUND + 1))
      case ", ${KINDS}, " in *", ${kind}, "*) ;; *) KINDS="${KINDS:+$KINDS, }$kind" ;; esac
      [[ "$SUMMARY" -eq 1 ]] || echo "  ${key}=${val}   (${origin})"
    done < <(git config "--${pass}" --list --show-origin --includes -z 2>/dev/null)
  done

  if [[ "$FOUND" -gt 0 ]]; then
    [[ "$SUMMARY" -eq 1 ]] || echo "[check-git-config] 心当たりが無ければ設定を確認してください。正当な設定は、リポジトリの根の ${ALLOW_FILE_NAME} へ『キー=値』の行で書いてコミットすると知らせなくなります。"
    return 1
  fi
  return 0
}

if [[ "$SUMMARY" -eq 1 ]]; then
  # 文脈へ出しうるのは、決まった文言と、検出した種類（決まった表記）と件数だけ。
  # まだ git のリポジトリでない場所（生成直後など）は、検査する設定が無いので黙って 0 で通す。
  # rev-parse は設定ファイルが壊れていても失敗するので、失敗だけで「リポジトリでない」と
  # 決めない（壊れた設定を黙って通すことになる）。git の文言を英語に固定し、出力の 1 行目が
  # `fatal: not a git repository` で始まるときだけを見分ける。含むかで見ると、エラー文に入る
  # 取り込み先のファイル名へこの語句を仕込まれ、壊れた設定を「リポジトリでない」と取り違える。
  if command -v git >/dev/null 2>&1; then
    if ! probe="$(LC_ALL=C git rev-parse --git-dir 2>&1)" \
      && [[ "${probe%%$'\n'*}" == "fatal: not a git repository"* ]]; then
      exit 0
    fi
  fi
  rc=0
  run_check 2>/dev/null || rc=$?
  case "$rc" in
    0) ;;
    1)
      echo "[check-git-config] 任意のコードを実行させうる git の設定が ${FOUND} 件あります（種類: ${KINDS}）。"
      echo "[check-git-config] 値はここに出しません。利用者に bash scripts/check-git-config.sh で確かめてもらうまで、このリポジトリで git を呼ぶ操作は慎重に扱ってください。"
      ;;
    *)
      echo "[check-git-config] git の設定を検査できませんでした。bash scripts/check-git-config.sh で確かめてください（危険な設定が無いとは言えません）。"
      ;;
  esac
  [[ "$HOOK" -eq 1 ]] && exit 0
  exit "$rc"
fi
run_check
TMPL
      ;;
    'scripts/check-control-chars.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-control-chars.sh — 追跡ファイルへの「表示されない制御文字」混入の検知ゲート
#
# 位置づけ:
#   判定はこのスクリプトが持ち、scripts/acceptance.sh は呼ぶだけ。生成時の雛形の
#   acceptance.sh はこれを呼ぶ。既存の出力先は acceptance.sh がプロジェクトの
#   所有物なので、プロジェクト側で配線する（doctor.sh が未配線を WARN で知らせる）。
#   scripts/check-no-secrets.sh / scripts/verify-commit-identity.sh と同じ形にそろえる。
#
#   verify.sh から直接呼ばず acceptance.sh へ置く理由: verify.sh が直接呼ぶのは
#   機密混入という別格の関心事だけである（あちらは一度入ると削除コミットでは漏洩が
#   解消せず、資格情報の失効・再発行まで要る）。制御文字の混入は直せば終わるので、
#   通常の受け入れ条件でよい。
#
# なぜ機構で押さえるか:
#   ある利用プロジェクトでは、追跡ファイルに生の NUL バイトが混入したままレビュー
#   まで進んだ。配列比較の区切りとして書かれたもので**振る舞いは正しく**、問題は
#   表示上ただの空白に見えるため読んでも気づけないことだった。該当行を出して
#   目視しても分からず、リモートのレビューが拾って初めて判明している。
#
#   **見えない文字は「見て探す」方法では見つからない。** 人のレビューは構造的にすり
#   抜けるため、`.ai-playbook/shared-ai-rules.md` 12 章「機構化の判断基準」に照らして
#   機構へ移す。ここで検査するのは「気をつけたか」ではなく「入っているか」なので、
#   儀式では通過できない。
#
# 何を禁じるか（バイト単位で判定する）:
#   C0 制御文字 0x00-0x1F のうち TAB(0x09) / LF(0x0A) / CR(0x0D) を除く全部と、DEL(0x7F)。
#   すなわち 0x00-0x08, 0x0B, 0x0C, 0x0E-0x1F, 0x7F。
#
#   - TAB / LF は字下げと行の区切りであり、テキストファイルの構造そのものなので許す。
#   - CR も許す。CRLF という**改行の流儀**の一部であり、行末の統一は整形の関心事
#     （.gitattributes や整形ツールの領分）でこの検査の関心事ではない。
#   - 残りを禁じる根拠は「表示すると幅を持たないか別の文字に化ける」ことに加えて、
#     **ソースへ生のバイトとして書く必要が原理的に無い**ことである。値として必要なら
#     どの言語にもエスケープがある（'\0' / "\x1b" / "\u001B"）。したがって除外規定は
#     設けない。
#
# 何を見ないか（意図的に範囲外。この検査が見ていると誤解しないために明記する）:
#   - Unicode の不可視文字（BOM U+FEFF、ZWSP U+200B、双方向制御 U+202A-U+202E 等）。
#     同じ「見えない」問題だが、判定に符号化の解釈が要り、誤検出の方針も別に決める
#     必要がある（多バイト文字を日常的に含む文書もある）。要るなら別の検査として足す。
#   - UTF-8 妥当性そのもの。下記のとおり**バイナリ判定の材料としてだけ**使い、
#     妥当でないことを不合格にはしない。
#   - 行末の流儀（CRLF / 末尾改行）と、既存ファイルの一括修正。
#
# 検査対象の決め方:
#   git ls-files -z を起点にし、作業ツリー上の実体と、索引（ステージ済み）の blob の両方を読む。
#   - 追跡対象だけを見る。制御文字が問題になるのは、それが共有される状態に入ってからである。
#   - 作業ツリーの内容を読むため、追跡ファイルを編集して混入させた時点でも落ちる。
#   - 索引の内容も読む。禁止バイトを含む内容を git add したあとに作業ツリーだけを直すと、
#     作業ツリーは綺麗でも次のコミットには禁止バイトが入る。これを見逃さないため、
#     索引と作業ツリーで内容が違うファイル（git diff --name-only -z。作業ツリーで消したものを
#     含む）は、索引の blob を取り出して同じ規則で検査する。報告には「<パス> (staged)」と
#     示すので、作業ツリー側の検出と区別できる。
#   - assume-unchanged / skip-worktree の印が付いたファイルは、git diff が作業ツリーの変更を
#     列挙しない。git ls-files -v で印を列挙し、差分の一覧に加えて索引の blob を必ず読む。
#   - 索引側で読むのは通常のファイル（モード 100644 / 100755）の blob だけ。サブモジュール
#     （160000）とシンボリックリンク（120000）は読まない。リンクの blob はリンク先のパス
#     文字列で、作業ツリー側でリンクを走査しないのと同じ理由で対象外とする。
#   - 索引の blob もバイナリ判定は作業ツリーと同じ（下記の 2 段）。git の NUL 判定は使わない。
#   - 限界: git の clean フィルター（git add のときに内容を変換する設定）が、作業ツリーに無い
#     禁止バイトを索引へ書き込む場合は見逃す。git diff はフィルターを通した後の内容を比べて
#     「差分なし」と判断するため、その索引の blob を読まない。確実に塞ぐには追跡している
#     全ファイルの索引も読む必要があり、検査の量がおよそ倍になる。禁止バイトを足すフィルターを
#     自分で設定する場面はほぼ無いので、この形を採らない。
#   - 実体が無いもの（削除済み・サブモジュール）とシンボリックリンクは走査しない。
#     リンクを開くと git が持つ内容（リンク先のパス文字列）ではなくリンク先の実体を
#     読んでしまい、判定が別物になるため。リンク先パスに制御文字が入る事態は考えにくい。
#
# バイナリをどう除くか（この検査の一番の勘所）:
#   **git 自身のバイナリ判定は使えない。** git は「先頭 8000 バイトに NUL があればバイナリ」と
#   みなす（git grep -I、diff の "Binary files differ" がこれ）。その判定を使うと、まさに
#   捕まえたい「NUL の混ざったテキストファイル」が真っ先に対象外へ落ちる。
#
#   代わりに 2 段で見る。
#     1 段目: 追跡ファイルを 1 本ずつ grep で走査し、禁止バイトを含むファイルだけを拾う。
#     2 段目: 1 段目に引っかかったものだけを、テキストかバイナリかで判定する。
#
#   2 段目の判定材料は **UTF-8 として解釈できるか**である。NUL も ESC も UTF-8 として妥当な
#   バイト列なので、「NUL の混ざったテキスト」はテキストのまま残る。一方、画像やフォントは
#   実際上どこかに不正なバイト列を含む（PNG の先頭 0x89、JPEG の 0xFF、gzip の 0x8B は
#   いずれもその時点で不正）ため、バイナリとして落ちる。**妥当でないものを不合格にするので
#   はなく、走査から外すだけ**である点で、UTF-8 妥当性の検査とは向きが逆である。
#
#   限界（承知の上で受け入れる）: UTF-8 として妥当なバイナリ形式を追跡すると、それは
#   テキストとして扱われる。逆に UTF-8 でないテキスト（Shift_JIS など）は走査されない。
#   どちらも起きたら、その時点で拡張子による短絡を足すのが素直である。
#
# 速度:
#   1 段目は追跡ファイル 1 本につき grep を 1 回起こす（GNU 専用の -Z を避けて移植性を
#   優先した結果で、1 回の一括走査より遅い）。2 段目はバイナリを大量に追跡すると
#   呼び出し回数がその件数に比例するので、目に見えて遅くなったら拡張子による短絡を
#   1 段目の手前へ足すこと。
#
# 禁止バイトの渡し方:
#   パターンはファイルへ書いて grep -f で読ませる。**NUL は引数として渡せない**（argv は
#   NUL 終端なので、文字列の途中に NUL を置けない）ためで、これが唯一の理由である。
#   PCRE（grep -P）なら \x00 と書けるが、PCRE 付きの grep があることを前提にしたくない。
#   角括弧の範囲指定はロケールの照合順に依存するため LC_ALL=C で固定する
#   （scripts/check-no-secrets.sh が sort/comm で固定しているのと同じ理由）。
#
# 検査が成立していないことを合格にしない:
#   git 管理外での実行、git コマンドの失敗、追跡ファイル 0 件、grep 自体の失敗は、いずれも
#   「制御文字が無い」ことを意味しない。空の出力を「該当なし」と読むと、検査していないのに
#   合格になる。すべて失敗として扱う。
#   加えて、**起動時に検査機構そのものを自己診断する**（NUL を混ぜた入力で必ず当たること、
#   通常の文字で当たらないこと）。パターンの書き損じや grep の仕様差で「何も当たらない
#   検査」になっていた場合、それは常に緑を返すため、赤にならない限り誰も気づけない。
#
# 終了コード:
#   0 = CONTROL_CHARS_PASS
#   1 = CONTROL_CHARS_FAIL（制御文字の混入、または検査が成立しなかった）
set -euo pipefail

# 角括弧の範囲指定（[\000-\010] など）の解釈をバイト順に固定する。
export LC_ALL=C

# 検査はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
# 任意の作業ディレクトリから起動しても結果が不変になるよう、起動時 CWD に依存しない。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

fail() {
  printf '[control-chars] %s\n' "$1" >&2
  echo "CONTROL_CHARS_FAIL"
  exit 1
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/control-chars.XXXXXX")" || { echo "[control-chars] 一時ディレクトリを作成できません。" >&2; echo "CONTROL_CHARS_FAIL"; exit 1; }
trap 'rm -rf "$WORK"' EXIT

PATTERN="$WORK/forbidden.pattern"
TRACKED="$WORK/tracked.z"
TARGETS="$WORK/targets.z"
STAGED_DIR="$WORK/staged"
DIFF_NAMES="$WORK/diff-names.z"
FLAGGED="$WORK/flagged.z"
SUSPECTS="$WORK/suspects.z"
GREP_ERR="$WORK/grep.err"

# ── 禁止バイトのパターン ─────────────────────────────────────────────────────
#
# 8 進で 0x00-0x08 / 0x0B / 0x0C / 0x0E-0x1F / 0x7F。TAB(011) / LF(012) / CR(015) が
# 範囲から外れていることが読み取れるよう、範囲を分けて書く。
printf '[\000-\010\013\014\016-\037\177]\n' > "$PATTERN"

# ── 自己診断 ─────────────────────────────────────────────────────────────────
#
# 両方向を見る。当たること（偽陰性＝常に緑になる壊れ方）と、当たらないこと（偽陽性）。
# grep が早期終了して書き込み側が SIGPIPE で落ちても影響しないよう、標準入力ではなく
# プロセス置換のファイルとして渡す。
if ! grep -q -a -f "$PATTERN" <(printf 'a\000b\n'); then
  fail "自己診断に失敗しました: NUL を含む入力を検出できません。検査が成立していないため失敗させます。"
fi
if grep -q -a -f "$PATTERN" <(printf 'tab\there\tand newline\r\n'); then
  fail "自己診断に失敗しました: TAB / CR / LF だけの入力を誤検出します。検査が成立していないため失敗させます。"
fi

# ── 検査対象の列挙 ───────────────────────────────────────────────────────────

git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || fail "git の作業ツリーではありません。追跡ファイルを列挙できないため失敗させます。"

# 列挙は NUL 区切り。パス名に改行を含むファイルでも 1 レコードのまま崩れずに読める
# （scripts/check-no-secrets.sh と同じ扱い）。
git ls-files -z > "$TRACKED" || fail "git ls-files に失敗しました。追跡ファイルを列挙できません。"

tracked_count=0
target_count=0
skipped_count=0

# 走査できる実体だけを残す。判定は bash の組み込みだけで行うのでプロセスを起こさない。
while IFS= read -r -d '' path; do
  tracked_count=$((tracked_count + 1))
  # シンボリックリンクは走査しない（理由は冒頭「検査対象の決め方」）。
  if [[ -L "$path" ]]; then
    skipped_count=$((skipped_count + 1))
    continue
  fi
  # 通常ファイルでないもの（削除済み・サブモジュールのディレクトリ）は走査対象が無い。
  if [[ ! -f "$path" ]]; then
    skipped_count=$((skipped_count + 1))
    continue
  fi
  target_count=$((target_count + 1))
  printf '%s\0' "$path"
done < "$TRACKED" > "$TARGETS"

# ── 索引側の blob の取り出し ─────────────────────────────────────────────────
#
# 索引と作業ツリーで内容が違うファイルだけを対象にする（同じなら作業ツリーの走査で足りる）。
# 取り出した blob は $STAGED_DIR/<連番> に置き、元のパスは <連番>.label に持つ
# （パス名に改行があっても崩れないよう、ファイルで持つ）。走査は他の対象と同じ経路に流す。
# --literal-pathspecs は、パス名の * や : を git にパターンとして解釈させないため。
staged_count=0
mkdir -p "$STAGED_DIR"

# stage_index_blob <パス> — 索引のそのパスの blob を取り出して走査対象へ加える。
stage_index_blob() {
  local path="$1" entry_file="$WORK/entry.z" entry meta mode rest sha stage staged_file
  git --literal-pathspecs ls-files -s -z -- "$path" > "$entry_file" \
    || fail "git ls-files -s に失敗しました（$path）。索引のエントリを読めません。"
  # 出力は「<モード> <sha> <stage>TAB<パス>」。マージ中の衝突（stage 1-3）は複数行になりうる。
  while IFS= read -r -d '' entry; do
    meta="${entry%%$'\t'*}"
    mode="${meta%% *}"
    rest="${meta#* }"
    sha="${rest%% *}"
    stage="${rest#* }"
    # 通常のファイルの blob だけを読む（理由は冒頭「検査対象の決め方」）。
    [[ "$mode" == "100644" || "$mode" == "100755" ]] || continue
    [[ "$stage" == "0" ]] || continue
    staged_count=$((staged_count + 1))
    staged_file="$STAGED_DIR/$staged_count"
    git cat-file blob "$sha" > "$staged_file" \
      || fail "git cat-file に失敗しました（$path）。索引の blob を読めません。"
    printf '%s (staged)' "$path" > "$staged_file.label"
    printf '%s\0' "$staged_file" >> "$TARGETS"
  done < "$entry_file"
}

git diff --name-only -z > "$DIFF_NAMES" || fail "git diff に失敗しました。索引と作業ツリーの差分を列挙できません。"
while IFS= read -r -d '' path; do
  stage_index_blob "$path"
done < "$DIFF_NAMES"

# assume-unchanged / skip-worktree の印が付いたファイルは、git diff が作業ツリーの変更を
# 列挙しない。だが次のコミットに入る内容は索引の blob なので、差分の有無によらず必ず読む。
# git ls-files -v の先頭の印は、小文字 = assume-unchanged、S / s = skip-worktree。
git ls-files -v -z > "$FLAGGED" || fail "git ls-files -v に失敗しました。印の付いたファイルを列挙できません。"
while IFS= read -r -d '' rec; do
  tag="${rec%% *}"
  case "$tag" in
    [a-zS]) ;;
    *) continue ;;
  esac
  path="${rec#* }"
  # 差分の一覧に既にあるものは二重に読まない。
  already=0
  while IFS= read -r -d '' diffed; do
    if [[ "$diffed" == "$path" ]]; then already=1; break; fi
  done < "$DIFF_NAMES"
  [[ "$already" -eq 0 ]] || continue
  stage_index_blob "$path"
done < "$FLAGGED"

# 報告に出す名前。索引から取り出した一時ファイルは、元のパスに「(staged)」を添えて示す。
display_name() {
  if [[ "$1" == "$STAGED_DIR/"* && -f "$1.label" ]]; then
    cat "$1.label"
  else
    printf '%s' "$1"
  fi
}

[[ "$tracked_count" -gt 0 ]] \
  || fail "追跡ファイルが 1 件もありません。検査していないことと、制御文字が無いことは別なので失敗させます。"
[[ $((target_count + staged_count)) -gt 0 ]] \
  || fail "走査できる追跡ファイルが 1 件もありません（全件が実体なし、またはリンク。索引側の blob も 0 件）。検査が成立していないため失敗させます。"

# ── 1 段目: 禁止バイトを含むファイルを 1 回の走査で拾う ──────────────────────
#
# ファイルごとに grep -q を 1 回ずつ呼ぶ（xargs -0 grep -l -Z の一括走査は使わない）。
#
# **-Z は GNU grep の拡張で、macOS / BSD の grep には無い。** 一括走査は「該当ファイル名を
# NUL 区切りで返させる」ために -Z が要ったが、それ自体は移植性のために採用したはずの
# 手段（#263 系）が GNU 依存を持ち込む本末転倒だった。ここでは $TARGETS が既に NUL 区切りの
# ファイル一覧を持っているため、-Z で教えてもらう必要が無い。1 ファイルずつ read で
# 取り出し、grep には対象を直接渡す（-a のみで足りる。-l / -Z は使わない）。
#
# 費用はファイル数に比例して grep の起動回数が増える（バッチ化していた旧実装より遅い）。
# 目に見えて遅くなったら、xargs -0 grep -l -a -f "$PATTERN" -- （-Z を使わない一括版）
# への切り替えを検討すること。ただし一括版は「suspects の一覧」しか返せず、NUL 区切りで
# 返す手段が -Z 以外に無いため、改行を含むパス名が suspects に混じると 1 レコードとして
# 復元できない。1 ファイルずつ処理する現行方式はこの制約が無い。
grep_error=0
while IFS= read -r -d '' path; do
  path_status=0
  grep -q -a -f "$PATTERN" -- "$path" 2>>"$GREP_ERR" || path_status=$?
  if [[ "$path_status" -eq 0 ]]; then
    printf '%s\0' "$path" >> "$SUSPECTS"
  elif [[ "$path_status" -ne 1 ]]; then
    # 0 = 該当あり（suspect）。1 = 該当なし（正常）。それ以外（2 等）は grep 自体の
    # エラーで、検査が成立していないため失敗させる。ここでは即座に落とさず、
    # 全件を回してから GREP_ERR の中身と合わせて判定する（1 ファイルの失敗で
    # 残りの走査を打ち切らないほうが、他にも壊れたファイルがあれば一度に分かる）。
    grep_error=1
  fi
done < "$TARGETS"

if [[ -s "$GREP_ERR" ]]; then
  printf '[control-chars] 走査中にエラーが出ました。検査が成立していないため失敗させます:\n' >&2
  sed 's/^/[control-chars]     /' "$GREP_ERR" >&2
  echo "CONTROL_CHARS_FAIL"
  exit 1
fi
if [[ "$grep_error" -ne 0 ]]; then
  fail "走査中に grep が異常終了したファイルがあります。検査が成立していないため失敗させます。"
fi

# ── 2 段目: 拾ったものをテキストとバイナリに分ける ───────────────────────────

binary_count=0
violations=0

if [[ -s "$SUSPECTS" ]]; then
  # iconv はここで初めて要る。1 段目が空なら「制御文字は無い」と言い切れるので、
  # 不在を理由に落とすのは実際に判定が必要になったときだけでよい。
  command -v iconv >/dev/null 2>&1 \
    || fail "iconv がありません。テキストとバイナリを判定できないため失敗させます（対処: libc の iconv を導入する）。"

  while IFS= read -r -d '' path; do
    # UTF-8 として解釈できなければバイナリとみなして走査から外す（冒頭の議論を参照）。
    if ! iconv -f UTF-8 -t UTF-8 < "$path" > /dev/null 2>&1; then
      binary_count=$((binary_count + 1))
      continue
    fi

    violations=$((violations + 1))
    hit_lines="$(grep -c -a -f "$PATTERN" -- "$path" || true)"
    printf '[control-chars]   %s（該当 %s 行）\n' "$(display_name "$path")" "$hit_lines" >&2
    # 該当行は cat -v で可視化してから出す。生のまま出すと、端末では**やはり見えない**。
    # 先頭 5 行に絞り、1 行 200 バイトで切る（長い行で対処が画面から流れないように）。
    grep -n -a -f "$PATTERN" -- "$path" 2>/dev/null \
      | head -5 | cat -v | cut -c1-200 | sed 's/^/[control-chars]     /' >&2 || true
  done < "$SUSPECTS"
fi

# ── 結果 ─────────────────────────────────────────────────────────────────────

printf '[control-chars] 検査したパス: 追跡 %s 件 / 走査 %s 件（実体なし・リンク %s 件、バイナリ %s 件）、索引側 %s 件\n' \
  "$tracked_count" "$target_count" "$skipped_count" "$binary_count" "$staged_count"

if [[ "$violations" -gt 0 ]]; then
  printf '[control-chars] 表示されない制御文字を含むファイルを %s 件検出しました。\n' "$violations" >&2
  printf '[control-chars] 上の表記は cat -v によるものです（^@ = NUL、^[ = ESC、^? = DEL）。\n' >&2
  printf '[control-chars] 対処: その文字が値として必要なら、生のバイトではなく言語のエスケープで書く\n' >&2
  printf "[control-chars]       （例: '\\\\0' / \"\\\\x1b\"）。不要な混入であれば取り除く。\n" >&2
  echo "CONTROL_CHARS_FAIL"
  exit 1
fi

echo "CONTROL_CHARS_PASS"
exit 0
TMPL
      ;;
    'scripts/check-deps-installed.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-deps-installed.sh — node_modules が package-lock.json と一致していることの機械照合
#
# 位置づけ:
#   判定はこのスクリプトが持ち、scripts/acceptance.sh は node の節から呼ぶだけ。
#   scripts/check-no-secrets.sh / scripts/check-control-chars.sh と同じ形にそろえる。
#
# なぜ機構で押さえるか:
#   package-lock.json は「入っているべき依存の一覧」の宣言で、node_modules はその実体
#   である。`npm ci` を回さずに反復すると、この 2 つが黙ってずれる。ずれた状態で
#   受け入れ条件を回すと、テストが `Cannot find package '...'` で全滅する。
#
#   **これは自分の変更と無関係な赤で、しかも原因が読み取りにくい。** 偽の赤と同じ
#   ようにゲートへの信頼を削る。CI は毎回 `npm ci` するので緑のままで、**手元でだけ
#   出る。** worktree を使う並列作業ではレーンごとに `npm ci` が要るため、踏む頻度が
#   上がる。
#
#   検査するのは「`npm ci` を実行したか」ではなく「一致しているか」である。
#
# **直さない。落とすだけである。**
#   ゲートの役割は判定であって環境の修復ではない。黙って `npm ci` を走らせると、
#   何が起きたのかが見えないまま結果だけが変わる。加えて `npm ci` は node_modules を
#   丸ごと作り直すため、反復の接地信号が目に見えて遅くなる。対処は人（または
#   エージェント）が明示的に実行する。
#
# マニフェストが無ければスキップする:
#   **通過と同じ信号を出さない。** 「検査していない」と「一致を確認した」は別のこと
#   で、同じ信号にすると読み分けられなくなる。scripts/acceptance.sh も、マニフェストが
#   無い言語はスキップして失敗させない方針で作られている。
#
#   ただし **package.json があるのに周辺が欠けている場合は失敗させる。** そこは
#   「検査が成立しない」であって「対象が無い」ではない。
#
# 何と何を比べるか:
#   package-lock.json（宣言）と node_modules/.package-lock.json（npm が導入時に書く
#   「実際に入れた木」の記録）を比べ、記録にある分だけディレクトリの存在も見る。
#   node_modules 全体は走査しない。
#
#   実測（宣言 300 件・実体 300 件、この開発環境）: 13〜20ms。**ほぼ node の起動費用
#   である**（同じ環境で `node -e ''` が 21ms）。反復のたびに通ることを前提にした値段
#   として測った。**取り込み元の数値は書き写さない。** 環境が違えば変わる。
#
#   4 方向を見る:
#     - 宣言にあって記録に無い   … `npm ci` していない
#     - 版が食い違う             … 別の版のまま残っている
#     - 記録にあって宣言に無い   … 依存を削ったあと `npm ci` していない
#     - 記録にあるが実体が無い   … ディレクトリを消した（退避した）状態、または
#                                    ディレクトリが通常ファイルに置き換わった状態
#
#   optional な依存は宣言にあっても入らないのが正常なので、宣言側から除く（他の
#   プラットフォーム向けの esbuild / workerd などがこれに当たる）。link は
#   workspace への参照で実体の版を持たないため、**宣言側と記録側の両方から**除く。
#
#   **どちらの lockfile も packages を持っていなければ失敗させる。** 空として扱うと、
#   両方が空になって「差分ゼロ＝一致」になり、比較が成立していないのに緑を返す。
#   lockfileVersion 1 は packages を持たないので、この検査は 2 以降を前提にする。
#
# 対象は npm だけである:
#   pnpm / yarn / bun は記録の形式が違う。見ない。
#
# 終了コード:
#   0 = DEPS_PASS（一致）/ DEPS_SKIP（package.json が無い）
#   1 = DEPS_FAIL（ずれている、または検査が成立しなかった）
set -euo pipefail

# 検査はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

fail() {
  printf '[deps] %s\n' "$1" >&2
  echo "DEPS_FAIL"
  exit 1
}

# ── 対象の有無 ───────────────────────────────────────────────────────────────
#
# package.json が無いのは「この構成では対象が無い」であって、異常ではない。
if [ ! -f package.json ]; then
  echo "[deps] package.json がありません。照合の対象が無いため飛ばします。"
  echo "DEPS_SKIP"
  exit 0
fi

# ── ここから先は「対象がある」。欠けていれば検査が成立しない ────────────────
[ -f package-lock.json ] \
  || fail "package-lock.json がありません。宣言が無いため照合できません（'npm install' で生成し、追跡に含めること）。"
[ -d node_modules ] \
  || fail "node_modules がありません。'npm ci' を実行してください。"

HIDDEN="node_modules/.package-lock.json"
[ -f "$HIDDEN" ] \
  || fail "$HIDDEN がありません（npm が導入時に書く記録）。node_modules が npm 以外の手段で作られたか壊れています。'npm ci' を実行してください。"

command -v node >/dev/null 2>&1 \
  || fail "node が見つかりません。Node.js を導入してください。"

# ── 照合 ─────────────────────────────────────────────────────────────────────
#
# 比較そのものは node で行う。JSON を正しく読む道具が要り、node はこの検査の対象
# （Node プロジェクト）に必ず存在するため、新しい依存を増やさずに済む。
#
# 差分は先頭 10 件だけ出す。全件出しても取るべき行動（`npm ci`）は変わらず、大量の
# 行で「対処」が画面から流れると読めない赤になる。
if ! diff_report="$(node - <<'JS'
const fs = require('fs');
const read = (p) => JSON.parse(fs.readFileSync(p, 'utf8'));

// `|| {}` で受けない。**packages を持たない文書を空の宣言として扱うと、両方が空に
// なって「差分ゼロ＝一致」になる。** 比較が一度も成立していないのに緑を返す経路で、
// 検査が成立しないことを合格にしないという方針に反する（実測で踏んだ）。
//
// lockfileVersion 1 は packages を持たない（dependencies だけ）。この検査は 2 以降を
// 前提にする。1 のまま使うプロジェクトは `npm install` で作り直すこと。
const packagesOf = (doc, path) => {
  const pkgs = doc.packages;
  if (pkgs === null || typeof pkgs !== 'object' || Array.isArray(pkgs)) {
    throw new Error(`${path} に packages がありません（lockfileVersion 2 以降が必要です）`);
  }
  return pkgs;
};

const declared = packagesOf(read('package-lock.json'), 'package-lock.json');
const installed = packagesOf(read('node_modules/.package-lock.json'), 'node_modules/.package-lock.json');
const problems = [];

for (const [path, entry] of Object.entries(declared)) {
  // "" はルート（package.json 自身）で、導入記録側には現れない。
  if (path === '') continue;
  // optional は「入らないのが正常」な経路がある（他プラットフォーム向けの依存）。
  if (entry.optional) continue;
  // link はワークスペースへの参照で、実体の版を持たない。
  if (entry.link) continue;
  const got = installed[path];
  if (!got) {
    problems.push(`未導入: ${path}@${entry.version ?? '(版不明)'}`);
    continue;
  }
  if (entry.version && got.version !== entry.version) {
    problems.push(`版ちがい: ${path} 宣言=${entry.version} 導入=${got.version}`);
  }
}

for (const [path, entry] of Object.entries(installed)) {
  // ルートを表す空文字キーは、実測した npm では記録側へ書かれない。**書かれない
  // ことを前提にしない。** 将来の版が書くようになると fs.existsSync('') が false を
  // 返すため、正常な状態が毎回「実体が無い」になる。1 行のガードで版への依存を外す。
  if (path === '') continue;
  // **記録側でも link を外す。** 宣言側だけで外すと、workspace への参照が実体の
  // 確認まで到達して「実体が無い」と報告される。除外の契約は両側で同じにする。
  if (entry.link) continue;
  if (!(path in declared)) {
    problems.push(`宣言に無い: ${path}@${entry.version ?? '(版不明)'}`);
    continue;
  }
  // 記録にあるものが実体として置かれていることも見る。記録だけを信じると、
  // ディレクトリを消した（退避した）状態を「一致している」と報告してしまう。
  //
  // **existsSync では足りない。通常ファイルでも真になる。** ディレクトリが 1 バイトの
  // ファイルに置き換わった壊れ方を「一致」として通していた（実測で踏んだ）。
  // statSync はシンボリックリンクを辿るので、ディレクトリへのリンクは通る。
  let isDir = false;
  try {
    isDir = fs.statSync(path).isDirectory();
  } catch {
    isDir = false;
  }
  if (!isDir) {
    problems.push(`実体が無い: ${path}@${entry.version ?? '(版不明)'}`);
  }
}

if (problems.length === 0) process.exit(0);
console.log(String(problems.length));
for (const line of problems.slice(0, 10)) console.log(line);
if (problems.length > 10) console.log(`... 他 ${problems.length - 10} 件`);
process.exit(1);
JS
)"; then
  # node 自身が落ちた場合（JSON が壊れている等）も、ここへ来る。
  #
  # **node の標準エラーは捕捉していない**（`2>&1` を付けていない）ので diff_report は
  # 空になり、下の分岐が読めるメッセージを出す。標準エラーを混ぜると、スタックの
  # 1 行目を件数として表示してしまう。**足さない理由をここへ残す。**
  if [ -z "$diff_report" ]; then
    printf '[deps] ---- 上は node の出力 ----\n' >&2
    fail "package-lock.json / $HIDDEN を読めませんでした（JSON が壊れているか、packages を持っていません）。上の node の出力に理由があります。lockfileVersion 1 のままなら 'npm install' で作り直し、それ以外は 'npm ci' を実行してください。"
  fi

  # 先頭行が件数（数字）でなければ、想定外の出力である。**件数として表示しない。**
  first_line="$(printf '%s\n' "$diff_report" | sed -n 1p)"
  case "$first_line" in
    '' | *[!0-9]* )
      printf '[deps] 依存の照合が想定外の出力を返しました。そのまま出します:\n' >&2
      printf '%s\n' "$diff_report" | sed 's/^/[deps]     /' >&2
      echo "DEPS_FAIL"
      exit 1
      ;;
  esac

  printf '[deps] node_modules が package-lock.json とずれています（差分 %s 件）:\n' "$first_line" >&2
  printf '%s\n' "$diff_report" | sed -n '2,$p' | sed 's/^/[deps]     /' >&2
  printf "[deps] 対処: npm ci\n" >&2
  printf '[deps] このゲートは自動で直しません（判定と修復を混ぜると、何が起きたのかが見えなくなるため）。\n' >&2
  echo "DEPS_FAIL"
  exit 1
fi

echo "[deps] package-lock.json と node_modules の記録が一致しています。"
echo "DEPS_PASS"
exit 0
TMPL
      ;;
    'scripts/check-doc-links.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-doc-links.sh — 追跡している Markdown の相対リンクが、追跡対象として実在
# することを機械で検査する
#
# 位置づけ:
#   判定はこのスクリプトが持ち、scripts/acceptance.sh は呼ぶだけ。生成時の雛形の
#   acceptance.sh はこれを呼ぶ。既存の出力先は acceptance.sh がプロジェクトの
#   所有物なので、プロジェクト側で配線する（doctor.sh が未配線を WARN で知らせる）。
#   scripts/check-control-chars.sh / scripts/check-table-breaks.sh と同じ形にそろえる。
#
# なぜ機構で押さえるか:
#   リンク切れは**読んでも気づけない**。文書は正しく見え、リンクを押した人だけが
#   404 に当たる。該当行を出して目視しても気づけないことが多く、判定は完全に
#   決定的なので、`.ai-playbook/shared-ai-rules.md` 12 章「呼びかけで担保しない」に
#   照らして機構へ移せる。
#
# 何を見るか:
#   追跡された `*.md` の中の **相対リンク** が、**追跡対象として実在する**こと。
#   対象の形は `](...)` で、画像（`![alt](path)`）も同じ綴りなので一緒に見る。
#
#   「追跡対象として実在する」の判定に、作業ツリーの有無（test -e）を使わない。
#   判定の母集合は `git ls-files` の集合から、`git ls-files --deleted`（作業ツリーで
#   消してまだステージしていないもの）を除いたものとする。除いたファイルは、走査の
#   対象からも、リンク先の集合からも外し、件数として報告する（消した文書へのリンクは
#   壊れたリンクになる）。作業ツリーの有無を test -e で見ないので、sparse-checkout や
#   skip-worktree で置いていないだけのファイルは、追跡対象として実在する扱いのまま
#   である。壊れたシンボリックリンクも `--deleted` に出ないので、従来どおり走査に
#   進めて失敗させる。追跡していないファイルを数えない意図は変えない。
#   **配布されるのは追跡ファイルだけ**なので、ローカルにだけある生成物や無視
#   されたファイルへのリンクは、手元では開けても配布された文書では 404 になる。
#   判定は `git ls-files` から作った集合への所属で行う（ディレクトリは、追跡
#   ファイルの祖先として集合へ入れる。`[src/](src/)` のような形も実在しうる）。
#
#   パスは正規化してから突き合わせる（`.` と `..` を畳む）。畳んだ結果が
#   **リポジトリの外へ出るリンクは不合格**とする。手元の絶対パスの都合で通って
#   しまい、配布側では必ず壊れる。
#
# 何を見ないか（この検査が見ていると誤解しないために明記する）:
#   - **スキーム付きリンクの到達性と妥当性**。**種類を列挙せず、スキームの綴りで
#     一律に外す**（英字で始まり、英数と + . - が続き、コロンで終わる形。
#     CommonMark の定義）。http / https / mailto だけを挙げると、tel: / ftp: /
#     data: のようなスキームが相対パスとして扱われ、書いてもいないパスについて
#     「存在しない」と誤って報告する。到達性を見たいならネットワークが要るので、
#     外部層の検査として別に足す。
#   - **プロトコル相対**（`//host/path`）も外す。
#   - **アンカーの実在**（`#見出し` / `#L160`）。`#` 以降は落としてからパスを見る。
#     見出しの照合には Markdown の見出し→アンカー変換の再実装が要り、日本語
#     見出しでは規則が処理系に依存する。行番号アンカー（`#L160`）は対象ファイルの
#     行数に依存し、追随しない写しを増やす。
#   - **インラインコード（`` ` `` で囲まれた範囲）の除外**。**意図的に剥がさない。**
#     剥がす実装は「2 つのコードスパンの間にある実在のリンク」を取り落とす。
#     **偽の緑（実在するリンクを検査対象から外す）より、偽の赤（コード例の中の
#     リンク表記を拾う）のほうが害が小さい。**
#   - **参照形式リンク**（`[text][ref]` と `[ref]: path`）。
#   - **角括弧で囲む形**（`](<path with space>)`）と **URL エンコード**（`%20`）。
#
#   **ルート絶対のリンク（`](/docs/x.md)`）は、見ないのではなく不合格にする。**
#   解決規則が処理系で揺れる（レンダラと手元のエディタで一致しないことがある）ため、
#   使わないことにして綴りを直す側へ倒す。**素通しにはできない**——文書のディレクトリと
#   連結してから畳むと `docs//docs/x.md` → `docs/docs/x.md` のように、書いてもいない
#   パスについて「存在しない」と誤って報告する。
#
# コードフェンスの扱い:
#   フェンスの内側は見ない。コード例に書かれたリンク表記を拾うと、直しようのない
#   赤が出る。
#
#   **2 種類の印を両方見る**（``` と `~~~`）。片方だけだと、見ていない側の印の中の
#   リンクを実在のリンクとして拾ってしまう。
#
#   **切り替えは行の先頭の空白を許して見る**——字下げされたフェンスがありうる
#   （箇条の中のコード）ので、行頭固定だと切り替えを取りこぼす。
#
#   **開いたときの印と同じ種類でだけ閉じる。数の偶奇では見ない。** 一方の印の中に
#   もう一方の印を書く形（フェンスそのものの説明）があると、偶奇では状態が反転する。
#
#   **終端でまだ開いているファイルは不合格にする。** 開いたまま閉じていないと、
#   そこからファイル末尾までが「コードの中」として検査から外れる。**それは
#   偽の緑である。** Markdown としても壊れているので、直すべき側も明確である。
#
# 除外の渡し方:
#   利用側がリンクを検査したくない文書（取り込んだ外部文書など）を持つ場合、
#   環境変数 `DOC_LINKS_EXCLUDE` へリポジトリルートからの相対パスのプレフィックスを
#   コロン区切りで渡す（既定は空＝何も除外しない）。一致した追跡 md はスキャン
#   そのものを行わない（その md が持つリンクは検査対象にならない）。
#
#     DOC_LINKS_EXCLUDE="vendor/docs:third_party/readme.md" bash scripts/check-doc-links.sh
#
#   除外は「スキャンする側（リンク元の文書）」にだけ効く。**リンクの行き先が
#   除外パスの中にあっても、行き先としての実在判定（追跡ファイルの集合）には
#   影響しない。** 除外していない文書からそこへのリンクは、従来どおり実在を要求する。
#
#   個人所有・組織所有、macOS・Linux のいずれでも、環境変数という setting-free な
#   経路だけで上書きできるため、追加の設定ファイルや OS 判定を要らない。
#
# 検査が成立していないことを合格にしない:
#   git 管理外での実行、git コマンドの失敗、追跡ファイル 0 件、awk の失敗は
#   いずれも「リンクが壊れていない」ことを意味しない。すべて失敗として扱う。
#
#   一方、**追跡している Markdown が 1 件も無い場合（除外設定で全件を除いた
#   場合を含む）は、失敗させない。** 配布直後のプロジェクト（`--with-playbook`
#   を選ばない既定構成は Markdown を 1 本も生成しない）はこの状態に日常的に
#   なる。「検査対象が無い」ことと「リンクが壊れていない」ことは両立するので、
#   ここでダミーの文書を足す以外に直しようが無い検査にはしない。
#
#   判定の要であるフェンス追跡・抽出器が壊れるリグレッションは、プロジェクトの
#   実体に Markdown が実在するかどうかとは別に、**起動時の自己診断**（壊れた
#   リンクを必ず当てること、正しいリンクを誤検出しないこと、フェンスの内側を
#   拾わないこと、閉じていないフェンスを検出すること、スキーム付きリンクを
#   相対パスとして扱わないこと）が独立に検出する。書き損じで「何も当たらない
#   検査」になっていた場合、それは常に緑を返すため、赤にならない限り誰も
#   気づけない。
#
# 使い方:
#   bash scripts/check-doc-links.sh
#   DOC_LINKS_EXCLUDE="vendor/docs" bash scripts/check-doc-links.sh
#
# 終了コード:
#   0 = DOC_LINKS_PASS
#   1 = DOC_LINKS_FAIL（リンク切れ、または検査が成立しなかった）
#
# **GNU 拡張を使わない**（macOS / bash 3.2 でも動かす。scripts/check-shell-portability.sh
# の対象）。awk は POSIX の範囲に収める（gensub 等を使わない）。
set -euo pipefail

# 角括弧の範囲指定と sort/comm の照合順をバイト順に固定する
# （scripts/check-control-chars.sh が sort/comm で固定しているのと同じ理由）。
export LC_ALL=C

# 検査はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
# 任意の作業ディレクトリから起動しても結果が不変になるよう、起動時 CWD に依存しない。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

fail() {
  printf '[doc-links] %s\n' "$1" >&2
  echo "DOC_LINKS_FAIL"
  exit 1
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/doc-links.XXXXXX")" \
  || { echo "[doc-links] 一時ディレクトリを作成できません。" >&2; echo "DOC_LINKS_FAIL"; exit 1; }
trap 'rm -rf "$WORK"' EXIT

EXTRACT="$WORK/extract.awk"
ALLOWED="$WORK/allowed"
TRACKED="$WORK/tracked.z"
ABSENT="$WORK/absent.z"
MD_LIST="$WORK/md.z"
TARGETS="$WORK/targets"
WANTED="$WORK/wanted"
MISSING="$WORK/missing"

# ── 抽出器 ───────────────────────────────────────────────────────────────────
#
# 1 ファイルを読み、検査対象の相対リンクを「種別<TAB>...」の形で出す。
# フェンスの内側は読み飛ばし、フェンス行の不均衡（閉じ忘れ）も報告する。
#
#   L<TAB>正規化パス<TAB>ファイル:行<TAB>元の綴り   … 検査すべきリンク
#   E<TAB>ファイル:行<TAB>元の綴り                  … リポジトリの外へ出るリンク
#   A<TAB>ファイル:行<TAB>元の綴り                  … ルート絶対のリンク
#   U<TAB>ファイル<TAB>フェンス行数                 … フェンスが不均衡
cat > "$EXTRACT" <<'AWK'
function normalize(p,   parts, n, out, m, i, s) {
  n = split(p, parts, "/")
  m = 0
  for (i = 1; i <= n; i++) {
    if (parts[i] == "" || parts[i] == ".") continue
    if (parts[i] == "..") {
      if (m > 0) { m-- } else { return "\001ESCAPE" }
      continue
    }
    m++
    out[m] = parts[i]
  }
  s = ""
  for (i = 1; i <= m; i++) s = (s == "") ? out[i] : s "/" out[i]
  return s
}
BEGIN { infence = 0; fmark = ""; flen = 0; fline = 0 }
# フェンスはマーカーの種類（``` / ~~~）まで見て、開いたときと同じ種類でだけ閉じる
# （数の偶奇では見ない。一方の中にもう一方を書く形があると偶奇では状態が反転する）。
# 閉じるのは CommonMark どおり、**開きと同じ文字で、開き以上の長さを持ち、後ろに
# 空白しか無い**行だけである（#439）。種類だけで見ると、4 連のフェンスの中に書いた
# ``` や ```sh の例でフェンスが早く閉じ、続くコードの中のリンクを検査してしまう。
/^[[:space:]]*(```|~~~)/ {
  fl = $0
  sub(/^[[:space:]]*/, "", fl)
  mk = substr(fl, 1, 1)
  match(fl, (mk == "`") ? "^`+" : "^~+")
  ml = RLENGTH
  if (!infence) { infence = 1; fmark = mk; flen = ml; fline = FNR; next }
  if (mk == fmark && ml >= flen && substr(fl, ml + 1) ~ /^[[:space:]]*$/) {
    infence = 0; fmark = ""; flen = 0; next
  }
  next
}
infence { next }
{
  line = $0
  while (match(line, /\]\(/)) {
    # `](` の後ろから括弧の深さを数え、対応する `)` までを 1 つのリンク先とする
    # （`[a](docs/foo(bar).md)` を `docs/foo(bar` で切らない）。対応する `)` が
    # 行内に無ければ、従来どおり最初の `)` で切る（括弧の数え方で、変更前より
    # 検査を漏らさないため）。タイトル（空白の後の "..." / '...'）と `<...>` の
    # 中の括弧、およびバックスラッシュでエスケープした文字は数えない
    # （`[a](x.md "T (")` や `[a](x.md "T \" (")` を検査から漏らさない）。
    # リンク先は空白を含まないので、空白の後に続いてよいのは空白・タイトル・
    # 閉じ括弧だけとする。それ以外が来たら正しいリンクではないとみなし、従来
    # どおりに切る（`[a](x(y) [b](gone.md) )` の後ろのリンクを漏らさない）。
    rest = substr(line, RSTART + 2)
    depth = 1
    endpos = 0
    quote = ""
    prev = ""
    spaced = 0
    rlen = length(rest)
    for (ci = 1; ci <= rlen; ci++) {
      ch = substr(rest, ci, 1)
      if (ch == "\\") { ci++; prev = ""; continue }
      if (quote != "") { if (ch == quote) quote = "" }
      else if (ch == " " || ch == "\t") { if (depth > 1) break; spaced = 1 }
      else if (depth == 1 && (ch == "\"" || ch == "'") && spaced) quote = ch
      else if (ch == "<" && depth == 1 && prev == "") quote = ">"
      else if (ch == ")") { depth--; if (depth == 0) { endpos = ci; break } }
      else if (spaced) break
      else if (ch == "(") depth++
      prev = ch
    }
    if (endpos == 0) {
      endpos = index(rest, ")")
      if (endpos == 0) { line = rest; continue }
    }
    raw = substr(rest, 1, endpos - 1)
    line = substr(rest, endpos + 1)
    t = raw
    # リンク先とタイトルを分ける（`[a](path "title")` / `[a](path 'title')`）。
    # CommonMark では、リンク先は空白を含まないか `<...>` で囲む。囲みがあれば
    # その中身を、無ければ最初の空白の手前までをリンク先とする。
    sub(/^[ \t]+/, "", t)
    if (substr(t, 1, 1) == "<") {
      if (match(t, />/)) { t = substr(t, 2, RSTART - 2) }
    } else if (match(t, /[ \t]/)) {
      t = substr(t, 1, RSTART - 1)
    }
    # スキーム付きは種類を列挙せずに弾く（CommonMark のスキームの綴り: 英字で
    # 始まり、英数と + . - が続き、コロンで終わる）。ファイルへの相対リンクでは
    # ないため、相対パスとして誤って扱わない。
    if (t ~ /^[A-Za-z][A-Za-z0-9+.-]*:/) continue
    if (t ~ /^\/\//) continue
    # ルート絶対（`/docs/x.md`）は、畳む前に弾く。DIR と連結してから畳むと
    # `docs//docs/x.md` → `docs/docs/x.md` になり、書いてもいないパスについて
    # 「存在しない」と報告してしまう。素通しにはできない。
    if (t ~ /^\//) {
      printf "A\t%s:%d\t%s\n", FILE, FNR, raw
      continue
    }
    if (t ~ /^#/) continue
    sub(/#.*$/, "", t)
    if (t == "") continue
    joined = (DIR == ".") ? t : DIR "/" t
    norm = normalize(joined)
    if (norm == "\001ESCAPE") {
      printf "E\t%s:%d\t%s\n", FILE, FNR, raw
      continue
    }
    # 畳んだ結果が空になるのは「リポジトリのルートそのもの」を指す場合だけ
    # （ルート直下の md に `](.)` と書いた形）。ルートは常に在るので、外へ
    # 出たのとは区別して素通しする。
    if (norm == "") continue
    printf "L\t%s\t%s:%d\t%s\n", norm, FILE, FNR, raw
  }
}
END {
  # 偶奇ではなく「終端でまだ開いているか」で見る。開いた行番号を出して、
  # 直す場所を名指しする。
  if (infence) printf "U\t%s\t%d\t%s\n", FILE, fline, fmark
}
AWK

# ── 自己診断 ─────────────────────────────────────────────────────────────────
#
# 3 方向を見る。当たること（偽陰性＝常に緑になる壊れ方）、当たらないこと
# （偽陽性）、フェンスの内側を拾わないこと（直しようのない赤）。
selftest="$WORK/selftest.md"
printf '%s\n' \
  '[ok](present.md)' \
  '```' \
  '[fenced-bt](nope-in-bt-fence.md)' \
  '```' \
  '~~~' \
  'これは ``` を含む説明' \
  '[fenced-tilde](nope-in-tilde-fence.md)' \
  '~~~' \
  '[scheme](tel:+810000000000)' \
  '[gone](absent.md)' \
  > "$selftest"
diag="$(awk -v DIR="." -v FILE="selftest.md" -f "$EXTRACT" "$selftest")" \
  || fail "自己診断で抽出器が異常終了しました。検査が成立していないため失敗させます。"

printf '%s\n' "$diag" | grep "^L	absent.md	" >/dev/null \
  || fail "自己診断に失敗しました: 壊れたリンクを抽出できません。検査が成立していないため失敗させます。"
printf '%s\n' "$diag" | grep "^L	present.md	" >/dev/null \
  || fail "自己診断に失敗しました: 正常なリンクを抽出できません。検査が成立していないため失敗させます。"
if printf '%s\n' "$diag" | grep "nope-in-bt-fence.md" >/dev/null; then
  fail "自己診断に失敗しました: 3 連バッククォートのフェンスの内側を拾っています。検査が成立していないため失敗させます。"
fi
if printf '%s\n' "$diag" | grep "nope-in-tilde-fence.md" >/dev/null; then
  fail "自己診断に失敗しました: ~~~ のフェンスの内側を拾っています。検査が成立していないため失敗させます。"
fi
if printf '%s\n' "$diag" | grep "tel:" >/dev/null; then
  fail "自己診断に失敗しました: スキーム付きのリンクを相対パスとして扱っています。検査が成立していないため失敗させます。"
fi
if printf '%s\n' "$diag" | grep "^U	" >/dev/null; then
  fail "自己診断に失敗しました: 閉じているフェンスを未閉と判定しています。検査が成立していないため失敗させます。"
fi

unclosed_test="$WORK/selftest-unclosed.md"
printf '%s\n' '```' '[in-open-fence](nope.md)' > "$unclosed_test"
diag_unclosed="$(awk -v DIR="." -v FILE="selftest-unclosed.md" -f "$EXTRACT" "$unclosed_test")" \
  || fail "自己診断で抽出器が異常終了しました。検査が成立していないため失敗させます。"
printf '%s\n' "$diag_unclosed" | grep "^U	" >/dev/null \
  || fail "自己診断に失敗しました: 閉じていないフェンスを検出できません。検査が成立していないため失敗させます。"

# ── 追跡対象の集合を作る ─────────────────────────────────────────────────────
#
# 追跡ファイルそのものと、その祖先ディレクトリ全部を入れる。ディレクトリは git の
# 追跡単位ではないので、祖先として足さないと `[src/](src/)` の形が落ちる。
git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || fail "git の作業ツリーではありません。追跡ファイルを列挙できないため失敗させます。"

git ls-files -z > "$TRACKED" \
  || fail "git ls-files に失敗しました。追跡ファイルを列挙できません。"

# 件数はループの外で数える。NUL は 1 レコード 1 個なので、その個数がそのまま
# 件数になる（改行を含むパス名でも崩れない）。
tracked_count="$(tr -cd '\000' < "$TRACKED" | wc -c | tr -d ' ')"
tracked_count="${tracked_count:-0}"

[ "$tracked_count" -gt 0 ] \
  || fail "追跡ファイルが 1 件もありません。検査していないことと、リンクが壊れていないことは別なので失敗させます。"

# 作業ツリーで消してまだステージしていないもの（--deleted）は集合から外す。
# test -e では見ない（sparse-checkout / skip-worktree で置いていないだけのファイルを
# 消したものと誤認しないため。壊れたシンボリックリンクも --deleted には出ない）。
git ls-files -z --deleted > "$ABSENT" \
  || fail "git ls-files --deleted に失敗しました。作業ツリーで消したファイルを列挙できません。"
absent_count="$(tr -cd '\000' < "$ABSENT" | wc -c | tr -d ' ')"
absent_count="${absent_count:-0}"
NL=$'\n'
# パスの中の \ と改行を書き換える（\ → \\、改行 → \n）。改行区切りの文字列で集合を持つので、
# 書き換えないと、改行を含む名前（例: `x<改行>foo.md<改行>y`）が、実在する別のパス（`foo.md`）を
# 消したものに見せてしまう。比べる側も同じ規則で書き換える。
esc_path() {
  local s="${1//\\/\\\\}"
  printf '%s' "${s//$NL/\\n}"
}
absent_nl=""
if [ "$absent_count" -gt 0 ]; then
  # 所属判定を bash の組み込みだけで行うため、書き換えたパスを改行区切りの文字列にして持つ。
  while IFS= read -r -d '' path; do
    absent_nl="$absent_nl$NL$(esc_path "$path")"
  done < "$ABSENT"
fi

# 消した（--deleted の）パスか。判定をここ 1 か所にする。
is_absent() {
  [ -n "$absent_nl" ] || return 1
  case "$absent_nl$NL" in
    *"$NL$(esc_path "$1")$NL"*) return 0 ;;
  esac
  return 1
}

# 祖先はシェルの文字列操作だけで削る（dirname を 1 件ごとに呼ぶとプロセスが
# 追跡件数 × 階層ぶん起きるため）。
while IFS= read -r -d '' path; do
  is_absent "$path" && continue
  printf '%s\n' "$path"
  dir="$path"
  while [ "$dir" != "${dir%/*}" ]; do
    dir="${dir%/*}"
    [ -n "$dir" ] && printf '%s\n' "$dir"
  done
done < "$TRACKED" | sort -u > "$ALLOWED"

# ── 除外設定 ─────────────────────────────────────────────────────────────────
#
# DOC_LINKS_EXCLUDE はコロン区切りのパスプレフィックス（既定は空）。一致した
# 追跡 md はスキャン対象から外す（`$HERE` から読む .env 等の設定ファイルは
# 経由しない。環境変数という 1 経路に絞ることで、個人/組織・OS の違いに関わらず
# 同じ渡し方で上書きできる）。
is_excluded() {
  local md="$1" prefix
  [ -n "${DOC_LINKS_EXCLUDE:-}" ] || return 1
  local IFS=:
  for prefix in $DOC_LINKS_EXCLUDE; do
    # 末尾のスラッシュは畳む（`vendor/docs/` と書いても `vendor/docs` と同じに扱う）。
    # 畳まないと `vendor/docs//*` になり、どの追跡パスにも一致しない。
    prefix="${prefix%/}"
    [ -n "$prefix" ] || continue
    case "$md" in
      "$prefix"|"$prefix"/*) return 0 ;;
    esac
  done
  return 1
}

# ── 追跡 md から抽出する ─────────────────────────────────────────────────────
#
# 一時ファイルへ列挙してから読む。`done < <(git ls-files ...)` のようにプロセス
# 置換へ直接つなぐと、bash はプロセス置換内のコマンドの終了コードを呼び出し元へ
# 伝播しない（set -e でも捕まらない）。git ls-files が異常終了しても md_count が
# 0 のまま次段へ進み、「対象が無いので合格」という正当な経路と区別が付かなくなる。
git ls-files -z '*.md' > "$MD_LIST" \
  || fail "git ls-files に失敗しました。対象文書を列挙できません。"

md_count=0
excluded_count=0
unplaced_count=0
: > "$TARGETS"
while IFS= read -r -d '' md; do
  # 作業ツリーで消した（--deleted の）ものは走査しない。件数は追跡全体で数え済み。
  if is_absent "$md"; then
    continue
  fi
  # sparse-checkout / skip-worktree で置いていない追跡 md は、リンク先としては実在する
  # 扱いのまま、読めないので走査だけ飛ばす（awk が開けず止まるのを避ける）。黙って
  # 検査を弱めないよう、飛ばした件数を集計の行に出す。
  if [ ! -e "$md" ] && [ ! -L "$md" ]; then
    unplaced_count=$((unplaced_count + 1))
    continue
  fi
  if is_excluded "$md"; then
    excluded_count=$((excluded_count + 1))
    continue
  fi
  # 共通規範から生成した Claude Code 用の規則（.claude/rules/ai-playbook*.md）は走査しない。
  # 本文は正本 .ai-playbook/shared-ai-rules.md の行をそのまま写したもので、相対リンクは
  # .ai-playbook/ からの相対のまま残っている（ここからの相対では解決できない）。同じリンクは
  # 正本が持ち、正本は走査されるので、見落としは生まれない。生成物かどうかは、先頭に付く
  # 断りの行で見分ける（名前だけでは、手で書いた同名の規則まで外れる）。
  case "$md" in
    .claude/rules/ai-playbook*.md)
      # 外すのは、frontmatter（あれば）の直後が、生成器が出す断りの行そのままで、かつ、
      # 断りの後の本文の空でない各行が、断りに書かれた正本（リポジトリのルートから読む）に含まれる
      # ときだけ（正本から写した行だけのとき）。手で壊れたリンクを足した生成物、正本が読めない
      # 生成物は、通常どおり走査する。
      # 断りの行は「文面を固定して」照合する（読み飛ばす行数を固定するだけでは、断りの位置に
      # 差し込んだ行も通ってしまうため）。1 行目と 2 行目は生成器の文面と完全に一致する行、
      # 3 行目（親の見出し）は、あれば「> 親の見出し: 「」で始まり「」の一部」で終わり、リンクの書式
      # （「](」「<http」「[...]:」の参照定義）を含まない行だけを読み飛ばす。これ以外の「> 」の行は
      # 本文として正本と照合する。照合の前に、各行の行末の CR を落とす（CRLF の生成物も除外するため）。
      # ここの文面は生成器（bootstrap.sh の --render-claude-rules）の写しで、変えるときは
      # 生成器と、この照合の両方を直す。食い違うと、生成器の出力が除外されなくなり、
      # 試験（作り直したままの生成物がすべて除外される）が落ちる。
      # バッククォートは正規表現の中の文字そのもの（コマンド置換ではない）。単引用符の中なので意図どおり。
      # shellcheck disable=SC2016
      gen_src="$(sed -n 's/^> 生成物: 正本 `\([^`]*\)`.*/\1/p' "$md" | sed -n '1p')"
      case "$gen_src" in
        ""|/*|..|../*|*/../*|*/..) gen_src="" ;;
      esac
      # shellcheck disable=SC2016
      if [ -n "$gen_src" ] && [ -f "$gen_src" ] && GSRC="$gen_src" awk 'BEGIN { st = 0; bad = 0
                n1 = "> 生成物: 正本 `" ENVIRON["GSRC"] "` から生成したものです。編集は正本へ行ってください（ここを直しても、作り直しで消えます）。"
                n2 = "> 本文の相対リンクは、このファイルからではなく `.ai-playbook/` からの相対です。"
                pl = "> 親の見出し: 「"; ps = "」の一部" }
              { sub(/\r$/, "") }
              FILENAME == ARGV[1] { src[$0] = 1
                                    if ($0 ~ /^#/) { h = $0; sub(/^#+[ \t]*/, "", h); sub(/[ \t]+$/, "", h); hd[h] = 1 }
                                    next }
              FNR == 1 && $0 == "---" { fm = 1; next }
              fm { if ($0 == "---") fm = 0; next }
              st == 0 { if ($0 ~ /^[ \t\r]*$/) next
                        if ($0 == n1) { st = 1; next }
                        bad = 1; exit }
              st == 1 { if ($0 == n2) { st = 2; next }
                        bad = 1; exit }
              st == 2 { st = 3
                        if (substr($0, 1, length(pl)) == pl && length($0) >= length(pl) + length(ps) \
                            && substr($0, length($0) - length(ps) + 1) == ps) {
                          if (index($0, "](") == 0 && index($0, "<http") == 0 && $0 !~ /\[[^]]*\]:/) next
                          # リンクの書式を含むときは、見出しがそのまま正本の見出しと一致する場合に限る
                          # （正本の見出しにリンクがあると、生成器の出した行もリンクの書式を含むため）。
                          r = substr($0, length(pl) + 1, length($0) - length(pl) - length(ps))
                          m = split(r, parts, "」「")
                          ok = 1
                          for (k = 1; k <= m; k++) if (!(parts[k] in hd)) ok = 0
                          if (ok) next
                        } }
              st == 3 { if ($0 !~ /^[ \t\r]*$/ && !($0 in src)) { bad = 1; exit } }
              END { exit (st == 3 && !bad) ? 0 : 1 }' "$gen_src" "$md"; then
        excluded_count=$((excluded_count + 1))
        continue
      fi
      ;;
  esac
  md_count=$((md_count + 1))
  case "$md" in
    */*) mdir="${md%/*}" ;;
    *)   mdir="." ;;
  esac
  awk -v DIR="$mdir" -v FILE="$md" -f "$EXTRACT" "$md" >> "$TARGETS" \
    || fail "抽出が異常終了しました: $md。検査が成立していないため失敗させます。"
done < "$MD_LIST"

# 追跡された Markdown が 1 件も無い（または設定ですべて除外した）場合は、
# 失敗させない。配布直後のプロジェクト（`--with-playbook` を選ばない既定構成は
# Markdown を 1 本も生成しない）に、文書が無いことを理由に赤を強いると、
# ダミーの文書を足す以外に直しようが無い検査になる。「対象が無い」ことと
# 「リンクが壊れていない」ことは両立する。
#
# 判定の要であるフェンス追跡や抽出器が壊れて全件を見落とす形のリグレッションは、
# プロジェクトの実体に Markdown が実在するかどうかとは別に、起動時の自己診断
# （合成した入力で壊れたリンクを必ず検出できることを毎回確かめる）が独立に検出する。
if [ "$md_count" -eq 0 ]; then
  printf '[doc-links] 検査対象の Markdown がありません（除外 %s 件、実体なし %s 件、作業ツリーに置いていない md %s 件）。検証対象が無いため合格として扱います。\n' \
    "$excluded_count" "$absent_count" "$unplaced_count"
  echo "DOC_LINKS_PASS"
  exit 0
fi

# ── フェンスの不均衡 ─────────────────────────────────────────────────────────
if grep -q '^U	' "$TARGETS"; then
  printf '[doc-links] 閉じていないコードフェンスがあります。\n' >&2
  grep '^U	' "$TARGETS" | while IFS="$(printf '\t')" read -r _ f ln mk; do
    printf '[doc-links]   %s:%s で開いたフェンス（%s）が閉じていません\n' "$f" "$ln" "$mk" >&2
  done
  printf '[doc-links] 閉じていないフェンスから先は「コードの中」として検査から外れます。\n' >&2
  printf '[doc-links] 偽の緑になるため失敗させます。対処: 上の行のフェンスを同じ種類の印で閉じる。\n' >&2
  echo "DOC_LINKS_FAIL"
  exit 1
fi

# ── ルート絶対のリンク ───────────────────────────────────────────────────────
if grep -q '^A	' "$TARGETS"; then
  printf '[doc-links] ルート絶対の相対リンクがあります（先頭が / のもの）。\n' >&2
  grep '^A	' "$TARGETS" | while IFS="$(printf '\t')" read -r _ loc raw; do
    printf '[doc-links]   %s → %s\n' "$loc" "$raw" >&2
  done
  printf '[doc-links] 解決規則が処理系で揺れるため使いません。\n' >&2
  printf '[doc-links] 対処: その文書からの相対パスで書き直す。\n' >&2
  echo "DOC_LINKS_FAIL"
  exit 1
fi

# ── リポジトリの外へ出るリンク ───────────────────────────────────────────────
if grep -q '^E	' "$TARGETS"; then
  printf '[doc-links] リポジトリの外を指す相対リンクがあります。\n' >&2
  grep '^E	' "$TARGETS" | while IFS="$(printf '\t')" read -r _ loc raw; do
    printf '[doc-links]   %s → %s\n' "$loc" "$raw" >&2
  done
  printf '[doc-links] 手元では開けても、配布された文書では必ず壊れます。\n' >&2
  echo "DOC_LINKS_FAIL"
  exit 1
fi

# ── 突き合わせ ───────────────────────────────────────────────────────────────
link_count="$(grep -c '^L	' "$TARGETS" || true)"
link_count="${link_count:-0}"

awk -F'\t' '$1 == "L" { print $2 }' "$TARGETS" | sort -u > "$WANTED"
comm -23 "$WANTED" "$ALLOWED" > "$MISSING"

unique_count="$(wc -l < "$WANTED" | tr -d ' ')"
missing_count="$(wc -l < "$MISSING" | tr -d ' ')"

printf '[doc-links] 検査したパス: 追跡 md %s 件（除外 %s 件、作業ツリーに置いていない %s 件）/ 実体なし %s 件（追跡全体。作業ツリーで消したもの）/ 相対リンク %s 本（ユニークな行き先 %s 件）\n' \
  "$md_count" "$excluded_count" "$unplaced_count" "$absent_count" "$link_count" "$unique_count"

if [ "${missing_count:-0}" -gt 0 ]; then
  printf '[doc-links] 追跡対象として実在しない行き先を %s 件検出しました。\n' "$missing_count" >&2
  while IFS= read -r miss; do
    if is_absent "$miss"; then
      printf '[doc-links]   %s（作業ツリーで消した追跡ファイル。git rm するかリンクを直す）\n' "$miss" >&2
    elif [ -e "$miss" ]; then
      printf '[doc-links]   %s（作業ツリーにはあるが追跡されていない）\n' "$miss" >&2
    else
      printf '[doc-links]   %s（存在しない）\n' "$miss" >&2
    fi
    awk -F'\t' -v M="$miss" '$1 == "L" && $2 == M { printf "[doc-links]     ← %s に %s\n", $3, $4 }' \
      "$TARGETS" >&2
  done < "$MISSING"
  printf '[doc-links] 対処: 綴りを直すか、行き先を追跡対象に入れる。\n' >&2
  printf '[doc-links]       追跡されていない行き先は、手元では開けても配布側では 404 になります。\n' >&2
  echo "DOC_LINKS_FAIL"
  exit 1
fi

echo "DOC_LINKS_PASS"
exit 0
TMPL
      ;;
    'scripts/check-shell-portability.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-shell-portability.sh — 「この環境では通るが BSD 系（macOS）では落ちる」綴りを、
#   実行せずに検出する。
#
# 位置づけ:
#   判定はこのスクリプトが持ち、scripts/acceptance.sh は呼ぶだけ。生成時の雛形の
#   acceptance.sh はこれを呼ぶ。既存の出力先は acceptance.sh がプロジェクトの
#   所有物なので、プロジェクト側で配線する（doctor.sh が未配線を WARN で知らせる）。
#   scripts/check-control-chars.sh / scripts/check-table-breaks.sh と同じ形にそろえる。
#
# なぜ機構で押さえるか:
#   CI は Linux（GNU coreutils）でしか走らない。一方、配布されたスクリプトと README の
#   導入手順は**利用者のホスト（macOS）で実行される**。この差は原理的にすり抜ける——
#   テストを書いても緑になり、レビューでも「動いている」ようにしか見えない。
#
#   実際に同じ形を繰り返し踏んでいる。素の mktemp が 19 箇所まで積み上がった例、
#   pipefail 下の SIGPIPE で版の表示が必ず失敗していた例、GNU 専用の grep -Z で
#   走査そのものが落ちていた例。**いずれも外部のレビューが拾うまで気づけなかった。**
#
#   道具の差は、実行しなくても綴りで分かる。分かるものは機械で見る。
#
# この検査が約束しないこと:
#   **移植性の保証ではない。規則表に載っている綴りが無いことしか言わない。**
#   踏んだ事故を表へ足していく形なので、**緑でも macOS で落ちうる。** 新しく踏んだら、
#   直すのと同じコミットで表へ 1 行足すこと。
#
#   - **bash の版は見ない。** macOS の /bin/bash は 3.2 で mapfile も連想配列も無いが、
#     新しい bash を使う前提を受け入れているなら、それを後から検査で赤くしない。
#   - **外部コマンドの存在も見ない**（jq / terraform など）。各スクリプトが command -v で
#     確かめる責務である。
#   - **`# bsd-ok:` を付けた行の妥当性は検査しない。** 印があるかどうかだけを見る。
#     妥当性はレビューの責務である。
#
# 逃げ道:
#   **代替を用意した上で意図的に使う場合は、その行へ `# bsd-ok: 理由` を書く。**
#   理由は必須で、空の印は逃げ道として認めない。
#
#   **逃げ道を用意するのは、検査を無効化させないためである。** 逃げ道の無い検査は、
#   そのうち丸ごと外される。印は差分に残るのでレビューで見える。
#
#   **この検査自身とテストも対象に含める。** 検出対象の綴りをリテラルで持つ層を
#   除外すると、そこに残った本物を見逃す（実際に見逃した）。除外ではなく印で通す。
#
# 検査対象:
#   追跡している *.sh と *.md。*.md は**フェンスで囲まれたコード部分だけ**を見る。
#   - *.md を含めるのは、README の導入手順が利用者のホストでそのまま実行されるため。
#   - 地の文を見ないのは、リリースノート等が綴りを説明として書くため。全文へ当てると
#     検査が文章の書き方に依存する。
#   - コメント行は見ない。同じ理由で、「なぜ直したか」を書けなくなるため。
#
# ── 検出するもの ──────────────────────────────────────────────────────────────
#
# SED_BRACKET_TAB: ブラケット式の中の `\t`
#
#   BSD 系（macOS）の sed は、**ブラケット式の中では** `\t` をタブとして解釈しない。
#   `[ \t]` は「空白・バックスラッシュ・t」の集合になり、タブ字下げの行を取りこぼす。
#   POSIX の規定どおり（ブラケット式の中でバックスラッシュは特殊な意味を失う）。
#
#   実測（macOS 26.5.2 / /usr/bin/sed / /usr/bin/awk version 20200816）:
#
#     ブラケット内の \t   sed 's/[ \t]/X/'   a<TAB>b -> 一致しない / atb -> aXb
#                          => タブとして効かない。**検出するのはこれだけ**
#
#   次の 2 つは検出対象にしていたが、測定で否定されたので外した。対象プラット
#   フォーム（macOS の BWK awk / Linux の mawk）のどちらでも動く。
#   **実測に合っていない検査は、動くコードの書き換えを迫るぶん、検査が無いより悪い。**
#
#     ブラケット外の \t   sed 's/\t/TAB/'    -> aTABb（タブとして効く）
#     置換側の \n         sed 's/x/a\nb/'    -> 2 行（改行になる）
#
#   パターン側の `\n`（`/^$/N;/^\n$/D` の形）も効くことを確認済み。
#
#   **3 つ目として awk の間隔指定も外していたが、その判断は誤りだった。** 根拠にした
#   見本は「`xx` に一致するから間隔指定として機能する」だったが、**その入力では
#   区別が付かない。** 間隔指定が機能していても、下限の 2 回だけに解釈されていても
#   `xx` には一致する。**区別できる入力は 3 回以上の繰り返しである。** AWK_INTERVAL
#   として検出へ戻した（下記）。
#
# AWK_INTERVAL: awk の正規表現の間隔指定（下限 2 以上）
#
#   **mawk は下限が 2 以上の間隔指定で、下限を超える繰り返しに一致しない。** 書いた
#   意図より狭い集合を指すが、下限ちょうどの入力には一致するため、緑のまま通る。
#
#   実測（Linux / mawk 1.3.4 20240123。比較は GNU grep 3.11）:
#
#     awk '/^x{2,3}$/'   xx   -> 一致      grep -E '^x{2,3}$'   xx   -> 一致
#     awk '/^x{2,3}$/'   xxx  -> **不一致** grep -E '^x{2,3}$'   xxx  -> 一致
#     awk '/^x{2,4}$/'   xxxx -> **不一致** grep -E '^x{2,4}$'   xxxx -> 一致
#     awk '/^x{2,}$/'    xxx  -> **不一致** grep -E '^x{2,}$'    xxx  -> 一致
#
#   **下限が 1 の形は一致する**（`{1,3}` は 1〜3 回に正しく一致し、4 回には一致しない）。
#   したがって検出は**下限 2 以上に限る。** 「{n,m} を {n} と解釈する」という一般化は
#   実測に反するので書かない。
#
#   **macOS の BWK awk（version 20200816）での挙動は未測である。** 上の 3 行を実機で
#   測ったら、この表へ足すこと。mawk だけでも規則の理由は足りる（devcontainer の awk は
#   mawk であり、対象プラットフォームに含まれる）。
#
#   検出は awk の引数のうち、**正規表現として解釈される部分だけ**を見る。
#
#     - `/…/` のリテラル（`gsub(/ {2,}/, …)` や `match($0, /b{4,}/)` を含む）
#     - `~` / `!~` の右辺の文字列リテラル
#     - `-v name=` の右辺
#
#   同じ行に `grep -E 'x{2,3}'` があっても、そちらは grep の引数なので数えない
#   （grep は POSIX どおりに解釈する）。
#
#   **限界 1: 別ファイルの awk スクリプト（`awk -f scan.awk`）は拾えない。** パターンが
#   行に現れないためで、この検査自身がその形である。
#
#   **限界 2: 文字列を変数へ入れてから `~` で使う形は拾えない**
#   （`awk 'BEGIN { p = "a{2,5}" } $0 ~ p'`）。その文字列が正規表現として使われるかを
#   構文だけでは決められない。プログラム本文へ素当てすると `awk 'BEGIN { print
#   "{2,3}" }'` まで報告する（実測）。**正常なコードへ書き換えを迫るより、偽陰性の側へ
#   倒す**（規則表の方針と同じ向き）。
#
#   網羅はしていない。
#
# BRACKET_BACKSLASH_N: ブラケット式の中の `\n`
#
#   ブラケット式の中でバックスラッシュは特殊な意味を失う（POSIX）。**`[^\n]` は
#   「改行以外」ではなく「バックスラッシュと n 以外」であり、`n` という文字を含む行を
#   黙って落とす。** 「同じ行の中で A と B」を表現したつもりの式が、意図と違う集合を指す。
#
#   実測（GNU grep 3.11。locale は C / C.UTF-8 / en_US.UTF-8 で差が無い）:
#
#     grep -E 'A[^\n]*B'   AxB    -> 一致
#     grep -E 'A[^\n]*B'   A\nB   -> **不一致**（\ と n が集合から外れている）
#     grep -E '[\n]'       n      -> **一致**（改行の集合ではない）
#
#   SED_BRACKET_TAB と同じ類型だが、あちらは sed の引数だけを見る。こちらは sed /
#   awk / grep の引数を見る（`[^\n]` は grep の式として書かれた実例がある）。
#
#   **awk 側は AWK_INTERVAL と同じく正規表現の文脈だけを見る**（`awk 'BEGIN { print
#   "[^\n]" }'` は報告しない）。**`grep -F` / `--fixed-strings` は対象外にする。**
#   固定文字列検索ではブラケットが正規表現として解釈されないため、`[^\n]` を書いても
#   意図どおりの可搬な呼び出しである（実測。Copilot の指摘）。
#
#   **sed 側はパターンだけを見る。**`s/pat/repl/flags` の
#   置換側と `y` コマンドは対象外である。**そこにブラケット式は存在せず、`[` と `]` は
#   リテラルの文字**なので、「ブラケット式の中の `\t` / `\n`」という判定が成り立たない。
#   これは移植性の実測ではなく構造上の理由で、SED_BRACKET_TAB も同じ扱いにそろえた。
#
#   取り出すのは次の 2 つ。実測で確かめた形は下記のとおり。
#
#     アドレス           sed -n '/^[ \t]*x/p'        -> 検出する
#     s のパターン側     sed -n 's/^[ \t]*x//p'      -> 検出する
#     別の区切り         sed 's|^[^\n]*x||'          -> 検出する
#     複数の -e          sed -e 's/a/b/' -e 's/^[^\n]//' -> 検出する
#     アドレス付きの s   sed '1,$s/x/[\n]/'          -> 検出しない（置換側）
#     s の置換側         sed 's/x/[\n]/'             -> 検出しない
#     y コマンド         sed 'y/ab/[\n]/'            -> 検出しない
#
#   **限界: 区切り文字がブラケット式の中に現れる形（`sed 's/[/]/x/'`）は取りこぼす。**
#   区切りを数える側がブラケットを見ないため、パターンが途中で切れる。正しい sed だが
#   検出できない。偽陰性の側へ倒している。
#
#   **`\t` を sed 以外でも見るかは、この検査では扱わない**（sed 以外での実測をしていない）。
#
# GREP_DASH_Z_FLAG: `grep -Z` は GNU 拡張
#
#   `grep -Z`（該当ファイル名を NUL 区切りで返す）は GNU grep の拡張で、BSD の grep に
#   は無い。**開発環境の grep によっては通ってしまうため、CI・手元のどちらも気づけない。**
#   macOS ではオプションエラーになり、対象ファイルがある正常なプロジェクトでも走査
#   そのものが失敗する。
#
#   検出は「同じ行に grep という単語があり、かつ Z を含む短縮オプションの塊
#   （`-Z` / `-lZa` 等）がある」ことで判定する。`--` で始まる長いオプション名は対象に
#   ならない。全体を通した厳密な引数解析はしていない。
#
# PIPEFAIL_SIGPIPE: `pipefail` 下で早期終了する消費側へのパイプ
#
#   `grep -q` や `head -n 1` は目的を果たした時点で終了し、パイプを閉じる。まだ書き
#   込み中の生産側は SIGPIPE で死に、終了コード 141 を返す。`pipefail` があると
#   **パイプライン全体が非 0** になる。消費側が成功していても、である。
#
#     $ set -o pipefail
#     $ find <多数の .md がある木> -type f -name '*.md' | grep -q .
#     rc=141  PIPESTATUS=141 0        <- 右は 0（一致している）
#
#   **GNU find は EPIPE を握って 0 で終わる。BSD find（macOS）は SIGPIPE で死ぬ。**
#   Linux コンテナで実行して再現する検査を書いても緑になる。だから静的に見る。
#
#   直し方:
#     find … | grep -q .    -> find … -print -quit の出力が空かで判定（パイプを無くす）
#     find … | head -n 1    -> find … -print -quit
#     cmd  … | grep -q X    -> cmd … | grep X >/dev/null（-q を外せば EOF まで読む）
#     cmd  … | head -n 1    -> cmd … | sed -n 1p（EOF まで読む）
#
#   `|| true` を足すだけの対処は勧めない。生産側が**本当に失敗した**場合まで握り潰し、
#   検査が成立していないことを合格にしてしまう。ただし既存の `|| true` は意図的な
#   ガードなので、検出の対象からは外す。
#
#   **報告するのは「終了コードが読まれる形」だけである。**
#     - パイプがコマンド置換の外にある   -> 報告する（その文の終了コードそのものになる）
#     - コマンド置換の中にある           -> **それを囲む文が条件文脈のときだけ**報告する
#
#   後者を外すのは、`v="$(cmd | head -1)"` のように**終了コードを誰も読まない**形では
#   判定が反転しようがないためである。除外しないと、実害の無い代入が大量に赤くなり、
#   検査が読まれなくなる（実測: この除外が無いと 1 リポジトリで 50 行が該当した）。
#   **代償は偽陰性で、後から `set -e` を足したときに壊れる経路を見逃す。** この検査の
#   弱点は最初から偽陰性の側にあるので、向きは揃っている。
#
#   生産側が単一の printf / echo の場合も外す。出力がパイプバッファに収まりきって
#   生産側が先に終わるため実害が無い。**生産側の判定は「パイプの直前のコマンド」で
#   行う。** 行頭だけを見ると `elif ! printf … | grep -q …` の形を取りこぼす
#   （実測: 行頭だけを見る実装は 1 リポジトリで 143 行の偽陽性を出した）。
#
# RULE: 規則表（1 行 = 正規表現と対処）
#
#   **踏んだ事故を書き足す場所である。** 表を増やすときは、必ず「代わりに何を書くか」
#   まで書くこと。指摘だけの検査は、直し方を探す時間を利用者へ押し付ける。
#
#   **1 つの規則へ複数の綴りをまとめるのは、対処が同じときに限る。** `sha256sum` と
#   `md5sum` を 1 行にまとめると、対処として書ける代替はどちらか一方になり、もう
#   一方の利用者は**指摘どおりに直すとハッシュ方式が変わる。** 検査が壊れた助言を
#   与えるのは、検査が無いより悪い（レビューの指摘で実際に踏んだ）。
#
#   規則は 1 行ずつ当てるだけで、引用の内外は区別しない。たとえば sed -i の規則は
#   `sed 's/ -i / X /' f` のように**プログラムの中に ` -i ` を含む形**も拾う。
#   引用を解析すれば避けられるが、規則表は綴りを 1 行足すだけで増やせることに価値が
#   あるので、構造解析は持ち込まない。誤検出はその行の `# bsd-ok: 理由` で黙らせる。
#
# ── 検査が成立していないことを合格にしない ──────────────────────────────────
#
#   git 管理外での実行、git コマンドの失敗、対象 0 件、awk 自体の失敗は、いずれも
#   「移植性を欠く綴りが無い」ことを意味しない。すべて失敗として扱う。
#   加えて、**起動時に検査機構そのものを自己診断する**（検出されるべき入力で必ず
#   当たること、されないべき入力で当たらないこと）。パターンの書き損じで「何も当たら
#   ない検査」になっていた場合、それは常に緑を返すため、赤にならない限り誰も気づけない。
#
# 使い方:
#   bash scripts/check-shell-portability.sh
#
# 終了コード:
#   0 = SHELL_PORTABILITY_PASS
#   1 = SHELL_PORTABILITY_FAIL（綴りの検出、または検査が成立しなかった）
set -euo pipefail

# 角括弧の範囲指定と正規表現の解釈をバイト順に固定する。
export LC_ALL=C

# 検査はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

fail() {
  printf '[portability] %s\n' "$1" >&2
  echo "SHELL_PORTABILITY_FAIL"
  exit 1
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/shell-portability.XXXXXX")" \
  || { echo "[portability] 一時ディレクトリを作成できません。" >&2; echo "SHELL_PORTABILITY_FAIL"; exit 1; }
trap 'rm -rf "$WORK"' EXIT

RULES="$WORK/rules.tsv"
SCAN="$WORK/scan.awk"
TRACKED="$WORK/tracked.z"
REPORT="$WORK/report.tsv"
AWK_ERR="$WORK/awk.err"

# ── 規則表 ───────────────────────────────────────────────────────────────────
#
# 1 行 = `正規表現<TAB>対処<TAB>分岐とみなす綴り<TAB>この行自身の逃げ道`。
#
# **3 列目は「近くに BSD 側の綴りがあれば、分岐が完成しているとみなす」印である。**
# `stat -c %U "$1" 2>/dev/null || stat -f %Su "$1"` のように 1 行で両系統を書く形は、
# 可搬性のための正しい書き方であって、報告すると**動くコードの書き換えを迫る。**
#
# **見るのは前後 1 行までを含む。** 分岐は同じ行に収まるとは限らない。`for mode in \`
# の並びや `if command -v … ; then` の枝は**隣の行**に BSD 側が来るうえ、行継続の
# 途中には行コメントを書けないので、逃げ道の印で黙らせることもできない（実測で踏んだ）。
#
# 代償は偽陰性で、素の呼び出しの隣にたまたま BSD 側の綴りがあると見逃す。この検査の
# 弱点は最初から偽陰性の側にあるので、向きは揃っている。空なら判定しない。
#
# **3 列目の `# bsd-ok:` は飾りではない。** この表は検出したい綴りをリテラルで持つ
# ため、この検査が自分自身を走査したときに当たる。除外リストではなく逃げ道の印で
# 通すのが、この検査の方針である（冒頭「逃げ道」参照）。
cat > "$RULES" <<'RULES_EOF'
(^|[^[:alnum:]_.-])mktemp([[:space:]]+-[a-zA-Z-]+)*[[:space:]]*([)|;&`<>#]|$)	テンプレート引数の無い mktemp は BSD 系で usage エラーになる。mktemp -d "${TMPDIR:-/tmp}/name.XXXXXX" と書く		# bsd-ok: 規則表の綴りそのもの
date [^|;&]*%N	BSD の date に %N（ナノ秒）は無い。秒で足りるなら %s、要るなら別の手段を選ぶ		# bsd-ok: 規則表の綴りそのもの
sed [^|;&]*\\x[0-9A-Fa-f]	\xNN は GNU sed の拡張。BSD sed は文字 x として扱う。ESC="$(printf '\033')" のように作って渡す		# bsd-ok: 規則表の綴りそのもの
(^|[^[:alnum:]_.-])sed[[:space:]]+([^|;&]*[[:space:]])?-i([[:space:]]|\.|$)	sed -i の引数の扱いが GNU と BSD で違う（BSD は直後の引数をバックアップ拡張子と解釈する）。一時ファイルへ書いて mv する		# bsd-ok: 規則表の綴りそのもの
(^|[^[:alnum:]_.-])grep [^|;&]*(-P|--perl-regexp)	BSD の grep に -P は無い。-E で書き直す		# bsd-ok: 規則表の綴りそのもの
readlink +-f	BSD の readlink に -f は無い。cd と pwd で解決する		# bsd-ok: 規則表の綴りそのもの
base64 [^|;&]*-w	BSD の base64 に -w は無い。折り返しが要るなら fold へ渡す		# bsd-ok: 規則表の綴りそのもの
find [^|;&]*-printf	BSD の find に -printf は無い。-exec か -print と組み合わせる		# bsd-ok: 規則表の綴りそのもの
xargs[[:space:]]+([^|;&]*[[:space:]])?(-[A-Za-z0-9]*r[A-Za-z0-9]*|--no-run-if-empty)([^A-Za-z0-9_-]|$)	BSD の xargs に -r は無い（空入力でも実行しない挙動が既定）		# bsd-ok: 規則表の綴りそのもの
(head|tail) +-n +-[0-9]	負の行数は GNU 拡張。BSD には無い		# bsd-ok: 規則表の綴りそのもの
(^|[^-[:alnum:]_/])tac( |$)	BSD 系には tac が無い。tail -r か awk で代用する		# bsd-ok: 規則表の綴りそのもの
(^|[^-[:alnum:]_])sha256sum	BSD 系に sha256sum は無い。shasum -a 256 か openssl dgst -sha256 への分岐を書く	shasum|openssl[[:space:]]+dgst	# bsd-ok: 規則表の綴りそのもの
(^|[^-[:alnum:]_])md5sum	BSD 系に md5sum は無い（macOS は md5）。md5 か openssl dgst -md5 への分岐を書く。**sha256 系へ置き換えないこと。ハッシュ方式が変わる**	(^|[^-[:alnum:]_])md5([^-[:alnum:]_]|$)|openssl[[:space:]]+dgst[^|;&]*-md5	# bsd-ok: 規則表の綴りそのもの
stat[[:space:]]+-c	BSD の stat は -f である。両方へ分岐するか、別の手段を選ぶ	stat[[:space:]]+-f	# bsd-ok: 規則表の綴りそのもの
IGNORECASE[[:space:]]*=	IGNORECASE は gawk の拡張。mawk と BSD awk は黙って無視するので、大小の違う入力に一致しなくなる。tolower($0) ~ /.../ と書く		# bsd-ok: 規則表の綴りそのもの
RULES_EOF

# 規則表に `grep -P` の規則がある以上、この表自身も `stat -c` や `sha256sum` と同じく
# 「当たるが分岐がある」場合がありうる。そのときは該当行へ `# bsd-ok: 理由` を書く。

cat > "$SCAN" <<'SCAN_EOF'
# scan.awk — 1 ファイルを 2 度読み、移植性の欠陥を報告する。
#
# 1 度目（NR == FNR）: set -e / pipefail の宣言を拾う。2 度目: 本走査。
# 同じファイルを 2 引数で渡して実現する（1 行ずつ読む awk で「ファイル全体の性質」を
# 先に知るための定石。ファイルごとに grep を起こすより安い）。
#
# -v で受ける変数:
#   rulesfile  … 規則表（正規表現 <TAB> 対処）
#   mode       … sh / md
#
# 出力:
#   欠陥     パス <TAB> KIND <TAB> 行番号 <TAB> 対処 <TAB> 該当行
#   統計     #STATS <TAB> 逃げ道の印の件数 <TAB> 走査した行数
#
# パスは環境変数 PORTABILITY_PATH で受ける。**-v で渡すとエスケープが解釈され、
# `\t` を含むパスが壊れる。** 呼び出し側で sed の置換文字列へ埋めるのも不可で、
# `|` や `&` を含むパスで sed 自体がエラーになり、検査が判定を出さずに落ちる
# （実測で踏んだ）。

function is_comment(s) { return s ~ /^[[:space:]]*#/ }

# 逃げ道の印。理由が空のものは認めない（印だけ付けて黙らせる形を残さない）。
function has_bsd_ok(s) { return s ~ /#[[:space:]]*bsd-ok:[[:space:]]*[^[:space:]]/ }

# フェンスの印（バッククォートかチルダ）。CommonMark はどちらも認め、**互いに閉じ
# 合わない。** チルダを見ないと、`~~~bash` で囲んだコードが丸ごと走査から外れる
# （配布先で起きる偽陰性）。
function fence_char(s,   t, c) {
  t = s
  sub(/^[[:space:]]*/, "", t)
  c = substr(t, 1, 1)
  return (c == "`" || c == "~") ? c : ""
}

function fence_len(s, ch,   n) {
  sub(/^[[:space:]]*/, "", s)
  n = 0
  while (substr(s, n + 1, 1) == ch) n++
  return n
}

# 閉じのフェンスは、印の連なりだけで言語指定を持たない行に限る。
function fence_only(s, ch,   t) {
  t = s
  sub(/^[[:space:]]*/, "", t)
  while (substr(t, 1, 1) == ch) t = substr(t, 2)
  return t ~ /^[[:space:]]*$/
}

# prefix に cmd のトークンがあるか。名前の一部（gawk の awk など）を拾わないよう
# 左境界を必須にする。
function has_cmd(prefix, cmd) {
  return prefix ~ ("(^|[^[:alnum:]_.-])" cmd "([[:space:]]|$)")
}

# prefix のうち、最後のコマンド区切りより後ろだけを返す。
#
# prefix 全体を見ると、同一行で連結した別コマンドまで持ち主を引き継ぐ。
# `sed 's/a/b/' | grep 'x\ty'` の grep の引数が sed のプログラムとして誤検知され、
# `awk 'x' | sed 'y'` の sed は awk と誤判定される。区切りの後ろだけを見れば、
# いま開いた引用がどのコマンドのものかが決まる。
#
# 区切りが引用の中にある場合は切り出しがずれるが、ずれた結果は持ち主が空になる
# 方向なので、誤検知ではなく検出漏れになる。
function last_segment(prefix,   i, c, cut) {
  cut = 0
  for (i = 1; i <= length(prefix); i++) {
    c = substr(prefix, i, 1)
    if (c == "|" || c == ";" || c == "&" || c == "(" || c == "`" || c == "{") cut = i
  }
  return substr(prefix, cut + 1)
}

# sed のプログラム text の中に、ブラケット式の中の `\t` があるか。
#
# 文字クラス（[:space:] など）はブラケット式の中に [ と ] を持つ。素朴に数えると
# 閉じを取り違え、`[[:space:]\t]` の `\t` を外側と誤認して見落とす。`[:` を見つけたら
# `:]` まで飛ばす。
#
# 制限: 置換側の `[` も開きとして数える。`s/x/[\t]/` のような形は誤検知になる。
# s/// の構造まで解析していない。この形が出たときに構造解析を足す方が安い。
# t の start 位置から、エスケープされていない区切り文字 d の位置を返す。無ければ 0。
function sed_delim(t, start, d,   n, i) {
  n = length(t)
  i = start
  while (i <= n) {
    if (substr(t, i, 1) == "\\") { i += 2; continue }
    if (substr(t, i, 1) == d) return i
    i++
  }
  return 0
}

# sed のプログラムから、**ブラケット式として解釈される部分だけ**を取り出す。
#
#   - アドレスの正規表現（`/re/`）
#   - `s` コマンドのパターン側（`s/pat/repl/flags` の pat）
#
# **置換側（repl）と `y` コマンドは含めない。そこにブラケット式は存在しない。**
# `[` と `]` はリテラルの文字であり、「ブラケット式の中の `\t` / `\n`」という判定が
# そもそも成り立たない。プログラム全体へ当てると `sed 's/x/[\n]/' f` を報告する
# （実測。レビューで指摘された）。
#
# **これは移植性の実測ではなく、構造上の理由である。** 置換側の `\n` が両プラット
# フォームで改行になることは別途記録済みだが、仮にそうでなくても、置換側に
# ブラケット式は無い。
#
# **限界: 区切り文字がブラケット式の中に現れる形（`s/[/]/x/`）は取りこぼす。**
# 区切りを数える側がブラケットを見ないため、パターンが途中で切れる。POSIX は
# ブラケット式の中の区切り文字をリテラルとして扱うので、この形は正しい sed である。
# 取りこぼす（偽陰性）側に倒しており、正しいコードを赤くはしない。
function sed_regex_parts(t,   n, i, c, out, d, j, k) {
  n = length(t)
  i = 1
  out = ""
  while (i <= n) {
    c = substr(t, i, 1)
    if (c == "\\") { i += 2; continue }
    if (c == "/") {
      j = sed_delim(t, i + 1, "/")
      if (j > 0) {
        out = out substr(t, i + 1, j - i - 1) "\n"
        i = j + 1
        continue
      }
      i++
      continue
    }
    if (c == "s" || c == "y") {
      d = substr(t, i + 1, 1)
      # **区切りにはバックスラッシュと改行以外のどの文字も使える**（POSIX）。英数字や
      # 空白も有効で、`sed 's1^[^\n]*1x1'` は正しい sed である（実測: GNU sed で通る）。
      # 当初これを弾いていたため、その形のパターン側を取りこぼしていた（レビューの指摘）。
      #
      # **改行はここへ現れないので判定しない。** `sed_text` は scan() の冒頭で作り直され、
      # scan() は物理行ごとに呼ばれる。複数行にまたがる sed スクリプトでも、1 行ずつ
      # 別々に走査されるため、区切り位置に改行が来ることがない。
      #
      # **バックスラッシュを弾く分岐に、当たる見本は無い。** `s` の直後が `\\` になる
      # 正しい sed が存在しない（`s\\...` は unterminated で落ちる）ため、この条件を
      # 外す変異は自己診断で赤にならない。POSIX の規定に合わせた保険として残す。
      if (d != "" && d != "\\") {
        j = sed_delim(t, i + 2, d)
        if (j > 0) {
          # y は文字の対応表で、正規表現ではない。取り出さない。
          if (c == "s") out = out substr(t, i + 2, j - i - 2) "\n"
          k = sed_delim(t, j + 1, d)
          i = (k > 0) ? k + 1 : j + 1
          continue
        }
      }
      i++
      continue
    }
    i++
  }
  return out
}

# ブラケット式の中に `\<ch>` があるか。ch は "t"（タブ）/ "n"（改行）のように、
# 書き手が特殊文字を意図して書いたのに、ブラケットの中では失われるエスケープの 1 文字。
function bracket_escape(t, ch,   n, i, c, inb, j) {
  n = length(t)
  i = 1
  inb = 0
  while (i <= n) {
    c = substr(t, i, 1)
    if (!inb) {
      if (c == "\\") { i += 2; continue }
      if (c == "[") {
        inb = 1
        i++
        # `[^` の ^ と、その直後の ] はリテラルで、閉じではない。
        if (substr(t, i, 1) == "^") i++
        if (substr(t, i, 1) == "]") i++
        continue
      }
      i++
      continue
    }
    # ブラケットの中。ここでは \ はリテラルなので、次の 1 文字を飛ばさない。
    if (c == "[" && substr(t, i + 1, 1) == ":") {
      j = index(substr(t, i), ":]")
      if (j > 0) { i = i + j + 1; continue }
    }
    if (c == "]") { inb = 0; i++; continue }
    if (c == "\\" && substr(t, i + 1, 1) == ch) return 1
    i++
  }
  return 0
}

# awk のプログラム本文から、**正規表現として解釈される部分だけ**を取り出す。
#
#   - `/…/` のリテラル
#   - `~` / `!~` の右辺の文字列リテラル
#
# プログラム全体へ当てると、正規表現でない文字列まで報告する（実測: `awk 'BEGIN
# { print "{2,3}" }'` が AWK_INTERVAL になった。Copilot の指摘）。**正常なコードへ
# 逃げ道の印や書き換えを強いる検査は、検査が無いより悪い。**
#
# **取り出せない形は対象外にする。** 文字列を変数へ入れてから `~` で使う形
# （`BEGIN { p = "a{2,5}" } $0 ~ p`）は、文字列が正規表現として使われるかを構文だけ
# では決められない。**この検査の弱点は偽陰性の側に置く**（規則表の方針と同じ向き）。
function awk_regex_parts(t,   n, i, c, out, j, k, q) {
  n = length(t)
  i = 1
  out = ""
  while (i <= n) {
    c = substr(t, i, 1)
    if (c == "\\") { i += 2; continue }
    if (c == "/") {
      j = i + 1
      while (j <= n) {
        if (substr(t, j, 1) == "\\") { j += 2; continue }
        if (substr(t, j, 1) == "/") break
        j++
      }
      if (j <= n) {
        out = out substr(t, i + 1, j - i - 1) "\n"
        i = j + 1
        continue
      }
      i++
      continue
    }
    if (c == "~") {
      j = i + 1
      while (j <= n && substr(t, j, 1) == " ") j++
      q = substr(t, j, 1)
      if (q == "\"") {
        k = j + 1
        while (k <= n) {
          if (substr(t, k, 1) == "\\") { k += 2; continue }
          if (substr(t, k, 1) == "\"") break
          k++
        }
        if (k <= n) {
          out = out substr(t, j + 1, k - j - 1) "\n"
          i = k + 1
          continue
        }
      }
      i++
      continue
    }
    i++
  }
  return out
}

# awk の引数の中に、下限 2 以上の間隔指定があるか。
#
# **この判定に間隔指定を使わない。** 検出したい綴りそのものであり、mawk の下で書けば
# 静かに狭くなる。`+` と `*` だけで書き、下限は数値として取り出して比べる。
#
# awk の動作ブロック `{ print }` は数字とカンマを持たないため当たらない。
function awk_interval(t,   rest, spec, lo) {
  rest = t
  while (match(rest, /\{[0-9]+,[0-9]*\}/)) {
    spec = substr(rest, RSTART + 1, RLENGTH - 2)
    lo = spec
    sub(/,.*$/, "", lo)
    if (lo + 0 >= 2) return 1
    rest = substr(rest, RSTART + RLENGTH)
  }
  return 0
}

# 固定文字列検索の grep か。`-F` / `--fixed-strings` ではブラケットが正規表現として
# 解釈されないため、`[^\\n]` を書いても意図どおりの可搬な呼び出しである（Copilot の指摘）。
function grep_fixed(prefix) {
  if (prefix ~ /--fixed-strings/) return 1
  return prefix ~ /(^|[[:space:]])-[A-Za-z]*F[A-Za-z]*([[:space:]]|$)/
}

function grep_z_flag(s) {
  if (s !~ /(^|[^[:alnum:]_.-])grep([[:space:]]|$)/) return 0
  return s ~ /(^|[[:space:]])-[A-Za-z]*Z[A-Za-z]*([[:space:]]|$)/
}

# 先頭の制御構文キーワード・否定・変数代入を取り除く。
# `elif ! printf …` の printf を生産側として見つけるために要る。
function strip_keywords(seg) {
  sub(/^[[:space:]]+/, "", seg)
  while (1) {
    if (seg ~ /^(if|elif|while|until|then|do|else)[[:space:]]+/) {
      sub(/^[A-Za-z]+[[:space:]]+/, "", seg)
      continue
    }
    if (seg ~ /^[!{][[:space:]]*/ && seg ~ /^[!{]/) {
      sub(/^[!{][[:space:]]*/, "", seg)
      continue
    }
    if (seg ~ /^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+/) {
      sub(/^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+/, "", seg)
      continue
    }
    break
  }
  return seg
}

function first_word(seg) {
  seg = strip_keywords(seg)
  if (match(seg, /^[^[:space:]]+/)) return substr(seg, 1, RLENGTH)
  return ""
}

# 生産側が単一行に収まると分かっている形か（冒頭 PIPEFAIL_SIGPIPE 参照）。
function safe_producer(seg,   w) {
  w = first_word(seg)
  return (w == "printf" || w == "echo")
}

# ctx が条件文脈で始まるか。終了コードが読まれるかの判定に使う。
function conditional_ctx(ctx) {
  sub(/^[[:space:]]+/, "", ctx)
  if (ctx ~ /^!/) return 1
  return ctx ~ /^(if|elif|while|until)[[:space:]]/
}

# s の位置 p から始まるパイプの消費側が、早期に終了する形か。
function early_consumer(s, p) {
  return substr(s, p) ~ /^\|[[:space:]]*(grep[[:space:]]+-[A-Za-z]*q[A-Za-z]*|head([[:space:]]|$))/
}

# 1 行を走査して、次のグローバルを埋める。
#   sed_text      … sed のプログラムとして渡された文字列
#   npipes        … パイプの数
#   pipe_pos[k]   … パイプの位置
#   pipe_cond[k]  … そのパイプを囲むコマンド置換が、条件文脈の中にあるか
#   pipe_seg[k]   … 生産側コマンドの開始位置
#
# 引用の中へは入らない（シェルの語彙で追う）。コマンド置換は二重引用の中でも開く
# ので、状態を退避して中を素の文脈として読む。
#
# carry が真なら、前の物理行から状態を引き継ぐ。**行末の `\` で続く論理行を 1 行ずつ
# 独立に読むと、前の行で開いたコマンド置換が見えない。** 続きの行のパイプが「置換の
# 外にある」と誤判定され、終了コードを誰も読まない代入が赤くなる（実測で 4 件踏んだ）。
#
# 条件文脈かどうかを位置ではなくフラグで覚えるのも同じ理由である。位置は行をまたぐと
# 意味を失う。
# 引用の中の 1 片を、いま追っているコマンドの引数へ足す。持ち主ごとに別の変数へ
# 溜めるのは、判定を持ち主で絞るためである（awk の間隔指定は awk の引数だけを見る）。
function accum(piece) {
  if (owner == "sed") sed_text = sed_text piece
  else if (owner == "awk") awk_text = awk_text piece
  else if (owner == "awkv") awk_v_text = awk_v_text piece
  else if (owner == "grep") grep_text = grep_text piece
}

function scan(s, carry,   n, i, c) {
  sed_text = ""
  awk_text = ""
  awk_v_text = ""
  grep_text = ""
  npipes = 0
  if (!carry) {
    state = "OUT"
    owner = ""
    depth = 0
    outer_cond = 0
  }
  stmt_start = 1
  n = length(s)
  i = 1
  while (i <= n) {
    c = substr(s, i, 1)

    if (state == "SQ") {
      # 単一引用の中にエスケープもコマンド置換も無い。次の ' が必ず閉じ。
      if (c == "'") { state = "OUT"; owner = ""; i++; continue }
      accum(c)
      i++
      continue
    }

    if (state == "DQ") {
      if (c == "\\") {
        accum(substr(s, i, 2))
        i += 2
        continue
      }
      if (c == "$" && substr(s, i + 1, 1) == "(") {
        depth++
        save_state[depth] = "DQ"
        save_owner[depth] = owner
        save_stmt[depth] = stmt_start
        if (depth == 1) outer_cond = conditional_ctx(substr(s, stmt_start))
        state = "OUT"
        owner = ""
        stmt_start = i + 2
        i += 2
        continue
      }
      if (c == "\"") { state = "OUT"; owner = ""; i++; continue }
      accum(c)
      i++
      continue
    }

    # state == "OUT"
    # 引用の外の # 以降は行末までシェルのコメント。引用状態の追跡へ入れない
    # （`# don't` のような行で領域が開いたことになり、以降がずれ続ける）。
    if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/)) break
    if (c == "\\") { i += 2; continue }
    if (c == "$" && substr(s, i + 1, 1) == "(") {
      depth++
      save_state[depth] = "OUT"
      save_owner[depth] = owner
      save_stmt[depth] = stmt_start
      if (depth == 1) outer_cond = conditional_ctx(substr(s, stmt_start))
      stmt_start = i + 2
      i += 2
      continue
    }
    # 素の `(` も深さとして数える。プロセス置換 `<( … )` と部分シェルの閉じ括弧が
    # 外側のコマンド置換を閉じたことにすると、`$(diff <(…) <(…) | head -10)` の
    # パイプが「コマンド置換の外」と誤判定される（実測で踏んだ）。
    if (c == "(") {
      depth++
      save_state[depth] = "OUT"
      save_owner[depth] = owner
      save_stmt[depth] = stmt_start
      if (depth == 1) outer_cond = conditional_ctx(substr(s, stmt_start))
      stmt_start = i + 1
      i++
      continue
    }
    if (c == ")") {
      if (depth > 0) {
        state = save_state[depth]
        owner = save_owner[depth]
        stmt_start = save_stmt[depth]
        depth--
      }
      i++
      continue
    }
    if (c == ";") { stmt_start = i + 1; i++; continue }
    if (c == "&" && substr(s, i + 1, 1) == "&") { stmt_start = i + 2; i += 2; continue }
    if (c == "|" && substr(s, i + 1, 1) == "|") { stmt_start = i + 2; i += 2; continue }
    if (c == "|") {
      npipes++
      pipe_pos[npipes] = i
      pipe_cond[npipes] = (depth == 0) ? 1 : outer_cond
      pipe_seg[npipes] = stmt_start
      stmt_start = i + 1
      i++
      continue
    }
    if (c == "'" || c == "\"") {
      prefix = last_segment(substr(s, 1, i - 1))
      # awk のプログラムは検査対象が無いが、持ち主として区別しておく。空にすると
      # sed の直後に awk が続く行で領域を sed とみなしうる。
      if (has_cmd(prefix, "awk")) {
        # `-v name=` の右辺は、それ自体が正規表現として使われうる。プログラム本文とは
        # 別に溜める（本文は /…/ と ~ の右辺だけを見るため、同じ扱いにできない）。
        owner = (prefix ~ /-v[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=[[:space:]]*$/) ? "awkv" : "awk"
      }
      else if (has_cmd(prefix, "sed")) owner = "sed"
      else if (has_cmd(prefix, "grep")) owner = grep_fixed(prefix) ? "" : "grep"
      else owner = ""
      state = (c == "'") ? "SQ" : "DQ"
    }
    i++
  }
}

# 行末が（エスケープされていない）バックスラッシュで終わるか。奇数個なら継続。
function continues(s,   i, n) {
  n = 0
  i = length(s)
  while (i >= 1 && substr(s, i, 1) == "\\") { n++; i-- }
  return (n % 2) == 1
}

function report(kind, lineno, message, line) {
  printf "%s\t%s\t%d\t%s\t%s\n", ENVIRON["PORTABILITY_PATH"], kind, lineno, message, line
}

BEGIN {
  nrules = 0
  while ((getline ln < rulesfile) > 0) {
    if (ln ~ /^[[:space:]]*$/) continue
    tab = index(ln, "\t")
    if (tab == 0) continue
    rule_re[++nrules] = substr(ln, 1, tab - 1)
    rest = substr(ln, tab + 1)
    tab2 = index(rest, "\t")
    rule_msg[nrules] = (tab2 > 0) ? substr(rest, 1, tab2 - 1) : rest
    rule_branch[nrules] = ""
    if (tab2 > 0) {
      rest = substr(rest, tab2 + 1)
      tab3 = index(rest, "\t")
      rule_branch[nrules] = (tab3 > 0) ? substr(rest, 1, tab3 - 1) : rest
    }
  }
  close(rulesfile)
  skipped = 0
  scanned = 0
  inside = 0
  cont = 0
}

# ── 1 度目: ファイル全体の性質を拾う ────────────────────────────────────────
NR == FNR {
  src[FNR] = $0
  sub(/\r$/, "", src[FNR])
  nsrc = FNR
  if ($0 ~ /^[[:space:]]*set[[:space:]]/ && $0 ~ /pipefail/) has_pipefail = 1
  next
}

# 前後 1 行までのどこかに、分岐とみなす綴りがあるか。
function branch_near(re, n) {
  if (src[n] ~ re) return 1
  if (n > 1 && src[n - 1] ~ re) return 1
  if (n < nsrc && src[n + 1] ~ re) return 1
  return 0
}

# ── 2 度目: 本走査 ──────────────────────────────────────────────────────────
{
  line = $0
  sub(/\r$/, "", line)

  if (mode == "md") {
    # フェンスの開閉は単純な反転で判定しない。文書では「コードブロックの書き方」を
    # 示すためにフェンスを入れ子にすることがあり（外側を 4 個以上で囲む）、反転だと
    # 内側の開始で外へ出たことになる。以降の内外がずれ続け、コード内の綴りを見落とし、
    # 地の文を誤検出する。開いたときの長さを覚え、それ以上の長さで、かつ言語指定を
    # 持たない行だけを閉じとして扱う（CommonMark のフェンス規則）。
    fc = fence_char(line)
    fl = (fc == "") ? 0 : fence_len(line, fc)
    if (fl >= 3) {
      if (!inside) { inside = 1; open_len = fl; open_char = fc; next }
      if (fc == open_char && fl >= open_len && fence_only(line, fc)) { inside = 0; next }
      next
    }
    if (!inside) next
  }

  scanned++

  # 継続の判定は、行を読み飛ばす前に済ませる。飛ばした行でも論理行は続いている。
  carry = cont
  cont = continues(line)

  if (is_comment(line)) next
  if (has_bsd_ok(line)) { skipped++; next }

  # **存在確認は逃げ道そのものである。** `command -v foo` は「foo があるか」を見る
  # 書き方で、可搬性のための分岐を書く唯一の手段である。呼び出しではない。
  # 規則表に依らない一般の除外なので、ここで落とす。
  if (line ~ /(^|[^[:alnum:]_.-])command[[:space:]]+-v([[:space:]]|$)/) next

  scan(line, carry)

  if (bracket_escape(sed_regex_parts(sed_text), "t"))
    report("SED_BRACKET_TAB", FNR, "ブラケット式の中の \\t は BSD 系の sed でタブにならない。[[:space:]] を使うか、タブを変数へ作って渡す", line)

  if (bracket_escape(sed_regex_parts(sed_text), "n") || bracket_escape(awk_regex_parts(awk_text), "n") || bracket_escape(awk_v_text, "n") || bracket_escape(grep_text, "n"))
    report("BRACKET_BACKSLASH_N", FNR, "ブラケット式の中の \\n は改行にならない（バックスラッシュと n の集合になり、n を含む行を落とす）。行を絞ってから固定文字列で判定するか、意図する集合を明示する", line)

  if (awk_interval(awk_regex_parts(awk_text)) || awk_interval(awk_v_text))
    report("AWK_INTERVAL", FNR, "下限 2 以上の間隔指定は mawk が下限ちょうどにしか一致させない。回数を列挙するか、grep -E へ渡す。下限 1 の形は影響しない", line)

  if (grep_z_flag(line))
    report("GREP_DASH_Z_FLAG", FNR, "grep -Z は GNU 拡張で BSD 系には無い。1 ファイルずつ走査するか、別の手段で NUL 区切りを作る", line)  # bsd-ok: 報告文が検出対象の綴りそのものを持つ

  for (r = 1; r <= nrules; r++) {
    if (line !~ rule_re[r]) continue
    # 近く（前後 1 行まで）に BSD 側の綴りがあれば、分岐が完成しているとみなす。
    if (rule_branch[r] != "" && branch_near(rule_branch[r], FNR)) continue
    report("RULE", FNR, rule_msg[r], line)
  }

  if (has_pipefail) {
    for (k = 1; k <= npipes; k++) {
      if (!early_consumer(line, pipe_pos[k])) continue
      # 既存の `|| true` / `|| :` は意図的なガード。対象から外す。
      if (line ~ /\|\|[[:space:]]*(true|:)([[:space:]]|;|$)/) continue
      if (safe_producer(substr(line, pipe_seg[k], pipe_pos[k] - pipe_seg[k]))) continue
      # コマンド置換の中は、囲む文が条件文脈のときだけ報告する（冒頭参照）。
      if (!pipe_cond[k]) continue
      report("PIPEFAIL_SIGPIPE", FNR, "pipefail 下で早期終了する消費側へパイプしている。生産側が SIGPIPE で死ぬと判定が反転する。-print -quit や sed -n 1p のようにパイプを読み切る形へ直す", line)
    }
  }
}

END { printf "#STATS\t%d\t%d\n", skipped, scanned }
SCAN_EOF

# ── 自己診断 ─────────────────────────────────────────────────────────────────
#
# 両方向を見る。当たること（偽陰性＝常に緑になる壊れ方）と、当たらないこと（偽陽性）。
#
# **見本はこの行の外へ書けない。** 検出したい綴りそのものなので、ファイルへ書くと
# この検査が自分自身を拾う。見本は printf の引数として組み立て、**印はシェルの行
# コメントとして置く**（印が見本の中へ入ると、自己診断が逃げ道で素通りしてしまう）。
SELFTEST="$WORK/selftest"
mkdir -p "$SELFTEST"

# **`--` を渡さない。** BSD 系の awk が `--` を「オプションの終わり」として扱うか
# どうかを、この環境では確かめられない。扱わなければ `--` という名前のファイルを
# 開こうとして、配布先の macOS で自己診断が起動できずに落ちる。`--` の目的は
# オプションと紛れる名前を守ることなので、**絶対パスや `./` 前置で同じ目的を満たす。**
selftest_scan() {
  PORTABILITY_PATH="$2" awk -v rulesfile="$RULES" -v mode="$1" -f "$SCAN" "$2" "$2" 2>&1 \
    | sed '/^#STATS/d'
}

# 当たるべき見本（KIND<TAB>本文）。
# shellcheck disable=SC2016  # 見本の $ はリテラル。展開させると見本にならない
{
  printf 'SED_BRACKET_TAB\t%s\n' "sed -n 's/^[ \t]*x//p' f"                       # bsd-ok: 自己診断の見本
  printf 'SED_BRACKET_TAB\t%s\n' "sed -n 's/^[[:space:]\t]*x//p' f"               # bsd-ok: 自己診断の見本
  printf 'SED_BRACKET_TAB\t%s\n' "sed -n '/^[ \t]*x/p' f"                          # bsd-ok: 自己診断の見本
  printf 'BRACKET_BACKSLASH_N\t%s\n' "sed 's|^[^\\n]*x||' f"                       # bsd-ok: 自己診断の見本
  printf 'BRACKET_BACKSLASH_N\t%s\n' "sed 's1^[^\\n]*x1y1' f"                       # bsd-ok: 自己診断の見本
  printf 'SED_BRACKET_TAB\t%s\n' "sed 'sX^[ \t]*xXyX' f"                          # bsd-ok: 自己診断の見本
  printf 'GREP_DASH_Z_FLAG\t%s\n' 'xargs -0 grep -l -Z -a -f "$P" -- < "$T"'      # bsd-ok: 自己診断の見本
  printf 'GREP_DASH_Z_FLAG\t%s\n' 'grep -lZa -f pattern.txt -- "$path"'           # bsd-ok: 自己診断の見本
  printf 'RULE\t%s\n' 'd="$(mktemp -d)"'                                          # bsd-ok: 自己診断の見本
  printf 'RULE\t%s\n' 'readlink -f "$path"'                                       # bsd-ok: 自己診断の見本
  printf 'RULE\t%s\n' "sed -i 's/a/b/' f"                                        # bsd-ok: 自己診断の見本
  printf 'RULE\t%s\n' 'sed -i.bak s/a/b/ f'                                      # bsd-ok: 自己診断の見本
  printf 'RULE\t%s\n' 'stamp="$(date +%s%N)"'                                     # bsd-ok: 自己診断の見本
  printf 'AWK_INTERVAL\t%s\n' "awk '/^x{2,3}\$/ { print }' f"                       # bsd-ok: 自己診断の見本
  printf 'AWK_INTERVAL\t%s\n' "awk -v p=\"a{3,}\" '\$0 ~ p' f"                        # bsd-ok: 自己診断の見本
  printf 'AWK_INTERVAL\t%s\n' "awk '\$0 ~ \"a{3,}\"' f"                                 # bsd-ok: 自己診断の見本
  printf 'BRACKET_BACKSLASH_N\t%s\n' "grep -E 'A[^\\n]*B' f"                          # bsd-ok: 自己診断の見本
  printf 'BRACKET_BACKSLASH_N\t%s\n' "awk '/[^\\n]/ { print }' f"                      # bsd-ok: 自己診断の見本
  printf 'BRACKET_BACKSLASH_N\t%s\n' "sed -n 's/^[^\\n]*x//p' f"                       # bsd-ok: 自己診断の見本
  printf 'PIPEFAIL_SIGPIPE\t%s\n' 'if ! find . -name "*.md" | grep -q .; then :; fi'  # bsd-ok: 自己診断の見本
  printf 'PIPEFAIL_SIGPIPE\t%s\n' 'first="$(find . -type d | head -n 1)"; if ! v="$(find . | head -n 1)"; then :; fi'  # bsd-ok: 自己診断の見本
} > "$SELFTEST/must-hit.tsv"

# 当たってはいけない見本（本文のみ）。
# shellcheck disable=SC2016  # 見本の $ はリテラル。展開させると見本にならない
{
  printf '%s\n' "sed 's/\t/X/' f"                                                 # bsd-ok: 自己診断の見本
  printf '%s\n' "sed 's/x/a\nb/' f"                                               # bsd-ok: 自己診断の見本
  printf '%s\n' "sed 's/x/[\\n]/' f"                                              # bsd-ok: 自己診断の見本
  printf '%s\n' "sed 's/x/[\\t]/' f"                                              # bsd-ok: 自己診断の見本
  printf '%s\n' "sed 'y/ab/[\\n]/' f"                                             # bsd-ok: 自己診断の見本
  printf '%s\n' "sed 'y/[\\n]/xyz/' f"                                            # bsd-ok: 自己診断の見本
  printf '%s\n' "awk '/^x{1,3}\$/ { print }' f"                                   # bsd-ok: 自己診断の見本
  printf '%s\n' "grep -oE 'x{2,3}' f"                                             # bsd-ok: 自己診断の見本
  printf '%s\n' "grep -F '[^\\n]' f"                                               # bsd-ok: 自己診断の見本
  printf '%s\n' "grep --fixed-strings '[^\\n]' f"                                   # bsd-ok: 自己診断の見本
  printf '%s\n' "awk 'BEGIN { print \"{2,3}\" }' f"                                  # bsd-ok: 自己診断の見本
  printf '%s\n' "awk 'BEGIN { print \"[^\\n]\" }' f"                                 # bsd-ok: 自己診断の見本
  printf '%s\n' "awk '{ print \$1 }' f | grep -E 'x{2,3}'"                         # bsd-ok: 自己診断の見本
  printf '%s\n' "if [[ \"\${t:0:1}\" == \$'\\n' ]]; then :; fi"                      # bsd-ok: 自己診断の見本
  printf '%s\n' "printf '%s\\n' \"\$v\""                                            # bsd-ok: 自己診断の見本
  printf '%s\n' 'grep -z -f pattern.txt -- "$path"'                               # bsd-ok: 自己診断の見本
  printf '%s\n' 'sed -E "s/a/b/" f'                                              # bsd-ok: 自己診断の見本
  printf '%s\n' "sed -n 's/^- //p' f"                                            # bsd-ok: 自己診断の見本
  printf '%s\n' "sed 's/x1/y/' f"                                                # bsd-ok: 自己診断の見本
  printf '%s\n' 'grep --null -f pattern.txt -- "$path"'                           # bsd-ok: 自己診断の見本
  printf '%s\n' 'some-other-tool -Z "$path"'                                      # bsd-ok: 自己診断の見本
  printf '%s\n' 'd="$(mktemp -d "${TMPDIR:-/tmp}/x.XXXXXX")"'                      # bsd-ok: 自己診断の見本
  printf '%s\n' 'run_with_mktemp;'                                                # bsd-ok: 自己診断の見本
  printf '%s\n' 'if printf "%s" "$k" | grep -qi secret; then :; fi'               # bsd-ok: 自己診断の見本
  printf '%s\n' 'elif ! printf "%s" "$out" | grep -q PASS; then :'                # bsd-ok: 自己診断の見本
  printf '%s\n' 'if [ -n "$n" ] && ! printf "%s" "$o" | grep -qF "$n"; then :; fi' # bsd-ok: 自己診断の見本
  printf '%s\n' 'v="$(grep -n x f | head -n 1 | cut -d: -f1)"'                     # bsd-ok: 自己診断の見本
  printf '%s\n' 'if grep -q uv "$dc"; then fail "x: $(grep -n uv "$dc" | head -1)"; fi'  # bsd-ok: 自己診断の見本
  printf '%s\n' 'first="$(find . -type d | head -n 1 || true)"'                    # bsd-ok: 自己診断の見本
  printf '%s\n' 'if [ -z "$(find . -name "*.md" -print -quit)" ]; then :; fi'      # bsd-ok: 自己診断の見本
  printf '%s\n' 'if git ls-remote origin | grep refs/tags/v1 >/dev/null; then :; fi'  # bsd-ok: 自己診断の見本
} > "$SELFTEST/must-miss.txt"

# 当たるべき見本を 1 件ずつ走査する。KIND が一致しなければ検査が成立していない。
selftest_index=0
while IFS="$(printf '\t')" read -r want body; do
  [ -n "$want" ] || continue
  selftest_index=$((selftest_index + 1))
  sample="$SELFTEST/hit-$selftest_index.sh"
  printf 'set -euo pipefail\n%s\n' "$body" > "$sample"
  got="$(selftest_scan sh "$sample" | cut -f2 | sort -u | tr '\n' ' ')"
  case " $got " in
    *" $want "*) : ;;
    *) fail "自己診断に失敗しました: 「$body」から $want を検出できません（得た種別: ${got:-なし}）。検査が成立していないため失敗させます。" ;;
  esac
done < "$SELFTEST/must-hit.tsv"

while IFS= read -r body; do
  [ -n "$body" ] || continue
  selftest_index=$((selftest_index + 1))
  sample="$SELFTEST/miss-$selftest_index.sh"
  printf 'set -euo pipefail\n%s\n' "$body" > "$sample"
  got="$(selftest_scan sh "$sample")"
  if [ -n "$got" ]; then
    fail "自己診断に失敗しました: 「$body」を誤検出します（$got）。検査が成立していないため失敗させます。"
  fi
done < "$SELFTEST/must-miss.txt"

# 文書のフェンス判定も両方向で確かめる。地の文を拾うと、検査が文章の書き方に依存する。
# shellcheck disable=SC2016  # 見本の $ はリテラル。展開させると見本にならない
{
  printf '%s\n' '素の `mktemp` は macOS で落ちる。'                              # bsd-ok: 自己診断の見本
  printf '%s\n' '```bash'
  printf '%s\n' 'set -euo pipefail'
  printf '%s\n' 'd="$(mktemp -d)"'                                              # bsd-ok: 自己診断の見本
  printf '%s\n' '```'
  printf '%s\n' '`mktemp -d` を使う場合は注意する。'                              # bsd-ok: 自己診断の見本
} > "$SELFTEST/doc.md"
doc_hits="$(selftest_scan md "$SELFTEST/doc.md" | cut -f3 | tr '\n' ' ')"
if [ "$doc_hits" != "4 " ]; then
  fail "自己診断に失敗しました: 文書のフェンス内 4 行目だけを拾えません（得た行: ${doc_hits:-なし}）。検査が成立していないため失敗させます。"
fi

# 入れ子のフェンス。反転で判定すると内外がずれ続ける。
# shellcheck disable=SC2016  # 見本の $ はリテラル。展開させると見本にならない
{
  printf '%s\n' '````markdown'
  printf '%s\n' '```bash'
  printf '%s\n' 'set -euo pipefail'
  printf '%s\n' 'd="$(mktemp -d)"'                                              # bsd-ok: 自己診断の見本
  printf '%s\n' '```'
  printf '%s\n' '````'
  printf '%s\n' '素の `mktemp` は macOS で落ちる。'                              # bsd-ok: 自己診断の見本
} > "$SELFTEST/nested.md"
nested_hits="$(selftest_scan md "$SELFTEST/nested.md" | cut -f3 | tr '\n' ' ')"
if [ "$nested_hits" != "4 " ]; then
  fail "自己診断に失敗しました: 入れ子フェンスの 4 行目だけを拾えません（得た行: ${nested_hits:-なし}）。検査が成立していないため失敗させます。"
fi

# 逃げ道の印。理由付きは黙り、理由の無い印は黙らない。
# shellcheck disable=SC2016  # 見本の $ はリテラル。展開させると見本にならない
printf 'set -euo pipefail\nreadlink -f "$p" # bsd-ok: 代替を別経路で用意済み\n' > "$SELFTEST/marked.sh"
if [ -n "$(selftest_scan sh "$SELFTEST/marked.sh")" ]; then
  fail "自己診断に失敗しました: 理由付きの逃げ道の印が効いていません。検査が成立していないため失敗させます。"
fi
# shellcheck disable=SC2016  # 見本の $ はリテラル。展開させると見本にならない
printf 'set -euo pipefail\nreadlink -f "$p" # bsd-ok:\n' > "$SELFTEST/unmarked.sh"
if [ -z "$(selftest_scan sh "$SELFTEST/unmarked.sh")" ]; then
  fail "自己診断に失敗しました: 理由の無い逃げ道の印を認めてしまっています。検査が成立していないため失敗させます。"
fi

# ── 検査対象の列挙 ───────────────────────────────────────────────────────────

git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || fail "git の作業ツリーではありません。追跡ファイルを列挙できないため失敗させます。"

# 列挙は NUL 区切り。パス名に改行を含むファイルでも 1 レコードのまま崩れずに読める。
# ただし**報告の書式は行区切り**なので、改行を含むパスは報告の見た目が崩れる
# （検出そのものは効く）。走査の可否と報告の見やすさを分けて考える。
git ls-files -z -- '*.sh' '*.md' > "$TRACKED" \
  || fail "git ls-files に失敗しました。追跡ファイルを列挙できません。"

tracked_count=0
target_count=0
skipped_paths=0
bsd_ok_marks=0
scanned_lines=0

: > "$REPORT"
: > "$AWK_ERR"

while IFS= read -r -d '' path; do
  tracked_count=$((tracked_count + 1))
  # シンボリックリンクと実体の無いものは走査対象が無い。
  if [ -L "$path" ] || [ ! -f "$path" ]; then
    skipped_paths=$((skipped_paths + 1))
    continue
  fi
  target_count=$((target_count + 1))
  case "$path" in
    *.md) scan_mode="md" ;;
    *)    scan_mode="sh" ;;
  esac
  # パスは環境変数で渡す（上記 scan.awk 冒頭の理由）。`./` を前置してオプションと
  # 紛れる名前を避け、`--` は渡さない（同）。
  out="$(PORTABILITY_PATH="$path" awk -v rulesfile="$RULES" -v mode="$scan_mode" -f "$SCAN" "./$path" "./$path" 2>>"$AWK_ERR")" \
    || fail "awk が異常終了しました（$path）。検査が成立していないため失敗させます。"
  # 統計行と欠陥行を分ける。パイプの読み手に早期終了するものを置かない
  # （この検査自身が禁じている形である）。
  stats="$(printf '%s\n' "$out" | sed -n 's/^#STATS\t//p')"
  bsd_ok_marks=$((bsd_ok_marks + $(printf '%s' "$stats" | cut -f1)))
  scanned_lines=$((scanned_lines + $(printf '%s' "$stats" | cut -f2)))
  printf '%s\n' "$out" | sed '/^#STATS/d' >> "$REPORT"
done < "$TRACKED"

if [ -s "$AWK_ERR" ]; then
  printf '[portability] 走査中にエラーが出ました。検査が成立していないため失敗させます:\n' >&2
  sed 's/^/[portability]     /' "$AWK_ERR" >&2
  echo "SHELL_PORTABILITY_FAIL"
  exit 1
fi

[ "$tracked_count" -gt 0 ] \
  || fail "追跡している *.sh / *.md が 1 件もありません。検査していないことと、綴りが無いことは別なので失敗させます。"
[ "$target_count" -gt 0 ] \
  || fail "走査できる追跡ファイルが 1 件もありません（全件が実体なし、またはリンク）。検査が成立していないため失敗させます。"

# ── 結果 ─────────────────────────────────────────────────────────────────────

violations="$(sed -n '/./p' "$REPORT" | sed -n '$=')"
[ -n "$violations" ] || violations=0

printf '[portability] 照合したパス: 追跡 %s 件 / 走査 %s 件（実体なし・リンク %s 件）/ %s 行（逃げ道の印 %s 件）\n' \
  "$tracked_count" "$target_count" "$skipped_paths" "$scanned_lines" "$bsd_ok_marks"

if [ "$violations" -gt 0 ]; then
  while IFS="$(printf '\t')" read -r path kind lineno message line; do
    [ -n "$path" ] || continue
    printf '[portability] %s:%s: [%s] %s\n' "$path" "$lineno" "$kind" "$message" >&2
    printf '[portability]     %s\n' "$line" >&2
  done < "$REPORT"
  printf '[portability] BSD 系（macOS）で落ちる綴りを %s 件検出しました。\n' "$violations" >&2
  printf '[portability] 代替を用意した上での意図的な使用なら、その行へ「# bsd-ok: 理由」を付けること。\n' >&2
  echo "SHELL_PORTABILITY_FAIL"
  exit 1
fi

echo "SHELL_PORTABILITY_PASS"
exit 0
TMPL
      ;;
    'scripts/check-table-breaks.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# check-table-breaks.sh — Markdown の表の途中へ段落が差し込まれ、続く行が表として
# 描画されなくなっていないかを機械で見る
#
# ══════════════════════════════════════════════════════════════════════════════
# なぜ機構で押さえるか
# ══════════════════════════════════════════════════════════════════════════════
#
# ある利用プロジェクトでは、複数のセッションが同じ文書を同時に触り、表の途中へ
# 段落を差し込む形で実際に踏んだ。表の途中へ段落を差し込むと、**続く行は表では
# なくなる**——GFM の表は「見出し行＋区切り行」で始まる 1 つのブロックなので、
# 間に段落が入るとそこで表が終わり、残りの行は `| a | b |` という**ただの文字列の
# 段落**として描画される。
#
# **git も、既存のどの検査も捕まえない。** 差分としては正しい行の追加であり、
# 綴りも壊れていない。壊れているのは**ブロックの境界**だけで、これは描画するまで
# 見えない。崩れた先の情報は、表の一部ではない浮いた文字列になり、規範として
# 読めなくなる。
#
# 目で見て気づけるなら人のレビューでよい。**描画しないと見えないものは、読んでも
# 気づけない。** `.ai-playbook/shared-ai-rules.md` 12 章「機構化の判断基準」に
# 照らして機構へ移す。ここで見るのは「気をつけたか」ではなく「崩れているか」なので、
# 儀式では通過できない。
#
# ══════════════════════════════════════════════════════════════════════════════
# 何をもって「崩れている」とするか
# ══════════════════════════════════════════════════════════════════════════════
#
# **`|` で始まる行が連続する塊の先頭を、表の先頭とみなす。** 表の先頭であるなら、
# **次の行は区切り行（`|---|---|` 等）でなければならない。** そうでないものを数え、
# 0 件であることを見る。塊の先頭は「直前が `|` 行ではない行」で決まり、直前が
# 空行（BLANK）でも本文の段落（TEXT）でも同じに扱う——GFM は表が段落へ空行なしで
# 割り込むことを許すため、直前が段落であることは「表ではない」根拠にならない。
#
#   | a | b |     ← 塊の先頭。次が区切り行なので、これは正しい表の始まり
#   |---|---|
#   | 1 | 2 |
#
#   （段落が差し込まれた）
#
#   | 3 | 4 |     ← 塊の先頭だが、次が区切り行ではない → **崩れている**
#   | 5 | 6 |
#
# 表の残骸が 1 行だけ（次が空行や本文）の場合も同じ判定で当たる。区切り行だけが
# 取り残された形（見出し行と区切り行の間に段落が入った場合）も、`|` で始まる行と
# して同じ経路で当たる。段落の直後に空行を挟まず `|` 行が続く形（段落が表へ
# 割り込んだ結果、続く行が本文の直後に取り残される形そのもの）も同じ経路で当たる。
#
# ── blockquote の中も対象にする ──────────────────────────────────────────────
#
# **`> |` で始まる表も同じように崩れる。** 引用の中でも GFM の表はブロックとして
# 解釈されるため、性質はまったく同じである。行頭の `>` を（入れ子も含めて）取り
# 除いてから判定する。引用の中の空行は `>` だけの行なので、取り除いた結果が空に
# なることで自然に空行として扱われる。
#
# ══════════════════════════════════════════════════════════════════════════════
# 何を見ないか（意図的に範囲外。この検査が見ていると誤解しないために明記する）
# ══════════════════════════════════════════════════════════════════════════════
#
# - **コードブロック（``` / ~~~ で囲まれた範囲）の中は見ない。** そこに書かれた `|` は
#   表ではなく**出力例の文字**であり、区切り行を足して直すことができない（直したら
#   実際の出力ではなくなる）。**直せない指摘を出す検査は、そのうち丸ごと外される。**
#
#   出力例の貼り直しは日常的に起きるため、除外を入れておかないと次の形で偽陽性が
#   起きる。
#
#     ```
#     $ report
#                       ← 出力に含まれる空行
#     | 品質 | 時間 |    ← 除外が無いと、ここが「表の先頭」に見える
#     | q9 | 5,359 ms |
#     ```
# - **区切り行の桁数は数えない。** GFM は見出し行と区切り行の桁数一致を要求するが、
#   ここでは「区切り行の形をしているか」までしか見ない。桁数のずれは**描画は
#   されるが列がずれる**という別の崩れ方で、この検査の関心事（続く行が表でなくなる）
#   とは別である。要るなら別の検査として足すこと。
# - **先頭に `|` を持たない表は見ない**（`a | b` / `--|--` の形）。GFM では書けるが、
#   判定を広げると本文中の `|` を含む段落を拾い始める。**偽陽性を出さないほうを採る。**
#   ただし区切り行だけは例外で、先頭 `|` の有無に関わらず区切り行として認識する
#   （`| a | b |` の次の行が `--- | ---` の形でも GFM は妥当な表として描画するため、
#   ここを見ないと先頭 `|` の無い区切り行を使うだけの正しい表を誤検知する）。
#
#   **この除外はヘッダー行にも及ぶ。** ヘッダー行自体が先頭 `|` を持たない形
#   （`a | b` / `--- | ---` / `c | d` のように全行が先頭 `|` を省略した表）は、
#   ヘッダー行が `cls[]` 上そもそも ROW に分類されないため、この検査の走査対象に
#   一切乗らない。その表が段落で分断されても検知しない。GFM としては有効な表で
#   あり、これは**意図的な対象外**であって見落としではない（判定を広げると上記の
#   偽陽性が増えるため、偽陽性を出さないほうを選んでいる）。**自動修正や検知の
#   拡張は行わない。** テスト（`packages/devcontainer-bootstrap/tests/test-check-table-breaks.sh`）
#   にこの対象外の挙動を固定するフィクスチャを置き、黙って挙動が変わらないようにする。
# - **Markdown 全般の lint はしない。** 汎用 linter の導入は影響範囲が変更行数に
#   比例せず、別の判断が要る。**この 1 形だけを見る。**
#
# 承知のうえで受け入れた寛容さ:
#   - 字下げ 4 文字以上の `|` 行も表の行として扱う。Markdown では字下げコードブロック
#     になりうる形だが、箇条書きの中に字下げされた表を書く文書は実在しうる一方、
#     字下げコードブロックはコード例をすべてフェンスで書く運用であれば存在しない。
#     **実在するほうを拾う。**
#   - `---` のように桁が 1 つしかない行も区切り行とみなす。水平線と区別できないが、
#     **区切り行と読めるものを広く通す向き**なので、偽陽性は増えない。
#   - CRLF 改行の文書も扱う。行末の `\r` は読み込み直後に取り除く（`scripts/check-control-chars.sh`
#     が CR を CRLF という改行の流儀の一部として許容しているのに対し、こちらが `\r` を
#     未処理のまま残すと、空行・区切り行・閉じフェンスの判定がことごとく揃わなくなり、
#     CRLF の文書だけ誤検知する）。
#
# ══════════════════════════════════════════════════════════════════════════════
# 決めた 3 点とその理由
# ══════════════════════════════════════════════════════════════════════════════
#
# ── 1. 対象範囲: **追跡している Markdown 全部**
#
# 崩れ方は文書に固有ではない。表を持つ文書なら等しく起きる。踏んだ 1 本だけを
# 見る検査は、次に踏む文書を見ていない。
#
# **一覧をここへ書き並べない。** 書き並べると、文書を 1 本足した日から検査だけが
# 古い一覧を見続ける（`.ai-playbook/shared-ai-rules.md` 12 章「一覧の複製は機械照合
# で担保する」）。`git ls-files` から受け取れば、足した文書はその日から対象になる。
#
# README や規範文書も含める。**追跡されている＝共有される＝誰かが読む**からで、
# 読まれる文書が崩れることに違いは無い。範囲を絞って得られるものが無い。
#
# ── 2. 単一入口へ入れる: **`scripts/acceptance.sh` の衛生検査の並びへ置く**
#
# **入れる。** bash と awk と git しか要らず、ネットワークも認証も外部の道具も
# 要らない検査は、ローカル層にそのまま収まる。
#
# **そして、外すと意味を失う種類の検査である。** 複数のセッションが同じ文書を
# 同時に触った日で、そのとき誰も手で叩かなかったから通り抜けた。思い出して
# 叩く運用は破綻する。
#
# `scripts/verify.sh` から直接呼ばず `scripts/acceptance.sh` へ置くのは、verify.sh が
# 直接呼ぶのを機密混入という別格の関心事に限っているためである
# （`scripts/check-no-secrets.sh` と同じ扱い）。並びは制御文字検査の直後、
# 言語のマニフェストに依存しない衛生検査の層に置く。
#
# ── 3. 既存文書の扱い: **除外規定は設けない**
#
# 除外を設けない。**将来この検査が当たったときは直すこと。** ここへ除外を足す前に
# 考えること: この検査が当たるのは「読み手に表として見えていない箇所」であり、
# **除外するとは、崩れたままにすると決めることである。** 表として見せる意図が無い
# のなら、それは表ではないので `|` で書かない形（コードブロックか箇条書き）へ
# 直すのが素直である。除外を足すなら、**その文書のその箇所をなぜ崩れたままに
# するのかをここへ書く。**
#
# ══════════════════════════════════════════════════════════════════════════════
# 検査が成立していないことを合格にしない
# ══════════════════════════════════════════════════════════════════════════════
#
# git 管理外での実行と、git コマンド自体の失敗（`git ls-files` が異常終了するなど）は、
# 「表が崩れていない」ことを意味しない。空の出力を「該当なし」と読むと、検査して
# いないのに合格になる。この 2 つは失敗として扱う。
#
# 一方、**追跡している Markdown が 1 件も無い場合と、Markdown はあるが表（正しい
# ものも崩れたものも）が 1 つも無い場合は、失敗させない。** どちらも「表が無い」
# 状態であり、「表が崩れていない」ことと両立する正当な状態である。配布直後の
# プロジェクト（`--with-playbook` を選ばない既定構成は Markdown を 1 本も生成
# しない）や、箇条書き中心で表を使わない文書はこの状態に日常的になる。プロジェクトの
# 実体に表の実在を要求すると、表を使わない配布先で常に失敗する検査になってしまう。
#
# 判定の要であるフェンス追跡や引用符の除去が壊れて全部コード扱いになるような
# リグレッションは、プロジェクトの実体に表が実在するかどうかとは別に、**起動時の
# 自己診断**（崩れた表を必ず検出すること、正しい表・引用内の表・コードブロック内の
# `|` を誤検出しないこと、正しい表を合成入力から 2 つ数えられることを、毎回合成した
# 入力で確かめる）が独立に検出する。
#
# 速度:
#   ファイルごとに awk を 1 回起こすので、費用はファイル数にほぼ比例する。目に見えて
#   遅くなったら、awk を 1 回にまとめる（FILENAME ごとの状態を持たせる）のが素直である。
#
# 使い方:
#   bash scripts/check-table-breaks.sh
#
# 終了コード:
#   0 = TABLE_BREAKS_PASS
#   1 = TABLE_BREAKS_FAIL（表が崩れている、または検査が成立しなかった）
set -euo pipefail

# 正規表現の照合順をバイト順に固定する
# （scripts/check-control-chars.sh / check-no-secrets.sh と同じ理由）。
export LC_ALL=C

# 検査はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
# 任意の作業ディレクトリから起動しても結果が不変になるよう、起動時 CWD に依存しない。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

fail() {
  printf '[table-breaks] %s\n' "$1" >&2
  echo "TABLE_BREAKS_FAIL"
  exit 1
}

# ── 判定本体 ─────────────────────────────────────────────────────────────────
#
# 1 ファイルを丸ごと読み、2 段で見る。
#   1 段目: 全行を分類する（フェンスの内外・空行・区切り行・表の行）。フェンスの
#           開閉は順に見ないと決まらないので、必ず先頭から通す。
#   2 段目: 分類の並びだけを見て判定する。次の行の分類が要るため、1 段目とは分ける。
#
# 出力は種別付きの行（HIT / NEXT / UNCLOSED / STAT）で、集計は呼び出し側が行う。
#
# awk は mawk（Debian 既定）を前提に、POSIX の範囲だけで書く
# （gensub 等の gawk 拡張は使わない。scripts/check-shell-portability.sh が固定している
# 移植性方針と同じ考え方）。
#
# awk プログラム全体を単一引用符で囲む。中の $0 / $1 等はシェルではなく awk が
# 解釈する変数で、シェル側で展開させてはならない。
# shellcheck disable=SC2016
AWK_PROG='
# 行頭の空白と blockquote の `>`（入れ子を含む）を取り除く。
function strip_quote(line,   s) {
  s = line
  sub(/^[ \t]+/, "", s)
  while (s ~ /^>/) {
    sub(/^>/, "", s)
    sub(/^[ \t]+/, "", s)
  }
  return s
}

# 区切り行（`|---|---|` / `| :--- | ---: |` / `---`）の形をしているか。
# `-` を 1 つ以上含むことを併せて見る（空行が範囲指定の隙間で当たらないように）。
function is_delim(s) {
  if (s !~ /-/) return 0
  return s ~ /^\|?[ \t]*:?-+:?[ \t]*(\|[ \t]*:?-+:?[ \t]*)*\|?[ \t]*$/
}

# フェンス（``` / ~~~）の記号の連なりの長さ。フェンスでなければ 0。
function fence_len(s,   c, n) {
  c = substr(s, 1, 1)
  if (c != "`" && c != "~") return 0
  n = 0
  while (substr(s, n + 1, 1) == c) n++
  if (n < 3) return 0
  return n
}

BEGIN { n = 0 }
{
  # CRLF 改行の文書では、RS="\n" の既定分割でも各行末に \r が残る。scripts/check-control-chars.sh
  # は CR を CRLF という改行の流儀の一部として許容しており、それと矛盾しないよう、ここでも
  # \r を行の一部として扱わない（空行判定・区切り行判定・閉じフェンス判定のいずれも
  # 末尾の [ \t]*$ で \r を吸収できず、CRLF の文書だけ誤検知する経路になるため）。
  sub(/\r$/, "", $0)
  raw[++n] = $0
}

END {
  # ── 1 段目: 分類 ──────────────────────────────────────────────────────────
  #
  # cls[i]: "CODE"（フェンスの行、およびその中身）/ "BLANK" / "ROW"（`|` 始まり）/ "TEXT"
  # delim[i]: その行が区切り行の形をしているか（フェンスの外だけで意味を持つ）
  infence = 0
  fch = ""
  flen = 0
  for (i = 1; i <= n; i++) {
    s = strip_quote(raw[i])
    delim[i] = 0
    fl = fence_len(s)
    if (fl > 0) {
      c = substr(s, 1, 1)
      if (!infence) {
        infence = 1; fch = c; flen = fl
      } else if (c == fch && fl >= flen) {
        # 閉じるフェンスは記号の後ろに空白しか置けない（開くほうは情報文字列を取れる）。
        rest = substr(s, fl + 1)
        if (rest ~ /^[ \t]*$/) { infence = 0; fch = ""; flen = 0 }
      }
      cls[i] = "CODE"
      continue
    }
    if (infence) { cls[i] = "CODE"; continue }
    if (s == "") { cls[i] = "BLANK"; continue }
    delim[i] = is_delim(s)
    if (substr(s, 1, 1) == "|") { cls[i] = "ROW"; continue }
    cls[i] = "TEXT"
  }

  # フェンスが閉じないまま終わった場合、そこから後ろを全部コードとして黙らせている。
  # 検査が届かなかった範囲があることを呼び出し側へ伝える（緑にしない材料になる）。
  #
  # 出力に FILENAME を含めない。呼び出し側（シェル）はファイルを 1 本ずつ処理して
  # おり、対象パスは既に呼び出し側が知っている。ここへ含めると、パス名に改行を
  # 含むファイル（レアだが実在しうる。scripts/check-no-secrets.sh が NUL 区切りの
  # 列挙へ移った経緯そのもの）で 1 レコードが複数行へ割れ、呼び出し側のタブ区切り
  # 読み取りがフィールド境界を誤り、以降の HIT/STAT が数え損なわれる（検査が
  # 壊れているのに TABLE_BREAKS_PASS になりうる、実害の大きい形）。
  if (infence) print "UNCLOSED"

  # ── 2 段目: 判定 ──────────────────────────────────────────────────────────
  #
  # `|` 始まりの行が連続する塊（ROW の連なり）の**先頭**を表の先頭候補とみなし、
  # 次の行が区切り行かを見る。塊の 2 行目以降（直前も ROW）は継続行として
  # スキップする——判定は塊ごとに 1 回でよく、継続行まで毎回見直す必要はない。
  #
  # 直前が BLANK かどうかは条件にしない。**段落の直後に空行を挟まず `|` 行が
  # 続く形**（表の途中へ段落を差し込んだ結果、続く行が本文の直後に取り残される
  # 形そのもの）も表の先頭候補として扱わないと、まさにこの検査が捕まえたい壊れ方の
  # 一部を見落とす。GFM は表が段落へ割り込むこと（空行なしで表が始まること）を
  # 許すため、直前が TEXT であることは「表ではない」根拠にならない。
  #
  # 継続行かどうかは「直前が ROW かどうか」の単純な 1 行前参照では決まらない。
  # 区切り行は先頭 `|` を省略できる（`| a | b |` の次の行が `--- | ---` でも GFM は
  # 妥当な表として描画する）ため、先頭 `|` を持たない区切り行は cls[] 上は TEXT の
  # ままだが、delim[] では区切り行として認識している。
  #
  # state は 3 値を持つ（2 値の in_table では表せない区別がある）。
  #   0 = IDLE          表の外。
  #   1 = HEADER        直前の行を表のヘッダー行として確定させた直後で、次の 1 行が
  #                      その区切り行（先頭 `|` の有無を問わない）であることを期待する。
  #   2 = BODY          区切り行まで確定し、データ行を読んでいる区間。
  #
  # **2 と 1 を分けるのが要点。** state を 1 か所（in_table のような 2 値）にまとめると、
  # データ行を読んでいる区間（本来の BODY）でも「直前が区切り行の形」を無条件に
  # 継続として受け入れてしまい、**表と無関係な水平線（`---` だけの行）がデータ行の
  # 直後に来ただけで、その先の取り残された残骸を見落とす**——水平線も is_delim() を
  # 満たすため、「区切り行の形をした行」というだけでは、それが今読んでいる表の
  # 区切り行なのか、表が終わったあとの無関係な水平線なのかを区別できない。
  # delim[] の形をした TEXT 行を「区切り行として消費してよい」のは、**ヘッダー行を
  # 確定させた直後（state == HEADER）に限る。** BODY（state == 2）でその形に出会っても
  # 区切り行としては消費せず、表の終わりとして扱う（IDLE へ戻す）。
  IDLE = 0; HEADER = 1; BODY = 2
  tables = 0
  hits = 0
  state = IDLE
  for (i = 1; i <= n; i++) {
    if (cls[i] == "BLANK") { state = IDLE; continue }
    if (cls[i] == "CODE") { state = IDLE; continue }
    if (cls[i] == "TEXT") {
      # ヘッダー行確定の直後だけ、区切り行の形をした行を消費して BODY へ進む。
      if (state == HEADER && delim[i]) { state = BODY; continue }
      state = IDLE
      continue
    }
    # cls[i] == "ROW"
    if (state == BODY) continue
    if (state == HEADER) {
      # 先頭 `|` を持つ区切り行（`|---|---|` 等）はここで消費する。HEADER へ遷移した
      # 時点で delim[i] は確認済み（tables++ の条件そのもの）なので、ここでは
      # 判定し直さず BODY へ進むだけでよい。
      state = BODY
      continue
    }
    # state == IDLE: 表の先頭候補。
    if (i < n && delim[i + 1]) { tables++; state = HEADER; continue }
    hits++
    printf "HIT\t%d\t%s\n", i, raw[i]
    if (i < n) printf "NEXT\t%d\t%s\n", i + 1, raw[i + 1]
    else printf "NEXT\t%d\t（ファイル末尾）\n", i
    # 取り残された残骸のブロックにつき 1 回だけ報告する。BODY へ進めておき、
    # 同じ塊の続く行（cls が ROW のまま連なる行）を継続として黙らせる——1 つの
    # 壊れ方を行ごとに重複して報告しないため（BLANK / CODE に出会えば次の塊として
    # 改めて判定される）。
    state = BODY
  }
  printf "STAT\t%d\t%d\t%d\n", n, tables, hits
}
'

# 1 ファイルを走査し、種別付きの行を標準出力へ返す。
scan_one() {
  awk "$AWK_PROG" "$1"
}

# ── 自己診断 ─────────────────────────────────────────────────────────────────
#
# 両方向を見る。当たること（偽陰性＝常に緑になる壊れ方）と、当たらないこと（偽陽性）。
# awk が早期終了しても影響しないよう、標準入力ではなくプロセス置換のファイルで渡す。

# (1) 表の途中へ段落が差し込まれた形は、必ず当たること。
selftest_broken="$(scan_one <(printf '| a | b |\n|---|---|\n| 1 | 2 |\n\n差し込まれた段落。\n\n| 3 | 4 |\n| 5 | 6 |\n') || true)"
case "$selftest_broken" in
  *HIT*) ;;
  *) fail "自己診断に失敗しました: 段落が差し込まれた表を検出できません。検査が成立していないため失敗させます。" ;;
esac

# (1b) 段落の直後に空行を挟まず取り残された行（空行を挟む形より見落としやすい）も、
# 必ず当たること。
selftest_broken_noblank="$(scan_one <(printf '本文。\n差し込まれた続きの行です。\n| reviewer | 取り残された行 |\n') || true)"
case "$selftest_broken_noblank" in
  *HIT*) ;;
  *) fail "自己診断に失敗しました: 空行を挟まず取り残された行を検出できません。検査が成立していないため失敗させます。" ;;
esac

# (1c) 先頭 `|` の無い区切り行を使う正しい表は当たらないこと。区切り行の直後の
# データ行を「新しい表の先頭」と誤認していないかの確認。
selftest_nopipe_delim="$(scan_one <(printf '| a | b |\n--- | ---\n| 1 | 2 |\n| 3 | 4 |\n') || true)"
case "$selftest_nopipe_delim" in
  *HIT*) fail "自己診断に失敗しました: 先頭 | の無い区切り行を使う正しい表を誤検出します。検査が成立していないため失敗させます。" ;;
esac

# (1d) 表と無関係な水平線（`---` だけの行）の直後に取り残された表の残骸は、
# 必ず当たること。水平線も is_delim() を満たすため、直前行が delim[] の形を
# しているというだけで継続扱いにすると、この形を見落とす。
selftest_broken_after_hr="$(scan_one <(printf 'text\n---\n| c | d |\n| e | f |\n') || true)"
case "$selftest_broken_after_hr" in
  *HIT*) ;;
  *) fail "自己診断に失敗しました: 無関係な水平線の直後に取り残された残骸を検出できません。検査が成立していないため失敗させます。" ;;
esac

# (1e) 正しい表の**データ行の直後**に無関係な水平線が来て、その先に残骸が続く形も、
# 必ず当たること（(1d) はヘッダー行の前、こちらはデータ行の後という別の位置）。
# state を HEADER / BODY で分けずに 1 つの真偽値へ畳むと、BODY（データ行を読んで
# いる区間）でも「直前が区切り行の形」を無条件の継続とみなしてしまい、この形を
# 見落とす。
selftest_broken_after_data_hr="$(scan_one <(printf '| a | b |\n|---|---|\n| 1 | 2 |\n---\n| 残骸 |\n') || true)"
case "$selftest_broken_after_data_hr" in
  *HIT*) ;;
  *) fail "自己診断に失敗しました: データ行の直後の無関係な水平線に続く残骸を検出できません。検査が成立していないため失敗させます。" ;;
esac

# (2) 正しい表・引用内の表・コードブロック内の `|`・表の直後に空行を挟んだ段落は、
#     いずれも当たらないこと。**この 4 つが偽陽性の主な候補である。**
# バッククォート（コードフェンス）を含む単一引用符文字列。展開させない意図で
# 単一引用符にしている。
# shellcheck disable=SC2016
selftest_clean="$(scan_one <(printf '| a | b |\n|---|---|\n| 1 | 2 |\n\n表の直後の段落。\n\n> | c | d |\n> |---|---|\n> | 3 | 4 |\n\n```\n| これは出力例 |\n| 区切り行を持たない |\n```\n\n本文。\n') || true)"
case "$selftest_clean" in
  *HIT*) fail "自己診断に失敗しました: 正しい表（引用内・コードブロック内を含む）を誤検出します。検査が成立していないため失敗させます。" ;;
esac
# STAT の tables=2（本文の表と引用内の表）/ hits=0 まで見る。「当たらない」だけだと、
# 全部をコード扱いする壊れ方（常に緑）を見逃す。
case "$selftest_clean" in
  *"	2	0") ;;
  *) fail "自己診断に失敗しました: 正しい表を 2 つ数えられません。フェンスや引用の扱いが壊れています。" ;;
esac

# ── 検査対象の列挙 ───────────────────────────────────────────────────────────

git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || fail "git の作業ツリーではありません。対象文書を列挙できないため失敗させます。"

# 列挙は NUL 区切り。パス名に改行を含むファイルでも 1 レコードのまま崩れずに読める
# （scripts/check-control-chars.sh と同じ扱い）。
#
# 一時ファイルへ書き出してから読む。`done < <(git ls-files ...)` のようにプロセス
# 置換へ直接つなぐと、bash はプロセス置換内のコマンドの終了コードを呼び出し元へ
# 伝播しない（set -e でも捕まらない）。index の破損等で git ls-files が異常終了
# しても targets が空のまま次段へ進み、「表が無いので合格」という別の正当な経路と
# 区別が付かなくなる（検査が成立していないことを合格にしない、に反する）。
LIST_FILE="$(mktemp "${TMPDIR:-/tmp}/check-table-breaks-list.XXXXXX")" \
  || fail "一時ファイルを作成できません。対象文書の列挙が成立しません。"
# SCAN_OUT は下の走査段で使う。ここでまとめて作り、1 つの trap で両方を消す。
SCAN_OUT="$(mktemp "${TMPDIR:-/tmp}/check-table-breaks-scan.XXXXXX")" \
  || fail "一時ファイルを作成できません。走査結果を保存できません。"
trap 'rm -f "$LIST_FILE" "$SCAN_OUT"' EXIT

git ls-files -z '*.md' '*.markdown' > "$LIST_FILE" \
  || fail "git ls-files に失敗しました。対象文書を列挙できません。"

targets=()
while IFS= read -r -d '' path; do
  # 実体が無いもの（削除済み・サブモジュール）とシンボリックリンクは走査しない。
  [[ -L "$path" ]] && continue
  [[ -f "$path" ]] || continue
  targets+=("$path")
done < "$LIST_FILE"

# 追跡している Markdown が 1 件も無くても、ここでは失敗させない（理由は冒頭
# 「検査が成立していないことを合格にしない」を参照）。targets が空のまま次段へ進む。

# ── 走査 ─────────────────────────────────────────────────────────────────────

total_lines=0
total_tables=0
total_hits=0
unclosed=0

# 空配列を "${targets[@]}" で展開すると、bash 3.2（macOS の既定）では set -u 下で
# unbound variable エラーになる（4.4 で修正された既知の差）。0 件のときは展開せず
# ループを素通りさせる。
if [[ "${#targets[@]}" -gt 0 ]]; then
  for path in "${targets[@]}"; do
    # scan_one（awk）の結果を一時ファイルへ落としてから読む。
    # `done < <(scan_one "$path")` のようにプロセス置換へ直接つなぐと、bash は
    # プロセス置換内のコマンドの終了コードを呼び出し元へ伝播しない（set -e でも
    # 捕まらない）。読み取り不能・awk 自体の異常終了などで scan_one が失敗しても、
    # 出力が空のまま次のファイルへ進んでしまい、total_tables / total_hits が
    # 0 のまま「表が無いので合格」という正当な経路と区別が付かなくなる
    # （検査が成立していないことを合格にしない、に反する）。
    scan_rc=0
    scan_one "$path" > "$SCAN_OUT" || scan_rc=$?
    [[ "$scan_rc" -eq 0 ]] \
      || fail "$path の走査に失敗しました（awk 終了コード ${scan_rc}）。検査が成立していないため失敗させます。"

    while IFS=$'\t' read -r kind a b c; do
      case "$kind" in
        HIT)
          printf '[table-breaks] %s:%s: 表の先頭に見えますが、次の行が区切り行ではありません。\n' "$path" "$a" >&2
          printf '[table-breaks]     %s\n' "$b" >&2
          ;;
        NEXT)
          printf '[table-breaks]   次の行 %s: %s\n' "$a" "$b" >&2
          ;;
        UNCLOSED)
          printf '[table-breaks] %s: コードブロックが閉じていません。閉じ忘れた位置から先は走査できていません。\n' "$path" >&2
          unclosed=$((unclosed + 1))
          ;;
        STAT)
          total_lines=$((total_lines + a))
          total_tables=$((total_tables + b))
          total_hits=$((total_hits + c))
          ;;
      esac
    done < "$SCAN_OUT"
  done
fi

# ── 結果 ─────────────────────────────────────────────────────────────────────

printf '[table-breaks] %s ファイル / %s 行を走査し、正しい表を %s 個数えました。\n' \
  "${#targets[@]}" "$total_lines" "$total_tables"

# 正しい表・崩れた表のどちらも 1 件も無いのは、**このプロジェクトが表を持たない**
# 場合に日常的に起きる（配布直後のプロジェクトや、箇条書き中心の README 等）。
# 「表が無いこと」と「表が崩れていないこと」は両立するので、これを不合格にはしない。
#
# 判定の要であるフェンス追跡や引用符の除去が壊れる（全部コード扱いになる等）
# リグレッションは、この後の走査ではなく**起動時の自己診断**（合成した入力で
# 正しい表を 2 つ数えられることを毎回確かめる）が独立に検出する。したがって
# ここでプロジェクトの実体に表が実在することまでは要求しない。
if [[ "$total_tables" -eq 0 && "$total_hits" -eq 0 ]]; then
  # 単一引用符内のバッククォートはリテラル表示のためで、展開させない。
  # shellcheck disable=SC2016
  printf '[table-breaks] 追跡した Markdown に表（`|` 区切りのブロック）が見つかりませんでした。検証対象が無いため合格として扱います。\n'
fi

# 閉じないコードブロックは、その先を丸ごと走査対象から落とす。表の崩れとしては
# 報告しないが、**見ていない範囲がある**まま緑にはしない。
if [[ "$unclosed" -gt 0 ]]; then
  printf '[table-breaks] コードブロックが閉じていない文書が %s 件あります。閉じてください。\n' "$unclosed" >&2
  echo "TABLE_BREAKS_FAIL"
  exit 1
fi

if [[ "$total_hits" -gt 0 ]]; then
  # 単一引用符内のバッククォートはリテラル表示のためで、展開させない。
  # shellcheck disable=SC2016
  printf '[table-breaks] 表として描画されない `|` の並びを %s 件検出しました。\n' "$total_hits" >&2
  printf '[table-breaks] 表の途中へ段落を差し込むと、そこで表は終わり、続く行はただの段落になります。\n' >&2
  printf '[table-breaks] 対処: 差し込んだ段落を表の前か後ろへ移す。表を分けたいなら、\n' >&2
  printf '[table-breaks]       後半にも見出し行と区切り行（|---|---|）を書く。\n' >&2
  echo "TABLE_BREAKS_FAIL"
  exit 1
fi

echo "TABLE_BREAKS_PASS"
exit 0
TMPL
      ;;
    'scripts/acceptance.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# acceptance.sh — このプロジェクトの受け入れ条件（プロジェクトが所有・編集する）
#
# verify.sh がこのスクリプトを実行し、終了コードで合否を判定する。
# 生成時は、選択言語のマニフェスト（package.json / go.mod など）がルート直下に
# 存在する対象だけを、その言語の慣習的なテストで検証する。マニフェストが無い言語は
# スキップし（失敗させない）、マニフェストはあるがツールが無い場合は導入手順を添えて
# 失敗させる。1 つも検証できなければ「受け入れ条件が未定義」として非0で終了する。
# プロジェクトの実態（テスト・ビルド・lint・E2E など）に合わせて自由に編集すること。
# 受け入れ条件が検証可能であるほど、ループコーディングの反復が収束しやすくなる。
#
# 終了コード: 0 = 合格 / 非0 = 不合格・未定義
set -euo pipefail

# 検証はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
# 任意の作業ディレクトリから起動しても結果が不変になるよう、起動時 CWD に依存しない。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$(dirname "$HERE")"

echo "[acceptance] project acceptance checks"
# 実際に検証を 1 つでも実行したか。1 つも実行できなければ「合格」ではなく失敗にする。
# 検証していないことを合格として報告するのが最悪であるため。
ran_any=0

__ACCEPTANCE_CHECK_LINES__

# 衛生検査（言語のマニフェストに依存しない。配布された検査を呼ぶ）。
# 言語ごとの検証（上）の後ろ、「1 つでも実行したか」の判定（下）の手前に置く。
# ここは ran_any に数えない。マニフェストの無い構成が、検査だけで合格にならないようにする
# （検証していないことを合格として報告しないため）。
# 外したい検査は、行を消さずにファイル名と理由をコメントで残すこと（doctor.sh は、この
# ファイルが 4 本のファイル名を参照していれば「未配線」の WARN を出さない）。
echo "[acceptance] (hygiene) check-control-chars"
bash scripts/check-control-chars.sh
echo "[acceptance] (hygiene) check-table-breaks"
bash scripts/check-table-breaks.sh
echo "[acceptance] (hygiene) check-doc-links"
bash scripts/check-doc-links.sh
echo "[acceptance] (hygiene) check-shell-portability"
bash scripts/check-shell-portability.sh

if [[ "$ran_any" -eq 0 ]]; then
  echo "[acceptance] 受け入れ条件が未定義です。検証対象のマニフェストが 1 つも見つかりません。" >&2
  echo "[acceptance] このプロジェクトの受け入れ条件（テスト等）を scripts/acceptance.sh に定義してください。" >&2
  exit 1
fi

echo "[acceptance] OK"
TMPL
      ;;
    'scripts/acceptance-remote.sh')
      # 外部層の雛形は骨格だけを持つ。何が外部状態かはプロジェクトごとに違うため、
      # 具体的な検査を決め打つと必ず外れる。骨格（run ヘルパー・一時ログ・失敗の集計・
      # 前提の記述位置）だけを配り、検査は利用側が足す。
      cat <<'TMPL'
#!/usr/bin/env bash
# acceptance-remote.sh — 外部層の受け入れ条件（プロジェクトが所有・編集する）
#
# 受け入れ条件はローカル層と外部層に分かれる。
#
#   ローカル層（scripts/acceptance.sh）  ネットワークも外部認証も要さない検査。
#                                        ループの接地信号。これが緑なら実装は前へ
#                                        進んでよい。
#   外部層（このファイル）               宣言（IaC 等）と実際の外部状態が一致して
#                                        いるかの検査。外部認証とネットワークを要する。
#
# 起動方法:
#   VERIFY_ACCEPTANCE=scripts/acceptance-remote.sh bash scripts/verify.sh
#
# scripts/loop-gate.sh へは含めない:
#   あちらは push / PR 前の単一入口だが、外部層をそこへ入れると、認証の失効や
#   オフラインでゲート全体が止まる。実装が正しいのにループが止まる状態を作らない。
#   単一入口の目的は「複数の検査を別々に思い出す運用は破綻する」ことを機構で塞ぐ
#   ことであって、外部の可用性をゲートの前提条件に持ち込むことではない。
#
# 通す契機:
#   外部状態の宣言を変更したとき。反復のたびに回す層ではない。
#
# 前提:
#   対象サービスへ認証済みであること。このスクリプトは認証を行わない（資格情報を
#   スクリプトへ書き写す経路を作らないため）。未認証やオフラインで回すと個々の検査が
#   失敗するが、それは「宣言と外部状態が食い違っている」ことを意味しない。前提の
#   不成立と実際の乖離を読み分けられるよう、前提の確認（ログイン状態の検査など）を
#   最初の検査として置くとよい。
#
# 終了コード: 0 = 合格 / 非0 = 不合格・未定義
#
# set -e は使わない。1 件目の失敗で止めず、全件を見てから落とすため。
set -uo pipefail

# 検証はプロジェクトルート基準で行う。scripts/ の 1 階層上がルート。
# 任意の作業ディレクトリから起動しても結果が不変になるよう、起動時 CWD に依存しない。
#
# set -e を使わないため、失敗しうる代入には個別にガードを置く。HERE の解決に失敗
# しても止めないと、空の HERE に対して dirname が "." を返し、続く cd が「成功」して
# ガードを素通りする（実測: dirname "" = "." で cd は 0）。ルートへ移れていないのに
# 検査を始めると、相対パスが別の場所を指したまま合否を出すことになる。
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
cd "$(dirname "$HERE")" || exit 1

echo "[acceptance-remote] external state checks"

# 実際に検査を 1 つでも実行したか。1 つも実行できなければ「合格」ではなく失敗にする。
# 検証していないことを合格として報告するのが最悪であるため。
ran_any=0
# 失敗件数。外部状態の乖離は複数箇所へ同時に出ることが多く、1 件ずつ往復すると
# 回数だけ増える。
failed=0

# 各検査の出力を退避する一時ログ。mktemp のテンプレートで作り、$$ 由来の予測可能な
# 名前は使わない（同名を先に置かれると書き込み先を乗っ取られる）。
#
# ここも代入ガードを置く（set -e が無いため）。作成に失敗したまま進むと LOG が空になり、
# run の中の >"$LOG" が必ず失敗して、実行できていない検査が「失敗した検査」として
# 報告される（実測: 空の対象へのリダイレクトは rc=1）。原因の異なる赤を同じ形で
# 出さないよう、ここで落とす。
LOG="$(mktemp "${TMPDIR:-/tmp}/acceptance-remote.XXXXXX")" || exit 1
trap 'rm -f "$LOG"' EXIT

# ラベル付きで 1 件実行する。成功時は出力を捨て、失敗したときだけ出力を見せる。
# 正常な実行の出力で画面が埋まると、失敗の位置が読めなくなる。
#
#   run "<ラベル>" <コマンド> [引数...]
#
# サブシェル（パイプの構成要素・コマンド置換・( ) の中）から呼ばないこと。
# ran_any と failed の更新が親へ伝わらず、実行したのに「未定義」、失敗したのに
# 合格という報告になる。
run() {
  local label="$1"
  shift
  ran_any=1
  printf '[acceptance-remote] %s\n' "$label"
  if "$@" >"$LOG" 2>&1; then
    return 0
  fi
  failed=$((failed + 1))
  printf '[acceptance-remote] FAIL: %s\n' "$label" >&2
  sed 's/^/    /' "$LOG" >&2
  return 1
}

# ── ここへ外部状態の検査を足す ────────────────────────────────────────────────
#
# 宣言と実体が一致しているかを見る形にする（例: 宣言の差分検出コマンドが差分なしを
# 返すこと、宣言したリソースが実在すること）。検査を足すまで、このスクリプトは
# 下の判定で失敗する。未定義を合格として報告しないため。

if [[ "$ran_any" -eq 0 ]]; then
  echo "[acceptance-remote] 外部層の受け入れ条件が未定義です。検査を 1 つも実行していません。" >&2
  echo "[acceptance-remote] 宣言と実際の外部状態を照合する検査を scripts/acceptance-remote.sh へ定義してください。" >&2
  exit 1
fi

if [[ "$failed" -gt 0 ]]; then
  echo "[acceptance-remote] $failed 件の検査が失敗しました。" >&2
  echo "[acceptance-remote] 対象サービスへ認証済みか、ネットワークへ到達できるかを先に確認すること。" >&2
  exit 1
fi

echo "[acceptance-remote] OK"
TMPL
      ;;
    # 範囲選択の回帰テストは生成先へ配らない（#242 の判断）。生成先の scripts/ は
    # プロジェクトが所有する運用スクリプトの置き場であり、この配布物の内部実装に
    # 対する回帰テストを置くと、プロジェクトが所有すべきでないものを持たせること
    # になる。acceptance.sh から呼ばせる案も同じ理由で採らない（あちらはプロジェクト
    # が編集する雛形で、規範由来の検査を置くと消える経路ができる）。範囲選択の
    # 正しさは、このパッケージの tests/test-loop-gate-range.sh が担保する。
    'scripts/loop-gate.sh')
      cat <<'TMPL'
#!/usr/bin/env bash
# loop-gate.sh — ローカル事前ゲート（ループコーディングの収束点）
#
# push / PR 作成の前に、コミット identity の検証（verify-commit-identity.sh）、
# 機械判定の受け入れ検証（verify.sh）、任意の第二意見レビューを直列で通す単一入口。
# 全段が通ったときだけ通過する。
#
# 段の順序（安く・早く落ちる検査を先に置く）:
#   1. commit identity（verify-commit-identity.sh） — 判定は数 ms で終わる。許可外の
#      identity が混じったコミットは、他の段の結果を待たずにここで検知する。許可
#      email（ALLOWED_AUTHOR_EMAILS / .env の GIT_IDENTITY_EMAIL）を解決できない
#      場合もここで fail-closed に落ちる。判定ロジックはこのスクリプトへ書き写さず
#      verify-commit-identity.sh 側に置く（判定を二重管理しない）。
#   2. verify（受け入れ検証。手前で機密混入検査も走る）
#   3. 第二意見レビュー（存在すれば）
#
# このスクリプトは単体で動作する。第二意見レビューは存在すれば直列化し、
# 無ければ優雅にスキップする（外部パッケージの導入を前提にしない）。
#
# 第二意見レビュー:
#   既定で scripts/second-opinion-review.sh があれば実行する。
#   LOOP_GATE_REVIEW_CMD で任意のコマンドへ差し替え可能。空文字でスキップする。
#   差し替えたコマンドへは、解決した範囲を環境変数 LOOP_GATE_REVIEW_RANGE で渡す
#   （ステージ済みがあるとき・対象が無いときは空）。
#
#   **既定の対象は PR 全体にする。** 第二意見のエンジンは差分をプロンプトへ埋め込み、
#   差分の外を読まない形を基本にする。修正を重ねた後の小さな差分（ステージ済みだけ、
#   上流からだけ）を渡すと、差分に現れない既存のコードについて誤った前提を立てて落ちる。
#   そこで起点を、既定ブランチ（origin/HEAD → origin/main → origin/master の順）と
#   HEAD の分岐点にする。
#     - ステージ済み差分があるとき: --base <起点> で、起点から索引までを渡す
#       （コミット済みの分とステージ済みの分の両方が入る）。
#     - ステージ済みが空のとき: --range <起点>..HEAD を渡す。上流があっても、
#       上流からではなく起点から。
#   起点に分岐点（merge-base）を使うのは、既定ブランチ側に進んだコミットを
#   「打ち消し」として差分へ混ぜないため。既定ブランチを取り込んでいれば分岐点が
#   取り込み地点まで進むので、取り込んだ他ブランチの成果は範囲から外れる。
#   既定ブランチの追跡枝は fetch しない（手元の追跡枝が古ければ古い起点になる）。
#
#   既定ブランチを解決できないときだけ、従来の決め方に戻る。ステージ済みがあれば
#   reviewer の既定（ステージ済み差分）に委ね、空なら「上流 → HEAD」、上流も無ければ
#   空ツリーからのリポジトリ全体を対象にする。
#
#   範囲が空（起点と HEAD に差分が無い）のときは、レビュー対象が無いことを明示した
#   うえで通過する（空を一律 FAIL にすると、差分の無い状態でのゲート実行が落ちるため）。
#   ステージ済みが空のまま reviewer の既定へ流すと、空の差分を見て「対象なし」で
#   通る偽の緑になるので、commit 済み範囲を必ず明示して渡す。
#
# 保存した再現テストの再実行:
#   第二意見の再現の段階が「再現した」テストを保存していれば（second-opinion-review.sh が
#   --rerun-saved を持つ版のときだけ）、第二意見より前に、同じ範囲の状態の上で再実行する。
#   まだ再現すれば（終了コード 3）GATE_FAIL（前のゲートで実行して確かめた欠陥が、まだ直っていない）。
#   ほかの失敗（再実行できなかった）は警告だけ出して進む（再実行を足す前の判定に戻る）。
#   再現しなくなったテストには「直った」の印が付き、リポジトリのテストへ移す案内が出る。
#   再実行の出力は、第二意見の記録の末尾にも残す（先頭に置くと、記録がエンジン名と回数を
#   拾う最初の `(engine=` に、モデルが書いたテストの出力が先に来うるため）。
#   既定の reviewer の経路だけで行う（LOOP_GATE_REVIEW_CMD で差し替え・無効化したときは行わない）。
#
# 第二意見の記録:
#   第二意見は手元でしか走らず、受け入れ検証のように CI が再実行して確かめられない。
#   回したことを記録に残し、確認側（second-opinion-gate.yml）が push 後の別の契機で
#   「回し忘れ」を検出する（規範: review-workflow.md「要求されたことを別の契機で
#   確認する」）。scripts/second-opinion-record.sh が存在するときだけ記録し、
#   無ければ記録せず静かに進む（第二意見そのものと同じ「外部パッケージの導入を
#   前提にしない」方針）。
#
# 終了コード:
#   0 = GATE_PASS（全段通過。push 可）
#   1 = GATE_FAIL（いずれかの段が未通過、または実行不能）
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 既定の reviewer へ渡す引数を決める。
#
# 既定ブランチとの分岐点が解決できれば、それを起点にする（冒頭「既定の対象は PR 全体」）。
# ステージ済みがあれば REVIEW_BASE（--base の値）、空なら REVIEW_RANGE（--range の値）。
# 既定ブランチを解決できないときだけ従来の決め方に戻り、ステージ済みがあれば何も
# 渡さず（reviewer 側の既定に委ねる）、空なら上流 → 空ツリーの順に範囲を決める。
# git リポジトリでない場合や範囲を解決できない場合は、従来どおり引数なしで呼ぶ。
# 範囲を解決できないことは reviewer を呼べない理由にならないため、ここでは落とさない。
#
# なお、git 管理外ではこの関数へ到達する前に、先行する段で必ず落ちる。commit
# identity 検査（step 1）は git log を、verify.sh が呼ぶ機密混入検査（step 2 の中、
# check-no-secrets.sh）は git の作業ツリーを前提にしており、検査が成立しない状態を
# 合格にしないため。この関数が git 外の経路を持つのは、範囲解決を単体で使える
# ようにしておくためである。
REVIEW_RANGE=""
# ステージ済み差分があるときの起点（reviewer の --base へ渡す）。REVIEW_RANGE とは
# 排他で、どちらか一方だけが入る。
REVIEW_BASE=""
# 範囲は解決できたが差分が空だった（= レビューできる対象が無い）状態を表す。
# REVIEW_RANGE="" とは区別する。この状態を reviewer の既定へ流すと、空の
# ステージ済み差分を見せることになり、塞いだはずの素通りへ戻るため。
REVIEW_NO_TARGET=0
# 起点をどう決めたかの説明。黙って範囲を変えると、なぜその差分がレビュー対象なのかを
# 読み手が追えないため、採用時に 1 行出力する。
REVIEW_RANGE_REASON=""

# 範囲が実際に差分を持つか。git diff --quiet は差分ありで 1 を返す。
# 128（範囲を解決できない等）を「差分あり」と誤認しないよう、1 だけを真とする。
# 末尾の -- は、範囲と同名のパスが存在するときの曖昧さを排除する。
range_has_diff() {
  local rc=0
  git diff --quiet "$1" -- >/dev/null 2>&1 || rc=$?
  [[ "$rc" -eq 1 ]]
}

# 既定ブランチの追跡枝を解決し、名前を標準出力へ返す。見つからなければ 1 を返す。
# 既定ブランチ名は決め打ちせず origin/HEAD → origin/main → origin/master の順で探す。
#
# 追跡枝は fetch しない。手元の追跡枝が古ければ、起点も古くなる。
resolve_integration_base() {
  local base
  for base in origin/HEAD origin/main origin/master; do
    if git rev-parse --verify --quiet "$base" >/dev/null; then
      printf '%s' "$base"
      return 0
    fi
  done
  return 1
}

# 既定ブランチを解決できないときの決め方（従来の決め方）。ステージ済みが空のときだけ呼ぶ。
#
# 上流が設定されていればそこからの差分。未 push のコミットがそのまま対象になる。
# push 済みで上流 == HEAD だと差分が空になる。remote があるのに既定ブランチの追跡枝が
# 無いなら、空ツリー（= リポジトリ全体）へは広げずレビュー対象なしとして扱う。
resolve_review_range_without_base() {
  local upstream upstream_empty=0
  upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true)"
  if [[ -n "$upstream" ]]; then
    # **起点は上流の先端ではなく、上流と HEAD の分岐点にする。** 範囲は両端のツリーの
    # 差になるので、上流が分岐点より先へ進んでいると、上流側だけの変更を取り消す差分が
    # 混ざる。
    local upstream_mb
    upstream_mb="$(git merge-base "$upstream" HEAD 2>/dev/null || true)"
    [[ -n "$upstream_mb" ]] || upstream_mb="$upstream"
    if range_has_diff "$upstream_mb..HEAD"; then
      REVIEW_RANGE="$upstream_mb..HEAD"
      REVIEW_RANGE_REASON="no default branch tracking ref was found; reviewing from the merge-base ${upstream_mb:0:12} with the upstream $upstream"
      return 0
    fi
    # 上流との差分が空（push 済み）。ここで対象なしとして通すと、第二意見が一度も
    # 差分を見ないまま通る偽の緑になる。以前と同じく、下の空ツリーからの全体へ戻る。
    upstream_empty=1
  fi

  # remote が無いプロジェクト。起点が無いので空ツリーからの全体を対象にする。
  #
  # ここを "HEAD" にしてはならない。reviewer は範囲を git diff に渡すため、
  # git diff HEAD は「作業ツリー vs HEAD」になる。commit 直後は作業ツリーが
  # クリーンで差分が空になり、塞いだはずの素通りがそのまま復活する。
  # （git log HEAD が全履歴を指すのとは意味が違う。verify-commit-identity.sh の
  #   resolve_range が HEAD へ落とすのは git log に渡すためで、こことは別。）
  #
  # 空ツリーのハッシュはオブジェクト形式（sha1 / sha256）で異なるため、
  # 定数を焼き込まず git に計算させる。
  local empty_tree
  empty_tree="$(git hash-object -t tree /dev/null 2>/dev/null || true)"
  if [[ -n "$empty_tree" ]] && range_has_diff "$empty_tree..HEAD"; then
    REVIEW_RANGE="$empty_tree..HEAD"
    if [[ "$upstream_empty" -eq 1 ]]; then
      REVIEW_RANGE_REASON="no default branch tracking ref was found and the upstream range has no diff (branch already pushed); reviewing the whole history"
    else
      REVIEW_RANGE_REASON="no default branch tracking ref and no upstream; reviewing the whole history"
    fi
    return 0
  fi

  # 空ツリーとの差分すら無い（実質空のリポジトリ）。
  REVIEW_NO_TARGET=1
}

resolve_review_range() {
  command -v git >/dev/null 2>&1 || return 0
  git rev-parse --git-dir >/dev/null 2>&1 || return 0
  local staged=0
  git diff --cached --quiet || staged=1
  # コミットが 1 件も無ければ比較の起点を作れない。
  git rev-parse --verify --quiet HEAD >/dev/null || return 0

  # 既定ブランチとの分岐点を起点にして、PR 全体を対象にする。
  local base mb
  base="$(resolve_integration_base || true)"
  if [[ -n "$base" ]]; then
    mb="$(git merge-base "$base" HEAD 2>/dev/null || true)"
    if [[ -n "$mb" ]]; then
      REVIEW_RANGE_REASON="reviewing the whole PR from the merge-base ${mb:0:12} with $base"
      if [[ "$staged" -eq 1 ]]; then
        if git diff --cached --quiet "$mb" -- 2>/dev/null; then
          # 起点から索引までの差が空（コミットした変更を索引で取り消した等）。
          # reviewer を呼ぶと「対象なし」を返し、対象が実在すると見なして落ちる。
          REVIEW_RANGE_REASON=""
          REVIEW_NO_TARGET=1
        else
          REVIEW_BASE="$mb"
        fi
      elif range_has_diff "$mb..HEAD"; then
        REVIEW_RANGE="$mb..HEAD"
      else
        # 既定ブランチの追跡枝が見つかった時点で起点は確定する。そこと差分が無いのは
        # 「レビュー対象が無い」であって、空ツリーまで戻してリポジトリ全体を対象に
        # すべき状況ではない。
        REVIEW_RANGE_REASON=""
        REVIEW_NO_TARGET=1
      fi
      return 0
    fi
  fi

  # 既定ブランチを解決できない（または履歴が繋がっていない）。従来の決め方に戻る。
  # ステージ済みがあれば reviewer の既定（ステージ済み差分）に委ねる。
  [[ "$staged" -eq 0 ]] || return 0
  resolve_review_range_without_base
}

# レビューする範囲の変更ファイルのうち、エージェントの設定・フックに当たるものを調べて出力し、
# 環境変数 SECOND_OPINION_AGENT_CONFIG_PATHS（改行区切り）へ入れて export する。
#
# 対象: .claude/ 配下、.mcp.json、.github/workflows/ 配下、.githooks/ 配下、.husky/ 配下、
# .git-config-allow（check-git-config.sh の許可の一覧。ここへ書き足すと、危険な git の設定を
# 検査から黙らせられるため）、.gitattributes（どの階層でも。filter / diff / merge のドライバを有効にする）、
# .gitmodules、.devcontainer/ 配下（postCreateCommand など）、.vscode/ 配下（tasks.json など）、
# .claude/settings.json が呼ぶフックの本体（confirm-merge-hook.sh / session-coord-hook.sh /
# check-git-config.sh）。どれも、任意のコードの実行や権限に関わる。ビルドスクリプトと同じ重さでレビューする必要が
# あるのに、差分の中では普通のファイルに見えて埋もれる。そこで一覧にして、利用者に見せ、
# 第二意見の依頼文にも添える（second-opinion-review.sh が環境変数を読む）。
#
# **通過の判定と終了コードは変えない。** 知らせるだけで、拒否はしない。
# 範囲は resolve_review_range が決めた REVIEW_BASE / REVIEW_RANGE に従い、どちらも無いときは
# ステージ済み差分を見る。レビュー対象が無いとき（REVIEW_NO_TARGET）は空にする。
# 呼び出しのたびに環境変数を必ず設定し直す（外から入った値を第二意見へ流さない）。
resolve_agent_config_paths() {
  local paths="" f
  local -a args
  export SECOND_OPINION_AGENT_CONFIG_PATHS=""
  command -v git >/dev/null 2>&1 && [[ "$REVIEW_NO_TARGET" -eq 0 ]] || return 0
  if [[ -n "$REVIEW_BASE" ]]; then
    args=(--cached "$REVIEW_BASE")
  elif [[ -n "$REVIEW_RANGE" ]]; then
    args=("$REVIEW_RANGE")
  else
    args=(--cached)
  fi
  # NUL 区切りで読む（改行を含むファイル名でも 1 件として扱う）。一覧は改行区切りで渡す
  # ので、名前の中の改行は ? に置き換える。
  while IFS= read -r -d '' f; do
    f="${f//$'\n'/?}"
    case "$f" in
      .claude/* | .mcp.json | .github/workflows/* | .githooks/* | .husky/* | .git-config-allow | \
        .gitattributes | */.gitattributes | .gitmodules | .devcontainer/* | .vscode/* | \
        scripts/confirm-merge-hook.sh | scripts/session-coord-hook.sh | scripts/check-git-config.sh)
        paths="${paths:+$paths$'\n'}$f"
        ;;
    esac
  # --no-renames: 改名を検出すると移動先しか出ず、対象の場所から外へ移した（消した）
  # ことが一覧に出ない。移動元と移動先の両方を出す。
  done < <(git -c core.quotepath=false diff --name-only -z --no-renames "${args[@]}" -- 2>/dev/null || true)
  [[ -n "$paths" ]] || return 0
  # 表示する前に制御文字を落とす。ファイル名は変更した側が付けられ、ESC や CR で
  # この行を消したり上書きしたりできるため。
  echo "[loop-gate] エージェントの設定・フックに触れる変更: $(printf '%s' "${paths//$'\n'/, }" | LC_ALL=C tr -d '[:cntrl:]')"
  SECOND_OPINION_AGENT_CONFIG_PATHS="$paths"
}

# 第二意見の出力を記録へ残す。
#
# **実行失敗を「指摘あり」として記録しない。** second-opinion-review.sh は CLI の不在・
# 分割できない差分・API の失敗でも非 0 で終わるため、終了コードだけを見ると**レビューが
# 1 行も走っていないのに「指摘あり」の記録が残る。** その記録は確認側を緑にするので、
# **レビューしていない head が「レビュー済み」として通る。**
#
# **判定が出たことは、出力の中の完了の行で見る。** second-opinion-review.sh は
# 終わりに必ず最終集計の行を 1 つ出す。形は次の 3 つで、チャンク分割の有無で変わる。
#   `[second-opinion] LGTM (...)`
#   `[second-opinion] findings reported by N/M runs ...`（分割なし）
#   `[second-opinion] N/M chunks reported findings ...`（分割あり）
# どれも無ければ、途中で落ちたということなので記録しない。
#
# **行頭に固定し、チャンクごとの集計行に一致させない。** 分割時は各チャンクの後に
# `[second-opinion] chunk i/N: findings reported by ...` が出る。これを完了とみなすと、
# 後続のチャンクで CLI が落ちた未完了のレビューでも記録が残り、確認側が緑になる。
#
# **完了の行を要求するのは既定の reviewer のときだけである。** 差し替えた reviewer
# （LOOP_GATE_REVIEW_CMD）は当然この綴りを出さないので、要求すると**正常に終わった
# レビューまで「判定に到達しなかった」として記録しなくなる**——確認側が必ず赤になり、
# 差し替えを使う人には「回したのに回していないと言われる」形になる。
#
# **差し替え経路では、実行失敗と指摘を区別できない。** 規範は「重大な指摘がなければ通過を
# 示す一意な判定トークンを出力の最後の行に返すこと」としか定めておらず、その綴りは
# プロジェクト層が決める。loop-gate からは読めないので、終了コードだけで判定する。
# **記録の `engine` が `custom` になるので、後から見たときに区別できる。**
#
# 引数: 1=出力を捕まえたファイル / 2=scope / 3=終了コード（0 なら pass）
#       4=完了の行を要求するか（1=する / 0=しない）
# 戻り値: 常に 0（記録の失敗でゲートの判定を変えない）
record_second_opinion() {
  local capture="$1" scope="$2" rc="$3" require_marker="${4:-1}"
  [[ -n "$scope" ]] || return 0
  [[ -s "$capture" ]] || return 0
  [[ -f "$HERE/second-opinion-record.sh" ]] || return 0

  if [[ "$require_marker" -eq 1 ]] \
    && ! grep -q -E \
      -e '^\[second-opinion\] LGTM \(' \
      -e '^\[second-opinion\] findings reported by ' \
      -e '^\[second-opinion\] [0-9]+/[0-9]+ chunks reported findings' \
      "$capture"; then
    echo "[loop-gate] 第二意見は判定に到達しませんでした（実行失敗）。記録は残しません。" >&2
    echo "[loop-gate] 記録が無いので、push すると確認側が赤を出します。原因を直してから回し直してください。" >&2
    return 0
  fi

  local engine runs verdict
  # engine と回数は**出力から読む**（環境変数から読むと、上書きされた実際の値と
  # 食い違う）。
  engine="$(sed -n 's/.*(engine=\([^,)]*\).*/\1/p' "$capture" | head -1)"
  # 差し替え経路で出力から engine が読めないときは `custom` と記録する。**`unknown` に
  # しない**——「読めなかった」と「差し替えた reviewer だった」は別の事実である。
  [[ -n "$engine" || "$require_marker" -eq 1 ]] || engine=custom
  runs="$(sed -n 's/.*runs=\([0-9]*\).*/\1/p' "$capture" | head -1)"
  verdict=pass
  [[ "$rc" -eq 0 ]] || verdict=findings

  bash "$HERE/second-opinion-record.sh" save \
    --engine "${engine:-unknown}" \
    --verdict "$verdict" \
    --scope "$scope" \
    --runs "${runs:-1}" \
    < "$capture" \
    || echo "[loop-gate] WARN: 第二意見の記録を残せませんでした（ゲートの判定は変えません）" >&2
  return 0
}

main() {
  # verify・第二意見（git diff 等）はプロジェクトルート基準で実行する。
  # scripts/ の 1 階層上がルート。任意の作業ディレクトリから起動しても不変にする。
  #
  # cd を本体側へ置くのは、source した呼び出し元の作業ディレクトリを動かさない
  # ため。範囲解決の回帰テストは、使い捨ての git リポジトリへ cd してから
  # resolve_review_range を呼ぶ。
  cd "$(dirname "$HERE")"

  echo "[loop-gate] step 1: commit identity"
  if ! bash "$HERE/verify-commit-identity.sh"; then
    echo "[loop-gate] commit identity not passed" >&2
    echo "GATE_FAIL"
    exit 1
  fi

  echo "[loop-gate] step 2: verify (acceptance)"
  if ! bash "$HERE/verify.sh"; then
    echo "[loop-gate] verify not passed" >&2
    echo "GATE_FAIL"
    exit 1
  fi

  echo "[loop-gate] step 3: second opinion"
  if [[ "${LOOP_GATE_REVIEW_CMD-__UNSET__}" == "__UNSET__" ]]; then
    if [[ -f "$HERE/second-opinion-review.sh" ]]; then
      resolve_review_range
      resolve_agent_config_paths
      local review_ok=0 rerun_rc=0 so_capture so_scope="" rerun_capture
      so_capture="$(mktemp "${TMPDIR:-/tmp}/loop-gate-second-opinion.XXXXXX")"
      rerun_capture="$(mktemp "${TMPDIR:-/tmp}/loop-gate-rerun.XXXXXX")"
      # 保存した再現テストを、第二意見より前に再実行する（冒頭「保存した再現テストの再実行」）。
      # 古い版の reviewer は --rerun-saved を持たないので、持つときだけ呼ぶ（版のずれで止めない）。
      # 落とすのは「まだ再現する」（終了コード 3）のときだけ。ほかの失敗は再実行できなかったと
      # みなし、警告して進む（設定の誤りなどは、続く第二意見の実行でも同じく表に出る）。
      if [[ "$REVIEW_NO_TARGET" -ne 1 ]] && grep -q -- '--rerun-saved' "$HERE/second-opinion-review.sh"; then
        local -a rerun_args=()
        if [[ -n "$REVIEW_BASE" ]]; then
          rerun_args=(--base "$REVIEW_BASE")
        elif [[ -n "$REVIEW_RANGE" ]]; then
          rerun_args=(--range "$REVIEW_RANGE")
        fi
        bash "$HERE/second-opinion-review.sh" --rerun-saved ${rerun_args[@]+"${rerun_args[@]}"} 2>&1 \
          | tee "$rerun_capture" || rerun_rc=$?
        if [[ "$rerun_rc" -eq 3 ]]; then
          rm -f "$so_capture" "$rerun_capture"
          echo "[loop-gate] saved reproduction tests still reproduce" >&2
          echo "GATE_FAIL"
          exit 1
        elif [[ "$rerun_rc" -ne 0 ]]; then
          echo "[loop-gate] WARN: 保存した再現テストを再実行できませんでした（終了コード $rerun_rc。判定は変えずに進みます）" >&2
        fi
      fi
      # 出力を捕まえる。**回し直しでは代われない**——第二意見は非決定的で、同じ差分
      # でも実行のたびに結果が変わる（review-workflow.md「第二意見の非決定性」）。
      # 記録に残すべきは**push を通したその実行**なので、ここで捕まえるしかない。
      #
      # `tee` で通すので、利用者に見える出力は変わらない。`pipefail` が効いているため、
      # レビュー側の終了コードは `tee` に隠れない。
      if [[ -n "$REVIEW_BASE" ]]; then
        # ステージ済みがあるときは、起点から索引までを渡す（コミット済みとステージ済みの両方）。
        if [[ -n "$REVIEW_RANGE_REASON" ]]; then
          echo "[loop-gate] $REVIEW_RANGE_REASON"
        fi
        echo "[loop-gate] staged diff exists; reviewing from $REVIEW_BASE to the index"
        bash "$HERE/second-opinion-review.sh" --base "$REVIEW_BASE" 2>&1 \
          | tee "$so_capture" || review_ok=1
        so_scope="base:$REVIEW_BASE+staged"
      elif [[ -n "$REVIEW_RANGE" ]]; then
        # どう起点を決めたかを先に出す。黙って範囲を変えると、
        # なぜその差分がレビュー対象なのかを読み手が追えない。
        if [[ -n "$REVIEW_RANGE_REASON" ]]; then
          echo "[loop-gate] $REVIEW_RANGE_REASON"
        fi
        echo "[loop-gate] staged diff is empty; reviewing $REVIEW_RANGE"
        bash "$HERE/second-opinion-review.sh" --range "$REVIEW_RANGE" 2>&1 \
          | tee "$so_capture" || review_ok=1
        so_scope="range:$REVIEW_RANGE"
      elif [[ "$REVIEW_NO_TARGET" -eq 1 ]]; then
        # レビューできる差分が 1 行も無い。第二意見を呼んでも対象が無いため、
        # その事実を明示したうえで通過させる（空を FAIL にすると、差分の無い
        # 状態でのゲート実行が落ちる）。黙って通すと偽の緑と区別が付かない。
        #
        # **記録も残さない。** レビューしていないものを「レビュー済み」として記録すると、
        # 確認側（second-opinion-gate.yml）が偽の緑を出す。記録が無ければ赤が出るので、
        # 気づける側へ倒す。
        echo "[loop-gate] no reviewable diff; second opinion has nothing to review"
      else
        bash "$HERE/second-opinion-review.sh" 2>&1 | tee "$so_capture" || review_ok=1
        so_scope="staged"
      fi

      # 記録は**判定の前に**残す。指摘が出た実行も記録に値する（何が出たのかが
      # 残らないと、直したのか黙って落としたのかを後から確かめられない）。
      # 再実行の出力は、第二意見の出力の後ろに足してから記録する（冒頭「保存した再現テストの再実行」）。
      if [[ -s "$rerun_capture" && -s "$so_capture" ]]; then
        cat "$rerun_capture" >> "$so_capture"
      fi
      record_second_opinion "$so_capture" "$so_scope" "$review_ok"
      rm -f "$so_capture" "$rerun_capture"

      if [[ "$review_ok" -ne 0 ]]; then
        echo "[loop-gate] second opinion reported findings" >&2
        echo "GATE_FAIL"
        exit 1
      fi
    else
      # 第二意見を回さなくても、エージェントの設定・フックに触れる変更の一覧は出す。
      # 一覧は利用者に見せるためのもので、第二意見へ渡すのは用途の 1 つにすぎない。
      resolve_review_range
      resolve_agent_config_paths
      echo "[loop-gate] SKIP (no reviewer present)"
    fi
  elif [[ -n "$LOOP_GATE_REVIEW_CMD" ]]; then
    # **差し替えた reviewer でも記録を残す。** 残さないと、差し替えを使っている人は
    # ローカルのゲートを通しても**確認側が必ず赤になる**——回したのに回していないと
    # 言われる形で、機構への信頼を壊す。
    #
    # **既定の reviewer と同じ範囲を解決し、環境変数 LOOP_GATE_REVIEW_RANGE で渡す。**
    # ステージ済みが空のときだけ commit 済み範囲（`<from>..HEAD`）が入る。ステージ済み
    # があるとき・対象が無いときは空。差し替えた側が範囲を使いたければ、例えば
    # `bash scripts/second-opinion-review.sh --engine X ${LOOP_GATE_REVIEW_RANGE:+--range "$LOOP_GATE_REVIEW_RANGE"}`
    # のように受ける。**受けなければ、commit 済みのブランチで空のステージ済み差分を
    # 見て「対象なし」で終わる**ので、その出力を見たときは記録しない（下記）。
    #
    # **限界: loop-gate が「レビューしていない」と判定できるのは、差し替えたコマンドが
    # `[second-opinion] no diff to review` を出力したときだけである。** 範囲を使わず、この
    # 文言も出さない任意のコマンド（例: `true`）は、何もレビューしていなくても GATE_PASS と
    # 記録が出る。差し替えるコマンドは、範囲を `LOOP_GATE_REVIEW_RANGE` で受け取るか、
    # 自分で範囲を決めて自分で記録を残すこと。
    #
    # **scope は、範囲が解決できたら `range:<範囲>`、そうでなければ `staged` とみなす。**
    # 差し替えた側が何をレビューしたかは、ここからは分からない。**別の範囲を
    # レビューする reviewer を差し替えるなら、記録も自分で残すこと**
    # （`scripts/second-opinion-record.sh save` を呼ぶ）。
    #
    # **レビューしていないものは、記録せず、通過もさせない。**
    #   - 解決の結果が「対象が本当に無い」: 既定の経路と同じく、記録なしで通過する。
    #   - 対象が実在する（範囲あり、またはステージ済みあり）のに、差し替えた側が
    #     「対象なし」と出力した（範囲を受けていない）: レビューされていないので
    #     GATE_FAIL にし、記録も作らない。通すと手元のゲートが偽の緑になる。
    resolve_review_range
    resolve_agent_config_paths
    local cmd_capture cmd_ok=0 cmd_scope="staged" cmd_unreviewed=0 cmd_skip=0
    if [[ -n "$REVIEW_RANGE" ]]; then
      if [[ -n "$REVIEW_RANGE_REASON" ]]; then
        echo "[loop-gate] $REVIEW_RANGE_REASON"
      fi
      echo "[loop-gate] staged diff is empty; passing range $REVIEW_RANGE to the reviewer (LOOP_GATE_REVIEW_RANGE)"
      cmd_scope="range:$REVIEW_RANGE"
    elif [[ "$REVIEW_NO_TARGET" -eq 1 ]]; then
      # 対象が本当に無いときは、既定の経路と同じく差し替えたコマンドを実行しない。
      # 実行すると、対象が無いのにコマンドの終了コード次第で GATE_FAIL になる。
      echo "[loop-gate] no reviewable diff; second opinion has nothing to review"
      cmd_scope=""
      cmd_skip=1
    fi
    cmd_capture="$(mktemp "${TMPDIR:-/tmp}/loop-gate-second-opinion.XXXXXX")"
    if [[ "$cmd_skip" -eq 0 ]]; then
      LOOP_GATE_REVIEW_RANGE="$REVIEW_RANGE" bash -c "$LOOP_GATE_REVIEW_CMD" 2>&1 | tee "$cmd_capture" || cmd_ok=1
    fi
    if [[ -n "$cmd_scope" ]] && grep -q -E '^\[second-opinion\] no diff to review' "$cmd_capture"; then
      echo "[loop-gate] 差し替えた第二意見は「レビュー対象なし」と出力しましたが、レビュー対象は実在します。レビューされていないので失敗とし、記録も残しません。" >&2
      echo "[loop-gate] 範囲を LOOP_GATE_REVIEW_RANGE で受け取ってください（規則「レビューの起動方法」参照）。" >&2
      cmd_scope=""
      cmd_ok=1
      cmd_unreviewed=1
    fi
    record_second_opinion "$cmd_capture" "$cmd_scope" "$cmd_ok" 0
    rm -f "$cmd_capture"
    if [[ "$cmd_ok" -ne 0 ]]; then
      if [[ "$cmd_unreviewed" -eq 0 ]]; then
        echo "[loop-gate] second opinion reported findings" >&2
      fi
      echo "GATE_FAIL"
      exit 1
    fi
  else
    # **記録を残さない。** レビューを明示的に止めた状態なので、記録が無いのが正しい。
    # push すれば確認側が赤を出す——**それは不具合ではなく、止めたことが見えている形である。**
    # 第二意見を止めても、エージェントの設定・フックに触れる変更の一覧は出す（上と同じ理由）。
    resolve_review_range
    resolve_agent_config_paths
    echo "[loop-gate] SKIP (disabled by LOOP_GATE_REVIEW_CMD='')"
    echo "[loop-gate] 第二意見を止めたので記録も残しません。push すると確認側が赤を出します。"
  fi

  echo "GATE_PASS"
  exit 0
}

# source ガード。読み込まれただけのときはゲート本体を実行せず、関数定義だけを
# 提供する。範囲解決の回帰テストが resolve_review_range を単体で呼べるようにする
# ため（ガードが無いと、テストが読み込んだだけでゲートが走り出す）。
#
# 逆に、実行されたのに main を呼び損ねると、何も検証しないまま終了コード 0 を
# 返す偽の緑になる。ゲートの出力（step 1 / GATE_PASS / GATE_FAIL）が実行時に必ず
# 現れることを、テスト側で併せて検査すること。
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
TMPL
      ;;
    'scripts/confirm-merge-hook.sh')
      # マージ実行の前に確認を挟む PreToolUse フック（--with-claude 連動）。
      # 規範 role-contracts/closer.md の「既定の merge 方針は手動承認とする」を、
      # 呼びかけではなく機構で担保する（shared-ai-rules.md 12 章）。
      cat <<'TMPL'
#!/usr/bin/env bash
# confirm-merge-hook.sh — マージ実行の前に確認を挟む PreToolUse フック。
#
# 規範（role-contracts/closer.md）は「既定の merge 方針は手動承認とする」と定めるが、
# 呼びかけでは破れる。ある利用プロジェクトでは、対話中の許可承認によりマージコマンドが
# 技術的に実行可能になった結果、承認を経ないまま PR 2 本がマージされた。実行できることと
# 実行してよいことが混同された形で、shared-ai-rules.md 12 章が「機構で保証する」を
# 求める対象そのものにあたる。
#
# 保証するのは「黙ってマージしない」ことであって「マージさせない」ことではない。判定は
# deny ではなく ask を返し、利用者が承認すればマージは実行される。指示に従うマージまで
# 塞ぐと「PR を作り、指示を待ち、指示されたらマージする」という本来の運用が成り立たない。
#
# ── なぜ settings.json の permissions.ask で足りないか ────────────────────────
#
# permissions の allow / ask / deny は、コマンド名と引数文字列の前方一致で判定する
# （実測。下記の 2 例はいずれも harmless な echo で確認した）。そのため次を表現できない。
#
#   - 同じ操作の別経路: gh pr merge を対象にした規則は gh api --method PUT .../merge や
#     gh api graphql の mergePullRequest に一致しない。gh api ごと対象にすると、状態を
#     変えない GET まで確認を求める。
#   - 引数の位置に依らない判定: --method PUT が引数の途中や末尾へ来る綴りは、前方一致
#     では捕捉できない（実測: deny 規則 Bash(echo --method PUT:*) は
#     `echo --method PUT repos/o/r/pulls/1/merge` を止めるが、
#     `echo repos/o/r/pulls/1/merge --method PUT` は素通りする）。
#
# 迂回できる機構は守られている外観だけを作る（12 章）。フックは文字列全体を検査できる
# ため、上の 2 つを 1 か所で扱える。
#
# なお「連結（cd ... && gh pr merge）が前方一致を抜ける」は理由として採らない。実測では
# deny 規則 Bash(echo alpha:*) が `cd /tmp && echo alpha beta` を止めており、&& で連結した
# 各コマンドが個別に判定されていた。実行環境の版によって変わり得る挙動であり、この
# フックは連結も捕捉するが、permissions で足りない理由としては上の 2 点だけを挙げる。
#
# ── 検査対象 ──────────────────────────────────────────────────────────────────
#
#   1. gh pr merge          — コマンド位置にあるもの
#   2. pulls/<n>/merge      — かつ PUT を指定しているもの（REST 経由の merge 実行）
#   3. mergePullRequest     — かつ gh api graphql から呼ばれているもの
#
# いずれも「文字列に含まれるか」ではなく「実行しようとしているか」で判定する。単純な
# 部分一致にすると `grep -rn 'mergePullRequest' .` や `git log -S 'gh pr merge'`、GET での
# `pulls/1/merge`（マージ済みか調べるだけ）まで確認を要求する。確認が頻発すれば内容を
# 読まずに承認する習慣ができ、機構は形だけになる。
#
# ── コマンド位置の判定: クォート認識の解析 1 つに集約する ─────────────────────
#
# 「コマンド位置か」は command_position_has（下で定義）だけで判定する。クォート
# を認識しながら文字単位で区切り文字を走査し（for_each_clause）、単純コマンド
# ごとの語のリストを組み立てて、期待する語列と完全一致するかを見る。
#
# かつては、同じ問いをもう 1 つの独立した経路（制御語などを前置きとして列挙した
# 正規表現。クォートを認識しない grep）でも判定し、どちらか一致すれば ask にする
# 二重化を採っていた。役割としては、列挙が実測した迂回を確実に塞ぐ下限の保証、
# 解析が未知の書き方（グループコマンドの入れ子など）に届く担当という住み分け
# だったが、OR で結ぶ限り、クォートを見ない側だけが起こす誤検知は構造として
# 避けられなかった。`'if' gh pr merge 1`（予約語ではなく if という名前のコマンド
# を実行する入力）を予約語 if の直後と誤認し、`echo "x; gh pr merge 1"`（二重
# 引用符の中の ;）を区切り文字と誤認して、どちらも確認を求めていた（実測）。
# 走査を 1 つにし、この種の食い違いを構造として作れないようにした。
#
# 列挙（if / elif / while / until / then / do / else / 否定の !）自体は消して
# いない。for_each_clause の中の _cmd_start_idx（下で定義）が唯一の置き場所に
# なった。節の語のリストを先頭から見て、環境変数代入（FOO=bar）とこれらの制御語
# の繰り返しを読み飛ばし、そこから先を「実コマンドの語」として扱う。**この 2 つは
# クォートの扱いが違うため、判定条件も分けている。** 予約語として読み飛ばすのは、
# その語がクォートもバックスラッシュエスケープも含まないときだけにしている。
# `'if'` や `"if"`、`i\f` のように一部でも引用・エスケープされた語は、bash の
# 文法上そもそも予約語として認識されず、実際に起動されるコマンド名の一部
# （＝実コマンドの語そのもの）になるため、ここで読み飛ばしてはならない（実測）。
# 環境変数代入として読み飛ばすのは逆に、`name=` の部分に引用符を挟んでいない
# ときだけで、値側の引用符は問わない。`VAR="foo" gh pr merge 1` や
# `KEY='bar' gh pr merge 1` は値側だけがクォートされた代入で、実際に `gh` が
# コマンド位置に来る（実測: `env` で代入として効くことを確認）。予約語と同じ
# 「語にクォートが 1 文字でもあれば読み飛ばさない」を代入にも適用すると、この
# 2 例を取りこぼして素通りしてしまう（実測。解析を `grep` の列挙へ一本化した
# ときに、クォートを見ない `grep` 側のフォールバックが無くなったことで露見した
# 退行）。詳細と判定条件は _cmd_start_idx のコメントを参照。
#
# 列挙を解析の外に出さなかった代わりに、実測で踏んだ形（if / elif / while /
# until / then / do / else / ! それぞれの直後）が確実に ask になることは、
# 実装の構造にではなくテスト（tests/test-confirm-merge-hook.sh）で固定する。
# 解析は bash の文法を全部実装したものではなく部分実装であり、取りこぼしうる
# （範囲は下のコメントに明記する）。「解析が拾うはずだから列挙のテストは要らない」
# とはしない。
#
# 先行する環境変数代入はどちらの語（制御語・実コマンド）の前でも読み飛ばす。
# 前方一致にしないのは cd との連結を捕捉するためで、逆に引用符の内側は通る。
#
# JSON から command を取り出せなかった場合（ペイロード全体を検査対象にしている
# とき）は command_position_has を使わない。ペイロード全体はシェルの行ではなく
# JSON テキストであり、位置を解析する土台が無いためである。この場合は位置を
# 問わない語の並び照合へ落とす（cmd_pos_ask、下で定義）。
#
# `{`（グループコマンド）は、その節で「環境変数代入と制御語だけ」を前置きとして
# 許した上で、まだ実コマンドの語を 1 つも集めていないときだけ、グループコマンド
# の開始として読み飛ばす（_clause_prefix_is_reserved_only、下で定義）。かつては
# 「節でまだ語を 1 つも集めていない」を唯一の条件にしていたため、`if { gh pr
# merge 1; }; then :; fi` のように制御語を 1 つ前置くだけで `{` が語として残り、
# 解析が gh pr merge へ到達できずに素通りしていた（実測）。正規表現には「その
# 位置が本当にコマンド位置か」を判定する手段が無く、`{` を素朴に境界へ加えると
# `echo hi { gh pr merge 1`（`{` 以降も echo の引数でしかなく、実際には実行され
# ない）のような無害な文字列まで拾ってしまうため、列挙（cmd_pos_ask の grep 側）
# には `{` を加えていない（実測）。解析は「この節の語が制御語・代入だけで説明
# できるか」を判定できるため、真にコマンド位置にある `{` だけを区別できる。
#
# `case` / `esac` / `fi` / `done` / `}` は予約語としては扱っていない。これらは
# 必ず直後に区切り文字（; か改行）を要求する構文であり（実測: `fi echo hi` や
# `done echo hi` は構文エラーで実行されない）、既存の区切り文字判定がそのまま
# 効くため、独立した対応は要らない。`in`（for / case で使う語）も加えていない。
# `for x in gh pr merge 1; do ...; done` の `gh pr merge 1` は for のワードリスト
# （x が順に取る値）であって実行されるコマンドではなく、この節の先頭の語は
# `for` のままなので gh pr merge との一致は生じない（実測）。
#
# ── fail-open にしない ───────────────────────────────────────────────────────
#
# jq でコマンドを取り出せなかった場合は、ペイロード全体を検査対象にする。「取れなければ
# 通す」にすると、jq が無い環境・壊れた JSON・将来のペイロード変更のいずれでも検査を黙って
# 飛ばして通す。検知層が黙って無効化されるのは最悪の壊れ方で、このフックが防ごうとして
# いる「気づかないまま実行できる」状態そのものを再現する。出力側も同じ理由で jq に
# 依存させない（printf のフォールバックを持つ）。
#
# ── この解析は bash の字句解析の部分的な再実装である ──────────────────────────
#
# for_each_clause 以下の解析は、bash の字句解析（トークナイザ）を部分的に
# 再現したものであり、bash の文法を全部実装したものではない（範囲は
# for_each_clause のコメントに明記している）。ここまでに、少なくとも次の
# 境界事例が、いずれも実際にこの解析へ入力してから見つかっている。
#
#   - コマンド位置の判定を「列挙（クォートを認識しない正規表現）」と「解析
#     （クォート認識）」の二重化にしていたことに起因する誤検知
#     （`'if' gh pr merge 1` / `echo "x; gh pr merge 1"`）
#   - 環境変数代入の判定に、予約語と同じ「語にクォートが 1 文字でもあれば
#     読み飛ばさない」を適用していたことによる迂回
#     （`VAR="foo" gh pr merge 1` のように値側だけをクォートした代入）
#   - 空クォート（`''` / `""`）の中身が空であるために「語が始まった」ことを
#     記録し損ね、直後の語の切り出し範囲が直前の区切り文字まで巻き込まれた
#     ことによる迂回・誤検知
#     （`echo '' ; FOO=bar gh pr merge 1` / `'' gh pr merge 1`）
#
# いずれも「新しく入れた処理が別の経路で穴を作っていないか」という観点の
# 変異テストを実際にかけて初めて見つかっている。この経緯が示すのは、
# bash の字句規則を部分的に再実装する以上、境界事例は今後も見つかりうる
# ということである。**「境界事例を網羅した」とは書かない。** 見つかった
# 形はそのつど実測し、塞いで、テスト（tests/test-confirm-merge-hook.sh）
# へ固定する、という「踏んだら足す」運用を前提にしている。
#
# ── 既知の限界（意図的に塞がない）────────────────────────────────────────────
#
# これは「うっかり実行」に確認を挟む guardrail であって、意図的な迂回を防ぐ
# security boundary ではない。文字列照合である以上、書き方を変えれば抜けられる。
#
#   gh -R owner/repo pr merge 1      gh とサブコマンドの間にオプションが挟まる形
#   /usr/bin/gh pr merge 1           絶対パス・相対パスでの起動
#   env gh pr merge 1                env / command などのプレフィックス
#   bash -c "gh pr merge 1"          引用符の内側（引用符の内側を通すことの裏返し）
#   gh api .../pulls/$N/merge        URL に変数展開を含む形
#   gh api graphql -F query=@q.gql   クエリを外部ファイルから読む形
#
# なお -XPUT（連結形）・--method=PUT（= 連結）・--method put（小文字）は、上の一覧とは
# 違って意図的な迂回ではなく curl 風のごく普通の綴りである（実測: いずれも gh が受理する）。
# 「うっかり実行」の側にあたるため、下の判定はこれらも拾う。
#
# ペイロードが空（stdin が空）の場合は確認を求める（ask）。マージコマンドを検知した
# のではなく、検査そのものが成立しなかったことを理由文で伝える。将来ペイロードの
# 渡し方が変わって stdin へ何も来なくなったときにここで気づけるようにするための措置
# であって、配線が生きていることそのものを保証するものではない。配線が生きている
# ことは、フックへ実際にペイロードを流して確かめる以外に保証できない。
#
# 塞ぐたびに新しい書き方が見つかるため、完全性は達成できない。完全であるかのように
# 記録すると、実態より強い保証があると誤認させる（12 章）。
#
# main への直接 push は扱わない。ブランチ保護がサーバ側で拒否しており、そちらのほうが
# 確実なため。ブランチ名に main を含む feature ブランチへの push を誤って止める副作用も
# 避けられる。
#
# 副作用: マージコマンドに見える文字列を行頭に含むコミットメッセージやテストは、そのまま
# では実行できず確認を求められる。ファイル経由（git commit -F、テストスクリプト）で
# 回避できる。
#
# ── squash 本文の CI 抑止の綴り ──────────────────────────────────────────────
#
# gh pr merge をコマンド位置で検知したときは、承認の判断材料を増やすため、squash
# マージの本文になるテキストに CI を飛ばす綴りが無いかも見て、見つかれば理由へ
# 添える（deny にはしない。上の「保証するのは黙ってマージしないことであって
# マージさせないことではない」と同じ位置づけ）。ある事例では、この綴りは指示
# として書かれたのではなく「この検査がコミットメッセージしか見ていないこと」を
# 説明する文章の中にあった。GitHub は見出しでなく本文のどこにあっても従うため、
# 検知は行の先頭や見出しの形には絞らない。
#
# squash 本文の組み立て方（PR の説明文だけを使うか、各コミットのメッセージを
# 連ねるか）はリポジトリの設定（squash_merge_commit_message）による。配布物
# なので特定の設定を前提にせず、設定を読んで検査対象を切り替えることもしない
# （判定を 2 経路に分けるほど、どちらかの経路だけが古くなる余地が増える）。
# 代わりに、設定によらず両方（PR 本文と全コミットメッセージ）を常に見る。
#
# --body / --subject に明示された文字列も見る（実測で判明した漏れ）。これらは
# 最終的な squash 本文を CLI 側で直接差し替えるものであり、リモートの PR 本文が
# 綺麗でも、渡された文面に綴りがあれば CI は飛ぶ。しかも squash 前の人手の手順
# （land スキル）は「該当行が出たら、その指示を除いた本文をファイルに書き、
# --body-file で差し替えてマージする」という回復手順を持つ。--body 系を検査
# しないと、この回復手順そのものがこの検査をすり抜ける経路になる。--body /
# --subject の値はコマンド文字列から直接取り出して判定でき、gh を待たずに
# 済む。リモート側（PR 本文・コミットメッセージ）も打ち切らずに別途見るのは、
# --body 等が実際にどこまで上書きするかを完全には前提にしないためで、見た
# 結果は「found（後述の優先順位で上書きされない）」側にしか働かない。
#
# --body-file の中身は読まない。このフックはコマンドの実行前に走るため、同じ
# コマンド内で（例: echo ... > file && gh pr merge ... --body-file file）これ
# から書かれるファイルを正しく読める保証が無く、cwd の想定もフック側とコマンド
# 側で揃うとは限らない。**読まないと決めた以上、その対象は「綴りが無い」とは
# 扱わない**（読めなかったことを合格にしない、という下の方針と同じ）。--body-file
# を検出したら、その対象は unavailable として扱う（他の情報源で found が確定
# すれば found が優先される。優先順位は下記）。
#
# 1 つのコマンド文字列に gh pr merge が複数回現れる場合（例:
# gh pr merge 1 && gh pr merge 2）、全対象を集約して見る。片方だけを見て
# 判定を確定させると、承認 1 回で残りの対象が未検査のまま実行されてしまう
# （実測で判明した漏れ）。
#
# 複数の対象・複数の情報源（--body / --subject / リモートの本文・コミット）を
# 見た結果は、found（綴りあり） > unavailable（確認できていない） > clean
# （綴りなし）の優先順位で 1 つに集約する。found が 1 件でもあれば、他の対象
# や情報源の結果に関わらず found を報告する。found が無く、unavailable が
# 1 件でもあれば、他が clean であっても全体を clean とはしない。
#
# 判定できなかったとき（gh コマンドが無い・PR 情報を取得できない・コマンド
# 文字列を取り出せていない・--body-file の中身を読んでいない、など）は
# 「綴りが無い」とは扱わない。確認できていないことをそのまま理由文へ書く。
# 読めなかったことを合格にはしない、という上の「fail-open にしない」と同じ
# 方針をこの検査にも適用する。
#
# 綴りの一覧は、このフックだけの独自の一覧を持たず、squash 前に人手でも同じ
# 判定を行う手順（land スキルの対応する手順）と同じものを使う。一覧を 2 か所に
# 複製すると、見つかった綴りを片方にだけ足して他方が古くなる余地ができる。
# 一致は配布物側のテスト（tests/test-confirm-merge-hook.sh）で検査し、複製の
# 食い違いを機械的に検知できるようにしている。
#
# gh pr merge 以外（REST の PUT / gh api graphql の mergePullRequest）には、この
# 検査を広げていない。REST 経由の URL は変数展開を含む形が普通にあり（上の
# 「既知の限界」参照）、PR 番号やリポジトリをそこから安全に取り出せる保証が
# 無い。誤って別の PR の本文を見にいく（見当違いの結果を確信を持って返す）ほう
# が、確認しないより悪いと判断した。これらの経路でも既存の ask 自体は変わらず
# 働く。
#
# この追加検査も security boundary ではない。squash 本文に実際に何が入るかは
# GitHub 側の設定と挙動に依存し、ここでの判定は近似でしかない。
#
# 終了コード: 常に 0。判定は標準出力の JSON（permissionDecision）で伝える。
set -uo pipefail

# ── 節ごとの走査（クォート認識を 1 箇所に集約する）─────────────────────────────
#
# 「gh pr merge がコマンド位置にあるか」（語の完全一致）と「PUT と merge
# エンドポイントが同じコマンド節にあるか」（正規表現一致）は、判定の中身は
# 違っても「クォートを認識しながら ; & | ( ) と改行でコマンド節へ分ける」という
# 走査そのものは同じであるべきだった。かつては両者を別々に実装しており、片方
# （REST 判定側）だけがクォートを見ずに ; & | を機械的に改行へ立て替えていた。
# その結果、クォートの中身や URL のクエリ文字列に現れる ; & | まで区切りとして
# 扱ってしまい、同一コマンドを別々の節へ割ってしまっていた（実測:
# `gh api 'repos/o/r/pulls/1/merge?commit_title=foo&commit_message=bar' -X PUT`、
# `gh api repos/o/r/pulls/1/merge -f commit_message="fix bug & test" -X PUT`、
# `gh api -X PUT -f message="fix; test" repos/o/r/pulls/1/merge` のいずれも、
# PUT とエンドポイントが別の節へ分断されて素通りしていた）。誤検知を直すために
# 入れた処理が新しい迂回を作っていた形で、この票が塞ごうとしているものと同じ
# 種類の欠陥である。
#
# 対策として、走査そのものを 1 つの関数（for_each_clause）へ集約する。節が
# 確定するたびに、その節の語のリスト（clause_words。クォートは剥がれる）と、
# 元のテキストそのもの（clause_text。クォートは残したまま）の両方を用意して
# から、呼び出し側が渡したハンドラ関数を呼ぶ。語の完全一致判定（コマンド位置か）
# と正規表現判定（PUT / merge エンドポイントか）は、このハンドラの中身が違う
# だけで、節を切り出す走査そのものは 1 つしかない。「片方だけクォートを見て、
# もう片方が見ていない」という食い違いを、構造として作れないようにする。
#
# 解析する範囲: ; & && | || ( ) と改行を区切りとして扱う。単一引用符・二重引用符
# の中身（二重引用符内のバックスラッシュエスケープを含む）、引用符の外の
# バックスラッシュエスケープは区切りとして扱わない。空白を伴う { は、その節の
# 語が「環境変数代入と制御語だけ」で説明できる間（＝真にコマンド位置にある間）
# だけ、その場の語・節テキストへ加えずに読み飛ばす（グループコマンド
# `{ gh pr merge 1; }` の開始を、制御語や代入だけを前置いた真のコマンド位置に
# あるときも含めてコマンド位置として扱うため。詳細は上のヘッダを参照）。
#
# 語ごとに「クォート・バックスラッシュエスケープを 1 文字でも含むか」も
# clause_word_quoted（clause_words と対になる配列）へ、「元テキストそのもの
# （クォートを残したまま）」も clause_word_raw へ記録する。予約語としての判定
# （_cmd_start_idx、下で定義）は、clause_word_quoted が立っていない語（＝完全に
# 素の語）に対してだけ行う。`'if'` のように一部でもクォートされた語は bash 上
# そもそも予約語ではなく実コマンド名になるため、ここで区別できないと予約語だけ
# を読み飛ばす判定が誤検知を起こす（実測）。環境変数代入としての判定は逆に
# clause_word_quoted を見ず、clause_word_raw に対して直接正規表現を当てる。
# `VAR="foo"` のように値側だけがクォートされていても代入として有効なままの
# ため、語全体のクォート有無では代入かどうかを見分けられない（詳細は
# _cmd_start_idx のコメントを参照）。
#
# 解析しない範囲（意図的に見ない。bash の文法を完全に実装すると雛形として
# 重くなりすぎるため、範囲を絞っている。ここでの取りこぼしは、実測した形に
# 限ってはテスト側で固定し、それ以外は取りこぼしうる）:
#   - 変数展開・コマンド置換・算術展開（$(...) `...` $((...))）の中身。展開の
#     結果によってコマンドが変わる形までは追わない
#   - here-document（<<, <<-, <<<）の本体。区切り文字と同じ規則で割ってしまう
#     （本体に ; や改行があれば、そこで単純コマンドが終わったと誤認する）
#   - サブシェルの深さ。( と ) は対応を数えず常に境界として扱う
#   - for / case / function などの構文そのもの（予約語としては扱わない）。ただし
#     for ... ; do や case ... ) は、; や ) が境界になる副作用で結果的に多くの形を
#     拾える
#
# 引数: $1 = 節ごとに呼び出すハンドラ関数名、$2 = 検査対象テキスト。
# ハンドラは clause_words（配列。クォートは剥がれる）・clause_word_quoted（配列。
# 各語がクォート・バックスラッシュエスケープを 1 文字でも含んでいたか）・
# clause_word_raw（配列。各語の元テキストそのもの。クォートは残したまま）・
# clause_text（節全体の元テキスト。クォートは残したまま）を読める。
#
# clause_word_raw を別に持つ理由: 環境変数代入（FOO=bar）の判定は、bash の
# 実際の挙動に合わせて「name= の部分が引用符を 1 文字も挟まずに書かれている
# か」で見る必要がある（実測: `VAR="foo" env` は代入として効くが、`"VAR"=foo env`
# は代入にならず `VAR=foo` という名前のコマンドを探しにいく）。value 側は引用符
# で囲んでも代入として有効なままなので、clause_word_quoted（語全体にクォートが
# 1 文字でもあるか）だけでは name= 部分だけを見分けられない。clause_word_raw
# （引用符を残した元テキスト）に対して `^[A-Za-z_][A-Za-z0-9_]*=` を当てれば、
# name 部分に引用符が挟まっている場合は正規表現がそこで止まって一致せず、
# value 側だけが引用符で囲まれている場合は = より前で一致が確定するため、
# 追加の状態管理なしで両方を正しく判定できる。
for_each_clause() {
  local handler="$1" text="$2"
  local i n c
  # ${text:i:1} は 1 回ごとに先頭から i まで数えるため、1 文字ずつ取り出すと走査全体が
  # 長さの 2 乗になる（#647。LC_ALL=C でも同じ）。そこで text から 512 文字の塊 blk を
  # 切り出し、塊の中の位置 k で 1 文字を読む。塊の取り直しは 500 文字ごとなので、
  # 塊の中を読む費用は一定で、先読み（k + 1）も塊の中に収まる。ロケールは変えない
  # （文字コードによっては、バイト単位で数えると 2 バイト目を区切りと取り違える）。
  local blk="" blk_start=0 k=0 word_raw=""
  local word="" have_word=0 word_quoted=0
  local in_squote=0 in_dquote=0

  clause_words=()
  clause_word_quoted=()
  clause_word_raw=()
  clause_text=""
  n=${#text}

  for ((i = 0; i < n; i++)); do
    if ((i == 0 || i - blk_start >= 500)); then
      blk_start=$i
      blk="${text:i:512}"
    fi
    k=$((i - blk_start))
    c="${blk:k:1}"

    if [[ $in_squote -eq 1 ]]; then
      clause_text+="$c"
      word_raw+="$c"
      if [[ "$c" == "'" ]]; then
        in_squote=0
      else
        word+="$c"
        have_word=1
        word_quoted=1
      fi
      continue
    fi
    if [[ $in_dquote -eq 1 ]]; then
      word_raw+="$c"
      if [[ "$c" == '"' ]]; then
        in_dquote=0
        clause_text+="$c"
      elif [[ "$c" == $'\\' ]]; then
        clause_text+="$c"
        i=$((i + 1))
        k=$((k + 1))
        if [[ $i -lt $n ]]; then
          clause_text+="${blk:k:1}"
          word_raw+="${blk:k:1}"
          word+="${blk:k:1}"
          have_word=1
          word_quoted=1
        fi
      else
        clause_text+="$c"
        word+="$c"
        have_word=1
        word_quoted=1
      fi
      continue
    fi

    case "$c" in
      "'")
        # クォートが開いた時点で have_word と word_quoted を立てる。空クォート
        # （'' / ""）は中身の文字を足さないため、内容が付くときにだけ立てる実装だと、
        # 空クォートだけの語が確定されず、次の語と混ざる（実測: `echo '' ; FOO=bar gh pr merge 1`
        # が素通りし、`'' gh pr merge 1` では gh が誤って先頭語になっていた）。
        have_word=1
        word_quoted=1
        in_squote=1
        clause_text+="$c"
        word_raw+="$c"
        ;;
      '"')
        have_word=1
        word_quoted=1
        in_dquote=1
        clause_text+="$c"
        word_raw+="$c"
        ;;
      $'\\')
        clause_text+="$c"
        word_raw+="$c"
        i=$((i + 1))
        k=$((k + 1))
        if [[ $i -lt $n ]]; then
          clause_text+="${blk:k:1}"
          word_raw+="${blk:k:1}"
          word+="${blk:k:1}"
          have_word=1
          word_quoted=1
        fi
        ;;
      ' ' | $'\t')
        clause_text+="$c"
        if [[ $have_word -eq 1 ]]; then
          clause_words+=("$word")
          clause_word_quoted+=("$word_quoted")
          clause_word_raw+=("$word_raw")
          word_raw=""
          word=""
          have_word=0
          word_quoted=0
        fi
        ;;
      '{')
        # グループコマンドの開始として読み飛ばすのは、(1) まだ語の途中でなく、
        # (2) この節でここまでに集めた語が環境変数代入・制御語だけで説明でき
        # （＝実コマンドの語をまだ 1 つも集めていない。_clause_prefix_is_reserved_only、
        # 下で定義）、(3) 直後が空白であるときだけ。それ以外（他のコマンドの
        # 引数の途中など）は素通しの文字として扱う。(2) を「節の語が空か」だけに
        # すると、`if { gh pr merge 1; }; then :; fi` のように制御語を 1 つ
        # 前置くだけで { が語として残り、解析が gh pr merge へ届かなくなる
        # （実測）。逆に無条件で許すと `echo hi { gh pr merge 1`（{ 以降も echo
        # の引数でしかなく実際には実行されない）のような無害な文字列まで拾って
        # しまう（実測）。
        if [[ $have_word -eq 0 ]] && _clause_prefix_is_reserved_only \
          && { [[ "${blk:k+1:1}" == ' ' ]] \
            || [[ "${blk:k+1:1}" == $'\t' ]] \
            || [[ "${blk:k+1:1}" == $'\n' ]]; }; then
          :
        else
          clause_text+="$c"
          word_raw+="$c"
          word+="$c"
          have_word=1
        fi
        ;;
      $'\n' | ';' | '&' | '|' | '(' | ')')
        if [[ $have_word -eq 1 ]]; then
          clause_words+=("$word")
          clause_word_quoted+=("$word_quoted")
          clause_word_raw+=("$word_raw")
          word_raw=""
          word=""
          have_word=0
          word_quoted=0
        fi
        if [[ -n "$clause_text" || ${#clause_words[@]} -gt 0 ]]; then
          "$handler"
        fi
        clause_words=()
        clause_word_quoted=()
        clause_word_raw=()
        clause_text=""
        # && / || の 2 文字目は読み飛ばす（境界としては 1 回でよい）。
        if { [[ "$c" == '&' ]] || [[ "$c" == '|' ]]; } \
          && [[ "${blk:k+1:1}" == "$c" ]]; then
          i=$((i + 1))
        fi
        ;;
      *)
        clause_text+="$c"
        word_raw+="$c"
        word+="$c"
        have_word=1
        ;;
    esac
  done

  if [[ $have_word -eq 1 ]]; then
    clause_words+=("$word")
    clause_word_quoted+=("$word_quoted")
    clause_word_raw+=("$word_raw")
    word_raw=""
  fi
  if [[ -n "$clause_text" || ${#clause_words[@]} -gt 0 ]]; then
    "$handler"
  fi
  clause_words=()
  clause_word_quoted=()
  clause_word_raw=()
  clause_text=""
}

# clause_words / clause_word_quoted / clause_word_raw（グローバル。for_each_clause
# が用意する）を先頭から見て、環境変数代入（FOO=bar）とシェルの制御語（if /
# elif / while / until / then / do / else / 否定の !）の繰り返しを読み飛ばした
# 次のインデックスを _cmd_start_idx_result へ設定する。
#
# 環境変数代入と予約語（制御語・否定）は、クォートの扱いが違うため判定条件も
# 分けている（実測。以下はいずれも `env` で確認した実際の bash の挙動）。
#
#   - 環境変数代入: name= の部分に引用符が 1 文字も挟まっていないことだけを
#     求める。値側の引用符は問わない。`VAR="foo" env` / `KEY='bar' env` は
#     どちらも代入として有効に効く。判定は clause_word_raw（引用符を残した
#     元テキスト）に対して `^[A-Za-z_][A-Za-z0-9_]*=` を当てる。value 側が
#     引用符で囲まれていても = より前で一致が確定するため代入として読み飛ばす
#     一方、`"VAR"=foo env` のように name 側に引用符が挟まっていると `"` の
#     時点で正規表現が止まり一致しないため、代入として読み飛ばさない
#     （これは実際に `"VAR"=foo` という名前のコマンドを探しにいく入力であり、
#     env は実行されない）。
#   - 予約語（制御語・否定 !）: 語がクォート・バックスラッシュエスケープを
#     1 文字も含まない（clause_word_quoted が 0 の）ときだけ読み飛ばす。
#     `'if'` や `"if"`、`i\f` のように一部でも引用・エスケープされた語は、
#     bash の文法上そもそも予約語として認識されず、実際に起動されるコマンド
#     名の一部（＝実コマンドの語そのもの）になるため、ここで読み飛ばしては
#     ならない。
#
# command_position_has（下）と for_each_clause の `{` 判定
# （_clause_prefix_is_reserved_only、下）の両方がこの関数だけを参照しており、
# 列挙（制御語の一覧）の置き場所はここ 1 か所にまとめている。
_cmd_start_idx() {
  local idx=0 w
  while [[ $idx -lt ${#clause_words[@]} ]]; do
    if [[ "${clause_word_raw[$idx]:-}" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      idx=$((idx + 1))
      continue
    fi
    if [[ "${clause_word_quoted[$idx]:-0}" -eq 0 ]]; then
      w="${clause_words[$idx]}"
      case "$w" in
        if | elif | while | until | then | do | else | '!')
          idx=$((idx + 1))
          continue
          ;;
      esac
    fi
    break
  done
  _cmd_start_idx_result=$idx
}

# for_each_clause の `{` 判定用。ここまでに集めた clause_words が「環境変数代入と
# 制御語だけ」で説明できる（＝実コマンドの語がまだ 1 つも無い）ときに真を返す。
# clause_words が空（まだ何も集めていない）ときも、_cmd_start_idx_result が 0 で
# 長さも 0 になるため真になる。
_clause_prefix_is_reserved_only() {
  _cmd_start_idx
  [[ $_cmd_start_idx_result -eq ${#clause_words[@]} ]]
}

# for_each_clause のハンドラ。呼び出し側が cph_expect（配列）を用意してから
# command_position_has を呼ぶ。節の語のリスト（clause_words）が、_cmd_start_idx
# の読み飛ばし（環境変数代入・制御語の繰り返し。読み飛ばす条件は語の種類ごとに
# 違う。詳細は _cmd_start_idx のコメントを参照）の直後に、cph_expect と
# 完全一致すれば cph_found を立てる。
# shellcheck disable=SC2329  # for_each_clause から "$handler" 経由で間接的に呼ばれる
_cph_clause_handler() {
  _cmd_start_idx
  local idx=$_cmd_start_idx_result
  local j=0 ok=1
  while [[ $j -lt ${#cph_expect[@]} ]]; do
    if [[ "${clause_words[$((idx + j))]:-}" != "${cph_expect[$j]}" ]]; then
      ok=0
      break
    fi
    j=$((j + 1))
  done
  [[ $ok -eq 1 && ${#cph_expect[@]} -gt 0 ]] && cph_found=1
}

# 引数: 検査対象テキスト、続けて期待する語（可変長。例: gh pr merge）。
# 戻り値: 0 = 一致する単純コマンドがある、1 = 無い。
# コマンド位置の判定はこの関数（と for_each_clause / _cmd_start_idx）に集約して
# いる。上のヘッダ「コマンド位置の判定」を参照。
command_position_has() {
  local text="$1"
  shift
  cph_expect=("$@")
  cph_found=0
  for_each_clause _cph_clause_handler "$text"
  [[ $cph_found -eq 1 ]]
}

# コマンド位置に期待する語列があるかを判定する。extracted=="yes"（Bash ツールの
# tool_input.command を取り出せた）ときは command_position_has だけで判定する。
# extracted=="no"（JSON からの取り出しに失敗し、ペイロード全体を検査対象にして
# いる）ときは、そもそも「シェルの行」ではなく JSON テキストであり位置を解析する
# 土台が無いため、位置を問わない語の並び照合（grep）へ落とし、確認を増やす側へ
# 振る（fail-open にしない）。
#
# 引数: $1 = 検査対象テキスト、$2 = extracted（yes/no）、$3 = 語末境界の正規表現
# （呼び出し側の word_end）、続けて期待する語（可変長。例: gh pr merge）。
cmd_pos_ask() {
  local text="$1" ex="$2" wend="$3"
  shift 3
  if [[ "$ex" == "yes" ]]; then
    command_position_has "$text" "$@"
    return $?
  fi
  local re="" w
  for w in "$@"; do
    if [[ -n "$re" ]]; then
      re="${re}[[:space:]]+"
    fi
    re="${re}${w}"
  done
  grep -qE "${re}${wend}" <<<"$text"
}

# for_each_clause のハンドラ。節のテキスト（clause_text。クォートは残ったまま）
# が、merge エンドポイントと PUT 指定の両方を含めば rest_found を立てる。呼び出し
# 側が事前に put_re を用意しておく。REST 判定（PUT の指定と merge エンドポイントが
# 同じコマンド節にあるか）に使う。
# shellcheck disable=SC2329  # for_each_clause から "$handler" 経由で間接的に呼ばれる
_rest_clause_handler() {
  if [[ "$clause_text" =~ pulls/[0-9]+/merge ]] && [[ "$clause_text" =~ $put_re ]]; then
    rest_found=1
  fi
}

# for_each_clause のハンドラ。節が「gh pr merge」をコマンド位置に持つ場合、その
# 直後に続く語から、対象 1 件ぶんの情報（PR セレクタ・--repo・--body・
# --subject・--body-file の有無）を取り出し、mth_targets_*（配列。呼び出し側が
# 用意する）の末尾（mth_count）へ積む。1 つのコマンド文字列に gh pr merge が
# 複数回現れれば、この関数もその回数だけ呼ばれ、対象が積み上がる（同じコマンド
# の承認 1 回で複数 PR がマージされうるため、全対象を見る必要がある。実測で
# 判明した漏れ）。
#
# --repo=value・--repo value・-R value、--body=value・--body value、
# --subject=value・--subject value を認識する。--body-file はどちらの形
# （--body-file=path・--body-file path）でも中身は読まず、有無だけを記録する
# （理由はヘッダ「squash 本文の CI 抑止の綴り」を参照）。それ以外の語でハイフン
# 始まりのものは値を取るかどうかを個別には追わず、素通りする
# （--match-head-commit の値などを誤って PR セレクタと取り違える余地が残る）。
# 取り違えた場合、その語は実在しない PR セレクタとして gh へ渡ることになり、
# _check_one_merge_target（下で定義）側の gh 呼び出しが失敗して「確認できて
# いない」側へ倒れる。セレクタの取り違えが「綴りが無い」という誤った判定には
# つながらない設計であるため、ここでは簡便な抽出にとどめている。
# shellcheck disable=SC2329  # for_each_clause から "$handler" 経由で間接的に呼ばれる
_gh_pr_merge_target_handler() {
  _cmd_start_idx
  local idx=$_cmd_start_idx_result
  if [[ "${clause_words[$idx]:-}" != gh ]] \
    || [[ "${clause_words[$((idx + 1))]:-}" != pr ]] \
    || [[ "${clause_words[$((idx + 2))]:-}" != merge ]]; then
    return
  fi
  local sel="" repo="" body="" subject="" hasfile=0
  local j=$((idx + 3)) w skip_next=0
  while [[ $j -lt ${#clause_words[@]} ]]; do
    w="${clause_words[$j]}"
    if [[ $skip_next -eq 1 ]]; then
      skip_next=0
      j=$((j + 1))
      continue
    fi
    case "$w" in
      --repo=*) repo="${w#--repo=}" ;;
      --repo | -R)
        repo="${clause_words[$((j + 1))]:-}"
        skip_next=1
        ;;
      --body=*) body="${w#--body=}" ;;
      --body)
        body="${clause_words[$((j + 1))]:-}"
        skip_next=1
        ;;
      --subject=*) subject="${w#--subject=}" ;;
      --subject)
        subject="${clause_words[$((j + 1))]:-}"
        skip_next=1
        ;;
      --body-file=*) hasfile=1 ;;
      --body-file)
        hasfile=1
        skip_next=1
        ;;
      -*) : ;;
      *)
        [[ -z "$sel" ]] && sel="$w"
        ;;
    esac
    j=$((j + 1))
  done
  mth_targets_selector[mth_count]="$sel"
  mth_targets_repo[mth_count]="$repo"
  mth_targets_body[mth_count]="$body"
  mth_targets_subject[mth_count]="$subject"
  mth_targets_hasfile[mth_count]="$hasfile"
  mth_count=$((mth_count + 1))
}

# 対象 1 件ぶん（PR セレクタ・リポジトリ・--body・--subject の文字列・
# --body-file の有無）について、squash 本文になるテキストに CI 抑止の綴りが
# 無いかを見る。_one_status（found / clean / unavailable）と _one_detail
# （unavailable のときの理由）を設定する。ネットワークに出る（gh 経由で PR
# 情報を取得する）唯一の箇所。
_check_one_merge_target() {
  local sel="$1" repo="$2" body="$3" subject="$4" hasfile="$5"
  _one_status=clean
  _one_detail=""

  # --body-file の中身は読まない（理由はヘッダ参照）。読まないと決めた以上、
  # 確認できていないという扱いにする。found で上書きされうる（下）。
  if [[ "$hasfile" -eq 1 ]]; then
    _one_status=unavailable
    _one_detail='--body-file の中身は確認していない'
  fi

  # --body / --subject に明示された文字列は、gh を待たずにその場で判定できる。
  local inline="${body}"$'\n'"${subject}"
  if grep -n -i -E "$SQUASH_CI_SKIP_RE" <<<"$inline" >/dev/null; then
    _one_status=found
    return
  fi

  if ! command -v gh >/dev/null 2>&1; then
    [[ "$_one_status" == clean ]] && { _one_status=unavailable; _one_detail='gh コマンドが無い'; }
    return
  fi

  local gh_args=(pr view)
  [[ -n "$sel" ]] && gh_args+=("$sel")
  [[ -n "$repo" ]] && gh_args+=(--repo "$repo")
  gh_args+=(--json "body,commits" --jq '.body, (.commits[] | .messageHeadline, .messageBody)')

  local body_text gh_rc
  body_text="$(gh "${gh_args[@]}" 2>/dev/null)"
  gh_rc=$?
  if [[ $gh_rc -ne 0 ]]; then
    [[ "$_one_status" == clean ]] && { _one_status=unavailable; _one_detail='PR 情報を取得できなかった'; }
    return
  fi

  # land スキルの対応する手順と同じ一覧を使う（ヘッダ参照）。行頭に絞らない
  # （skip-checks: true 行だけは元の手順どおり行頭を要求する）。GitHub は
  # 見出しでなく本文のどこにあっても従うため、位置は問わない。
  if grep -n -i -E "$SQUASH_CI_SKIP_RE" <<<"$body_text" >/dev/null; then
    _one_status=found
  fi
}

# gh pr merge がコマンド位置で見つかったときに呼ぶ。コマンド文字列に含まれる
# 全対象（_gh_pr_merge_target_handler が積んだもの）それぞれについて
# _check_one_merge_target で判定し、found > unavailable > clean の優先順位
# （ヘッダ参照）で 1 つに集約する。squash_ci_skip_status / squash_ci_skip_detail
# を設定する。
squash_ci_skip_check() {
  local text="$1"
  mth_count=0
  mth_targets_selector=()
  mth_targets_repo=()
  mth_targets_body=()
  mth_targets_subject=()
  mth_targets_hasfile=()
  for_each_clause _gh_pr_merge_target_handler "$text"

  squash_ci_skip_status=unavailable
  squash_ci_skip_detail=""

  if [[ "$mth_count" -eq 0 ]]; then
    squash_ci_skip_detail='マージ対象の PR を特定できなかった'
    return
  fi

  local overall=clean overall_detail="" i
  for ((i = 0; i < mth_count; i++)); do
    _check_one_merge_target \
      "${mth_targets_selector[$i]}" "${mth_targets_repo[$i]}" \
      "${mth_targets_body[$i]}" "${mth_targets_subject[$i]}" \
      "${mth_targets_hasfile[$i]}"

    if [[ "$_one_status" == found ]]; then
      overall=found
      overall_detail=""
      break
    fi
    if [[ "$_one_status" == unavailable ]] && [[ "$overall" != found ]]; then
      overall=unavailable
      overall_detail="$_one_detail"
    fi
  done

  squash_ci_skip_status="$overall"
  squash_ci_skip_detail="$overall_detail"
}

# 走査の前の素通しに使う判定。クォートとバックスラッシュを取り除いた文字列に merge が
# あるかを返す（0 = ある、1 = 無い）。バイト単位の照合でよいので LC_ALL=C にする。
# 取り除く文字が何バイト目に現れても、取りこぼす側（merge を見落とす側）には
# 振れない。local なので関数を抜ければ元のロケールへ戻る。
may_contain_merge() {
  local LC_ALL=C
  local stripped="${1//[\'\"\\]/}"
  [[ "$stripped" == *merge* ]]
}

# バックスラッシュ行継続（\ + 改行、\ + CR + LF）を、bash と同じくクォートの外と二重引用符の
# 中だけで取り除く。シングルクォートの中では \ + 改行は文字のまま残る
# ので、`gh pr 'mer\<改行>ge' 1` はマージにならない。クォートの状態は先頭から追う。
# ただし、読み違えが起きうる入力（下の 4 つの文字を含むもの）では追わず、全体を取り除く。
# 結果は stripped_target に入れる（$(...) で受けると末尾の改行が落ちて、判定する文字列が
# 変わるため、関数の戻り値にしない）。継続が無い入力は文字ごとの走査を避けて、そのまま返す。
# クォートの状態を追う実装なので、閉じていないクォートの先は取り除かずに残す（bash では
# 構文エラーになる形で、マージは走らない）。
strip_line_continuations() {
  local s="$1" out="" i=0 n=${#1} c nx state=""
  if [[ "$s" != *$'\\\n'* ]] && [[ "$s" != *$'\\\r\n'* ]]; then
    stripped_target="$s"
    return 0
  fi
  # 判定の分かれ目は 4 つの文字（# << $ `）。コマンドに 1 つでも含まれるなら、クォートを追わず、
  # 継続をすべて取り除く（もとの全体置換。取り除く量が多い側なので、ask は減らない）。
  #   #   コメントの本文のクォートは、bash では読まれない。
  #   <<  ヒアドキュメントの本文のクォートも、bash では読まれない（区切り語のクォートの有無で
  #       本文の展開も変わる）。
  #   $   $'...'（ANSI-C 引用。\' で閉じない）・$$（PID）・${...}・$(...) など、クォートの読み方が
  #       変わる形の入口になる。
  #   `   コマンド置換の中は別の字句として読まれる。
  # これらを含む入力でクォートを追うと、読み違えたときに行継続が残り、bash ではマージになる入力を
  # 見逃す（承認の迂回）。#659 は過検知の修正で、迂回を持ち込む価値が無い。クォートを追う走査は、
  # 単引用符・二重引用符・バックスラッシュだけで bash の読みを確実に再現できる入力にだけ使う。
  if [[ "$s" == *'#'* || "$s" == *'<<'* || "$s" == *'$'* || "$s" == *'`'* ]]; then
    s="${s//$'\\\r\n'/}"
    stripped_target="${s//$'\\\n'/}"
    return 0
  fi
  # ${s:i:1} は 1 回ごとに先頭から i まで数えるため、1 文字ずつ取り出すと走査全体が長さの
  # 2 乗になる（#647。for_each_clause と同じ事情）。そこで 512 文字の塊 blk を切り出し、塊の
  # 中の位置 k で読む。塊の取り直しは 500 文字ごとなので、先読み（k + 2）も塊の中に収まる。
  # ロケールは変えない（for_each_clause と同じ単位で読み、2 つの段でクォートの解釈をずらさない）。
  local blk="" blk_start=0 k=0
  while ((i < n)); do
    if ((i == 0 || i - blk_start >= 500)); then
      blk_start=$i
      blk="${s:i:512}"
    fi
    k=$((i - blk_start))
    c="${blk:k:1}"
    if [[ "$state" == s ]]; then
      # シングルクォートの中。次の ' まですべて文字のまま。
      out+="$c"
      i=$((i + 1))
      [[ "$c" != "'" ]] || state=""
    elif [[ "$c" == "\\" ]]; then
      # クォートの外か二重引用符の中。継続なら落とし、ほかはひと組で残す。
      nx="${blk:k+1:1}"
      if [[ "$nx" == $'\n' ]]; then
        i=$((i + 2))
      elif [[ "$nx" == $'\r' && "${blk:k+2:1}" == $'\n' ]]; then
        i=$((i + 3))
      else
        out+="${blk:k:2}"
        i=$((i + 2))
      fi
    elif [[ "$state" == d ]]; then
      out+="$c"
      i=$((i + 1))
      [[ "$c" != '"' ]] || state=""
    elif [[ "$c" == "'" ]]; then
      out+="$c"
      i=$((i + 1))
      state=s
    elif [[ "$c" == '"' ]]; then
      out+="$c"
      i=$((i + 1))
      state=d
    else
      out+="$c"
      i=$((i + 1))
    fi
  done
  stripped_target="$out"
}

payload="$(cat)"

reason=""

if [[ -z "$payload" ]]; then
  # ペイロードが空＝配線不全の疑い。matcher で絞られた Bash ツール実行に対して
  # PreToolUse から何も渡っていないということは、フックが実行はされていても実質
  # 機能していない状態になり得る。jq 不在時に「取れなければ通す」を採らなかったのと
  # 同じ理由（検知層が黙って無効化されるのは最悪の壊れ方）で、ここも fail-open に
  # しない。ただしマージを検知したわけではないので、理由文はマージ云々ではなく
  # 「検査が成立しなかったこと」を伝える内容にする。
  reason='PreToolUse フックへ届いたペイロードが空でした。マージを検知したのではなく、検査そのものが成立していません。.claude/settings.json の PreToolUse 配線を確認してください。'
else
  # 検査対象の決定。Bash ツールのコマンド文字列を取り出せればそれを、取り出せなければ
  # ペイロード全体を対象にする（fail-open にしない）。全体を対象にすると確認が増える
  # 側へ振れるが、検査を飛ばす側へ振れるより安全である。
  target=""
  if command -v jq >/dev/null 2>&1; then
    target="$(printf '%s' "$payload" | jq -r '.tool_input.command // empty' 2>/dev/null)"
  fi
  extracted=yes
  if [[ -z "$target" ]]; then
    extracted=no
    target="$payload"
  fi

  # バックスラッシュ行継続（\ + 改行）だけを取り除く（空白には置き換えない。bash は
  # この 2 文字を何も無かったものとして扱うので、`gh pr mer\<改行>ge` は `gh pr merge`
  # として走る。空白にすると `mer ge` に割れて検知を抜ける）。判定にのみ使い、
  # payload・target 自体や理由文は書き換えない。長い REST 呼び出しを \ で複数行に
  # 分けるのは普通の書き方で、-XPUT / --method=PUT と同じ「うっかり実行」側にあたる。
  # 分けて書くと pulls/<n>/merge と PUT が別行になり、REST 判定の同一節条件が外れて
  # 検知漏れになる（実測）。
  #
  # 改行を一律には潰さない。無関係な 2 行（例: echo の次行にたまたま別の gh api 呼び
  # 出しが続くだけの形）まで 1 行へ結合すると、同一節条件が意味を失い誤検知する。
  # 落とすのは直前にバックスラッシュがある改行だけにする。
  #
  # CRLF を先に処理する。LF だけを落とすと \ + CR が残り、CR が語末境界として働いて
  # 判定が外れる。CRLF がこのフックへ届く経路は実測できていないが、置換 1 行で
  # 恒久的に問いを消せるため入れておく。
  #
  # 取り除くのはクォートの外と二重引用符の中だけで、シングルクォートの中では取り除かない
  # （strip_line_continuations。bash は 'mer\<改行>ge' を mer\<改行>ge のまま渡すので、
  # マージにならない）。
  # 先に、継続をすべて取り除いた文字列で merge の有無を見る（安い。取り除く量が多い側なので、
  # merge を見落とす側には振れない）。merge が無ければ、クォートを追う走査へ進まない。
  # 走査は 1 文字ずつ読むため、長い入力（ヒアドキュメントなど）で遅くしない。
  norm_target="${target//$'\\\r\n'/}"
  norm_target="${norm_target//$'\\\n'/}"
  if ! may_contain_merge "$norm_target"; then
    exit 0
  fi
  strip_line_continuations "$target"
  norm_target="$stripped_target"

  # 走査の前の素通し（#647）。検知する 3 つの綴り（gh pr merge / pulls/<n>/merge と
  # PUT / mergePullRequest）はどれも、語として merge を含む。語はクォートと
  # バックスラッシュを剥がして作られる（m"er"ge、m\erge も merge になる）ので、
  # それらを取り除いた文字列に merge が無ければ、解析しても何も見つからない。
  # 取りこぼさない側に倒すため、迷う形（クォートで割った綴りなど）は取り除いて
  # 照合し、merge が見つかれば走査へ進む。ペイロード全体を対象にする場合
  # （extracted=no）も、照合する綴りは merge を含むので同じ条件で足りる。
  # バイト単位で照合するので長いコマンドでも線形で終わる。
  if ! may_contain_merge "$norm_target"; then
    exit 0
  fi

  # 語末の境界。空白か行末だけにすると、JSON の引用符（"gh pr merge"）に隣接した形を
  # 取りこぼす。逆に境界を置かないと gh pr mergequeue のような別サブコマンドまで拾う。
  word_end='([^A-Za-z0-9_-]|$)'

  # squash 本文に含まれていると CI を飛ばす綴り。land スキルの対応する手順と
  # 同じ一覧（ヘッダ「squash 本文の CI 抑止の綴り」参照）。ここだけの一覧を
  # 別に持たない。
  SQUASH_CI_SKIP_RE='\[(skip ci|ci skip|no ci|skip actions|actions skip)\]|^skip-checks: *true'

  # パイプは使わずヒアストリングで渡す。grep -q は一致した時点で終了するため、上流を
  # パイプにすると SIGPIPE で pipefail が発火し、一致したのに条件が偽になる経路ができる。
  # cmd_pos_ask（上で定義）はこのヒアストリング渡しをそのまま踏襲する。
  #
  # コマンド位置の判定は cmd_pos_ask（extracted に応じて解析と位置を問わない
  # 照合を切り替える）に一本化している。上のヘッダ「コマンド位置の判定」を参照。
  if cmd_pos_ask "$norm_target" "$extracted" "$word_end" gh pr merge; then
    reason='gh pr merge をコマンド位置で実行しようとしています。既定の merge 方針は手動承認です。承認の記録を確認してください。'

    # squash 本文の検査（ヘッダ「squash 本文の CI 抑止の綴り」参照）。実際の
    # コマンド文字列を取り出せた（extracted=yes）ときだけ行う。ペイロード全体
    # （JSON テキスト）を対象にしているときは、シェルのコマンド節を解析する
    # 土台が無く、PR セレクタを安全に取り出せない。
    if [[ "$extracted" == yes ]]; then
      squash_ci_skip_check "$norm_target"
    else
      squash_ci_skip_status=unavailable
      squash_ci_skip_detail='コマンド文字列を取り出せていない'
    fi

    case "$squash_ci_skip_status" in
      found)
        reason="${reason} squash 本文になるテキスト（PR 本文・コミットメッセージ・--body 等の指定）に CI を飛ばす綴りが見つかりました。除いてよいか確認してからマージしてください。"
        ;;
      unavailable)
        reason="${reason} squash 本文の CI 抑止の綴りは確認できていません（${squash_ci_skip_detail}）。"
        ;;
      clean) : ;;
    esac
  else
    # REST 経由の merge。PUT の指定と merge エンドポイントが同じコマンド節にある
    # ことを条件にする。GET は「マージ済みか」を調べるだけで状態を変えないため
    # 対象にしない。
    #
    # --method PUT（空白区切り）に加え、--method=PUT（= 連結）・-XPUT（-X への直接連結）・
    # --method put（小文字）も拾う。value 側の大小混在は [Pp][Uu][Tt] で吸収する
    # （GET 側はそもそもこのパターンに現れないため波及しない）。
    #
    # PUT の直後には word_end を要求する。無いと -XPUTS のような無関係な綴りまで拾う。
    # --method の直後は区切り（= か空白）を要求する。無いと --methodology のような別
    # オプション名の内部にまで一致する。norm_target を見るので、\ 行継続で PUT が
    # 次行にずれていても同一節条件を満たす。
    #
    # 節の切り出しは for_each_clause（上で定義）に委ねる。「行」を単位にすると、
    # クォートの中や URL のクエリ文字列に現れる ; & | まで区切りとして扱ってしまい、
    # 同一コマンドを別の節へ割ってしまう（実測、詳細は for_each_clause のコメント）。
    put_re="(--method(=|[[:space:]]+)|-X[[:space:]]*)[Pp][Uu][Tt]${word_end}"
    rest_found=0
    for_each_clause _rest_clause_handler "$norm_target"

    if [[ "$rest_found" -eq 1 ]]; then
      reason='PR の merge エンドポイントへ PUT を実行しようとしています（REST 経由の merge）。既定の merge 方針は手動承認です。承認の記録を確認してください。'
    elif grep -qF 'mergePullRequest' <<<"$norm_target" \
      && cmd_pos_ask "$norm_target" "$extracted" "$word_end" gh api graphql; then
      # mergePullRequest の有無はクォートを問わない部分一致でよい（クエリは
      # ヒアドキュメントや複数行の -f query=... で渡されることがあり、行や節を
      # またいでよいテキストのため）。gh api graphql がコマンド位置にあるかは
      # cmd_pos_ask（コマンド位置の判定）に委ねる。
      reason='gh api graphql から mergePullRequest を実行しようとしています。既定の merge 方針は手動承認です。承認の記録を確認してください。'
    fi
  fi
fi

if [[ -z "$reason" ]]; then
  exit 0
fi

# 出力も jq に依存させない。理由文には二重引用符とバックスラッシュを含めないため、
# フォールバックの printf でも JSON として妥当な出力になる。
if command -v jq >/dev/null 2>&1; then
  jq -n --arg reason "$reason" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "ask",
      permissionDecisionReason: $reason
    }
  }'
else
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"%s"}}\n' "$reason"
fi
exit 0
TMPL
      ;;
    'scripts/session-ledger.sh')
      # 並行セッションの共有台帳（常に生成する）。台帳は実行環境に依存せず、
      # Claude Code 固有のフックや配線は --with-claude 側が持つ。規範は
      # shared-ai-rules.md「セッション間の協調」。
      cat <<'TMPL'
#!/usr/bin/env bash
# session-ledger.sh — 同じホストで並行して動く AI セッションの共有台帳。
#
# 規範は .ai-playbook/shared-ai-rules.md「セッション間の協調」。この文書へ判定基準を
# 複製しない。ここは台帳の読み書きだけを担い、実行環境（フック・メッセージ）には依存しない。
#
# 使い方:
#   session-ledger.sh claim   [--call <ID>] <kind> [target]   登録する（同じ登録は更新時刻を更新する）
#   session-ledger.sh release [--call <ID>] [<kind> [target]] 自分の登録を解放する（引数なしは全部）
#   session-ledger.sh list    [--others|--all]  登録を表示する（既定は生きている登録すべて）
#   session-ledger.sh check   <kind> [target]   他セッションの登録と衝突するかを調べる
#   session-ledger.sh refresh                   自分の最後の更新時刻を新しくする（失効を避ける）
#
# kind（登録の種類）と衝突の判定・強さ:
#   issue  target = issue 番号（# は付けても付けなくてもよい）。同じ番号で衝突。警告。
#   doc    target = 文書のパス（作業ツリーの絶対パスは相対へ直す。末尾 / はその配下すべて）。
#          同じパスで衝突。警告。
#   merge  マージ・リリース。target は任意。種類が同じなら衝突。拒否。
#   git    作業ツリーでの git 操作（checkout / rebase / reset / fetch など）。target 省略時は
#          現在の作業ツリー。同じ作業ツリーで衝突。拒否。
#   gate   重いゲート（verify / loop-gate など）。種類が同じなら衝突。拒否。
#   台帳は排他制御ではなく合図である。2 つのセッションがほぼ同時に登録すると、両方が
#   通ることがある。止める強さは「拒否」でも、確実な排他を保証しない。
#
# 置き場所と書式:
#   $(git rev-parse --git-common-dir)/session-ledger/<セッション識別子>.tsv
#   作業ツリーをまたいで共有され、セッションごとに別ファイルへ追記する（追記のみ。
#   既存の行を書き換えない。解放も「解放の行」を足す）。1 行 = タブ区切り 8 列:
#     時刻(epoch 秒)  claim|release  kind  target  PID  作業ツリー  開始時刻のキー  識別子
#   呼び出しの識別子（8 列目。任意）: claim / release の --call <ID> で渡す。
#     claim に --call を付けると、その登録に識別子を持たせる（8 列目。無ければ -）。
#     release に --call を付けると、その識別子の登録だけを解放する（kind / target を
#     併せて渡せば、その中でさらに絞る。無ければ、その識別子の登録すべて）。識別子は
#     照合のキーにも衝突の判定にも使わない。解放の単位にだけ使う。同じセッションが同じ
#     （kind, target）を別々の識別子で登録しても、衝突の判定は従来どおり。
#     --call の無い呼び出しは従来どおり、種類と対象の単位で登録・解放する（release は、
#     識別子の有無にかかわらずその（kind, target）の登録をすべて外す）。
#     いま有効な登録の判定: 同じ（kind, target）に識別子の違う claim が複数あるとき、
#     解放されていないものが 1 つでもあれば有効（1 件として表示・判定する）。
#     7 列（識別子なし）の古い台帳ファイルも読める（識別子は - として扱う）。
#   release の kind が * なら全部、target が * ならその種類すべてを解放する。
#   書式を壊す値（タブ・改行を含むパス）を台帳の欄に書かない。対象の欄へ来るパス（git の
#   作業ツリー・doc の文書・release の * 指定の対象）が危険なときは、書き込まず警告を出して
#   LEDGER_SKIP で通す（終了コード 0。2 行目に `reason: unsafe-path`）。検査は正規化の前後
#   （シンボリックリンクをたどった実体のパスを含む）で行う。パスを持たない種類（merge・gate・
#   issue）と release は、作業ツリーが危険なパスでも通常どおり扱い、作業ツリーの欄には - を書く。
#
# セッションの識別子と持ち主の PID:
#   SESSION_LEDGER_ID があればそれを使う（英数字と ._- 以外は _ になる）。無ければ
#   pid-<持ち主の PID>。持ち主の PID は SESSION_LEDGER_PID があればそれ、無ければ祖先の
#   プロセスをたどって、最初に現れるシェル以外のプロセス（セッションを動かしている
#   本体）。見つからなければ親プロセス。識別子は pid-<PID>-<開始時刻のキー> で、
#   PID が再利用されても別のセッションとして扱う。
#   開始時刻のキー: /proc/<PID>/stat の 22 列目（起動からの経過のクロック数）。ホストの
#   時刻の付け直しやタイムゾーンで変わらない。/proc が無い環境（macOS など）では、
#   TZ=UTC・LC_ALL=C で読んだ `ps -o lstart=` の cksum に落とす（時刻の付け直しで変わり
#   うる）。キーの取り方が違う版の台帳（#433 より前の、lstart の cksum）の登録は、キーが
#   一致しないため失効として扱う（誤って止める側には倒れない）。
#   人がシェルから直接使うときは、同じ端末から起動した複数のシェルが同じ持ち主に
#   なりうるので、SESSION_LEDGER_ID を明示する。
#
# 失効:
#   次のどちらかなら、その登録は失効したものとして無視する。
#     - 持ち主の PID のプロセスが存在しない
#     - そのセッションの最後の更新から SESSION_LEDGER_TTL 秒（既定 28800）を超えた
#       （実行のあいだだけ持つ登録 = merge / git / gate は、セッションの最後の更新ではなく、
#       その登録（同じ kind, target）の最後の claim から数える。refresh で生かし続けない）
#
# 出力と終了コード（check / claim）:
#   標準出力の 1 行目が判定。LEDGER_OK（衝突なし）/ LEDGER_WARN（警告して通す）/
#   LEDGER_DENY（拒否）/ LEDGER_SKIP（台帳を読み書きできなかった。警告を出して通す）。
#   衝突があれば続けて、衝突ごとに 1 行
#     conflict: session=… kind=… target=… pid=… worktree=… age=…s
#   と、調整の手順を `coordinate` で始まる行で出す。
#   終了コードは LEDGER_DENY のときだけ 3。それ以外は 0（台帳の不具合は fail-open）。
#   使い方の誤りは 2。
#
# 更新（refresh）:
#   自分に生きている issue / doc の登録があり、最後の更新から SESSION_LEDGER_REFRESH_MIN 秒
#   （既定 300）以上たっていれば、その登録を 1 件だけ claim し直す（追記のみ）。issue / doc の
#   失効の判定はセッション単位で最後の更新を見るため、1 件で足りる。長く続くセッションが、
#   フックなどから呼んで失効を避けるための入口。頻繁に呼んでも台帳が膨らまない。
#   merge / git / gate の登録は claim し直さず、その失効も延ばさない。実行のあいだだけ持つ
#   はずの登録が、解放し損ねたまま（フックの版の切り替えなど）生き続けて、他のセッションを
#   止め続けないようにするため（#433）。
#
# 環境変数: SESSION_LEDGER_ID / SESSION_LEDGER_PID / SESSION_LEDGER_TTL /
#           SESSION_LEDGER_REFRESH_MIN / SESSION_LEDGER_DIR（置き場所を差し替える。試験用）
#
# bash 3.2 互換（連想配列・mapfile を使わない）。
set -u

warn() { echo "[session-ledger] WARN: $*" >&2; }

usage() {
  cat >&2 <<'USAGE'
usage: session-ledger.sh claim   [--call <ID>] <issue|doc|merge|git|gate> [target]
       session-ledger.sh release [--call <ID>] [<kind> [target]]
       session-ledger.sh list    [--others|--all]
       session-ledger.sh check   <issue|doc|merge|git|gate> [target]
       session-ledger.sh refresh
USAGE
}

TAB="$(printf '\t')"

valid_kind() {
  case "$1" in
    issue | doc | merge | git | gate) return 0 ;;
    *) return 1 ;;
  esac
}

# 止める強さ。種類ごとに固定する（規範の表と同じ）。
level_of() {
  case "$1" in
    issue | doc) echo "WARN" ;;
    *) echo "DENY" ;;
  esac
}

# ファイル名として安全な形へ直す。置き換えが起きたときは、元の識別子の cksum を足して、
# 別の識別子（a/b と a_b など）が同じファイルにならないようにする。置き換えが起きない
# 識別子は変えない。
sanitize() {
  local s sum
  s="$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')"
  # 先頭の . は隠しファイルになり、台帳の読み出し（*.tsv）から漏れるので置き換える。
  case "$s" in .*) s="_${s#.}" ;; esac
  if [ "$s" != "$1" ]; then
    sum="$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
    s="$s-$sum"
  fi
  printf '%s' "$s"
}

# ── 持ち主の PID とセッション識別子 ──────────────────────────────────────────

owner_pid() {
  local p pp comm base i
  if [ -n "${SESSION_LEDGER_PID:-}" ]; then
    echo "$SESSION_LEDGER_PID"
    return 0
  fi
  p=$$
  i=0
  while [ "$i" -lt 32 ]; do
    pp="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    case "$pp" in '' | *[!0-9]*) break ;; esac
    [ "$pp" -gt 1 ] || break
    comm="$(ps -o comm= -p "$pp" 2>/dev/null)"
    base="${comm##*/}"
    base="${base#-}"
    case "$base" in
      bash | sh | zsh | dash | ksh | fish | env | timeout | sudo | xargs)
        p="$pp"
        i=$((i + 1))
        continue
        ;;
    esac
    echo "$pp"
    return 0
  done
  # 持ち主を特定できない。PID 1 などは別のセッションと共有してしまうので使わない。
  case "$PPID" in '' | *[!0-9]*) return 0 ;; esac
  [ "$PPID" -gt 1 ] && echo "$PPID"
  return 0
}

# 持ち主を特定できないときは SELF_ID を空にし、登録・確認を警告して通す（fail-open）。
# SESSION_LEDGER_ID を明示した場合は、PID を特定できなくても親プロセスを使う。
# プロセスの開始時刻のキー。PID が再利用されたとき、別のプロセスと見分けるために使う。
# /proc があれば stat の 22 列目（起動からの経過のクロック数。時刻の付け直しやタイムゾーンで
# 変わらない）。2 列目のプロセス名は空白や括弧を含みうるので、最後の ")" の後ろ（3 列目から）
# を数える。/proc が無ければ、TZ と言語を固定した lstart の cksum。
# 取れないときは - を返す（従来の PID だけの判定に落ちる）。
proc_start_key() { # pid
  local stat start lstart sum
  case "$1" in '' | *[!0-9]*) printf '%s' "-"; return 0 ;; esac
  if [ -r "/proc/$1/stat" ]; then
    stat="$(cat "/proc/$1/stat" 2>/dev/null)" || stat=""
    case "$stat" in
      *')'*)
        stat="${stat##*\)}"
        start="$(printf '%s\n' "$stat" | awk '{ print $20 }')"
        case "$start" in
          '' | *[!0-9]*) ;;
          *) printf '%s' "$start"; return 0 ;;
        esac
        ;;
    esac
  fi
  lstart="$(TZ=UTC LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null)"
  [ -n "$lstart" ] || { printf '%s' "-"; return 0; }
  sum="$(printf '%s' "$lstart" | cksum | cut -d' ' -f1)"
  printf '%s' "${sum:--}"
}

SELF_PID="$(owner_pid)"
SELF_ID=""
SELF_KEY="-"
if [ -n "${SESSION_LEDGER_ID:-}" ]; then
  SELF_ID="$(sanitize "$SESSION_LEDGER_ID")"
  [ -n "$SELF_PID" ] || SELF_PID="$PPID"
  SELF_KEY="$(proc_start_key "$SELF_PID")"
elif [ -n "$SELF_PID" ]; then
  SELF_KEY="$(proc_start_key "$SELF_PID")"
  SELF_ID="pid-$SELF_PID"
  [ "$SELF_KEY" = "-" ] || SELF_ID="$SELF_ID-$SELF_KEY"
fi

# 持ち主を特定できないとき 0 を返す（呼び出し側が警告して通す）。
owner_unknown() {
  [ -n "$SELF_ID" ] && return 1
  warn "セッションの持ち主を特定できません。SESSION_LEDGER_ID と SESSION_LEDGER_PID を指定してください。台帳を使わず通します。"
  return 0
}

# 持ち主が生きているか。登録時の開始時刻が分かっていて、いまのプロセスの開始時刻と
# 違えば、PID が再利用された別のプロセスなので、生きていないものとして扱う。
pid_alive() { # pid [開始時刻の cksum]
  local now_key
  case "$1" in '' | *[!0-9]*) return 1 ;; esac
  if ! kill -0 "$1" 2>/dev/null; then
    # 他ユーザーのプロセスは kill -0 が EPERM で失敗する。存在だけを ps で確かめる。
    ps -p "$1" >/dev/null 2>&1 || return 1
  fi
  case "${2:--}" in
    - | '') return 0 ;;
  esac
  now_key="$(proc_start_key "$1")"
  [ "$now_key" = "-" ] || [ "$now_key" = "$2" ]
}

# ── 置き場所 ──────────────────────────────────────────────────────────────────

LEDGER_DIR=""
resolve_dir() {
  local common
  if [ -n "${SESSION_LEDGER_DIR:-}" ]; then
    LEDGER_DIR="$SESSION_LEDGER_DIR"
    return 0
  fi
  common="$(git rev-parse --git-common-dir 2>/dev/null)" || return 1
  [ -n "$common" ] || return 1
  common="$(cd "$common" 2>/dev/null && pwd)" || return 1
  LEDGER_DIR="$common/session-ledger"
}

# パスがタブか改行を含むか。台帳はタブ区切りの 1 行 1 件なので、含むパスは欄をずらす。
path_is_unsafe() { # パス
  case "$1" in
    *$'\t'* | *$'\n'*) return 0 ;;
  esac
  return 1
}

# 作業ツリーのルート。$(...) は末尾の改行を削るので、末尾に目印（.）を付けて取り出し、
# 目印と git が足す最後の改行 1 つだけを落とす（末尾が改行のパスを見分けるため）。
TOPLEVEL="$(git rev-parse --show-toplevel 2>/dev/null; printf .)"
TOPLEVEL="${TOPLEVEL%.}"
TOPLEVEL="${TOPLEVEL%$'\n'}"
[ -n "$TOPLEVEL" ] || TOPLEVEL="$PWD"
WT_UNSAFE=0
! path_is_unsafe "$TOPLEVEL" || WT_UNSAFE=1
# シンボリックリンクをたどった実体のパスに揃える（同じ作業ツリーが別の表記で現れても一致させる）。
# 実体のパスも、末尾の改行を保って取り出して判定する。
_real="$(cd -P "$TOPLEVEL" 2>/dev/null && pwd -P; printf .)"
_real="${_real%.}"
_real="${_real%$'\n'}"
[ -z "$_real" ] || TOPLEVEL="$_real"
unset _real
! path_is_unsafe "$TOPLEVEL" || WT_UNSAFE=1
# 台帳へ書く作業ツリーの欄。危険な値は書式を壊すので、安全な値（-）にする。判定は、欄へ書く
# 値（TOPLEVEL）で行う。安全なリポジトリの中の危険なサブディレクトリにいるだけでは止めない。
WT_FIELD="$TOPLEVEL"
[ "$WT_UNSAFE" -eq 0 ] || WT_FIELD="-"

# 対象のパス（doc・git）がタブ・改行を含むときは、台帳へ書かずに通す（fail-open）。
# 判定は正規化の前の値で行う（normalize_target と $(...) は末尾の改行を削る）。
# 戻り値 0 = 台帳の対象にできない（警告を出した）。解放（release）は登録を減らす側なので、
# 対象のパスだけを見る（作業ツリーが危険でも解放できる）。
skip_unsafe_target() { # kind target
  case "$1" in
    doc | git)
      if path_is_unsafe "$2"; then
        warn "対象のパスがタブか改行を含みます。台帳の対象にせず通します。"
        return 0
      fi
      ;;
  esac
  return 1
}

# 対象を検査し、正規化して NORM_TARGET へ入れる。戻り値 1 = 台帳の対象にできない（警告を出した）。
# 危険な値が「対象」の欄へ来るのは、git（作業ツリーのパス）と doc（文書のパス）だけ。それ以外
# の種類（merge・gate・issue）は、作業ツリーが危険でも、作業ツリーの欄に - を書いて通常どおり扱う。
# 検査は正規化の前の値と、正規化のあとの値（シンボリックリンクをたどった実体のパス）の両方で行う。
# 取り出しは末尾に目印を付け、末尾の改行を削らない。
NORM_TARGET=""
prepare_target() { # kind target
  NORM_TARGET=""
  if skip_unsafe_target "$1" "$2"; then return 1; fi
  NORM_TARGET="$(normalize_target "$1" "$2"; printf .)"
  NORM_TARGET="${NORM_TARGET%.}"
  if skip_unsafe_target "$1" "$NORM_TARGET"; then return 1; fi
  return 0
}

# 危険なパスで書かずに通すときの出力。2 行目の理由の印で、フックは台帳が読めなかった
# 場合の汎用の警告を重ねない。
echo_skip_unsafe() {
  echo "LEDGER_SKIP"
  echo "reason: unsafe-path"
}

# 台帳の置き場所を使える状態にする。失敗したら呼び出し側が警告して通す。
ensure_dir() {
  resolve_dir || { warn "git リポジトリの共通ディレクトリを解決できません。台帳を使わず通します。"; return 1; }
  mkdir -p "$LEDGER_DIR" 2>/dev/null && [ -d "$LEDGER_DIR" ] && [ -w "$LEDGER_DIR" ] || {
    warn "台帳の置き場所を作れない、または書けません: $LEDGER_DIR。台帳を使わず通します。"
    return 1
  }
}

# ── 対象の正規化 ──────────────────────────────────────────────────────────────

# パスを絶対パスにし、. と .. を畳む。存在しない部分は、存在する親ディレクトリの実体
# から先を字句だけで畳む。末尾の / は保つ。
normalize_path() {
  local p="$1" trail="" abs out seg d rest real
  case "$p" in */) trail="/" ;; esac
  case "$p" in
    /*) abs="$p" ;;
    *)
      # $(...) は末尾の改行を削る。末尾に目印を付けて取り出し、作業ディレクトリが末尾が改行の
      # パスのとき、別の安全なパスとして登録しない。
      abs="$(pwd -P; printf .)"
      abs="${abs%.}"
      abs="${abs%$'\n'}/$p"
      ;;
  esac
  out=""
  set -f
  local IFS=/
  for seg in $abs; do
    case "$seg" in
      '' | .) ;;
      ..) out="${out%/*}" ;;
      *) out="$out/$seg" ;;
    esac
  done
  unset IFS
  set +f
  abs="${out:-/}"
  d="$abs"
  rest=""
  while [ ! -d "$d" ] && [ "$d" != "/" ]; do
    rest="/${d##*/}$rest"
    d="${d%/*}"
    [ -n "$d" ] || d="/"
  done
  real="$(cd -P "$d" 2>/dev/null && pwd -P; printf .)"
  real="${real%.}"
  real="${real%$'\n'}"
  [ -n "$real" ] || real="$d"
  abs="${real%/}$rest"
  [ -n "$abs" ] || abs="/"
  if [ "$abs" = "/" ]; then trail=""; fi
  printf '%s%s' "$abs" "$trail"
}

normalize_target() { # kind target
  local kind="$1" t="$2" top
  # タブと改行は書式を壊すので空白へ。
  t="$(printf '%s' "$t" | tr '\t\n\r' '   ')"
  case "$kind" in
    issue)
      t="${t#\#}"
      ;;
    doc)
      if [ -n "$t" ]; then
        t="$(normalize_path "$t"; printf .)"; t="${t%.}"
        case "$t" in
          "$TOPLEVEL"/*) t="${t#"$TOPLEVEL"/}" ;;
        esac
      fi
      ;;
    git)
      if [ -n "$t" ]; then t="$(normalize_path "$t"; printf .)"; t="${t%.}"; else t="$TOPLEVEL"; fi
      t="${t%/}"
      # 作業ツリーの下の階層を渡されても、その作業ツリーのルートへ揃える（cd した先や
      # git -C の先がサブディレクトリでも、同じ作業ツリーの登録と照合できるように）。
      if [ -d "$t" ]; then
        top="$(git -C "$t" rev-parse --show-toplevel 2>/dev/null; printf .)"
        top="${top%.}"
        top="${top%$'\n'}"
        if [ -n "$top" ]; then
          top="$(cd -P "$top" 2>/dev/null && pwd -P; printf .)"
          top="${top%.}"
          top="${top%$'\n'}"
          [ -n "$top" ] && t="$top"
        fi
      fi
      [ -n "$t" ] || t="/"
      ;;
  esac
  [ -n "$t" ] || t="-"
  printf '%s' "$t"
}

# ── 台帳の読み出し ────────────────────────────────────────────────────────────

# 1 セッションぶんのファイルを再生して、いま有効な登録を TSV で出す:
#   sid kind target pid worktree 最後の更新(epoch) 開始時刻のキー 識別子
# 最後の更新は、issue / doc ならセッションの最後の行の時刻、merge / git / gate なら
# その（kind, target）の有効な claim のうち最後の時刻（refresh で延ばさない。#433）。
# 壊れた行は読み飛ばし、件数を警告する。
replay_file() { # file sid
  awk -v sid="$2" -v file="$1" '
    BEGIN { FS = "\t"; bad = 0; last = 0 }
    {
      if (NF < 6 || $1 !~ /^[0-9]+$/ || ($2 != "claim" && $2 != "release") || $5 !~ /^[0-9]+$/) { bad++; next }
      if ($1 + 0 > last) last = $1 + 0
      cid = (NF >= 8 && $8 != "") ? $8 : "-"
      key = $3 "\034" $4 "\034" cid
      if ($2 == "claim") {
        live[key] = 1; ctime[key] = $1 + 0; kind[key] = $3; tgt[key] = $4; pid[key] = $5; wt[key] = $6; cids[key] = cid
        skey[key] = (NF >= 7 && $7 ~ /^[0-9]+$/) ? $7 : "-"
      } else {
        # 識別子の付いた解放は、その識別子の登録だけを（kind / target で絞って）外す。
        # 識別子の無い解放は、従来どおり種類と対象の単位で、識別子にかかわらず外す。
        for (x in live) {
          if (cid != "-" && cids[x] != cid) continue
          if ($3 != "*" && kind[x] != $3) continue
          if ($3 != "*" && $4 != "*" && tgt[x] != $4) continue
          delete live[x]
        }
      }
    }
    END {
      # 同じ（kind, target）に識別子の違う登録が複数あっても、1 件として出す（1 つでも
      # 解放されていなければ有効）。
      for (x in live) {
        kt = kind[x] "\034" tgt[x]
        if (!(kt in seen) || cids[x] != "-") { seen[kt] = 1; pick[kt] = x }
        if (!(kt in klast) || ctime[x] > klast[kt]) klast[kt] = ctime[x]
      }
      for (kt in pick) {
        x = pick[kt]
        upd = (kind[x] == "issue" || kind[x] == "doc") ? last : klast[kt]
        printf "%s\t%s\t%s\t%s\t%s\t%d\t%s\t%s\n", sid, kind[x], tgt[x], pid[x], wt[x], upd, skey[x], cids[x]
      }
      if (bad > 0) printf "[session-ledger] WARN: %s: 壊れた行を %d 件読み飛ばしました。\n", file, bad > "/dev/stderr"
    }
  ' "$1"
}

# 全セッションの有効な登録に、状態（live / expired）を付けて出す。
#   sid kind target pid worktree 最後の更新 age state 識別子
collect() {
  local f sid now ttl
  now="$(date +%s)"
  ttl="${SESSION_LEDGER_TTL:-28800}"
  case "$ttl" in '' | *[!0-9]*) ttl=28800 ;; esac
  for f in "$LEDGER_DIR"/*.tsv; do
    [ -e "$f" ] || continue
    sid="$(basename "$f" .tsv)"
    if [ ! -r "$f" ]; then
      warn "読めない台帳のファイルを読み飛ばします: $f"
      continue
    fi
    replay_file "$f" "$sid" | while IFS="$TAB" read -r a_sid a_kind a_tgt a_pid a_wt a_last a_key a_cid; do
      [ -n "$a_sid" ] || continue
      state="live"
      if ! pid_alive "$a_pid" "$a_key"; then
        state="expired"
      elif [ $((now - a_last)) -gt "$ttl" ]; then
        state="expired"
      fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$a_sid" "$a_kind" "$a_tgt" "$a_pid" "$a_wt" "$a_last" "$((now - a_last))" "$state" "$a_cid"
    done
  done
}

# ── 衝突の判定 ────────────────────────────────────────────────────────────────

target_matches() { # kind query claimed
  local kind="$1" q="$2" c="$3"
  case "$kind" in
    merge | gate) return 0 ;;
    doc)
      [ "$q" = "$c" ] && return 0
      # 末尾が / の登録は、その配下すべてを指す。どちらか一方がもう一方の配下なら
      # 衝突とする（登録の順序に依らない）。
      case "$c" in
        */)
          case "$q" in
            "$c"*) return 0 ;;
          esac
          ;;
      esac
      case "$q" in
        */)
          case "$c" in
            "$q"*) return 0 ;;
          esac
          ;;
      esac
      return 1
      ;;
    *) [ "$q" = "$c" ] ;;
  esac
}

print_coordinate() { # 自分の識別子を除いた相手の一覧を引数にとる
  echo "coordinate: 相手のセッション（$*）と調整してください。相手が release するか、登録が失効（持ち主の PID が消える、または一定時間更新が無い）するまで待ちます。どちらが譲るかは自動では決まりません。"
  echo "coordinate[claude-code]: ListAgents で相手のセッションを確かめ、SendMessage で連絡します。"
  echo "coordinate[other]: 上記以外の実行環境では、利用者へ相手のセッションと作業ツリーを伝え、調整を依頼します。"
}

# check の本体。標準出力へ判定を出し、DENY のとき 3 を返す。
do_check() { # kind target
  local kind="$1" target="$2" level out peers n rows
  level="$(level_of "$kind")"
  rows="$(collect)" || rows=""
  out=""
  peers=""
  n=0
  while IFS="$TAB" read -r r_sid r_kind r_tgt r_pid r_wt _ r_age r_state _; do
    [ -n "$r_sid" ] || continue
    [ "$r_state" = "live" ] || continue
    [ "$r_sid" != "$SELF_ID" ] || continue
    [ "$r_kind" = "$kind" ] || continue
    target_matches "$kind" "$target" "$r_tgt" || continue
    n=$((n + 1))
    out="${out}conflict: session=$r_sid kind=$r_kind target=$r_tgt pid=$r_pid worktree=$r_wt age=${r_age}s"$'\n'
    peers="${peers:+$peers, }$r_sid"
  done <<EOF
$rows
EOF
  if [ "$n" -eq 0 ]; then
    echo "LEDGER_OK"
    return 0
  fi
  echo "LEDGER_$level"
  printf '%s' "$out"
  print_coordinate "$peers"
  [ "$level" = "DENY" ] && return 3
  return 0
}

# 呼び出しの識別子。--call で渡されたものを、セッションの識別子と同じ規則（sanitize）で
# 安全な形へ直す。置き換えが起きたときは元の値の cksum を足すので、a/b と a_b は別の識別子
# になる。渡されなければ - （識別子なし）。空文字と - は「識別子なし」と区別できないため、
# 使い方の誤りとして 1 を返す。
CALL_ID="-"
set_call_id() { # 値
  case "$1" in '' | -) return 1 ;; esac
  CALL_ID="$(sanitize "$1")"
}

append_record() { # op kind target
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$1" "$2" "$3" "$SELF_PID" "$WT_FIELD" "$SELF_KEY" "$CALL_ID" \
    >>"$LEDGER_DIR/$SELF_ID.tsv" 2>/dev/null
}

# ── サブコマンド ──────────────────────────────────────────────────────────────

cmd_check() {
  local kind="${1:-}" target
  valid_kind "$kind" || { usage; return 2; }
  if ! prepare_target "$kind" "${2:-}"; then
    echo_skip_unsafe
    return 0
  fi
  target="$NORM_TARGET"
  if owner_unknown; then
    echo "LEDGER_SKIP"
    return 0
  fi
  if ! ensure_dir; then
    echo "LEDGER_SKIP"
    return 0
  fi
  do_check "$kind" "$target"
}

cmd_claim() {
  local kind target res rc
  if [ "${1:-}" = "--call" ]; then
    [ "$#" -ge 2 ] || { usage; return 2; }
    set_call_id "$2" || { usage; return 2; }
    shift 2
  fi
  kind="${1:-}"
  valid_kind "$kind" || { usage; return 2; }
  if ! prepare_target "$kind" "${2:-}"; then
    echo_skip_unsafe
    return 0
  fi
  target="$NORM_TARGET"
  if owner_unknown; then
    echo "LEDGER_SKIP"
    return 0
  fi
  if ! ensure_dir; then
    echo "LEDGER_SKIP"
    return 0
  fi
  res="$(do_check "$kind" "$target")"
  rc=$?
  if [ "$rc" -eq 3 ]; then
    # 拒否の種類は、衝突しているあいだは登録しない。登録すると相手も拒否される。
    printf '%s\n' "$res"
    return 3
  fi
  if ! append_record claim "$kind" "$target"; then
    warn "台帳へ書き込めませんでした。登録せず通します。"
    echo "LEDGER_SKIP"
    return 0
  fi
  printf '%s\n' "$res"
  echo "claimed: session=$SELF_ID kind=$kind target=$target"
  return 0
}

cmd_release() {
  local kind target
  if [ "${1:-}" = "--call" ]; then
    [ "$#" -ge 2 ] || { usage; return 2; }
    set_call_id "$2" || { usage; return 2; }
    shift 2
  fi
  kind="${1:-*}"
  target="${2:-*}"
  if [ "$kind" != "*" ]; then
    valid_kind "$kind" || { usage; return 2; }
  fi
  if [ "$kind" = "*" ]; then
    # 対象は照合に使われず、そのまま行へ書かれるので、危険な値は書かない。
    if [ "$target" != "*" ] && path_is_unsafe "$target"; then
      warn "対象のパスがタブか改行を含みます。台帳の対象にせず通します。"
      echo_skip_unsafe
      return 0
    fi
  elif [ "$target" != "*" ]; then
    if ! prepare_target "$kind" "$target"; then
      echo_skip_unsafe
      return 0
    fi
    target="$NORM_TARGET"
  fi
  owner_unknown && return 0
  if ! ensure_dir; then
    return 0
  fi
  # 自分のファイルが無ければ解放するものも無い。
  [ -e "$LEDGER_DIR/$SELF_ID.tsv" ] || return 0
  if ! append_record release "$kind" "$target"; then
    # 解放の行を書けなかった。登録は残っている。fail-open の方針なので終了コードは 0 のまま
    # にし、残っていることが出力から分かるようにする（失効するか、書けるようになった後の
    # release で消える）。
    warn "台帳へ書き込めませんでした。解放できていません（登録が残っています）。"
    echo "release-failed: session=$SELF_ID kind=$kind target=$target（登録は残っています）"
    return 0
  fi
  echo "released: session=$SELF_ID kind=$kind target=$target"
  return 0
}

cmd_refresh() {
  local rows min
  owner_unknown && return 0
  min="${SESSION_LEDGER_REFRESH_MIN:-300}"
  case "$min" in '' | *[!0-9]*) min=300 ;; esac
  ensure_dir || return 0
  rows="$(collect)" || rows=""
  while IFS="$TAB" read -r r_sid r_kind r_tgt _ _ _ r_age r_state r_cid; do
    [ -n "$r_sid" ] || continue
    [ "$r_sid" = "$SELF_ID" ] || continue
    [ "$r_state" = "live" ] || continue
    # 実行のあいだだけ持つ登録は更新しない（解放し損ねた登録を生かし続けないため。#433）。
    case "$r_kind" in issue | doc) ;; *) continue ;; esac
    if [ "$r_age" -ge "$min" ]; then
      CALL_ID="${r_cid:--}"
      append_record claim "$r_kind" "$r_tgt" || warn "台帳へ書き込めませんでした。更新できていません。"
      echo "refreshed: session=$SELF_ID"
    fi
    break
  done <<EOF
$rows
EOF
  return 0
}

cmd_list() {
  local mode="${1:-}" rows
  case "$mode" in '' | --others | --all) ;; *) usage; return 2 ;; esac
  ensure_dir || return 0
  rows="$(collect)" || rows=""
  while IFS="$TAB" read -r r_sid r_kind r_tgt r_pid r_wt _ r_age r_state _; do
    [ -n "$r_sid" ] || continue
    if [ "$mode" != "--all" ] && [ "$r_state" != "live" ]; then continue; fi
    if [ "$mode" = "--others" ] && [ "$r_sid" = "$SELF_ID" ]; then continue; fi
    echo "session=$r_sid kind=$r_kind target=$r_tgt pid=$r_pid worktree=$r_wt age=${r_age}s state=$r_state"
  done <<EOF
$rows
EOF
  return 0
}

main() {
  local sub="${1:-}"
  [ "$#" -gt 0 ] && shift
  case "$sub" in
    claim) cmd_claim "$@" ;;
    release) cmd_release "$@" ;;
    list) cmd_list "$@" ;;
    check) cmd_check "$@" ;;
    refresh) cmd_refresh ;;
    *) usage; return 2 ;;
  esac
}

# source ガード。読み込まれただけのときは関数定義だけを提供する。
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
  exit $?
fi
TMPL
      ;;
    'scripts/session-coord-hook.sh')
      # 並行セッションの共有台帳を操作の直前に確かめる Claude Code 用フック
      # （--with-claude 連動）。台帳（scripts/session-ledger.sh、常に生成する）の
      # 判定をそのまま使い、このフックは「いつ確かめるか」と「Claude Code へどう
      # 返すか」だけを持つ。規範は shared-ai-rules.md「セッション間の協調」。
      cat <<'TMPL'
#!/usr/bin/env bash
# session-coord-hook.sh — 並行セッションの共有台帳を、操作の直前に確かめるフック（Claude Code 用）。
#
# 規範は .ai-playbook/shared-ai-rules.md「セッション間の協調」。台帳の読み書きと衝突の判定は
# scripts/session-ledger.sh が担い、このフックは「いつ確かめるか」と「Claude Code へどう返すか」
# だけを持つ。判定基準（止める強さ）をここへ複製しない。
#
# ── 配線（.claude/settings.json）─────────────────────────────────────────────
#
#   SessionStart                      他セッションの登録を要約して表示する。
#   PreToolUse   (Bash)               マージ・リリース、作業ツリーでの git 操作、重いゲートの
#                                     起動を見つけたら、台帳へ登録しながら確かめる。他のセッション
#                                     と衝突すれば拒否（deny）する。issue への着手（ブランチ作成）
#                                     は重複を警告する。
#   PreToolUse   (Edit|Write)         他セッションが登録している文書なら警告する（通す）。
#   PostToolUse / PostToolUseFailure  (Bash)
#                                     PreToolUse で登録した「実行のあいだだけ」の登録を解放する。
#                                     失敗した呼び出し（終了コード 0 以外・中断）は PostToolUse では
#                                     なく PostToolUseFailure が来るため、両方へ配線する。
#   SessionEnd                        自分の登録をすべて解放する。
#
# ── 判定 ──────────────────────────────────────────────────────────────────────
#
#   コマンド                                                  登録の種類・対象        強さ
#   gh pr merge / gh release create|edit|delete|upload /      merge                   拒否
#     gh api の merge エンドポイントへの PUT / mergePullRequest
#   git checkout|switch|rebase|reset|fetch|pull|merge|        git（作業ツリー）       拒否
#     cherry-pick|revert|stash|restore|clean|am|
#     add|commit|rm|mv（index を変える操作。#438）
#   verify.sh / loop-gate.sh                                  gate                    拒否
#   git checkout -b / git switch -c / git worktree add -b     issue（ブランチ名の     警告
#     / gh issue develop（ブランチ名が番号で始まる場合）       先頭の番号）
#   Edit / Write の対象ファイル                               doc（確かめるだけ）     警告
#
# 拒否は permissionDecision の deny、警告は additionalContext（モデルへ）と systemMessage
# （利用者へ）で返す。相手の識別子・登録の種類・調整の手順は、台帳の出力をそのまま添える。
#
# ── 自分で登録する時点 ────────────────────────────────────────────────────────
#
#   - merge / git / gate: 実行の直前（PreToolUse）に登録し、実行が終わったら（PostToolUse）
#     解放する（失敗した呼び出しは PostToolUseFailure で解放する）。「実行する間は登録する」
#     （規範）を、実行のあいだに限って機構が担う。拒否したときは、その呼び出しで登録した
#     ものを解放してから拒否する（issue は、拒否しないと決まってから登録する）。
#     登録と解放には、その呼び出しの tool_use_id を識別子として渡す（`session-ledger.sh
#     claim|release --call <tool_use_id>`）。解放（拒否したときの巻き戻しを含む）はその
#     識別子の登録だけを外すため、同じセッションで同じ種類の Bash 呼び出しが並行しても、
#     先に終わった方が他方の登録を外さない。複合コマンドが拒否されたときも、同じセッションの
#     先行する登録は残る。識別子は衝突の判定には使わない（種類・作業ツリーの単位のまま）。
#     別のリポジトリ（別の台帳）へ登録したときのため、登録した台帳の一覧を tool_use_id を
#     鍵にした印（一時ディレクトリ）へ控え、解放はその一覧のすべての台帳へ行う（印が無い
#     ときは cwd の台帳だけ）。
#     tool_use_id が入力に無いときは、識別子なしで（種類と対象の単位で）登録・解放する。
#     限界: 利用者が確認（ask）を断った場合は、どちらも来ないため、セッションが終わる
#     （SessionEnd）か、持ち主が消えるか、その登録の時刻から失効する（既定 8 時間。refresh
#     では延びない）まで登録が残る（識別子なしで登録したときは、次に同じ種類の操作を通した
#     ときにも外れる）。
#     バックグラウンドで起動したゲートは、起動の呼び出しが返った時点で解放される。
#   - issue: ブランチ作成の時点で登録し、SessionEnd まで持つ。ただし、その呼び出しが失敗した
#     （PostToolUseFailure）ときは、その呼び出しで新しく登録した issue のうち、
#     この呼び出しで作ったブランチがいま在るもの（呼び出しの前には無く、いまは在る）だけを残し、
#     それ以外は解放する（ブランチが作れていないため）。前から持っていた登録は外さない。区別は、
#     PreToolUse で tool_use_id を鍵にした印（一時ディレクトリ）へ、新しく登録した番号と、作る
#     ブランチの名前・リポジトリ・呼び出しの前から在ったかを控えて行う。
#   - doc: フックは登録しない（確かめるだけ）。長く触る文書は、セッション自身が
#     `session-ledger.sh claim doc <パス>` で登録する。編集のたびに登録すると警告が常時出る。
#
# 長いセッションの失効を避けるため、PreToolUse（Bash・Edit|Write）のたびに
# `session-ledger.sh refresh` を呼ぶ（前回の更新から一定時間たっていなければ何もしない）。
# refresh が延ばすのは issue / doc の登録の失効だけで、merge / git / gate の登録は延ばさない
# （解放し損ねた登録を生かし続けないため。#433）。
#
# ── セッションの識別子 ────────────────────────────────────────────────────────
#
# 台帳の既定（祖先で最初のシェル以外のプロセス）に任せる。フックも Bash ツールのコマンドも
# Claude Code 本体の子として動くため、同じ識別子になる。環境変数 SESSION_LEDGER_ID /
# SESSION_LEDGER_PID を渡せば、台帳と同じくそれが優先される。
#
# ── fail-open ────────────────────────────────────────────────────────────────
#
# タブか改行を含むパス（フックの作業ディレクトリ・cd 先・git -C 先・作るブランチの控え）は、
# 台帳・印の書式（タブ区切り・改行区切り）を壊すので、解決する前の値で判定して台帳の対象に
# せず、警告して通す。守るのは「危険な値を台帳の欄に書かない」ことだけで、フックの作業
# ディレクトリが危険でも何もしない形にはしない。パスを持たない種類（merge・gate・issue）は
# 従来どおり確かめて登録し、拒否も効かせる。解放の経路も続ける。
#
# 台帳そのものの読み書きに失敗したとき（台帳が見つからない・置き場所を作れない・出力が読めない）
# は、警告（systemMessage）を出して通す。台帳の不具合で、すべての操作を止めない。
# 確認フック（confirm-merge-hook.sh）が空のペイロードを fail-closed にするのとは逆である。
# あちらは承認の記録が目的で、こちらは合図だからである。
#
# ── コマンドの見分け方 ────────────────────────────────────────────────────────
#
# confirm-merge-hook.sh と同じ考え方で、クォートを認識して ; & | ( ) ` と改行でコマンド節に
# 分け、節の先頭（環境変数の代入と制御語を読み飛ばした位置）のコマンドで判定する。文字列に
# 含まれるだけ（echo / grep の引数・コミットメッセージ）では反応しない。ヒアドキュメントの本体は
# 読み飛ばす。cd で動いた先は、同じコマンド内の続く節に反映する。
# 部分実装であり、取りこぼしうる（bash -c "..." の中身、変数展開・コマンド置換の結果など）。
# 意図的な迂回を防ぐ境界ではなく、うっかりの衝突に合図を出す機構である。
#
# 終了コード: 常に 0。判定は標準出力の JSON で伝える。
#
# bash 3.2 互換（連想配列・mapfile を使わない）。
set -uo pipefail

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LEDGER="$HOOK_DIR/session-ledger.sh"
US=$'\x1f'

# 台帳の警告などを集め、最後に systemMessage として 1 回で返す。
WARNS=""
add_warn() {
  case "$WARNS" in *"$1"*) return 0 ;; esac
  WARNS="${WARNS:+$WARNS$'\n'}$1"
}

UNSAFE_WARN="[session-coord] タブか改行を含むパスは、台帳の対象にしません。そのパスの登録は行わず通します。"
# パスがタブか改行を含むか（台帳・印・登録の対象一覧は、タブ区切り・改行区切りなので、
# 含むパスは 1 つの値として持てない。入口でこれに当たるパスは台帳の対象にせず、警告して通す）。
# 判定は、解決する前の値に対して行う。$(...) は末尾の改行を削るため、解決した後では、
# 末尾が改行のパスを見分けられない。
path_is_unsafe() { # パス
  case "$1" in
    *$'\t'* | *$'\n'*) return 0 ;;
  esac
  return 1
}

# ── JSON の読み書き（jq が無くても動く）──────────────────────────────────────

HAVE_JQ=0
command -v jq >/dev/null 2>&1 && HAVE_JQ=1

# json_get は値を標準出力へ出すが、$(...) で受けると末尾の改行が削られる。パスの判定には、
# 呼び出しを部分シェルにせず、JSON_VAL（末尾の改行を保った値）を読む。
JSON_VAL=""
json_get() { # key（payload の中の文字列値。入れ子は区別しない）
  local key="$1" v
  if [[ "$HAVE_JQ" -eq 1 ]]; then
    case "$key" in
      command | file_path | notebook_path) v="$(printf '%s' "$payload" | jq -r ".tool_input.$key // empty" 2>/dev/null; printf .)" ;;
      *) v="$(printf '%s' "$payload" | jq -r ".$key // empty" 2>/dev/null; printf .)" ;;
    esac
    # $(...) は末尾の改行を削る。末尾に目印（.）を付けて取り出し、目印と jq が足す最後の
    # 改行 1 つだけを落とす（末尾が改行のパスを、値のまま判定するため）。
    v="${v%.}"
    v="${v%$'\n'}"
    JSON_VAL="$v"
    printf '%s' "$v"
    return 0
  fi
  v="$(printf '%s\n' "$payload" | sed -nE "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"(([^\"\\\\]|\\\\.)*)\".*/\\1/p" | sed -n 1p; printf .)"
  v="${v%.}"
  v="${v%$'\n'}"
  v="${v//\\\\/$'\x01'}"
  v="${v//\\\"/\"}"
  v="${v//\\n/$'\n'}"
  v="${v//\\u000a/$'\n'}"
  v="${v//\\u000A/$'\n'}"
  # タブは空白にせず、値のまま持つ（パスのタブを判定できるように）。
  v="${v//\\t/$'\t'}"
  v="${v//\\u0009/$'\t'}"
  v="${v//$'\x01'/\\}"
  JSON_VAL="$v"
  printf '%s' "$v"
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\r'/\\r}"
  printf '%s' "$s"
}

# emit <event> <decision> <reason> <context> <systemMessage>。出すものが無ければ何も出さない。
# hookSpecificOutput は、決定か追加の文脈があるときだけ付ける。
emit() {
  local ev="$1" dec="$2" reason="$3" ctx="$4" sys="$5" hs="" out=""
  [[ -n "$dec$ctx$sys" ]] || return 0
  if [[ "$HAVE_JQ" -eq 1 ]]; then
    jq -n --arg ev "$ev" --arg dec "$dec" --arg reason "$reason" --arg ctx "$ctx" --arg sys "$sys" '
      (if $dec != "" or $ctx != "" then
         {hookSpecificOutput: ({hookEventName: $ev}
           + (if $dec != "" then {permissionDecision: $dec, permissionDecisionReason: $reason} else {} end)
           + (if $ctx != "" then {additionalContext: $ctx} else {} end))}
       else {} end)
      + (if $sys != "" then {systemMessage: $sys} else {} end)'
    return 0
  fi
  if [[ -n "$dec" || -n "$ctx" ]]; then
    hs="\"hookEventName\":\"$ev\""
    [[ -z "$dec" ]] || hs="$hs,\"permissionDecision\":\"$dec\",\"permissionDecisionReason\":\"$(json_escape "$reason")\""
    [[ -z "$ctx" ]] || hs="$hs,\"additionalContext\":\"$(json_escape "$ctx")\""
    out="\"hookSpecificOutput\":{$hs}"
  fi
  if [[ -n "$sys" ]]; then
    out="${out:+$out,}\"systemMessage\":\"$(json_escape "$sys")\""
  fi
  printf '{%s}\n' "$out"
}

# ── 台帳の呼び出し ────────────────────────────────────────────────────────────

LEDGER_OUT=""
LEDGER_VERDICT=""
LEDGER_DETAIL=""

# run_ledger <作業ディレクトリ> <台帳の引数...>。判定は LEDGER_VERDICT（LEDGER_OK / WARN / DENY /
# SKIP）、2 行目以降は LEDGER_DETAIL。台帳が読めない・壊れているときは SKIP にして、警告を足す。
run_ledger() {
  local dir="$1" errf="" err="" rc
  shift
  LEDGER_OUT=""
  LEDGER_VERDICT="LEDGER_SKIP"
  LEDGER_DETAIL=""
  if [[ ! -f "$LEDGER" ]]; then
    add_warn "[session-coord] 台帳のスクリプトが見つかりません（$LEDGER）。台帳を確かめずに通します。"
    return 0
  fi
  errf="$(mktemp "${TMPDIR:-/tmp}/session-coord.XXXXXX" 2>/dev/null)" || errf=""
  if [[ -n "$errf" ]]; then
    LEDGER_OUT="$( (cd "$dir" 2>/dev/null || cd "$cwd" 2>/dev/null || true; bash "$LEDGER" "$@") 2>"$errf")"
    rc=$?
    err="$(cat "$errf" 2>/dev/null)"
    rm -f "$errf"
  else
    LEDGER_OUT="$( (cd "$dir" 2>/dev/null || cd "$cwd" 2>/dev/null || true; bash "$LEDGER" "$@") 2>/dev/null)"
    rc=$?
  fi
  [[ -z "$err" ]] || add_warn "$err"
  # 解放の行を書けなかったとき、台帳は終了コード 0 で「release-failed: …（登録は残っています）」
  # を出す。実行は止めないが、登録が残ったことを利用者へ知らせる（systemMessage）。
  case "$LEDGER_OUT" in
    *release-failed*)
      add_warn "[session-coord] 登録を解放できませんでした。登録は残っています（持ち主が消える、または一定時間更新が無いと失効します）。"
      ;;
  esac
  LEDGER_VERDICT="${LEDGER_OUT%%$'\n'*}"
  case "$LEDGER_VERDICT" in
    LEDGER_OK | LEDGER_WARN | LEDGER_DENY | LEDGER_SKIP) ;;
    *)
      # refresh / release / list は判定の行を持たない。出力があれば、そのまま詳細として返す。
      if [[ "$rc" -ne 0 && "$rc" -ne 3 ]]; then
        add_warn "[session-coord] 台帳の出力を読めませんでした（終了コード $rc）。台帳を確かめずに通します。"
        LEDGER_VERDICT="LEDGER_SKIP"
      else
        LEDGER_VERDICT="LEDGER_OK"
      fi
      LEDGER_DETAIL="$LEDGER_OUT"
      return 0
      ;;
  esac
  if [[ "$LEDGER_OUT" == *$'\n'* ]]; then
    LEDGER_DETAIL="${LEDGER_OUT#*$'\n'}"
  fi
  # 台帳が危険なパスを理由に通したとき（reason: unsafe-path）は、台帳自身の警告で足りる。
  if [[ "$LEDGER_VERDICT" == "LEDGER_SKIP" && "$LEDGER_DETAIL" != "reason: unsafe-path"* ]]; then
    add_warn "[session-coord] 台帳を読み書きできませんでした。台帳を確かめずに通します。"
  fi
  return 0
}

# 失効を避けるための更新。台帳が使えなくても警告は出さない（実際の登録・確認の時点で出る）。
refresh_ledger() {
  local saved="$WARNS"
  run_ledger "$1" refresh
  WARNS="$saved"
}

# ── コマンドの字句解析（confirm-merge-hook.sh と同じ考え方の縮小版）──────────

CLAUSES=()

# ヒアドキュメントの本体を取り除く。
strip_heredocs() {
  local text="$1" line delim="" t out="" re
  re="(^|[^<])<<-?[[:space:]]*['\"]?([A-Za-z_][A-Za-z0-9_]*)"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ -n "$delim" ]]; then
      t="${line#"${line%%[!$'\t']*}"}"
      [[ "$t" == "$delim" ]] && delim=""
      continue
    fi
    out="$out$line"$'\n'
    if [[ "$line" =~ $re ]]; then
      delim="${BASH_REMATCH[2]}"
    fi
  done <<<"$text"
  printf '%s' "$out"
}

# クォートを認識して、コマンド節（語を $US でつないだ文字列）の配列 CLAUSES を作る。
scan_clauses() {
  local text="$1" i n c word="" have=0 sq=0 dq=0 cur="" nx
  CLAUSES=()
  n=${#text}
  for ((i = 0; i < n; i++)); do
    c="${text:i:1}"
    if [[ $sq -eq 1 ]]; then
      if [[ "$c" == "'" ]]; then sq=0; else word+="$c"; fi
      continue
    fi
    if [[ $dq -eq 1 ]]; then
      if [[ "$c" == '"' ]]; then
        dq=0
      elif [[ "$c" == $'\\' ]]; then
        i=$((i + 1))
        word+="${text:i:1}"
      else
        word+="$c"
      fi
      continue
    fi
    case "$c" in
      "'") sq=1; have=1 ;;
      '"') dq=1; have=1 ;;
      $'\\')
        nx="${text:i+1:1}"
        if [[ "$nx" == $'\n' ]]; then
          i=$((i + 1))
        else
          i=$((i + 1))
          word+="$nx"
          have=1
        fi
        ;;
      ' ' | $'\t')
        if [[ $have -eq 1 ]]; then cur="${cur:+$cur$US}$word"; word=""; have=0; fi
        ;;
      ';' | '&' | '|' | '(' | ')' | '`' | $'\n')
        if [[ $have -eq 1 ]]; then cur="${cur:+$cur$US}$word"; word=""; have=0; fi
        if [[ -n "$cur" ]]; then CLAUSES[${#CLAUSES[@]}]="$cur"; cur=""; fi
        ;;
      *) word+="$c"; have=1 ;;
    esac
  done
  if [[ $have -eq 1 ]]; then cur="${cur:+$cur$US}$word"; fi
  if [[ -n "$cur" ]]; then CLAUSES[${#CLAUSES[@]}]="$cur"; fi
}

# 分類の結果。
HIT_MERGE=0
HIT_GATE=0
HIT_GIT_DIRS=""   # 改行区切り。作業ツリーのパス
HIT_ISSUES=""     # 空白区切り。issue 番号
HIT_BRANCHES=""   # 改行区切り。「番号 TAB リポジトリのディレクトリ TAB ブランチ名」（ブランチの作成から読んだ issue）

# 結果は TOP_RESULT へ入れる（$(...) で返すと、末尾の改行が削られるため）。取り出すときも
# 末尾に目印（.）を付け、目印と git が足す最後の改行 1 つだけを落とす。
toplevel_of() { # 基準ディレクトリ 相対ディレクトリ
  local base="$1" rel="$2" top=""
  # 絶対パスの -C は基準ディレクトリに依存しない（基準へ移らず、この結果だけで判定する）。
  top="$( ( { [[ "$rel" == /* ]] || cd "$base"; } 2>/dev/null && { [[ -z "$rel" ]] || cd "$rel"; } 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || true; printf .)"
  top="${top%.}"
  top="${top%$'\n'}"
  if [[ -z "$top" ]]; then
    # 解決できなかったときは基準へ戻すが、危険な -C 先そのものを、安全な基準へ置き換えない
    # （存在しない危険な -C 先を、基準のリポジトリの git 操作として登録しないため）。
    top="$base"
    ! path_is_unsafe "$rel" || top="$rel"
  fi
  TOP_RESULT="$top"
}

# 基準ディレクトリと相対ディレクトリから作業ツリーのルートを求めて TOP_RESULT へ入れる。
# 判定は、台帳の欄へ書く値（解決した作業ツリーのルート）で行う。基準や相対のディレクトリが
# 危険でも、解決した先が安全なら登録の対象にする（安全なリポジトリの中の危険なサブディレクトリ
# にいるだけでは止めない）。解決した先が危険なとき（解決できず基準へ戻った場合、シンボリック
# リンクの先を含む）は、警告を足して 1 を返し、TOP_RESULT を空にする。呼び出し側は、その作業ツリー
# を登録の対象にしない。結果を $(...) で返さないのは、警告（WARNS）が部分シェルで失われ、
# 末尾の改行も削られるため。
TOP_RESULT=""
resolve_top() { # 基準ディレクトリ 相対ディレクトリ
  TOP_RESULT=""
  toplevel_of "$1" "$2"
  if path_is_unsafe "$TOP_RESULT"; then
    add_warn "$UNSAFE_WARN"
    TOP_RESULT=""
    return 1
  fi
  return 0
}

add_git_dir() {
  # 行単位の完全一致で重複を除く（/repo2 を見ているときに /repo を落とさない）。
  case $'\n'"$HIT_GIT_DIRS"$'\n' in
    *$'\n'"$1"$'\n'*) ;;
    *) HIT_GIT_DIRS="${HIT_GIT_DIRS:+$HIT_GIT_DIRS$'\n'}$1" ;;
  esac
}

add_issue() {
  case " $HIT_ISSUES " in
    *" $1 "*) ;;
    *) HIT_ISSUES="${HIT_ISSUES:+$HIT_ISSUES }$1" ;;
  esac
}

# ブランチ名の先頭の番号（feat/395-x・395-x・fix/issue-12-x）を issue 番号とみなす。
ISSUE_BRANCH_RE='(^|/)(issue-|gh-)?([1-9][0-9]{0,5})([-_]|$)'
issue_from_branch() { # ブランチ名 ブランチを作るリポジトリのディレクトリ
  local b="$1" n
  if [[ "$b" =~ $ISSUE_BRANCH_RE ]]; then
    n="${BASH_REMATCH[3]}"
    add_issue "$n"
    # 失敗した呼び出しで「このブランチを作ったか」を確かめるため、正確な名前と場所を控える。
    # 控えは改行区切り・タブ区切りなので、ディレクトリやブランチ名が空、またはタブ・改行を含む
    # ときは控えない（印は番号だけになり、失敗時は従来どおり解放する側に倒れる）。値がまだ
    # 壊れていないここで見分けるのは、区切ったあとに読み取りの振る舞いから逆算すると、末尾の
    # タブ（連続するタブは 1 つの区切りとして読まれる）などで見分けられないため。
    ! path_is_unsafe "$2$b" || return 0
    [[ -n "$2" ]] || return 0
    HIT_BRANCHES="${HIT_BRANCHES:+$HIT_BRANCHES$'\n'}$n"$'\t'"$2"$'\t'"$b"
  fi
}

# ローカルのブランチ b が、リポジトリ d にあるか（正確な ref だけを確かめる）。
branch_exists() { # ディレクトリ ブランチ名
  git -C "$1" show-ref --verify --quiet "refs/heads/$2" 2>/dev/null
}

# 失敗した呼び出しの後で、ブランチ b を作ったと言えるか。最初のコミットの前のリポジトリでは
# refs/heads/b がまだ無いので、HEAD が b を指していること（symbolic-ref）も作った印とみなす。
branch_present() { # ディレクトリ ブランチ名
  branch_exists "$1" "$2" && return 0
  [[ "$(git -C "$1" symbolic-ref -q HEAD 2>/dev/null)" == "refs/heads/$2" ]]
}

# W 配列の k 番目以降から、オプションを読み飛ばして最初の位置引数を返す（番号で）。
first_positional() { # 開始位置。結果は POS_IDX
  local j="$1" n=${#W[@]} w
  POS_IDX=-1
  while [[ $j -lt $n ]]; do
    w="${W[$j]}"
    case "$w" in
      # 引数を取るオプションは、その引数を位置引数と取り違えない（bash -o pipefail script）。
      -R | --repo | --hostname | -C | -c | -o | +o | -O | +O | -[a-zA-Z]*[oO] | --rcfile | --init-file) j=$((j + 2)) ;;
      -*) j=$((j + 1)) ;;
      *) POS_IDX=$j; return 0 ;;
    esac
  done
  return 0
}

classify_gh() { # k（gh の位置）
  local k="$1" j n=${#W[@]} w p1="" p2="" joined put_re
  j=$((k + 1))
  while [[ $j -lt $n ]]; do
    w="${W[$j]}"
    case "$w" in
      -R | --repo | --hostname) j=$((j + 2)); continue ;;
      -*) j=$((j + 1)); continue ;;
    esac
    if [[ -z "$p1" ]]; then p1="$w"; elif [[ -z "$p2" ]]; then p2="$w"; j=$((j + 1)); break; fi
    j=$((j + 1))
  done
  case "$p1:$p2" in
    pr:merge) HIT_MERGE=1 ;;
    release:create | release:edit | release:delete | release:upload | release:delete-asset) HIT_MERGE=1 ;;
    issue:develop)
      # 次の位置引数が issue 番号。
      first_positional "$j"
      if [[ $POS_IDX -ge 0 && "${W[$POS_IDX]}" =~ ^[1-9][0-9]*$ ]]; then add_issue "${W[$POS_IDX]}"; fi
      ;;
    api:*)
      joined="${W[*]}"
      put_re='(--method(=|[[:space:]]+)|-X[[:space:]]*)[Pp][Uu][Tt]([^A-Za-z0-9_-]|$)'
      if [[ "$joined" =~ pulls/[^[:space:]]*/merge ]] && [[ "$joined" =~ $put_re ]]; then
        HIT_MERGE=1
      elif [[ "$joined" == *graphql* && "$CMD_TEXT" == *mergePullRequest* ]]; then
        HIT_MERGE=1
      fi
      ;;
  esac
}

classify_git() { # k（git の位置）
  local k="$1" j n=${#W[@]} w dir="" sub="" next
  j=$((k + 1))
  while [[ $j -lt $n ]]; do
    w="${W[$j]}"
    case "$w" in
      -C)
        # -C を重ねると、後の相対パスは前の -C から解決される（絶対パスなら置き換える）。
        w="${W[$((j + 1))]:-}"
        if [[ -z "$w" ]]; then :
        elif [[ "$w" == /* || -z "$dir" ]]; then dir="$w"
        else dir="$dir/$w"
        fi
        j=$((j + 2))
        ;;
      -c | --git-dir | --work-tree | --namespace | --exec-path) j=$((j + 2)) ;;
      -*) j=$((j + 1)) ;;
      *) sub="$w"; break ;;
    esac
  done
  [[ -n "$sub" ]] || return 0
  case "$sub" in
    # add / commit / rm / mv も index を変える。同じ作業ツリーで並行すると、一方が stage した
    # ものを他方の commit が取り込む・.git/index.lock で片方が落ちるなど、双方の作業を壊す
    # （#438）。いちばん頻度の高い干渉なので、他の操作と同じく拒否の対象にする。
    checkout | switch | rebase | reset | fetch | pull | merge | cherry-pick | revert | restore | clean | am | add | commit | rm | mv)
      ! resolve_top "$CUR_DIR" "$dir" || add_git_dir "$TOP_RESULT"
      ;;
    stash)
      next="${W[$((j + 1))]:-}"
      case "$next" in list | show) ;; *) ! resolve_top "$CUR_DIR" "$dir" || add_git_dir "$TOP_RESULT" ;; esac
      ;;
  esac
  # ブランチの作成から、着手した issue を読む。
  j=$((j + 1))
  while [[ $j -lt $n ]]; do
    w="${W[$j]}"
    case "$sub:$w" in
      checkout:-b | checkout:-B | switch:-c | switch:-C | switch:--create | switch:--force-create | worktree:-b | worktree:-B)
        # 作業ツリーがタブ・改行を含むときは、ディレクトリを空にして渡す（番号だけの印になる）。
        resolve_top "$CUR_DIR" "$dir" || true
        issue_from_branch "${W[$((j + 1))]:-}" "$TOP_RESULT"
        ;;
    esac
    j=$((j + 1))
  done
}

CUR_DIR=""

classify_clause() {
  local clause="$1" k=0 n w base oifs
  # 語に含まれる改行を保つため、read -a（1 行目で切れる）ではなく IFS で分割する。fork しない。
  # 語の * などを展開しないよう、pathname 展開は止める。
  oifs="$IFS"
  set -f
  IFS="$US"
  # shellcheck disable=SC2206  # 意図した分割（IFS=US・展開は止めてある）
  W=($clause)
  IFS="$oifs"
  set +f
  n=${#W[@]}
  while [[ $k -lt $n ]]; do
    w="${W[$k]}"
    if [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      k=$((k + 1))
      continue
    fi
    case "$w" in
      if | then | do | else | elif | while | until | '!' | '{' | time | env | command | exec | nohup | sudo) k=$((k + 1)) ;;
      *) break ;;
    esac
  done
  [[ $k -lt $n ]] || return 0
  base="${W[$k]##*/}"
  case "$base" in
    cd)
      first_positional $((k + 1))
      if [[ $POS_IDX -ge 0 ]]; then
        case "${W[$POS_IDX]}" in
          /*) CUR_DIR="${W[$POS_IDX]}" ;;
          -) ;;
          *) CUR_DIR="$CUR_DIR/${W[$POS_IDX]}" ;;
        esac
      fi
      ;;
    gh) classify_gh "$k" ;;
    git) classify_git "$k" ;;
    verify.sh | loop-gate.sh) HIT_GATE=1 ;;
    bash | sh)
      first_positional $((k + 1))
      if [[ $POS_IDX -ge 0 ]]; then
        case "${W[$POS_IDX]##*/}" in verify.sh | loop-gate.sh) HIT_GATE=1 ;; esac
      fi
      ;;
  esac
}

CMD_TEXT=""
classify_command() { # コマンド文字列、基準ディレクトリ
  local text="$1" clause
  HIT_MERGE=0
  HIT_GATE=0
  HIT_GIT_DIRS=""
  HIT_ISSUES=""
  HIT_BRANCHES=""
  CUR_DIR="$2"
  # 見るべき語が無ければ、解析しない。
  case "$text" in
    *git* | *gh* | *verify* | *loop-gate*) ;;
    *) return 0 ;;
  esac
  CMD_TEXT="$text"
  scan_clauses "$(strip_heredocs "$text")"
  for clause in ${CLAUSES[@]+"${CLAUSES[@]}"}; do
    classify_clause "$clause"
  done
}

# ── 判定の整形 ────────────────────────────────────────────────────────────────

# 拒否・警告の本文。台帳の出力（conflict: 行と coordinate 行）をそのまま添える。
deny_text() { # 操作の説明 詳細
  printf '%s\n%s\n%s' \
    "[session-coord] 拒否: ${1}は、他のセッションの登録と衝突します。実行しません。" \
    "$2" \
    "相手が release する、または登録が失効するまで待ってください。登録を消して迂回しないでください（調整の手順は上の coordinate の行）。"
}

warn_text() { # 内容 詳細
  printf '%s\n%s\n%s' \
    "[session-coord] 警告: ${1}" \
    "$2" \
    "連絡のうえで進めてください。拒否ではないため、このまま実行されます。"
}

DECISION=""
REASON=""
CONTEXT=""

# ── イベントごとの処理 ────────────────────────────────────────────────────────

on_session_start() {
  local rows n
  run_ledger "$cwd" list --others
  rows="$LEDGER_DETAIL"
  [[ "$LEDGER_VERDICT" != "LEDGER_SKIP" && -n "$rows" ]] || return 0
  n="$(printf '%s\n' "$rows" | grep -c .)"
  CONTEXT="$(printf '%s\n%s\n%s\n%s' \
    "[session-coord] 同じホストで動いている他のセッションの登録が ${n} 件あります。" \
    "$rows" \
    "同じ issue への着手・登録済みの文書の編集は警告、マージ・同じ作業ツリーでの git 操作・重いゲートの起動は、登録が残っている間は拒否されます。" \
    "調整は、Claude Code では ListAgents で相手を確かめて SendMessage で連絡します（他の実行環境では利用者を経由します）。着手する issue は scripts/session-ledger.sh claim issue <番号> で登録します。")"
}

on_session_end() {
  run_ledger "$cwd" release
}

pre_bash() {
  local d denies="" warns="" before_rows="" new_issues="" me="" claimed_merge=0 claimed_gate=0 claimed_dirs="" n call_dirs=""
  local call_opt=()
  [[ -z "$tuid" ]] || call_opt=(--call "$tuid")
  [[ -n "$cmd" ]] || return 0
  refresh_ledger "$cwd"
  classify_command "$cmd" "$cwd"
  # 衝突の確認に関係しないコマンドでは、これ以上台帳を呼ばない。
  [[ $HIT_MERGE -eq 1 || $HIT_GATE -eq 1 || -n "$HIT_GIT_DIRS" || -n "$HIT_ISSUES" ]] || return 0

  if [[ $HIT_MERGE -eq 1 ]]; then
    run_ledger "$cwd" claim ${call_opt[@]+"${call_opt[@]}"} merge
    case "$LEDGER_VERDICT" in
      LEDGER_DENY) denies="${denies:+$denies$'\n'}$(deny_text 'マージ・リリース' "$LEDGER_DETAIL")" ;;
      LEDGER_OK | LEDGER_WARN) claimed_merge=1; add_call_dir "$cwd" ;;
    esac
  fi
  if [[ $HIT_GATE -eq 1 ]]; then
    run_ledger "$cwd" claim ${call_opt[@]+"${call_opt[@]}"} gate
    case "$LEDGER_VERDICT" in
      LEDGER_DENY) denies="${denies:+$denies$'\n'}$(deny_text '重いゲート（verify / loop-gate）の起動' "$LEDGER_DETAIL")" ;;
      LEDGER_OK | LEDGER_WARN) claimed_gate=1; add_call_dir "$cwd" ;;
    esac
  fi
  if [[ -n "$HIT_GIT_DIRS" ]]; then
    while IFS= read -r d; do
      [[ -n "$d" ]] || continue
      run_ledger "$d" claim ${call_opt[@]+"${call_opt[@]}"} git "$d"
      case "$LEDGER_VERDICT" in
        LEDGER_DENY) denies="${denies:+$denies$'\n'}$(deny_text "作業ツリー（$d）での git 操作" "$LEDGER_DETAIL")" ;;
        LEDGER_OK | LEDGER_WARN) claimed_dirs="${claimed_dirs:+$claimed_dirs$'\n'}$d"; add_call_dir "$d" ;;
      esac
    done <<EOF
$HIT_GIT_DIRS
EOF
  fi
  if [[ -n "$denies" ]]; then
    # 実行しないので、この呼び出しで登録したものを解放する（PostToolUse は来ない）。
    # tool_use_id があれば、その識別子の登録だけを外す（同じセッションの先行する登録は残す）。
    if [[ -n "$tuid" ]]; then
      release_call_dirs "$call_dirs"
    else
      [[ $claimed_merge -eq 0 ]] || run_ledger "$cwd" release merge
      [[ $claimed_gate -eq 0 ]] || run_ledger "$cwd" release gate
      if [[ -n "$claimed_dirs" ]]; then
        while IFS= read -r d; do
          [[ -n "$d" ]] && run_ledger "$d" release git "$d"
        done <<EOF
$claimed_dirs
EOF
      fi
    fi
    DECISION="deny"
    REASON="$denies"
    return 0
  fi
  # 登録した台帳（リポジトリ）の一覧を、tool_use_id を鍵にした印へ控える。git -C などで別の
  # リポジトリへ登録することがあり、解放はその一覧のすべての台帳に対して行うため。
  [[ -z "$tuid" || -z "$call_dirs" ]] || write_dirs_mark "$call_dirs"
  # issue は、実行を拒否しないと決まってから登録する（拒否した呼び出しで登録を残さない）。
  # この呼び出しで新しく登録した issue は、呼び出しが失敗したとき（PostToolUseFailure）に
  # 解放できるよう、tool_use_id を鍵にした印へ控える。前から持っていた登録は控えない。
  if [[ -n "$HIT_ISSUES" ]]; then
    run_ledger "$cwd" list
    before_rows="$LEDGER_DETAIL"
  fi
  for n in $HIT_ISSUES; do
    run_ledger "$cwd" claim issue "$n"
    if [[ "$LEDGER_VERDICT" == "LEDGER_WARN" ]]; then
      warns="${warns:+$warns$'\n'}$(warn_text "issue #$n には、他のセッションが着手しています。" "$LEDGER_DETAIL")"
    fi
    case "$LEDGER_VERDICT" in
      LEDGER_OK | LEDGER_WARN)
        if [[ "$LEDGER_OUT" == *"claimed: session="* ]]; then
          me="${LEDGER_OUT##*claimed: session=}"
          me="${me%% *}"
          case "$before_rows" in
            *"session=$me kind=issue target=$n "*) ;;
            *) new_issues="${new_issues:+$new_issues }$n" ;;
          esac
        fi
        ;;
    esac
  done
  [[ -z "$new_issues" ]] || write_issue_mark "$new_issues"
  [[ -z "$warns" ]] || CONTEXT="$warns"
}

# 呼び出しごとの印（この呼び出しで新しく登録した issue の番号）。置き場所は一時ディレクトリで、
# 名前は tool_use_id から作る。tool_use_id が無ければ印は作らない（失敗時の解放は諦める）。
issue_mark_path() { # [接尾辞]
  [[ -n "$tuid" ]] || return 1
  printf '%s/session-coord-%s%s' "${TMPDIR:-/tmp}" "$(printf '%s' "$tuid" | tr -c 'A-Za-z0-9._-' '_')" "${1:-}"
}
# この呼び出しが登録した台帳（作業ディレクトリの一覧。改行区切り）の印。
write_dirs_mark() {
  local f
  f="$(issue_mark_path .dirs)" || return 0
  printf '%s\n' "$1" >"$f" 2>/dev/null || true
}
# 控える作業ディレクトリは、改行区切りの一覧に入れるため符号化して持つ（% → %25、タブ → %09、
# 改行 → %0A）。cwd がタブ・改行を含んでいても、解放の行き先（その cwd の台帳）を、後の
# PostToolUse の cwd が変わっていても失わないため。台帳の欄へ書くわけではない（フックの
# 一時ファイルの中だけの表現）。復号の結果は DEC_RESULT へ入れる（末尾の改行を保つため）。
enc_dir() { # ディレクトリ。符号化した値を標準出力へ
  local s="$1"
  s="${s//%/%25}"
  s="${s//$'\t'/%09}"
  s="${s//$'\n'/%0A}"
  printf '%s' "$s"
}
DEC_RESULT=""
dec_dir() { # 符号化した値
  local s="$1"
  s="${s//%0A/$'\n'}"
  s="${s//%09/$'\t'}"
  s="${s//%25/%}"
  DEC_RESULT="$s"
}
# 呼び出し元の call_dirs（符号化した値の改行区切り）に、ディレクトリを足す。
add_call_dir() { # ディレクトリ
  call_dirs="${call_dirs:+$call_dirs$'\n'}$(enc_dir "$1")"
}
# 一覧のすべての台帳から、この呼び出しの識別子の登録を解放する（重複は 1 回）。
release_call_dirs() { # 改行区切り・符号化した作業ディレクトリ
  local e d seen=""
  while IFS= read -r e; do
    [[ -n "$e" ]] || continue
    case $'\n'"$seen"$'\n' in *$'\n'"$e"$'\n'*) continue ;; esac
    seen="${seen:+$seen$'\n'}$e"
    dec_dir "$e"
    d="$DEC_RESULT"
    run_ledger "$d" release --call "$tuid"
  done <<EOF
$1
EOF
}
# 印の書式: 1 行 1 件。ブランチの作成から読んだ issue は「番号 TAB ディレクトリ TAB ブランチ名 TAB 呼び出しの前にあったか(1/0)」、
# それ以外は番号だけ（古い書式の印は空白区切りの番号の行で、これも読める）。
write_issue_mark() { # 新しく登録した issue 番号（空白区切り）
  local f n line b d e mark="" found
  f="$(issue_mark_path)" || return 0
  for n in $1; do
    found=0
    while IFS=$'\t' read -r line d b; do
      [[ -n "$line" && "$line" == "$n" ]] || continue
      # HIT_BRANCHES には、タブ・改行を含まず空でもない値だけが入る（issue_from_branch で除く）。
      found=1
      e=0
      ! branch_present "$d" "$b" || e=1
      mark="${mark:+$mark$'\n'}$n"$'\t'"$d"$'\t'"$b"$'\t'"$e"
    done <<EOF
$HIT_BRANCHES
EOF
    [[ $found -eq 1 ]] || mark="${mark:+$mark$'\n'}$n"
  done
  printf '%s\n' "$mark" >"$f" 2>/dev/null || true
}
# 印を読んで消す。成功した呼び出しでは、読まずに消す（issue は SessionEnd まで持つ）。
settle_issue_mark() { # release|keep
  local f n d b e rest="" nums="" kept=" "
  f="$(issue_mark_path)" || return 0
  [[ -f "$f" ]] || return 0
  if [[ "$1" == "release" ]]; then
    # `git switch -c 26-x && npm test` のように、ブランチを作ったあとの段で失敗した呼び出しでも、
    # 着手は成立している。記録したブランチが、記録したリポジトリに「いま」あり、かつ呼び出しの
    # 前には無かったときだけ、登録を残す（他のセッションへの警告を消さない）。それ以外は解放する。
    while IFS=$'\t' read -r n d b e; do
      [[ -n "$n" ]] || continue
      case "$n" in *[!0-9\ ]*) continue ;; esac
      if [[ -z "$b" ]]; then
        nums="$nums $n"   # 番号だけの行（古い書式を含む）
        continue
      fi
      nums="$nums $n"
      if [[ "$e" == "0" ]] && branch_present "$d" "$b"; then kept="$kept$n "; fi
    done <"$f"
    for n in $nums; do
      case "$kept" in *" $n "*) continue ;; esac
      case " $rest " in *" $n "*) continue ;; esac
      rest="$rest $n"
      run_ledger "$cwd" release issue "$n"
    done
  fi
  rm -f "$f"
}

post_bash() {
  local d
  if [[ "$event" == "PostToolUseFailure" ]]; then settle_issue_mark release; else settle_issue_mark keep; fi
  [[ -n "$cmd" ]] || return 0
  classify_command "$cmd" "$cwd"
  if [[ -n "$tuid" ]]; then
    # 登録時に渡した tool_use_id の登録だけを解放する（並行する別の呼び出しの登録は残る）。
    # 印があれば、その呼び出しが登録した台帳すべてから解放する。無ければ cwd の台帳だけ。
    local mark dirs=""
    mark="$(issue_mark_path .dirs)" || mark=""
    if [[ -n "$mark" && -f "$mark" ]]; then
      dirs="$(cat "$mark" 2>/dev/null)"
      rm -f "$mark"
      release_call_dirs "$dirs"
    elif [[ $HIT_MERGE -eq 1 || $HIT_GATE -eq 1 || -n "$HIT_GIT_DIRS" ]]; then
      run_ledger "$cwd" release --call "$tuid"
    fi
    return 0
  fi
  [[ $HIT_MERGE -eq 1 ]] && run_ledger "$cwd" release merge
  [[ $HIT_GATE -eq 1 ]] && run_ledger "$cwd" release gate
  if [[ -n "$HIT_GIT_DIRS" ]]; then
    while IFS= read -r d; do
      [[ -n "$d" ]] && run_ledger "$d" release git "$d"
    done <<EOF
$HIT_GIT_DIRS
EOF
  fi
  return 0
}

# パスのファイルの、存在する最も近い祖先のディレクトリを出す（相対のパスは cwd から読む）。
# まだ無いファイル・ディレクトリでも、台帳を呼ぶ場所と、リポジトリの外かの判定に使える。
# 結果は EXISTING_DIR に入れる（コマンド置換で受けると、ディレクトリ名の末尾の改行が削られ、別の
# 場所を指すため。dirname の結果も、末尾に目印を付けて取り出す）。
EXISTING_DIR=""
existing_dir_of() { # パス
  local d="$1"
  [[ "$d" == /* ]] || d="${cwd:-$PWD}/$d"
  d="$(dirname "$d"; printf .)"; d="${d%.}"; d="${d%$'\n'}"
  while [[ ! -d "$d" ]]; do d="$(dirname "$d"; printf .)"; d="${d%.}"; d="${d%$'\n'}"; done
  EXISTING_DIR="$d"
}

# ディレクトリが git の作業ツリーの外だと git が答えるか。外と確かに言えるとき（作業ツリーの外＝
# .git の中・bare のリポジトリ、または「not a git repository」）だけ 0 を返す。それ以外の失敗
# （所有者の確かめ・git が無いなど）は外と決めつけず、従来どおり台帳を呼んで、読めなければ警告を
# 出させる。判定はファイルの場所だけで行うため、GIT_ で始まる環境変数（GIT_DIR・
# GIT_CEILING_DIRECTORIES・GIT_TRACE など）はすべて外して git を呼び、標準出力（判定）と
# 標準エラー（診断）を分けて受け取る。一時ファイルは使わない（作れない環境でも判定できるよう、
# 失敗したときだけ、診断を受け取るためにもう一度呼ぶ）。
outside_work_tree() { # ディレクトリ
  local out err v
  local -a unset_args=()
  for v in $(compgen -e); do
    case "$v" in GIT_*) unset_args+=(-u "$v") ;; esac
  done
  if out="$(env ${unset_args[@]+"${unset_args[@]}"} LC_ALL=C git -C "$1" rev-parse --is-inside-work-tree 2>/dev/null)"; then
    [[ "$out" == "false" ]]
  else
    err="$(env ${unset_args[@]+"${unset_args[@]}"} LC_ALL=C git -C "$1" rev-parse --is-inside-work-tree 2>&1 >/dev/null)"
    [[ "$err" == *"not a git repository"* ]]
  fi
}

pre_edit() {
  local path dir
  path="$fpath"
  [[ -n "$path" ]] || return 0
  dir="$(dirname "$path")"
  if path_is_unsafe "$path"; then
    add_warn "$UNSAFE_WARN"
    return 0
  fi
  # 台帳は、ファイルの存在する最も近い祖先のディレクトリから呼ぶ（まだ無いディレクトリから呼ぶと、
  # セッションの cwd へ戻り、別のリポジトリの台帳を見てしまうため）。
  existing_dir_of "$path"
  dir="$EXISTING_DIR"
  # 作業ツリーの外のファイル（/tmp・.git の中など）は、台帳が守る共有の文書ではない。台帳を呼ぶと置き場所が
  # 決まらず、意味の無い警告が毎回出て、台帳が本当に壊れたときの警告と見分けられなくなる（#727）。
  ! outside_work_tree "$dir" || return 0
  refresh_ledger "$dir"
  run_ledger "$dir" check doc "$path"
  if [[ "$LEDGER_VERDICT" == "LEDGER_WARN" ]]; then
    CONTEXT="$(warn_text "他のセッションが登録している文書（$path）を編集しようとしています。" "$LEDGER_DETAIL")"
  fi
}

# ── 本体 ──────────────────────────────────────────────────────────────────────

payload="$(cat)"
if [[ -z "$payload" ]]; then
  add_warn "[session-coord] フックへ届いたペイロードが空でした。台帳を確かめずに通します。"
  emit "" "" "" "" "$WARNS"
  exit 0
fi

event="$(json_get hook_event_name)"
tool="$(json_get tool_name)"
cmd="$(json_get command)"
json_get file_path >/dev/null
fpath="$JSON_VAL"
if [[ -z "$fpath" ]]; then
  json_get notebook_path >/dev/null
  fpath="$JSON_VAL"
fi
json_get cwd >/dev/null
cwd="$JSON_VAL"
tuid="$(json_get tool_use_id)"
# フックの作業ディレクトリがタブ・改行を含むときも、フックは止まらない。台帳の欄へ書けないのは
# 危険な値そのものなので、パスを持たない種類（merge・gate・issue）は従来どおり確かめて登録し、
# 拒否も効かせる（台帳が作業ツリーの欄に - を書く）。登録した台帳の控え（印）は符号化して持ち、
# 解放はその cwd の台帳へ行う。パスを持つ処理（git の作業ツリー・文書）は、解決した値が危険な
# ときだけ個別に飛ばす。json_get は末尾の改行を保つので、値のまま判定できる。
if [[ -z "$cwd" || ! -d "$cwd" ]]; then cwd="$(pwd)"; fi

case "$event" in
  SessionStart) on_session_start ;;
  SessionEnd) on_session_end ;;
  PreToolUse)
    case "$tool" in
      Bash) pre_bash ;;
      Edit | Write | MultiEdit | NotebookEdit) pre_edit ;;
    esac
    ;;
  PostToolUse | PostToolUseFailure)
    [[ "$tool" != "Bash" ]] || post_bash
    ;;
esac

SYS="$WARNS"
if [[ -n "$CONTEXT" && "$DECISION" != "deny" ]]; then
  SYS="${SYS:+$SYS$'\n'}$CONTEXT"
fi
case "$event" in
  SessionStart | PreToolUse | PostToolUse | PostToolUseFailure) emit "$event" "$DECISION" "$REASON" "$CONTEXT" "$SYS" ;;
  *) emit "$event" "" "" "" "$WARNS" ;;
esac
exit 0
TMPL
      ;;
    'scripts/claude-session-wrapper.sh')
      # Claude Code のセッションの宛先名へ、場所と作業ツリーを自動で含める起動ラッパー
      # （--with-claude 連動）。claudeCode.claudeProcessWrapper に指定される
      # （.devcontainer/devcontainer.json）。どんな失敗でも exec "$@" まで進む。
      cat <<'TMPL'
#!/usr/bin/env bash
# claude-session-wrapper.sh — Claude Code のセッションの宛先名へ、場所と作業ツリーを自動で含める起動ラッパー。
#
# VS Code 拡張の設定 claudeCode.claudeProcessWrapper に指定する（--with-claude の構成では
# .devcontainer/devcontainer.json が配線する）。拡張はこのラッパーを
#   <ラッパー> <Claude Code 本体のパス> <引数…>
# の形で呼ぶ。セッション以外の内部の操作にも使われる。起動のたびに通る経路なので、
# bash の組み込みだけで動かし、ラベルが無いときは外部コマンドを 1 つも起動せずに exec する。
#
# やること:
#   .env の SESSION_HOST_LABEL（無ければ環境変数）があれば、環境変数
#   CLAUDE_CODE_SESSION_NAME を <ラベル>-<作業ツリー名>-<末尾> にして exec する。
#   この値が SendMessage の宛先名になり、ListAgents にも出る。末尾は次のとおり決める。
#   - 起動の引数に --resume=<会話の識別子> / --resume <会話の識別子>（UUID の形）があれば、
#     その識別子の先頭 8 桁（最初のハイフンの前）。会話を再開しても宛先名が変わらず、
#     ほかのセッションが一度覚えた宛先名へ再起動の後も送れる。
#   - 識別子が無い、または形に合わないときは PID の 16 進。起動ごとに変わるので、
#     同じ作業ツリーで複数のセッションを動かしても、同時に起動しても宛先名が重ならない。
#
# 何も変えずに exec "$@" するとき（起動を妨げないことが最優先）:
#   - ラベルが無い
#   - CLAUDE_CODE_SESSION_NAME が設定済み（利用者の指定を上書きしない）
#   - 名前の計算に失敗した
#   どんな失敗でも、最後は必ず exec "$@" まで進む。
#
# 場所のラベルは固有の値なので .env にだけ置く（既定は空）。起動したあとの名前の変更は
# 利用者の /rename だけで、このラッパーは扱わない。
#
# bash 3.2 互換。set -e は使わない（途中の失敗で止めない）。
set -u

SCRIPT_DIR="${BASH_SOURCE[0]%/*}"
[ "$SCRIPT_DIR" != "${BASH_SOURCE[0]}" ] || SCRIPT_DIR="."

# read_host_label の本体は scripts/session-peers.sh と同一でなければならない
# （ラッパーと /peers の署名が同じラベルを返すため。packages/devcontainer-bootstrap/tests/
# test-claude-session-wrapper.sh が、2 つの本体の一致を検査する）。
# SESSION_HOST_LABEL を変数 HOST_LABEL へ読む。外部コマンドを使わない。
#   順序: .env（スクリプトの 1 つ上。git worktree で .env が無ければ本体の作業コピー）→ 環境変数
#   .env は source しない。export 記法・前後の空白・全体を囲む引用符・CRLF を許し、最後の定義を採る。
read_host_label() { # スクリプトのあるディレクトリ
  local root="$1/.." env_file line value gitdir
  HOST_LABEL=""
  env_file="$root/.env"
  if [ ! -f "$env_file" ] && [ -f "$root/.git" ]; then
    IFS= read -r gitdir <"$root/.git" 2>/dev/null || gitdir=""
    gitdir="${gitdir%$'\r'}"
    case "$gitdir" in
      "gitdir: "*/.git/worktrees/*)
        gitdir="${gitdir#gitdir: }"
        env_file="${gitdir%/.git/worktrees/*}/.env"
        ;;
    esac
  fi
  if [ -r "$env_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      line="${line#"${line%%[![:space:]]*}"}"
      case "$line" in
        export[[:blank:]]*)
          line="${line#export}"
          line="${line#"${line%%[![:space:]]*}"}"
          ;;
      esac
      case "$line" in
        SESSION_HOST_LABEL=*) value="${line#SESSION_HOST_LABEL=}" ;;
        *) continue ;;
      esac
      value="${value%%#*}"
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      case "$value" in
        \"*\") value="${value#\"}"; value="${value%\"}" ;;
        \'*\') value="${value#\'}"; value="${value%\'}" ;;
      esac
      HOST_LABEL="$value"
    done <"$env_file"
  fi
  [ -n "$HOST_LABEL" ] || HOST_LABEL="${SESSION_HOST_LABEL:-}"
}

# 引数から会話の識別子（UUID の形）を取り出し、先頭 8 桁（最初のハイフンの前）を変数 SESSION_ID へ入れる。
# 見つからなければ空にする。bash の組み込みだけで動き、失敗しても止まらない。
#   --resume=<id> と --resume <id>（空白区切り）を読む。--resume の直後が UUID の形でなければ無視する。
extract_session_id() { # 起動の引数…
  local re='^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$'
  local prev="" a id lower c i
  SESSION_ID=""
  for a in "$@"; do
    id=""
    case "$a" in
      --resume=*) id="${a#--resume=}" ;;
      *) [ "$prev" = "--resume" ] && id="$a" ;;
    esac
    prev="$a"
    if [ -n "$id" ] && [[ "$id" =~ $re ]]; then
      # 大文字小文字で名前が変わらないよう、先頭 8 桁を小文字にそろえる。
      # 変数名に ,, を付ける小文字化は bash 4 以降の書き方なので使わない（bash 3.2 で止まらないよう case で 1 文字ずつ置き換える）。
      id="${id:0:8}"
      lower=""
      i=0
      while [ "$i" -lt 8 ]; do
        c="${id:$i:1}"
        case "$c" in
          A) c=a ;; B) c=b ;; C) c=c ;; D) c=d ;; E) c=e ;; F) c=f ;;
        esac
        lower="$lower$c"
        i=$((i + 1))
      done
      SESSION_ID="$lower"
      return 0
    fi
  done
  return 0
}

# 宛先名を変数 SESSION_NAME へ計算する。失敗したら 1 を返す。git 以外の外部コマンドは使わない。
# 末尾は、このラッパー自身の PID（$$）の 16 進にする。ラッパーは最後に exec するので、$$ は
# そのまま Claude Code の PID になる。同時に生きているセッションどうしで PID は重ならないため、
# 2 つを同時に起動しても宛先名は重ならない（乱数だと、json が書かれる前の同時起動で重なりうる）。
# 会話の識別子が取れていれば（SESSION_ID）、PID の代わりに識別子の先頭 8 桁（最初のハイフンの前）を使う。
compute_name() {
  local top wt hex
  SESSION_NAME=""
  [ -n "$HOST_LABEL" ] || return 1

  top="$(git rev-parse --show-toplevel 2>/dev/null)" || top=""
  [ -n "$top" ] || top="$PWD"
  wt="${top##*/}"
  [ -n "$wt" ] || return 1

  if [ -n "${SESSION_ID:-}" ]; then
    hex="$SESSION_ID"
  else
    printf -v hex '%x' "$$" || return 1
  fi
  [ -n "$hex" ] || return 1

  # 宛先名として安全な文字（英数字と ._-）だけにする。
  SESSION_NAME="${HOST_LABEL//[!A-Za-z0-9._-]/_}-${wt//[!A-Za-z0-9._-]/_}-$hex"
}

if [ -z "${CLAUDE_CODE_SESSION_NAME:-}" ]; then
  read_host_label "$SCRIPT_DIR"
  SESSION_ID=""
  [ -z "$HOST_LABEL" ] || extract_session_id "$@"
  if [ -n "$HOST_LABEL" ] && compute_name && [ -n "$SESSION_NAME" ]; then
    export CLAUDE_CODE_SESSION_NAME="$SESSION_NAME"
  fi
fi

[ "$#" -gt 0 ] || exit 0
exec "$@"
TMPL
      ;;
    'scripts/session-peers.sh')
      # 同じプロジェクトで動くほかの Claude Code セッションの一覧と宛先の解決
      # （--with-claude 連動）。実行環境に依存しない台帳（session-ledger.sh）とは分け、
      # Claude Code が書く ~/.claude/sessions/*.json を読む部分だけをここに置く。
      cat <<'TMPL'
#!/usr/bin/env bash
# session-peers.sh — 同じプロジェクトで動くほかの Claude Code セッションの一覧と、宛先の解決。
#
# 実行環境に依存しない台帳（session-ledger.sh）とは分けた、Claude Code に固有の部分。
# Claude Code が動いているセッションごとに書く ~/.claude/sessions/<PID>.json を読む。
# SendMessage の宛先名（json の name）を、番号・名前・#issue・作業ツリー名から引く。
# 規範は .ai-playbook/shared-ai-rules.md「セッション間の協調」。
#
# 使い方:
#   session-peers.sh list [--names] [--others]
#       同じプロジェクトのセッションを、番号 / 宛先名 / 作業ツリー / 台帳の issue / 状態 で表示する。
#       --names は宛先名だけを 1 行ずつ出す（一斉送信の宛先に使う）。--others は自分を除く。
#   session-peers.sh resolve <指定>
#       番号・名前（完全一致、前方一致）・#issue・作業ツリー名を、宛先名 1 件へ解決して出す。
#       0 件なら終了コード 1、複数件なら 3 で、候補を標準エラーへ出す。
#   session-peers.sh whoami
#       送り元の署名の行（宛先名・場所・作業ツリー・issue）を出す。
#
# 一覧に出す条件（すべて満たすもの）:
#   - json の pidDomain が自分と同じ（~/.claude は named volume で、前のコンテナの json が
#     残る。別のコンテナの PID は無関係なので、必須にする）
#   - その PID のプロセスが生きていて、開始時刻が json の procStart と一致する
#     （PID が再利用された別のプロセスを除く）
#   - json の cwd の git-common-dir が自分と同じ（別の作業ツリーでも同じリポジトリなら出る）
#   /proc を読めない環境（macOS など）では、pidDomain と開始時刻の照合を省き、
#   kill -0 による生存の確認だけにする。
#
# 台帳の issue は session-ledger.sh list（生きている登録）の pid= の列と、json の pid を突き合わせて引く。
#
# 制約と fail-open:
#   - ~/.claude/sessions/*.json は公開された仕様ではない（Claude Code 2.1.296 で実測）。
#     読めない・形が違うときは警告を出して、ListAgents を使うよう案内する。終了コードは 0。
#   - -p（非対話）のセッションは json に登録されないため出ない。
#
# 環境変数: SESSION_PEERS_SESSIONS_DIR（json の置き場所。既定 ~/.claude/sessions）/
#           SESSION_PEERS_PID_DOMAIN（自分の pidDomain。既定は /proc/self/ns/pid から）/
#           SESSION_PEERS_SELF_PID（自分のセッションの PID。既定は祖先をたどって特定）/
#           SESSION_PEERS_NO_PROC（空でなければ /proc を読めない扱いにする。試験用）/
#           SESSION_HOST_LABEL（署名に入れる場所。.env が先、無ければこの環境変数。値は固有なので
#           ここには書かない）
#
# bash 3.2 互換（連想配列・mapfile を使わない）。
set -u

TAB=$'\t'
NL=$'\n'
SEP=$'\001'
SCRIPT_DIR="${BASH_SOURCE[0]%/*}"
[ "$SCRIPT_DIR" != "${BASH_SOURCE[0]}" ] || SCRIPT_DIR="."
LEDGER="$SCRIPT_DIR/session-ledger.sh"
SESSIONS_DIR="${SESSION_PEERS_SESSIONS_DIR:-$HOME/.claude/sessions}"

warn() { echo "[session-peers] WARN: $*" >&2; }

usage() {
  cat >&2 <<'USAGE'
usage: session-peers.sh list [--names] [--others]
       session-peers.sh resolve <番号|名前|#issue|作業ツリー名>
       session-peers.sh whoami
USAGE
}

fallback_hint() {
  warn "$1。ListAgents で動いているセッションを確かめてください。"
}

# read_host_label の本体は scripts/claude-session-wrapper.sh と同一でなければならない
# （ラッパーと /peers の署名が同じラベルを返すため。packages/devcontainer-bootstrap/tests/
# test-claude-session-wrapper.sh が、2 つの本体の一致を検査する）。
# SESSION_HOST_LABEL を変数 HOST_LABEL へ読む。外部コマンドを使わない。
#   順序: .env（スクリプトの 1 つ上。git worktree で .env が無ければ本体の作業コピー）→ 環境変数
#   .env は source しない。export 記法・前後の空白・全体を囲む引用符・CRLF を許し、最後の定義を採る。
read_host_label() { # スクリプトのあるディレクトリ
  local root="$1/.." env_file line value gitdir
  HOST_LABEL=""
  env_file="$root/.env"
  if [ ! -f "$env_file" ] && [ -f "$root/.git" ]; then
    IFS= read -r gitdir <"$root/.git" 2>/dev/null || gitdir=""
    gitdir="${gitdir%$'\r'}"
    case "$gitdir" in
      "gitdir: "*/.git/worktrees/*)
        gitdir="${gitdir#gitdir: }"
        env_file="${gitdir%/.git/worktrees/*}/.env"
        ;;
    esac
  fi
  if [ -r "$env_file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"
      line="${line#"${line%%[![:space:]]*}"}"
      case "$line" in
        export[[:blank:]]*)
          line="${line#export}"
          line="${line#"${line%%[![:space:]]*}"}"
          ;;
      esac
      case "$line" in
        SESSION_HOST_LABEL=*) value="${line#SESSION_HOST_LABEL=}" ;;
        *) continue ;;
      esac
      value="${value%%#*}"
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      case "$value" in
        \"*\") value="${value#\"}"; value="${value%\"}" ;;
        \'*\') value="${value#\'}"; value="${value%\'}" ;;
      esac
      HOST_LABEL="$value"
    done <"$env_file"
  fi
  [ -n "$HOST_LABEL" ] || HOST_LABEL="${SESSION_HOST_LABEL:-}"
}

# /proc を読める環境か。
# SESSION_PEERS_NO_PROC が空でなければ読めない扱いにする（試験用）。
have_proc() { [ -z "${SESSION_PEERS_NO_PROC:-}" ] && [ -r "/proc/$$/stat" ]; }

# /proc/<PID>/stat の 3 列目以降を配列 PROC_F に読む（PROC_F[0] = 状態、[1] = 親の PID、
# [19] = 22 列目の開始時刻）。ps・cat・awk を使わない。読めなければ 1。
proc_fields() { # pid
  local stat
  PROC_F=()
  case "$1" in '' | *[!0-9]*) return 1 ;; esac
  IFS= read -r stat <"/proc/$1/stat" 2>/dev/null || return 1
  case "$stat" in
    *')'*) ;;
    *) return 1 ;;
  esac
  # shellcheck disable=SC2206
  PROC_F=(${stat##*\)})
  [ "${#PROC_F[@]}" -ge 20 ]
}

# /proc/<PID>/stat の 22 列目（起動からの経過のクロック数）を変数 PROC_START へ。取れなければ空で 1。
proc_start() { # pid
  PROC_START=""
  proc_fields "$1" || return 1
  PROC_START="${PROC_F[19]}"
}

# 自分の pidDomain。取れなければ空（その場合は pidDomain を検査しない）。
self_domain() {
  local link
  if [ -n "${SESSION_PEERS_PID_DOMAIN:-}" ]; then
    printf '%s' "$SESSION_PEERS_PID_DOMAIN"
    return 0
  fi
  link="$(readlink /proc/self/ns/pid 2>/dev/null)" || link=""
  [ -n "$link" ] && printf 'linux::%s' "$link"
  return 0
}

# ディレクトリの git-common-dir（実体のパス）と作業ツリーのルートを、git 1 回の呼び出しで
# 変数 G_COMMON / G_TOP へ読む。取れなければ空。
git_info() { # ディレクトリ
  local out c
  G_COMMON=""
  G_TOP=""
  [ -d "$1" ] || return 1
  out="$(git -C "$1" rev-parse --git-common-dir --show-toplevel 2>/dev/null)" || return 1
  c="${out%%$'\n'*}"
  G_TOP="${out#*$'\n'}"
  [ -n "$c" ] || return 1
  case "$c" in /*) ;; *) c="$1/$c" ;; esac
  G_COMMON="$(cd -P "$c" 2>/dev/null && pwd -P)" || G_COMMON=""
  [ -n "$G_COMMON" ]
}

# 作業ツリーの名前（ルートのディレクトリ名）を変数 WT_NAME へ。git でなければ引数の名前。
worktree_name_of() { # ディレクトリ（git_info の直後に G_TOP を使う）
  local top="${G_TOP:-}"
  [ -n "$top" ] || top="$1"
  WT_NAME="${top##*/}"
}

# json の pidDomain / procStart が、このプロセスの環境と一致するか。/proc を読めない環境、
# または jq が無いときは確かめられないので一致とみなす。
json_matches_here() { # pid
  local raw dom pstart
  have_proc || return 0
  command -v jq >/dev/null 2>&1 || return 0
  raw="$(jq -r '[(.pidDomain // ""), (.procStart // "") | tostring] | join("\u0001")' "$SESSIONS_DIR/$1.json" 2>/dev/null)" || return 1
  dom="${raw%%"$SEP"*}"
  pstart="${raw#*"$SEP"}"
  [ -n "$pstart" ] || return 1
  proc_start "$1" && [ "$PROC_START" = "$pstart" ] || return 1
  [ -z "$SELF_DOMAIN" ] || [ "$dom" = "$SELF_DOMAIN" ]
}

# 自分のセッションの PID を変数 SELF_PID へ。祖先をたどり、<PID>.json があって、その json の
# pidDomain と procStart がこのプロセスの環境と一致する最初のものを採る。~/.claude は
# named volume で、前のコンテナの json が同じ PID の名前で残りうるため、名前だけでは採らない。
self_pid() {
  local p pp i
  SELF_PID=""
  if [ -n "${SESSION_PEERS_SELF_PID:-}" ]; then
    SELF_PID="$SESSION_PEERS_SELF_PID"
    return 0
  fi
  p=$$
  i=0
  while [ "$i" -lt 32 ]; do
    if have_proc; then
      proc_fields "$p" || return 0
      pp="${PROC_F[1]}"
    else
      pp="$(ps -o ppid= -p "$p" 2>/dev/null)"
      pp="${pp//[[:space:]]/}"
    fi
    case "$pp" in '' | *[!0-9]*) return 0 ;; esac
    [ "$pp" -gt 1 ] || return 0
    if [ -f "$SESSIONS_DIR/$pp.json" ] && json_matches_here "$pp"; then
      SELF_PID="$pp"
      return 0
    fi
    p="$pp"
    i=$((i + 1))
  done
  return 0
}

# 台帳（既定の list。生きている登録だけ）から、持ち主の PID（pid= の列）ごとの issue を、
# 変数 ISSUES へ読む。引数に PID を渡すと、その PID の分だけにする。
#   各行: <PID>\t#1,#2
ledger_issues() { # [PID]
  ISSUES=""
  [ -f "$LEDGER" ] || return 0
  ISSUES="$(bash "$LEDGER" list 2>/dev/null | awk -v only="${1:-}" '
    {
      pid = ""; kind = ""; tgt = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^pid=/) pid = substr($i, 5)
        else if ($i ~ /^kind=/) kind = substr($i, 6)
        else if ($i ~ /^target=/) tgt = substr($i, 8)
      }
      if (kind == "issue" && tgt != "" && pid ~ /^[0-9]+$/ && (only == "" || pid == only)) {
        if (acc[pid] == "") acc[pid] = "#" tgt
        else acc[pid] = acc[pid] ",#" tgt
      }
    }
    END { for (p in acc) printf "%s\t%s\n", p, acc[p] }
  ')"
}

# jq の出力 1 行ぶんの抽出式。ファイル名の先頭に付け、区切りは \u0001。
JQ_FIELDS='[input_filename, .pid, .procStart, .name, .cwd, (.status // "-"), (.startedAt // 0), (.pidDomain // "")] | map(tostring) | join("\u0001")'

# 事前に SELF_DOMAIN / MINE_COMMON / PROC_OK / SELF_PID / ISSUES を決めておく。
# jq の出力（JQ_FIELDS の行）を標準入力から読み、同じプロジェクトの生きているものを TSV で出す:
#   開始時刻 \t 宛先名 \t 作業ツリー名 \t issue \t 状態 \t PID \t 自分なら self、他は -
emit_rows() {
  local file pid pstart name cwd status started pdomain sid tmp self
  local ISSUES_NL="$NL$ISSUES$NL"
  while IFS="$SEP" read -r file pid pstart name cwd status started pdomain; do
    [ -n "$file" ] || continue
    case "$pid" in '' | *[!0-9]* | null) warn "pid が数字でない json を読み飛ばします: $file。ListAgents を使ってください。"; continue ;; esac
    case "$name" in '' | null) warn "name が無い json を読み飛ばします: $file。ListAgents を使ってください。"; continue ;; esac
    case "$cwd" in '' | null) warn "cwd が無い json を読み飛ばします: $file。ListAgents を使ってください。"; continue ;; esac
    case "$started" in '' | *[!0-9]*) started=0 ;; esac

    if [ "$PROC_OK" -eq 1 ]; then
      # 形が変わった json（項目が欠けた）は判定できない。黙って落とさず知らせる。
      if [ -z "$pdomain" ] || [ -z "$pstart" ] || [ "$pstart" = "null" ]; then
        warn "pidDomain または procStart が欠けた json を読み飛ばします（Claude Code の版で形が変わった可能性）: $file。ListAgents を使ってください。"
        continue
      fi
      # 別のコンテナの json は無関係。
      if [ -n "$SELF_DOMAIN" ] && [ "$pdomain" != "$SELF_DOMAIN" ]; then continue; fi
      # PID が生きていて、開始時刻が一致すること（再利用された PID を除く）。
      proc_start "$pid" && [ "$PROC_START" = "$pstart" ] || continue
    else
      kill -0 "$pid" 2>/dev/null || continue
    fi
    # 同じリポジトリ（git-common-dir が同じ）であること。
    git_info "$cwd" || true
    [ "$G_COMMON" = "$MINE_COMMON" ] || continue

    worktree_name_of "$cwd"
    sid="-"
    case "$ISSUES_NL" in
      *"$NL$pid$TAB"*)
        tmp="${ISSUES_NL#*"$NL$pid$TAB"}"
        sid="${tmp%%"$NL"*}"
        ;;
    esac
    self="-"
    if [ "$pid" = "$SELF_PID" ]; then self="self"; fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$started" "$name" "$WT_NAME" "$sid" "$status" "$pid" "$self"
  done
}

# 環境の前提を確かめ、SELF_DOMAIN / MINE_COMMON / PROC_OK を決める。満たさなければ案内して 1。
prepare_env() {
  if ! command -v jq >/dev/null 2>&1; then
    fallback_hint "jq が無いため、セッションの json を読めません"
    return 1
  fi
  if [ ! -d "$SESSIONS_DIR" ]; then
    fallback_hint "セッションの json の置き場所が見つかりません（$SESSIONS_DIR）"
    return 1
  fi
  git_info "$PWD" || true
  MINE_COMMON="$G_COMMON"
  if [ -z "$MINE_COMMON" ]; then
    fallback_hint "git リポジトリの共通ディレクトリを解決できないため、同じプロジェクトを判定できません"
    return 1
  fi
  PROC_OK=0
  SELF_DOMAIN=""
  if have_proc; then
    PROC_OK=1
    SELF_DOMAIN="$(self_domain)"
  fi
  return 0
}

# 同じプロジェクトの生きているセッションを集めて TSV で出す（startedAt 昇順）:
#   宛先名 \t 作業ツリー名 \t issue \t 状態 \t PID \t 自分なら self、他は -
collect_rows() {
  local f base files=() raw out
  prepare_env || return 0
  self_pid
  ledger_issues

  # jq を呼ぶ前に、ファイル名の PID が生きていないものを外す。
  for f in "$SESSIONS_DIR"/*.json; do
    [ -e "$f" ] || continue
    base="${f##*/}"
    base="${base%.json}"
    case "$base" in '' | *[!0-9]*) continue ;; esac
    if [ "$PROC_OK" -eq 1 ]; then
      [ -d "/proc/$base" ] || continue
    else
      kill -0 "$base" 2>/dev/null || continue
    fi
    files[${#files[@]}]="$f"
  done
  [ "${#files[@]}" -gt 0 ] || return 0

  # まとめて 1 回。壊れた json があると全体が失敗するので、そのときだけ 1 件ずつ読み直して警告する。
  if out="$(jq -r "$JQ_FIELDS" "${files[@]}" 2>/dev/null)"; then
    raw="$out"
  else
    raw=""
    for f in "${files[@]}"; do
      if out="$(jq -r "$JQ_FIELDS" "$f" 2>/dev/null)" && [ -n "$out" ]; then
        raw="$raw$out$NL"
      else
        warn "読めない、または形が違う json を読み飛ばします: $f"
      fi
    done
  fi
  [ -n "$raw" ] || return 0

  emit_rows <<EOF | sort -t "$TAB" -k1,1n -k6,6n | cut -f2-
$raw
EOF
}

# 自分のセッションの 1 行だけを、同じ形式で出す。自分の json と、その 1 セッション分の
# git と台帳だけを読む（全件を走査しない）。
self_row() {
  local raw
  prepare_env || return 0
  self_pid
  [ -n "$SELF_PID" ] && [ -f "$SESSIONS_DIR/$SELF_PID.json" ] || return 0
  ledger_issues "$SELF_PID"
  raw="$(jq -r "$JQ_FIELDS" "$SESSIONS_DIR/$SELF_PID.json" 2>/dev/null)" || raw=""
  [ -n "$raw" ] || return 0
  emit_rows <<EOF | cut -f2-
$raw
EOF
}

cmd_list() {
  local names=0 others=0 a rows n=0 name wt iss st pid self
  for a in "$@"; do
    case "$a" in
      --names) names=1 ;;
      --others) others=1 ;;
      *) usage; return 2 ;;
    esac
  done
  rows="$(collect_rows)"
  if [ -z "$rows" ]; then
    [ "$names" -eq 1 ] || echo "(同じプロジェクトで動いているセッションは見つかりませんでした)"
    return 0
  fi
  [ "$names" -eq 1 ] || printf '番号\t宛先名\t作業ツリー\t台帳の issue\t状態\n'
  while IFS="$TAB" read -r name wt iss st pid self; do
    [ -n "$name" ] || continue
    n=$((n + 1))
    if [ "$others" -eq 1 ] && [ "$self" = "self" ]; then continue; fi
    if [ "$names" -eq 1 ]; then
      printf '%s\n' "$name"
    else
      if [ "$self" = "self" ]; then st="$st (自分)"; fi
      printf '%s\t%s\t%s\t%s\t%s\n' "$n" "$name" "$wt" "$iss" "$st"
    fi
  done <<EOF
$rows
EOF
  return 0
}

# 候補を標準エラーへ出す。
print_candidates() { # 行（宛先名\t作業ツリー\tissue\t…）
  local name wt iss _rest
  while IFS="$TAB" read -r name wt iss _rest; do
    [ -n "$name" ] || continue
    printf '  %s\t%s\t%s\n' "$name" "$wt" "$iss" >&2
  done <<EOF
$1
EOF
}

cmd_resolve() {
  local spec="${1:-}" rows matched="" count
  if [ -z "$spec" ]; then usage; return 2; fi
  rows="$(collect_rows)"
  if [ -z "$rows" ]; then
    echo "[session-peers] 同じプロジェクトで動いているセッションが見つかりません。" >&2
    return 1
  fi

  # 段ごとに絞り、最初に 1 件以上あった段で決める（複数件ならそこで曖昧として止める）。
  case "$spec" in
    \#*)
      matched="$(printf '%s\n' "$rows" | awk -F'\t' -v q="$spec" '
        { m = split($3, a, ","); for (i = 1; i <= m; i++) if (a[i] == q) { print; break } }')"
      ;;
    *[!0-9]*) ;;
    *) matched="$(printf '%s\n' "$rows" | awk -F'\t' -v n="$spec" 'NR == n + 0 { print }')" ;;
  esac
  [ -n "$matched" ] || matched="$(printf '%s\n' "$rows" | awk -F'\t' -v q="$spec" '$1 == q')"
  [ -n "$matched" ] || matched="$(printf '%s\n' "$rows" | awk -F'\t' -v q="$spec" '$2 == q')"
  [ -n "$matched" ] || matched="$(printf '%s\n' "$rows" | awk -F'\t' -v q="$spec" 'index($1, q) == 1')"

  if [ -z "$matched" ]; then
    echo "[session-peers] 「$spec」に該当するセッションがありません。候補:" >&2
    print_candidates "$rows"
    return 1
  fi
  count="$(printf '%s\n' "$matched" | wc -l | tr -d ' ')"
  if [ "$count" -gt 1 ]; then
    echo "[session-peers] 「$spec」に該当するセッションが $count 件あります。絞り込んでください。候補:" >&2
    print_candidates "$matched"
    return 3
  fi
  printf '%s\n' "${matched%%"$TAB"*}"
  return 0
}

cmd_whoami() {
  local row name="" wt="" iss="" label
  row="$(self_row)"
  if [ -n "$row" ]; then
    IFS="$TAB" read -r name wt iss _ <<<"$row"
  else
    warn "自分のセッションの json を特定できません（-p の非対話セッションは登録されません）。"
    name="(宛先名不明)"
    git_info "$PWD" || true
    worktree_name_of "$PWD"
    wt="$WT_NAME"
    iss="-"
  fi
  read_host_label "$SCRIPT_DIR"
  # 宛先名と同じ置き換えをかける（ラッパーが作る名前の場所の部分と同じ表記にする）。
  label="${HOST_LABEL//[!A-Za-z0-9._-]/_}"
  printf '[from: %s | 場所: %s | 作業ツリー: %s | issue: %s]\n' "$name" "${label:--}" "$wt" "$iss"
}

main() {
  local sub="${1:-}"
  [ "$#" -gt 0 ] && shift
  case "$sub" in
    list) cmd_list "$@" ;;
    resolve) cmd_resolve "$@" ;;
    whoami) cmd_whoami ;;
    *) usage; return 2 ;;
  esac
}

# source ガード。読み込まれただけのときは関数定義だけを提供する。
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
  exit $?
fi
TMPL
      ;;
    '.claude/settings.json')
      # フックの配線（--with-claude 連動）。JSON はコメントを持てないため、何をなぜ
      # 配線しているかはフック本体（scripts/confirm-merge-hook.sh /
      # scripts/session-coord-hook.sh）の冒頭と README に置く。マージ確認フックの
      # matcher を Bash に絞るのは、検査対象がシェルコマンドだからで、他のツールへ配ると
      # 取り出せないペイロードでの照合ばかりが増える。セッション協調フックは、
      # SessionStart / SessionEnd（登録の表示と解放）、PreToolUse の Bash（マージ・
      # git 操作・ゲートの確認と登録）と Edit|Write（文書の確認）、PostToolUse の
      # Bash と PostToolUseFailure の Bash（実行のあいだだけの登録の解放。失敗した呼び出しは
      # PostToolUse ではなく PostToolUseFailure が来る）へ配る。
      # SessionStart にはもう 1 つ、scripts/check-git-config.sh --hook（任意のコードを実行させうる
      # git の設定の検出。失敗しても通し、検出の要約だけを文脈に出す）を並べる。
      #
      # 既存ファイルは衝突ポリシー（既定 skip）で温存される。既に settings.json を
      # 持つプロジェクトへ後から入れる場合は、この hooks 節を手で足すことになる。
      #
      # permissions は「締める側」のキー blockWritesOutsideWorkingDirectories だけを持つ。
      # 許可リスト（allow など）は持たない。確認フックの hook にだけ onFailure=block を付ける
      # （フックが失敗したとき通さず止める）。セッション協調フックは fail-open が規範なので付けない。
      cat <<'TMPL'
{
  "permissions": {
    "blockWritesOutsideWorkingDirectories": true
  },
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/session-coord-hook.sh\""
          },
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/check-git-config.sh\" --hook"
          }
        ]
      }
    ],
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/confirm-merge-hook.sh\"",
            "onFailure": "block"
          },
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/session-coord-hook.sh\""
          }
        ]
      },
      {
        "matcher": "Edit|Write",
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/session-coord-hook.sh\""
          }
        ]
      }
    ],
    "PostToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/session-coord-hook.sh\""
          }
        ]
      }
    ],
    "PostToolUseFailure": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/session-coord-hook.sh\""
          }
        ]
      }
    ],
    "SessionEnd": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/scripts/session-coord-hook.sh\""
          }
        ]
      }
    ]
  }
}
TMPL
      ;;
    '.claude/.gitignore')
      cat <<'TMPL'
# settings.local.json は対話中に許可した操作の一覧を持つ。追跡すると、その場の判断で
# 許可した強い操作が clone した全員へ配られる。.env と同じ理由で共有しない。
#
# ルートの .gitignore（devcontainer-bootstrap managed section）ではなくここへ置くのは、
# .claude/ の中で閉じる除外を .claude/ を配る側の責務にするため。同じ除外を 2 か所に
# 持つと、片方だけ直したときにどちらが効いているのか読めなくなる。
settings.local.json
TMPL
      ;;
    *)
      echo "error: unknown template key: $mode:$rel" >&2
      exit 1
      ;;
  esac
}

# ── 出力生成 ─────────────────────────────────────────────────────────────────

has_language() {
  local target="$1" l
  for l in "${LANGUAGES[@]}"; do [[ "$l" == "$target" ]] && return 0; done
  return 1
}

# with-feature（devcontainer feature）の path を返す。cloud CLI と Terraform。
with_feature_path() {
  case "$1" in
    aws)       printf 'ghcr.io/devcontainers/features/aws-cli:1' ;;
    gcp)       printf 'ghcr.io/dhoeric/features/google-cloud-cli:1' ;;
    cloudflare) printf 'ghcr.io/devcontainers-extra/features/cloudflared:1' ;;
    terraform) printf 'ghcr.io/devcontainers/features/terraform:1' ;;
    *)         printf '' ;;
  esac
}

# with-feature を配線するか。Terraform は cloud（aws / gcp / cloudflare）の随伴で、
# いずれかが選択されていれば 1 回だけ有効化する。
with_feature_active() {
  case "$1" in
    aws)        has_with aws ;;
    gcp)        has_with gcp ;;
    cloudflare) has_with cloudflare ;;
    terraform)  has_with aws || has_with gcp || has_with cloudflare ;;
    *)          return 1 ;;
  esac
}

# 言語の devcontainer feature を配線するか。--languages で選んだ言語に加え、node は
# --with-cloudflare の随伴で入れる（wrangler を npm で入れるため）。随伴は feature だけで、
# LANGUAGES には足さない。足すと acceptance.sh の言語検証・.gitignore の Node 雛形・
# 言語の拡張まで変わり、選んでいないものが生成物に増える。
# feature のキーは 1 つなので、node を選んだうえで --with-cloudflare を足しても二重にならない。
runtime_feature_active() {
  has_language "$1" && return 0
  [[ "$1" == "node" ]] && has_with cloudflare
}

# 選択した AI ツールの CLI 情報（コマンド名 npmパッケージ）。空行は返さない。
# bash 3.2 互換のため連想配列を使わず case で分岐する。
ai_cli_spec() {
  case "$1" in
    claude)  printf 'claude @anthropic-ai/claude-code' ;;
    gemini)  printf 'gemini @google/gemini-cli' ;;
    copilot) printf 'copilot @github/copilot' ;;
    *)       printf '' ;;
  esac
}

# npm 配布の AI CLI の版の下限（install-ai-tools.sh の install_if_missing の第 3 引数）。
# 下限より古いものは @latest で入れ替え、入れたあとも古ければ導入を失敗にする。
# claude の値は doctor.sh の CLAUDE_MIN_VERSION と同じ（tests/test-install-ai-tools-versions.sh が照合する）。
# 下限を持たないもの（copilot）は空を返す。codex は専用の関数が自分の下限を持つ。
ai_cli_min_version() {
  case "$1" in
    claude) printf '2.1.314' ;;
    gemini) printf '0.64.0' ;;
    *)      printf '' ;;
  esac
}

# 選択した AI ツールが rebuild 間で保持する設定ディレクトリ（remoteUser は vscode）。
ai_config_dir() {
  case "$1" in
    claude)  printf '/home/vscode/.claude' ;;
    gemini)  printf '/home/vscode/.gemini' ;;
    copilot) printf '/home/vscode/.copilot' ;;
    # agy は資格情報（OAuth トークン）を ~/.gemini/antigravity-cli/ へ置くため、
    # gemini と同じディレクトリを共有する。専用の volume を切ると
    # ~/.gemini と ~/.gemini/antigravity-cli の入れ子マウントになる。
    antigravity) printf '/home/vscode/.gemini' ;;
    # codex は資格情報（~/.codex/auth.json）を専用のディレクトリへ置く。
    # gemini / antigravity とは別の認証手段（ChatGPT アカウントの OAuth または
    # API キー）なので、既存のどの装備とも設定ディレクトリを共有しない。
    codex)   printf '/home/vscode/.codex' ;;
    *)       printf '' ;;
  esac
}

# 永続 volume の名前。ディレクトリを共有する装備は volume 名も共有する。
#
# 名前まで共有しないと、--with-antigravity 単独で作った volume が
# antigravity-storage になり、あとから --with-gemini を足した構成では
# gemini-storage を見に行くことになる。同じ場所を指しているのに別の volume へ
# 切り替わり、ログイン状態が消えたように見える。
ai_storage_name() {
  case "$1" in
    antigravity) printf 'gemini' ;;
    *)           printf '%s' "$1" ;;
  esac
}

# with-set のうち AI ツールだけを選択順に列挙する。
# antigravity / codex は末尾に置く。既存構成の生成結果（install 行の並び）を変えない
# ため（codex は antigravity よりも後に足した装備なので、さらに末尾へ置く）。
selected_ai_tools() {
  local t
  for t in claude gemini copilot antigravity codex; do
    has_with "$t" && printf '%s\n' "$t"
  done
}

# rebuild を跨いで保持する認証・設定ディレクトリを "<name> <dir>" で列挙する。
# name は named volume の接頭辞（${name}-storage）になる。
#
# gh は github-cli feature が構成に依らず常時入るため、常に永続化する。
# 資格情報をホストから注入しなくなった以上、コンテナ内のログインが唯一の認証手段で
# あり、それが rebuild のたびに消えると実用に耐えない。
# cloud（aws / gcloud / wrangler / cloudflared）は該当の --with-* を選んだときだけ定義する。未選択の構成に
# 使われない volume を作らないため。
#
# gemini と antigravity は同じ "gemini /home/vscode/.gemini" を出すため、両方を
# 選んだ構成では行が重複する。重複したまま流すと volume 定義・マウント・所有権修復・
# 実マウント検査のすべてが 2 行ずつになる（compose は同じ名前の volume を 2 回
# 定義した時点で落ちる）。名前とディレクトリの対で一意化する。
persisted_storages() {
  {
    local t dir
    printf '%s %s\n' gh /home/vscode/.config/gh
    with_feature_active aws && printf '%s %s\n' aws /home/vscode/.aws
    with_feature_active gcp && printf '%s %s\n' gcloud /home/vscode/.config/gcloud
    # wrangler は XDG の設定ディレクトリ（~/.config/.wrangler）へログインの資格情報を置く
    # （~/.wrangler が既にあればそちらを使うが、新しいコンテナには無い）。cloudflared は
    # `cloudflared tunnel login` の証明書と Tunnel の資格情報を ~/.cloudflared へ置く。
    if with_feature_active cloudflare; then
      printf '%s %s\n' wrangler /home/vscode/.config/.wrangler
      printf '%s %s\n' cloudflared /home/vscode/.cloudflared
    fi
    while IFS= read -r t; do
      [[ -n "$t" ]] || continue
      dir="$(ai_config_dir "$t")"
      [[ -n "$dir" ]] || continue
      printf '%s %s\n' "$(ai_storage_name "$t")" "$dir"
    done < <(selected_ai_tools)
  } | awk '!seen[$0]++'
}

build_default_gitignore_targets() {
  local targets=()
  targets+=("macOS")
  if has_language "node"; then
    targets+=("Node")
  fi
  if has_language "go"; then
    targets+=("Go")
  fi
  if has_language "python"; then
    targets+=("Python")
  fi
  if has_language "php"; then
    targets+=("PHP")
  fi
  if has_language "rust"; then
    targets+=("Rust")
  fi
  if has_language "ruby"; then
    targets+=("Ruby")
  fi
  printf '%s\n' "${targets[@]}" | awk '!seen[$0]++'
}

build_effective_gitignore_targets() {
  local extra_csv="$GITIGNORE_TARGETS"
  local item
  local extra_targets

  build_default_gitignore_targets

  if [[ -n "$extra_csv" ]]; then
    extra_targets="$(printf '%s' "$extra_csv" | tr ',' ' ')"
    for item in $extra_targets; do
      item="$(echo "$item" | xargs)"
      [[ -n "$item" ]] && printf '%s\n' "$item"
    done
  fi
}

fetch_gitignore_template() {
  local name="$1"
  local url

  url="$GITIGNORE_REPO_RAW_BASE/${name}.gitignore"
  if curl -fsL "$url" 2>/dev/null; then
    return 0
  fi

  url="$GITIGNORE_REPO_RAW_BASE/Global/${name}.gitignore"
  curl -fsL "$url" 2>/dev/null
}

build_remote_gitignore_block() {
  local resolved_targets
  local target
  local tmp

  resolved_targets="$(build_effective_gitignore_targets | awk '!seen[$0]++' | paste -sd' ' -)"

  if [[ -z "$resolved_targets" ]]; then
    return 0
  fi

  {
    printf '%s\n' ""
    printf '%s\n' "# github/gitignore generated ignores"
    printf '%s\n' "# templates: $resolved_targets"

    for target in $resolved_targets; do
      printf '%s\n' ""
      printf '%s\n' "# template: $target"
      tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-gitignore-template.XXXXXX")"
      if fetch_gitignore_template "$target" > "$tmp"; then
        cat "$tmp"
      else
        echo "[bootstrap] WARN: gitignore template not found: $target" >&2
      fi
      rm -f "$tmp"
    done
  } | sed '/^$/N;/^\n$/D'
}

# --with-* で入れた装備が作るファイルの除外を出力する。
#
# github/gitignore のテンプレートは言語・OS・エディタの生成物だけを対象にしており、
# 装備フラグで入れたツールの生成物は含まれない。装備を入れた側が後始末を持たないと、
# 各プロジェクトが同じ行を手書きすることになり、書き漏らしがそのまま機密の混入になる。
#
# 出力は github/gitignore ブロックより後ろへ置く。.gitignore は後に書いた行が勝つため、
# テンプレート側の再包含（! 行）でここの除外が打ち消されない順序にする。
#
# 装備を選んでいない構成へは 1 行も出さない。使わない除外を配ると、その行が何のために
# あるのかを利用者が判断できなくなる。
build_static_gitignore_block() {
  local body

  # 出力する行はそのまま .gitignore へ入るため、展開の起きない引用符付き
  # ヒアドキュメントで literal に書く（* や ** をシェルへ解釈させない）。
  body="$(
    if has_with claude; then
      cat <<'CLAUDE_IGNORES'

# Claude Code (--with-claude)
# .mcp.json はプロジェクトスコープの MCP 設定。トークン方式の MCP サーバを追加すると
# 平文の資格情報がここへ入るため、.env と同じ理由で共有しない。
.mcp.json
# .claude/worktrees/ の中身はリポジトリ全体のチェックアウトそのもので、除外しないと
# git add . でリポジトリが自分自身を抱え込む。.claude/ 配下には追跡する成果物
# （skills/）があるため、.claude/ ごとではなくこのディレクトリだけを除外する。
.claude/worktrees/
CLAUDE_IGNORES
    fi

    if with_feature_active terraform; then
      cat <<'TERRAFORM_IGNORES'

# Terraform (cloud の --with-* の随伴)
# tfstate は機密を平文で保持する。tfvars も同じく機密を含みやすい。
**/.terraform/*
*.tfstate
*.tfstate.*
*.tfvars
*.tfvars.json
# plan の出力は変数の値が解決済みで展開されるため、state / tfvars と同じ理由で
# 機密が載る。-out=tfplan（拡張子なし）が慣用のため、両方の書き方を除外する。
tfplan
*.tfplan
# crash log には実行時の変数値が出ることがある。
crash.log
crash.*.log
# override 系と CLI 設定は端末ごとのローカル上書きで、共有すると他者の実行を変える。
override.tf
override.tf.json
*_override.tf
*_override.tf.json
.terraformrc
terraform.rc
# .terraform.lock.hcl はプロバイダ版の固定に必要なため、意図して除外しない。
TERRAFORM_IGNORES
    fi

    if with_feature_active cloudflare; then
      cat <<'CLOUDFLARE_IGNORES'

# Cloudflare Workers (--with-cloudflare)
# .dev.vars と .env は wrangler dev が読む手元の secret の置き場で、値を平文で持つ。
# 環境ごとの .dev.vars.<環境名> / .env.<環境名> も同じ。値の無い雛形だけを共有する。
# .env は言語の雛形（Node）にもあるが、node を言語に選ばない構成では外れないため、ここでも外す。
.dev.vars
.dev.vars.*
!.dev.vars.example
.env
.env.*
!.env.example
# wrangler dev のローカル状態（KV / D1 / R2 の模擬データ）と一時ファイル。
.wrangler/
# wrangler をプロジェクトの devDependency で固定したときの依存。node を言語に選ばない
# 構成（node feature は随伴）では Node の雛形が入らず、ほかに外すものが無い。
node_modules/
CLOUDFLARE_IGNORES
    fi
  )"

  [[ -n "$body" ]] || return 0

  printf '%s\n' ""
  printf '%s\n' "# devcontainer-bootstrap owned ignores"
  printf '%s\n' "$body"
}

# 言語ランタイムの存在検査に使うコマンド名を返す。
# 既定は言語名と同一だが、rust は実行ファイルが cargo/rustc に分かれ
# 「rust」という実行ファイルが無いため、代表コマンド cargo へ写像する。
# bash 3.2 互換のため連想配列を使わず case で分岐する。
runtime_check_cmd() {
  case "$1" in
    rust) printf 'cargo' ;;
    *)    printf '%s' "$1" ;;
  esac
}

# 言語ごとの慣習的な受け入れ検証（acceptance）の既定コマンドを返す。
# これは生成時の初期値であり、プロジェクトが acceptance.sh を編集して差し替える前提。
# bash 3.2 互換のため連想配列を使わず case で分岐する。
acceptance_check_cmd() {
  case "$1" in
    node)   printf 'npm test' ;;
    go)     printf 'go test ./...' ;;
    python) printf 'python -m pytest' ;;
    php)    printf 'composer test' ;;
    rust)   printf 'cargo test' ;;
    # ruby はテストフレームワークが Minitest / RSpec に分かれ、単一の慣習的
    # コマンドが無い。Rakefile の default タスクへ委譲し、npm test / composer test
    # と同じ「プロジェクトの設定に従う」形にする。
    ruby)   printf 'bundle exec rake' ;;
    *)      printf '%s' "$1" ;;
  esac
}

# 言語の受け入れ検証を実行する前提となるマニフェストの [[ ]] 条件式を返す。
# ルート直下にマニフェストが存在する対象だけを検証する（存在しなければスキップ）。
# bash 3.2 互換のため連想配列を使わず case で分岐する。
acceptance_manifest_cond() {
  case "$1" in
    node)   printf '[[ -f package.json ]]' ;;
    go)     printf '[[ -f go.mod ]]' ;;
    python) printf '[[ -f pyproject.toml || -f requirements.txt ]]' ;;
    php)    printf '[[ -f composer.json ]]' ;;
    rust)   printf '[[ -f Cargo.toml ]]' ;;
    ruby)   printf '[[ -f Gemfile ]]' ;;
    *)      printf 'false' ;;
  esac
}

# スキップ時に表示するマニフェスト名（人間向け）。
acceptance_manifest_name() {
  case "$1" in
    node)   printf 'package.json' ;;
    go)     printf 'go.mod' ;;
    python) printf 'pyproject.toml / requirements.txt' ;;
    php)    printf 'composer.json' ;;
    rust)   printf 'Cargo.toml' ;;
    ruby)   printf 'Gemfile' ;;
    *)      printf '%s' "$1" ;;
  esac
}

# 受け入れ検証の実行に必要なツール名（command -v で存在確認する対象）を返す。
# runtime_check_cmd と同型だが、実行するコマンドに合わせる（node は npm、php は
# composer、ruby は bundle）。
acceptance_tool_cmd() {
  case "$1" in
    node)   printf 'npm' ;;
    go)     printf 'go' ;;
    python) printf 'python' ;;
    php)    printf 'composer' ;;
    rust)   printf 'cargo' ;;
    ruby)   printf 'bundle' ;;
    *)      printf '%s' "$1" ;;
  esac
}

# マニフェストはあるがツールが無い場合に添える導入手順。
# 「スキップ」と「実行できなかった（失敗）」を混同させないためのメッセージ。
acceptance_install_hint() {
  case "$1" in
    node)   printf 'install Node.js (npm) to run this acceptance check.' ;;
    go)     printf 'install the Go toolchain to run this acceptance check.' ;;
    python) printf 'install Python to run this acceptance check.' ;;
    php)    printf 'install PHP and Composer to run this acceptance check.' ;;
    rust)   printf 'install the Rust toolchain (https://rustup.rs) to run this acceptance check.' ;;
    ruby)   printf 'install Ruby and Bundler (gem install bundler) to run this acceptance check.' ;;
    *)      printf 'install the required toolchain to run this acceptance check.' ;;
  esac
}

# 言語に対応する VS Code の language server 拡張 ID を返す。
# 拡張を持たない言語（node は JS/TS が組み込み、php は有料ティアのある
# サードパーティを避ける）は空文字を返す。
language_extension() {
  case "$1" in
    rust)   printf 'rust-lang.rust-analyzer' ;;
    go)     printf 'golang.go' ;;
    python) printf 'ms-python.python' ;;
    ruby)   printf 'Shopify.ruby-lsp' ;;
    *)      printf '' ;;
  esac
}

# 選択言語ごとの post-rebuild-check 検査行を生成する（配列駆動）。
# 検査コマンドは runtime_check_cmd に一元化する。
build_runtime_check_block() {
  local lang cmd out=""
  for lang in "${LANGUAGES[@]}"; do
    cmd="$(runtime_check_cmd "$lang")"
    out+="command -v $cmd >/dev/null 2>&1 && echo \"[check] $cmd OK\" || echo \"[check] $cmd missing\""$'\n'
  done
  printf '%s' "$out"
}

# 選択言語ごとの acceptance.sh 既定検証行を生成する。
# 各言語について「マニフェストの実在を確認 → ツール検査 → 実行」の構造を出す。
#   - マニフェスト不在: 理由を出してスキップ（失敗させない）。
#   - マニフェストあり・ツール無し: 導入手順を添えて非0で終了（スキップと混同しない）。
#   - 実行できたら ran_any=1 を立てる。1 つも立たなければ呼び出し側の枠組みが失敗させる。
# 検査コマンド・条件・ツール・手順は上の acceptance_* ヘルパへ一元化する。プロジェクトが
# 編集する起点であり、生成時点で緑になることは保証しない（受け入れ条件はプロジェクト固有）。
build_acceptance_check_block() {
  local lang cmd cond mname tool hint out=""
  for lang in "${LANGUAGES[@]}"; do
    cmd="$(acceptance_check_cmd "$lang")"
    cond="$(acceptance_manifest_cond "$lang")"
    mname="$(acceptance_manifest_name "$lang")"
    tool="$(acceptance_tool_cmd "$lang")"
    hint="$(acceptance_install_hint "$lang")"
    out+="if $cond; then"$'\n'
    out+="  command -v $tool >/dev/null 2>&1 || { echo \"[acceptance] ($lang) $tool not found. $hint\" >&2; exit 1; }"$'\n'
    # 依存の同期はテストの**手前**で見る。ずれたまま走らせると、テストが
    # Cannot find package で全滅し、自分の変更と無関係な赤で原因が読めなくなる。
    if [[ "$lang" == "node" ]]; then
      out+="  echo \"[acceptance] (node) dependency sync\""$'\n'
      out+="  bash scripts/check-deps-installed.sh"$'\n'
    fi
    out+="  echo \"[acceptance] ($lang) $cmd\""$'\n'
    out+="  $cmd"$'\n'
    out+="  ran_any=1"$'\n'
    out+="else"$'\n'
    out+="  echo \"[acceptance] ($lang) skip: $mname not found\""$'\n'
    out+="fi"$'\n'
  done
  printf '%s' "$out"
}

# 選択言語のうち拡張を持つものだけを、extensions 配列へ入れる JSON 断片として返す。
# 各エントリは末尾カンマ付き。後段の write_file が末尾カンマ除去（perl）+ jq 整形を
# 行うため、直後に固定拡張が続く限り末尾カンマは安全に処理される。
build_language_extensions_block() {
  local lang ext out=""
  for lang in "${LANGUAGES[@]}"; do
    ext="$(language_extension "$lang")"
    [[ -n "$ext" ]] || continue
    out+="        \"$ext\","$'\n'
  done
  printf '%s' "$out"
}

# 選択した装備の VS Code 拡張を、extensions 配列へ入れる JSON 断片として返す。
# 各エントリは末尾カンマ付き。write_file の末尾カンマ除去（perl）+ jq 整形が畳む。
# cloud（aws/gcp/cloudflare/terraform）は with_feature_active、AI ツールは has_with で判定。
build_with_extensions_block() {
  local out=""
  with_feature_active aws       && out+="        \"amazonwebservices.aws-toolkit-vscode\","$'\n'
  with_feature_active gcp       && out+="        \"GoogleCloudTools.cloudcode\","$'\n'
  with_feature_active cloudflare && out+="        \"cloudflare.cloudflare-workers-bindings-extension\","$'\n'
  with_feature_active terraform && out+="        \"hashicorp.terraform\","$'\n'
  has_with claude  && out+="        \"anthropic.claude-code\","$'\n'
  has_with gemini  && out+="        \"Google.gemini-cli-vscode-ide-companion\","$'\n'
  has_with copilot && out+="        \"github.copilot\","$'\n'
  has_with copilot && out+="        \"github.copilot-chat\","$'\n'
  printf '%s' "$out"
}

# Claude Code の起動役の置き場所。claudeCode.claudeProcessWrapper の設定
# （build_vscode_settings_block）と、onCreateCommand の書き出し先
# （build_on_create_command_block）の両方をここから作る。配線先と設置先が食い違わないようにする。
# 絶対パスで書く（拡張は ~ や ${workspaceFolder} を展開しない）。ホームは、開発コンテナの
# 既定のユーザー vscode の /home/vscode とする。
# scripts/on-attach.sh の既定（$HOME/.local/bin/…）と CLAUDE_SESSION_LAUNCHER による上書きは別で、
# 雛形の側に持つ。
CLAUDE_LAUNCHER_PATH="/home/vscode/.local/bin/claude-session-launcher"

# Claude Code の起動役（CLAUDE_LAUNCHER_PATH）の中身を、1 行ずつ出力する。
# 正本は scripts/on-attach.sh の雛形にある install_claude_session_launcher の LAUNCHER
# ヒアドキュメント（1 か所。scripts/ の写しとバイト一致する）。onCreateCommand
# （build_on_create_command_block）へは、そこから取り出して書き出す。中身を 2 か所に書き写すと
# 食い違うため、書き写さない。
claude_launcher_lines() {
  get_template_content 'scripts/on-attach.sh' | awk '
    $0 ~ /<<.LAUNCHER.$/ { inside = 1; next }
    inside && $0 == "LAUNCHER" { exit }
    inside { print }
  '
}

# 起動役の中身を検査する。onCreateCommand は中身を単一引用符で括った printf の引数にして
# 書き出すため、空・単一引用符・制御文字（タブを含む）があると、空の起動役や壊れた sh を
# 黙って置く devcontainer.json ができる。生成の時点で止める（終了コード 1）。
# $(...) の中では exit しても生成が止まらないので、$(...) の外から呼ぶ。
validate_claude_launcher_lines() {
  local lines
  lines="$(claude_launcher_lines)"
  if [[ -z "$lines" ]]; then
    echo "error: 起動役の中身を scripts/on-attach.sh の雛形（LAUNCHER ヒアドキュメント）から取り出せませんでした" >&2
    return 1
  fi
  if [[ "$lines" == *"'"* ]]; then
    echo "error: 起動役の中身に単一引用符があります（onCreateCommand の printf の引数に入れられません）" >&2
    return 1
  fi
  if printf '%s\n' "$lines" | LC_ALL=C command grep -q '[[:cntrl:]]'; then
    echo "error: 起動役の中身に制御文字（タブを含む）があります" >&2
    return 1
  fi
  return 0
}

# devcontainer.json の customizations.vscode.settings（__VSCODE_SETTINGS__）。
# --with-claude のときだけ、claudeCode.claudeProcessWrapper に起動役
# （CLAUDE_LAUNCHER_PATH）を指定する。
#
# 作業ツリーの scripts/claude-session-wrapper.sh を直接指さない。そのファイルが無い
# ブランチへ切り替えただけで Claude Code が一切起動しなくなるため、作業ツリーの外の固定パスに
# 置いた極小の sh（onCreateCommand が書き出し、scripts/on-attach.sh も接続のたびに冪等に設置する）を挟む。起動役は、
# ラッパーが実行可能ならそれを、無ければ引数をそのまま exec する。
#
# 絶対パスで書く。拡張（anthropic.claude-code 2.1.296）は設定値を読んだ文字列をそのまま
# 実行ファイルのパスにし、${workspaceFolder} や ~ を展開しない（extension.js で
# 確認。実機での起動は未検証）。この設定は scope が machine なので、利用者の設定ではなく
# devcontainer.json の settings（コンテナ側の machine 設定）に置く。
# 条件に合わないときは空（行ごと消え、直前の "]," の末尾カンマは write_file が畳む）。
build_vscode_settings_block() {
  has_with claude || { printf ''; return; }
  printf '%s\n' \
    '      "settings": {' \
    '        "claudeCode.claudeProcessWrapper": "'"$CLAUDE_LAUNCHER_PATH"'"' \
    '      }'
}

# devcontainer.json の onCreateCommand（__ON_CREATE_COMMAND__）。--with-claude のときだけ、
# Claude Code の起動役を直接書き出す。postAttachCommand（on-attach.sh）だけだと、新しい
# コンテナへ初めて接続したとき、設置より先に拡張が Claude を起動しうる。Dev Containers は既定の
# waitFor（updateContentCommand）により onCreateCommand の完了を待つので、ここで設置すれば間に合う。
#
# on-attach.sh を呼ばない。配線（claudeProcessWrapper）と設置を同じファイルに置き、--upgrade で
# 片方だけが新しくなる状態（古い on-attach.sh が設置を知らず、配線だけが入る）を起こさないため。
# 形は文字列（1 行の sh）にする。配列にしても同じエスケープが要り、オブジェクトは並列実行になる。
# 一時ファイルへ書いてから mv で置き換える（冪等。途中で壊れた起動役を残さない）。失敗しても
# コンテナの作成は止めず、警告を出して終わる。書き出し先は CLAUDE_LAUNCHER_PATH（\$HOME は使わない）。
# 中身は claude_launcher_lines（on-attach.sh の雛形から取り出す）で、on-attach.sh が置くものと同じ。
# 動きは同じではない: on-attach.sh はラッパーが無いと設置しないが、こちらは無条件に設置する。
# JSON のため バックスラッシュと二重引用符をエスケープする（jq で読むと元の sh に戻る）。
# postAttachCommand での設置も残す（既存のコンテナへ後から適用するため）。
# 条件に合わないときは空（行ごと消える）。末尾のカンマは write_file の整形が畳む。
build_on_create_command_block() {
  has_with claude || { printf ''; return; }
  local args cmd
  args="$(claude_launcher_lines | sed -e "s/^/'/" -e "s/\$/'/" | tr '\n' ' ')"
  # shellcheck disable=SC2016  # 設置する sh の $ はリテラル。展開は実行時にコンテナ側で起きる
  cmd='f="'"$CLAUDE_LAUNCHER_PATH"'"; t="$f.oncreate.tmp"; { mkdir -p "${f%/*}" && printf '"'%s\n'"' '"$args"'>"$t" && chmod 755 "$t" && mv -f "$t" "$f"; } || { rm -f "$t"; echo "[onCreate] WARN: Claude Code の起動役を設置できませんでした: $f" >&2; }; true'
  cmd="$(printf '%s' "$cmd" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
  printf '  "onCreateCommand": "%s",\n' "$cmd"
}

# .env.example の __SESSION_HOST_LABEL_LINES__。--with-claude のときだけ、
# セッションの宛先名に含める場所のラベルの記入欄を出す。値は固有なので既定は空。
build_session_host_label_block() {
  has_with claude || { printf ''; return; }
  cat <<'LBLTMPL'

# セッションの宛先名に含める場所のラベル（scripts/claude-session-wrapper.sh が読む）。
# 空なら宛先名を変えない。設定すると、Claude Code のセッションの宛先名が
# <ラベル>-<作業ツリー名>-<末尾> になり、複数の機械・コンテナで動くセッションを
# 宛先名から見分けられる（/peers で一覧・宛先の解決・一斉送信ができる）。
# 末尾は、起動の引数に会話の識別子（--resume）があればその先頭 8 桁で、会話を再開しても
# 変わらない。識別子が無い起動では PID の 16 進になる。
# 英数字と . _ - だけを使う。
SESSION_HOST_LABEL=
LBLTMPL
}

# 第二意見のエンジンとして .env.example へ記入する値を標準出力へ返す（決まらなければ空）。
# build_second_opinion_engine_block と build_gemini_api_key_block が同じ決め方を使う。
# 優先順: --second-opinion-engine の指定 > gemini を選んだ構成 > codex / antigravity の片方だけ。
resolve_second_opinion_engine_default() {
  if [[ -n "$SECOND_OPINION_ENGINE_OPT" ]]; then printf '%s' "$SECOND_OPINION_ENGINE_OPT"
  elif has_with gemini; then printf 'gemini'
  elif has_with codex && ! has_with antigravity; then printf 'codex'
  elif has_with antigravity && ! has_with codex; then printf 'antigravity'
  fi
}

# .env.example の __GEMINI_API_KEY_LINES__。引数 $1 は resolve_second_opinion_engine_default の結果。
# 欄を出さないのは、エンジンが codex / antigravity に決まっていて、かつ --with-gemini を選んでいない
# ときだけ。--with-gemini を選んだ構成は、エンジンを固定しても gemini の CLI が入るので欄が要る。
# 先頭の空行はこのブロックが持つ（欄が無いとき、直後のエンジンの欄の空行と 2 つ続かないため）。
build_gemini_api_key_block() {
  if gemini_key_hidden "$1"; then printf ''; return; fi
  printf '\n%s\n%s' \
    '# Gemini API キー（第二意見レビュー scripts/second-opinion-review.sh が読む）' \
    'GEMINI_API_KEY='
}

# GEMINI_API_KEY の欄を出さない構成なら 0。引数 $1 はエンジンの記入値。
gemini_key_hidden() {
  has_with gemini && return 1
  [[ "$1" == "codex" || "$1" == "antigravity" ]]
}

# build_second_opinion_engine_block の雛形（標準入力）に、エンジンの記入値とキーの欄の文言を埋める。
# 使い方: second_opinion_engine_fill <エンジンの記入値> <KEY_LINE の文言> <KEY_NOTE の文言> < 雛形
second_opinion_engine_fill() {
  local engine_default="$1" key_line="$2" key_note="$3" t
  t="$(sed "s|__ENGINE_DEFAULT__|$engine_default|")"
  t="${t//__KEY_LINE__/$key_line}"
  printf '%s\n' "${t//__KEY_NOTE__/$key_note}"
}

# 選択した AI ツールの install 行を生成する（install-ai-tools.sh の __AI_INSTALL_LINES__）。
# トークン分岐は行わない。未選択なら空。
# .env.example の __SECOND_OPINION_ENGINE_LINES__。第二意見のエンジン選択。
#
# 空なら codex（既定は gemini から codex に変わった）。gemini / antigravity / codex のいずれかを
# --with-* で選んだときだけ欄を出す（AI CLI を 1 つも選ばない構成では出さない）。gemini だけの
# 構成も出すのは、空のままだと既定の codex（未導入）へ落ちて止まるため、gemini を記入しておく。
# 常時出すと、それらを導入していない生成物に「選べないエンジン」の記入欄が残る。
# 値は、選んだエンジンから一意に決まるときだけ記入済みにする（下記）。
build_second_opinion_engine_block() {
  # $1 は resolve_second_opinion_engine_default の結果（キーの欄と同じ判断を使う）
  has_with gemini || has_with antigravity || has_with codex || { printf ''; return; }

  # 値は、選んだエンジンから一意に決まるときだけ記入済みにする。
  # - gemini を選んだ構成（ほかと併用）では gemini。明示しておけば、.env を持つ作業ツリーでは
  #   reviewer の通知（既定へ落ちた知らせ）が出ず、.env を写し忘れた作業ツリーでだけ出る。
  # - gemini を選ばず、代わりのエンジンを 1 つだけ選んだ構成では、そのエンジン。空のままだと
  #   既定の codex で回り、antigravity だけの構成では codex が無く、設定するまで使えないため。
  # - gemini を選ばず antigravity と codex の両方を選んだときは、一意に決まらないので空のまま
  #   （既定の codex へ落ちたことは reviewer の通知が知らせる）。
  # - --second-opinion-engine の指定があれば、上のどれよりも優先してその値（検証済み）。
  local engine_default="$1" key_note="" key_line=""
  # キーの欄が無い構成では、読み手に見えないキーを指さない。
  if ! gemini_key_hidden "$engine_default"; then
    key_note="GEMINI_API_KEY は使わない。"
    key_line=$'\n#\n# いずれも GEMINI_API_KEY は使わない。'
  fi

  if ! has_with antigravity && ! has_with codex; then
    # gemini だけ（上の判定で、ここへ来るのは gemini を選んだ構成）。
    cat <<'ENGTMPL' | second_opinion_engine_fill "$engine_default" "$key_line" "$key_note"

# 第二意見レビューのエンジン。空なら第二意見レビューの既定のエンジンになるが、この構成では
# それを導入しないため、導入した gemini を記入済みで出す。
# 生成時に --second-opinion-engine で明示した場合は、その値になる。
SECOND_OPINION_ENGINE=__ENGINE_DEFAULT__
ENGTMPL
  elif has_with antigravity && has_with codex; then
    cat <<'ENGTMPL' | second_opinion_engine_fill "$engine_default" "$key_line" "$key_note"

# 第二意見レビューのエンジン（gemini | antigravity | codex）。空なら codex。
# gemini も選んで生成した構成では gemini を記入済みで出す。
# 生成時に --second-opinion-engine で明示した場合は、その値になる。
#
# antigravity（Antigravity CLI）は Google アカウントの OAuth 認証で、API キーに
# 対応しない。初回は対話で `agy` を起動してログインすること。
#
# codex（Codex CLI）は ChatGPT アカウントの OAuth 認証（または API キー）。初回は
# 対話で `codex login` を通すこと。__KEY_LINE__
SECOND_OPINION_ENGINE=__ENGINE_DEFAULT__

# 第二意見のモデル（空なら各エンジンの既定）。codex の既定は gpt-6-sol
# （scripts/second-opinion-review.sh が持つ）。gemini / antigravity は空のままで
# 各 CLI の既定。
SECOND_OPINION_MODEL=

# 第二意見の反証のエンジン（gemini | antigravity。空なら使えるものを gemini → antigravity の
# 順に探す）。エンジンが codex のとき、再現の段階で再現しなかった指摘を別ベンダーのモデルに
# 反証させ、指摘がすべて反証されたときだけ通す。claude は実装と同じベンダーのため選べない
# （SECOND_OPINION_REFUTE_MODEL も gemini- で始まる名前だけを受ける）。見つからなければ反証せず、
# 再現しなかった指摘は落とす。止めるには SECOND_OPINION_REFUTE=off。
SECOND_OPINION_REFUTE_ENGINE=
ENGTMPL
  elif has_with codex; then
    cat <<'ENGTMPL' | second_opinion_engine_fill "$engine_default" "$key_line" "$key_note"

# 第二意見レビューのエンジン（gemini | codex）。空なら codex。
# 生成時に選んだエンジン（gemini を選んでいれば gemini、codex だけなら codex）を記入済みで出す。
# 生成時に --second-opinion-engine で明示した場合は、その値になる。
#
# codex（Codex CLI）は ChatGPT アカウントの OAuth 認証（または API キー）。初回は
# 対話で `codex login` を通すこと。__KEY_NOTE__
SECOND_OPINION_ENGINE=__ENGINE_DEFAULT__

# 第二意見のモデル（空なら各エンジンの既定）。codex の既定は gpt-6-sol
# （scripts/second-opinion-review.sh が持つ）。gemini は空のままで CLI の既定。
SECOND_OPINION_MODEL=

# 第二意見の反証のエンジン（gemini | antigravity。空なら使えるものを gemini → antigravity の
# 順に探す）。エンジンが codex のとき、再現の段階で再現しなかった指摘を別ベンダーのモデルに
# 反証させ、指摘がすべて反証されたときだけ通す。claude は実装と同じベンダーのため選べない
# （SECOND_OPINION_REFUTE_MODEL も gemini- で始まる名前だけを受ける）。見つからなければ反証せず、
# 再現しなかった指摘は落とす。止めるには SECOND_OPINION_REFUTE=off。
SECOND_OPINION_REFUTE_ENGINE=
ENGTMPL
  else
    cat <<'ENGTMPL' | second_opinion_engine_fill "$engine_default" "$key_line" "$key_note"

# 第二意見レビューのエンジン（gemini | antigravity）。空なら第二意見レビューの既定のエンジン（この構成では
# 導入していないため、使うエンジンを記入しておく）。
# 生成時に選んだエンジン（gemini を選んでいれば gemini、antigravity だけなら antigravity）を記入済みで出す。
# 生成時に --second-opinion-engine で明示した場合は、その値になる。
#
# antigravity（Antigravity CLI）は Google アカウントの OAuth 認証で、API キーに
# 対応しない。初回は対話で `agy` を起動してログインすること。__KEY_NOTE__
SECOND_OPINION_ENGINE=__ENGINE_DEFAULT__
ENGTMPL
  fi
}

# agy は npm 配布ではないため install_if_missing の同型に乗らない。専用の関数
# （__AGY_FUNCTION_LINES__ が展開する）を呼ぶ。呼び出しは導入とオプトアウトの 2 つ。
#
# codex は npm 配布だが、第二意見の既定モデルを引ける版の下限があり、同じく
# install_if_missing の同型に乗らない（専用の関数は __CODEX_FUNCTION_LINES__ が
# 展開する build_codex_block）。呼び出しは導入の 1 つだけ（agy のテレメトリ無効化に
# 相当するものは codex には無い）。
build_ai_install_block() {
  local tool spec cmd pkg min out=""
  while IFS= read -r tool; do
    [[ -n "$tool" ]] || continue
    if [[ "$tool" == "antigravity" ]]; then
      out+="install_agy_if_missing"$'\n'
      out+="disable_agy_telemetry"$'\n'
      continue
    fi
    if [[ "$tool" == "codex" ]]; then
      out+="install_codex_if_missing"$'\n'
      continue
    fi
    spec="$(ai_cli_spec "$tool")"
    cmd="${spec%% *}"
    pkg="${spec#* }"
    min="$(ai_cli_min_version "$tool")"
    if [[ -n "$min" ]]; then
      out+="install_if_missing $cmd \"$pkg\" \"$min\""$'\n'
    else
      out+="install_if_missing $cmd \"$pkg\""$'\n'
    fi
  done < <(selected_ai_tools)
  # wrangler は AI CLI ではないが、npm 配布で devcontainer feature が無いため、同じ
  # install_if_missing で postCreate に入れる（npm は node feature の随伴で入る）。
  # Cloudflare は wrangler をプロジェクトの devDependency で固定することを勧めており、
  # ここで入れる版はプロジェクト外での wrangler login / whoami 用の既定にとどまる。
  if has_with cloudflare; then
    out+="install_if_missing wrangler \"wrangler\""$'\n'
  fi
  # --claude-remote-control のときだけ、設定のマージを呼ぶ（関数は __CLAUDE_FUNCTION_LINES__）。
  # claude の導入行（上の loop）より後ろに置く。未指定なら 1 行も足さない。
  if [[ "$CLAUDE_REMOTE_CONTROL" == "true" ]]; then
    out+="enable_claude_remote_control"$'\n'
  fi
  printf '%s' "$out"
}

# install-ai-tools.sh の __CLAUDE_FUNCTION_LINES__。Claude Code の Remote Control を
# 常に有効にするユーザー設定のマージ。--claude-remote-control が無ければ空を返し、
# 生成物にこの関連は 1 行も入らない。
#
# remoteControlAtStartup の true が効くのはユーザー設定（~/.claude/settings.json）と
# 管理ポリシーだけで、プロジェクトの .claude/settings.json の true は読まれない。
# したがってコミットする形では有効にできず、コンテナの作成時にマージする。
#
# 設定の書き込みは agy の enableTelemetry と同じ流儀（マージ・一時ファイル＋mv・
# 壊れた JSON を捨てない）だが、失敗の扱いだけ違う。これは利用者のオプトインした
# 利便であって、無効化の保証（テレメトリ）ではないため、jq が無い・JSON が壊れて
# いるときは警告して飛ばし、コンテナの作成を止めない。
build_claude_remote_control_block() {
  [[ "$CLAUDE_REMOTE_CONTROL" == "true" ]] || { printf ''; return; }
  cat <<'CRCTMPL'
# Claude Code の Remote Control を常に有効にする（remoteControlAtStartup）。
# キーが無いときだけ true を足す。利用者が明示した値（false を含む）は覆さない。
CLAUDE_USER_SETTINGS="$HOME/.claude/settings.json"

enable_claude_remote_control() {
  local dir tmp mode
  dir="$(dirname "$CLAUDE_USER_SETTINGS")"

  # この関数は set -e の下で動く。どの失敗でも警告して 0 を返し、コンテナの作成を止めない。
  if ! command -v jq >/dev/null 2>&1; then
    echo "[install-ai-tools] warning: jq が無いため Remote Control の設定を飛ばします（remoteControlAtStartup は未設定のまま）" >&2
    return 0
  fi

  # シンボリックリンクは書き換えない（mv が通常のファイルで置き換え、利用者の dotfiles を壊す）。
  if [[ -L "$CLAUDE_USER_SETTINGS" ]]; then
    echo "[install-ai-tools] warning: シンボリックリンクのため Remote Control の設定を飛ばします: $CLAUDE_USER_SETTINGS" >&2
    return 0
  fi
  if [[ -e "$CLAUDE_USER_SETTINGS" && ! -f "$CLAUDE_USER_SETTINGS" ]]; then
    echo "[install-ai-tools] warning: 通常のファイルでないため Remote Control の設定を飛ばします: $CLAUDE_USER_SETTINGS" >&2
    return 0
  fi

  if ! mkdir -p "$dir" 2>/dev/null; then
    echo "[install-ai-tools] warning: $dir を作れないため Remote Control の設定を飛ばします" >&2
    return 0
  fi

  mode=""
  if [[ -f "$CLAUDE_USER_SETTINGS" ]]; then
    # 壊れた JSON、オブジェクトでない JSON、複数の値を連結した JSON を黙って置き換えない
    # （-s で全体を配列として読み、値がちょうど 1 つのオブジェクトであることを確かめる）。
    if ! jq -e -s 'length == 1 and (.[0] | type == "object")' "$CLAUDE_USER_SETTINGS" >/dev/null 2>&1; then
      echo "[install-ai-tools] warning: JSON のオブジェクトとして読めないため Remote Control の設定を飛ばします: $CLAUDE_USER_SETTINGS" >&2
      return 0
    fi
    # 冪等。キーがあれば（false でも）触らない。
    if jq -e 'has("remoteControlAtStartup")' "$CLAUDE_USER_SETTINGS" >/dev/null 2>&1; then
      echo "[install-ai-tools] remoteControlAtStartup already set, skipping"
      return 0
    fi
    # 利用者が読み取り専用にしたファイルは、親ディレクトリに書けても mv で置き換えない。
    if [[ ! -w "$CLAUDE_USER_SETTINGS" ]]; then
      echo "[install-ai-tools] warning: 書き込めないため Remote Control の設定を飛ばします: $CLAUDE_USER_SETTINGS" >&2
      return 0
    fi
    # 既存のファイルは元の権限を保つ（stat は GNU / BSD で書式が違う）。
    mode="$(stat -c %a "$CLAUDE_USER_SETTINGS" 2>/dev/null || stat -f %Lp "$CLAUDE_USER_SETTINGS" 2>/dev/null || true)"
  fi

  # 一時ファイルへ書いて mv で差し替える（同じディレクトリに作る。理由は agy の設定と同じ）。
  if ! tmp="$(mktemp "$dir/.settings.json.XXXXXX" 2>/dev/null)"; then
    echo "[install-ai-tools] warning: $dir に一時ファイルを作れないため Remote Control の設定を飛ばします" >&2
    return 0
  fi
  # ファイルが無ければ新規（600）。あれば既存のキーを保ってマージする。
  if [[ -f "$CLAUDE_USER_SETTINGS" ]]; then
    jq '.remoteControlAtStartup = true' "$CLAUDE_USER_SETTINGS" > "$tmp" 2>/dev/null
  else
    jq -n '{remoteControlAtStartup: true}' > "$tmp" 2>/dev/null
  fi || {
    rm -f "$tmp"
    echo "[install-ai-tools] warning: settings.json の書き換えに失敗したため Remote Control の設定を飛ばします: $CLAUDE_USER_SETTINGS" >&2
    return 0
  }
  if ! chmod "${mode:-600}" "$tmp" 2>/dev/null || ! mv "$tmp" "$CLAUDE_USER_SETTINGS" 2>/dev/null; then
    rm -f "$tmp"
    echo "[install-ai-tools] warning: settings.json を置き換えられないため Remote Control の設定を飛ばします: $CLAUDE_USER_SETTINGS" >&2
    return 0
  fi
  echo "[install-ai-tools] Claude Code Remote Control enabled (remoteControlAtStartup=true)"
}
CRCTMPL
}

# install-ai-tools.sh の __AGY_FUNCTION_LINES__。agy の導入とテレメトリ無効化の
# 関数定義。--with-antigravity が無ければ空を返し、生成物に agy 関連は 1 行も
# 入らない。
#
# 内容は開発リポジトリの scripts/install-ai-tools.sh と同じ性質を持たせる
# （tests/test-agy-install-mirror.sh が関数本体のバイト一致を照合する）。
build_agy_block() {
  has_with antigravity || { printf ''; return; }
  cat <<'AGYTMPL'
# agy（Antigravity CLI）は npm 配布ではないため install_if_missing の同型に乗らない。
# 配布元のインストーラ（curl で取って bash へ渡す形）は実行せず、そのインストーラと
# 同じ手順を自分で行う。マニフェストを取り、本体を落とし、SHA-512 を照合してから
# ~/.local/bin/agy へ置く。照合が通らないものは、何も置かずに失敗にする。
#
# 配布元の URL とマニフェストの形（version・url・sha512 のキー）は、配布元の
# インストーラを読んで確かめたもの。変われば、導入は理由を出して止まる。
#
# 認証は OAuth のみで、API キーには対応しない。導入だけでは使えず、初回に
# 対話で `agy` を起動して Google アカウントへログインする必要がある。資格情報は
# ~/.gemini/antigravity-cli/ 配下に置かれ、この devcontainer では ~/.gemini が
# named volume（gemini-storage）なので rebuild しても消えない。
AGY_MIN_VERSION="1.3.4"
AGY_DOWNLOAD_BASE_URL="https://antigravity-cli-auto-updater-974169037036.us-central1.run.app"

# 配布元のインストーラと同じ判定で、プラットフォーム名を標準出力へ返す。
# 配布元が用意する組（下の表）に無いものは、理由を標準エラーへ出して 1 を返す。
agy_platform() {
  local os arch platform
  case "$(uname -s)" in
    Darwin) os="darwin" ;;
    Linux)
      # Android は Bionic 版が要るが、この導入は対応しない（表に無い）。
      if [[ "$(uname -o 2>/dev/null || true)" == "Android" ]]; then os="android"; else os="linux"; fi
      ;;
    *)
      echo "[install-ai-tools] error: agy が対応しない OS です: $(uname -s)" >&2
      return 1
      ;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) arch="amd64" ;;
    arm64|aarch64) arch="arm64" ;;
    *)
      echo "[install-ai-tools] error: agy が対応しないアーキテクチャです: $(uname -m)" >&2
      return 1
      ;;
  esac
  platform="${os}_${arch}"
  if [[ "$os" == "linux" ]]; then
    # musl の検出。パイプの後ろに grep -q を置かない（pipefail で誤って落ちる）。
    # musl のローダーは、今のアーキテクチャのものだけを見る（別のアーキテクチャ用が
    # 置いてあるだけの glibc の環境を、musl と取り違えないため）。
    local loader
    if [[ "$arch" == "amd64" ]]; then loader="/lib/libc.musl-x86_64.so.1"; else loader="/lib/libc.musl-aarch64.so.1"; fi
    if [[ -f "$loader" ]]; then
      platform="${platform}_musl"
    else
      case "$(ldd /bin/ls 2>&1 || true)" in
        *musl*) platform="${platform}_musl" ;;
      esac
    fi
  fi
  case "$platform" in
    linux_amd64|linux_arm64|linux_amd64_musl|linux_arm64_musl|darwin_amd64|darwin_arm64)
      printf '%s' "$platform"
      ;;
    *)
      echo "[install-ai-tools] error: agy の配布に無いプラットフォームです: $platform（対応: linux_amd64 / linux_arm64 / linux_amd64_musl / linux_arm64_musl / darwin_amd64 / darwin_arm64）" >&2
      return 1
      ;;
  esac
}

# マニフェスト（JSON）の最上位の、文字列のキーの値を返す。JSON として読めない・
# 最上位がオブジェクトでない・キーが無い・文字列でないときは、空を返して 1 を返す
# （形が変わったマニフェストを、文字列の拾い読みで通さないため）。jq は
# disable_agy_telemetry と同じく前提にする（呼び出し側が有無を確かめる）。
agy_manifest_value() {
  printf '%s' "$1" | jq -er --arg k "$2" \
    'if type == "object" and (.[$k] | type) == "string" and .[$k] != "" then .[$k] else error("missing") end' 2>/dev/null
}

# ファイルの SHA-512（16 進、小文字）を返す。
# どちらの道具も無ければ、理由を出して 1 を返す（「一致しない」と取り違えさせない）。
agy_sha512() {
  if command -v sha512sum >/dev/null 2>&1; then
    sha512sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 512 "$1" | cut -d' ' -f1
  else
    echo "[install-ai-tools] error: SHA-512 を計算する道具（sha512sum か shasum）がありません" >&2
    return 1
  fi
}

# マニフェストを取り、本体を落として SHA-512 を照合し、~/.local/bin/agy へ置く。
# どこかで失敗したら、理由を出して何も置かずに 1 を返す。一時ファイルは引数の
# ディレクトリ（呼び出し側が mktemp -d で作り、終わったら消す）の配下に作る。
# trap を使わないのは、スクリプトの EXIT の trap を上書きしないため。
agy_install_from_manifest() {
  local tmp="$1"
  local platform manifest version url sha512 payload actual target_dir target staged
  platform="$(agy_platform)" || return 1

  # 転送先も HTTPS に限る（HTTP へ転送されると、平文のマニフェストで URL と SHA-512 を
  # まとめて差し替えられ、照合が意味を失う）。本体の取得も同じ。
  if ! manifest="$(curl -fsSL --proto '=https' --proto-redir '=https' "$AGY_DOWNLOAD_BASE_URL/manifests/$platform.json" 2>/dev/null)" || [[ -z "$manifest" ]]; then
    echo "[install-ai-tools] error: agy のマニフェストを取得できません: $AGY_DOWNLOAD_BASE_URL/manifests/$platform.json" >&2
    return 1
  fi
  if ! command -v jq >/dev/null 2>&1; then
    echo "[install-ai-tools] error: jq が無いため agy のマニフェストを読めません。jq を導入してから再実行してください" >&2
    return 1
  fi
  version="$(agy_manifest_value "$manifest" version)" || version=""
  url="$(agy_manifest_value "$manifest" url)" || url=""
  sha512="$(agy_manifest_value "$manifest" sha512)" || sha512=""
  if [[ -z "$version" || -z "$url" || -z "$sha512" ]]; then
    echo "[install-ai-tools] error: agy のマニフェストの形が想定と違います（version・url・sha512 のキーを読めません）" >&2
    return 1
  fi
  if ai_cli_version_is_old "$version" "$AGY_MIN_VERSION"; then
    echo "[install-ai-tools] error: マニフェストの agy の版 $version が下限 $AGY_MIN_VERSION 未満（または読めない綴り）です" >&2
    return 1
  fi
  case "$url" in
    https://*) ;;
    *)
      echo "[install-ai-tools] error: agy のマニフェストの url が https ではありません: $url" >&2
      return 1
      ;;
  esac

  payload="$tmp/payload"
  if ! curl -fsSL --proto '=https' --proto-redir '=https' -o "$payload" "$url"; then
    echo "[install-ai-tools] error: agy の本体を取得できません: $url" >&2
    return 1
  fi
  actual="$(agy_sha512 "$payload")" || return 1
  if [[ "$(printf '%s' "$actual" | tr 'A-F' 'a-f')" != "$(printf '%s' "$sha512" | tr 'A-F' 'a-f')" ]]; then
    echo "[install-ai-tools] error: agy の本体の SHA-512 がマニフェストと一致しません。何も置かずに中止します" >&2
    return 1
  fi

  staged="$payload"
  case "$url" in
    *.tar.gz*)
      if ! tar -xzf "$payload" -C "$tmp" antigravity 2>/dev/null; then
        echo "[install-ai-tools] error: agy のアーカイブから本体（antigravity）を取り出せません" >&2
        return 1
      fi
      staged="$tmp/antigravity"
      ;;
  esac

  # 置く前に、取り出した本体そのものの版を確かめる。SHA-512 はマニフェストとの一致しか
  # 示さず、本体が動くことや下限以上であることは示さない。PATH に ~/.local/bin が
  # 無い環境では、置いたあとに PATH から確かめることもできない。
  chmod +x "$staged" 2>/dev/null || true
  actual="$(ai_cli_version "$staged")"
  if ai_cli_version_is_old "$actual" "$AGY_MIN_VERSION"; then
    echo "[install-ai-tools] error: 取り出した agy の本体の版が $AGY_MIN_VERSION 未満か、読めません（実際: ${actual:-不明}）。何も置かずに中止します" >&2
    return 1
  fi

  target_dir="$HOME/.local/bin"
  target="$target_dir/agy"
  if ! mkdir -p "$target_dir"; then
    echo "[install-ai-tools] error: $target_dir を作れません" >&2
    return 1
  fi
  # 置き先がディレクトリだと、mv はその中へ移して成功してしまう。
  if [[ -d "$target" && ! -L "$target" ]]; then
    echo "[install-ai-tools] error: $target がディレクトリのため、agy を置けません" >&2
    return 1
  fi
  # 同じディレクトリへ一時の名前で置いてから mv で差し替える（動いている本体を
  # 上書きして「text file busy」になることを避け、途中で切れても半端な本体を残さない）。
  if ! cp "$staged" "$target.new.$$" || ! chmod +x "$target.new.$$" || ! mv -f "$target.new.$$" "$target"; then
    rm -f "$target.new.$$"
    echo "[install-ai-tools] error: agy を $target へ置けません" >&2
    return 1
  fi
  if [[ "$platform" == darwin_* ]]; then
    xattr -d com.apple.quarantine "$target" 2>/dev/null || true
  fi
  # 配布元のインストーラと同じく、PATH の設定などを agy 自身に任せる。配布元も
  # この終了コードで止めないので、導入は失敗にしない。ただし黙って捨てず、知らせる。
  if ! "$target" install; then
    echo "[install-ai-tools] warning: 'agy install'（PATH の設定など）が非 0 で終わりました。~/.local/bin が PATH にあるかを確かめてください" >&2
  fi
}

install_agy_if_missing() {
  local have=""
  if command -v agy >/dev/null 2>&1; then
    have="$(ai_cli_version agy)"
    if ! ai_cli_version_is_old "$have" "$AGY_MIN_VERSION"; then
      echo "[install-ai-tools] agy ${have} already installed (>= $AGY_MIN_VERSION), skipping"
      return 0
    fi
    echo "[install-ai-tools] agy ${have:-（版を読めません）} は $AGY_MIN_VERSION 未満です。入れ替えます ..."
  else
    echo "[install-ai-tools] installing agy (Antigravity CLI) ..."
  fi
  local tmp rc=0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/agy-install.XXXXXX")" || {
    echo "[install-ai-tools] error: 一時ディレクトリを作れません" >&2
    return 1
  }
  agy_install_from_manifest "$tmp" || rc=$?
  rm -rf "$tmp"
  [[ "$rc" -eq 0 ]] || return 1
  hash -r

  # ~/.local/bin が PATH に無ければ、導入直後の同一シェルからは見えない。これは
  # 失敗ではないので、次に何をすればよいかを言うに留める。
  #
  # ただし「PATH に無いだけ」と「そもそも置かれていない」を取り違えない。実体の
  # 有無で分ける。取り違えると、導入に失敗しているのに成功として先へ進む。
  if command -v agy >/dev/null 2>&1; then
    have="$(ai_cli_version agy)"
    if ai_cli_version_is_old "$have" "$AGY_MIN_VERSION"; then
      echo "[install-ai-tools] error: 導入後も PATH 上の agy の版が $AGY_MIN_VERSION 未満です（実際: ${have:-不明}、$(command -v agy)）" >&2
      echo "                   ~/.local/bin より前にある古い agy が優先されています。" >&2
      return 1
    fi
    echo "[install-ai-tools] agy installed: $(command -v agy) (${have})"
  elif [[ -f "$HOME/.local/bin/agy" && -x "$HOME/.local/bin/agy" ]]; then
    echo "[install-ai-tools] agy installed to ~/.local/bin (PATH に無いため現シェルからは見えません)"
  else
    echo "[install-ai-tools] error: 導入は完了しましたが agy が見つかりません" >&2
    echo "                   ~/.local/bin/agy が存在しません。導入は失敗しています。" >&2
    return 1
  fi
  echo "[install-ai-tools] agy は OAuth のみです。初回は対話で 'agy' を起動してログインしてください。"
}

# agy のテレメトリ（利用統計・クラッシュログ・対話ログの送信）を既定で止める。
#
# 環境変数によるオプトアウトは存在しない（agy 1.1.11 のバイナリを実測。AGY_* は
# 自動更新・描画・認証まわりのみで、テレメトリ系は無い。DO_NOT_TRACK も非対応）。
# したがって設定ファイルへ書く以外の手段が無い。キーは enableTelemetry（既定 true）。
#
# 上書きではなくマージする。このファイルは agy 自身も書き込む（colorScheme /
# trustedWorkspaces 等）ため、丸ごと置き換えると利用者の設定が消える。
#
# 導入の有無に関わらず毎回通す。「導入したときだけ」にすると、先に手で入れた
# 環境や、既存コンテナへ後追いで適用したい場合にオプトアウトが効かない。
AGY_SETTINGS="$HOME/.gemini/antigravity-cli/settings.json"

disable_agy_telemetry() {
  local dir tmp current
  dir="$(dirname "$AGY_SETTINGS")"

  # jq が無い場合に「黙って未適用」で先へ進めない。オプトアウトが効いていない
  # ことに誰も気づけないまま、送信だけが続く状態になる。
  if ! command -v jq >/dev/null 2>&1; then
    echo "[install-ai-tools] error: jq が無いため agy のテレメトリを無効化できません" >&2
    echo "                   jq を導入してから再実行してください: bash scripts/install-ai-tools.sh" >&2
    return 1
  fi

  mkdir -p "$dir"
  if [[ ! -e "$AGY_SETTINGS" ]]; then
    printf '{}\n' > "$AGY_SETTINGS"
    chmod 600 "$AGY_SETTINGS"
  fi

  # 壊れた JSON を黙って {} で置き換えない。利用者の設定を捨てることになる。
  if ! jq -e . "$AGY_SETTINGS" >/dev/null 2>&1; then
    echo "[install-ai-tools] error: JSON として読めないため書き換えを中止しました: $AGY_SETTINGS" >&2
    echo "                   内容を修復するか退避してから再実行してください（オプトアウトは未適用です）" >&2
    return 1
  fi

  # 冪等。既に false なら書き込まない（mtime も動かさない）。
  #
  # `// empty` は使わない。jq の `//` は null だけでなく **false も** 代替側へ
  # 落とすため、既に false のときに「未設定」と区別できず、毎回書き込みが起きる。
  # 値をそのまま出す（未設定なら null が出る）。
  current="$(jq -r '.enableTelemetry' "$AGY_SETTINGS")"
  if [[ "$current" == "false" ]]; then
    echo "[install-ai-tools] agy telemetry already disabled, skipping"
    return 0
  fi

  # 一時ファイルへ書いて mv で差し替える。`jq ... > 同じファイル` はリダイレクトが
  # 先に空へ切り詰めるため、設定が消える。一時ファイルは同じディレクトリに作る
  # （/tmp は別ファイルシステムのことがあり、その場合 mv が原子的にならない）。
  # テンプレートを明示するのは BSD 系の mktemp が必須とするため。
  tmp="$(mktemp "$dir/.settings.json.XXXXXX")"
  # jq が落ちたら一時ファイルを残さない。作成先が設定ディレクトリ直下なので、
  # 失敗のたびに .settings.json.XXXXXX が積み上がり、利用者の設定ディレクトリを
  # 汚し続ける（set -e で即座に抜けるため、後始末の機会もここしかない）。
  if ! jq '.enableTelemetry = false' "$AGY_SETTINGS" > "$tmp"; then
    rm -f "$tmp"
    echo "[install-ai-tools] error: settings.json の書き換えに失敗しました: $AGY_SETTINGS" >&2
    return 1
  fi
  chmod 600 "$tmp"
  mv "$tmp" "$AGY_SETTINGS"
  echo "[install-ai-tools] agy telemetry disabled (enableTelemetry=false)"
}
AGYTMPL
}

# install-ai-tools.sh の __CODEX_FUNCTION_LINES__。codex の導入（版の下限つき）の
# 関数定義。--with-codex が無ければ空を返し、生成物に codex 関連は 1 行も入らない。
#
# 内容は開発リポジトリの scripts/install-ai-tools.sh と同じ性質を持たせる
# （tests/test-codex-install-mirror.sh が関数本体のバイト一致を照合する）。
build_codex_block() {
  has_with codex || { printf ''; return; }
  cat <<'CODEXTMPL'
# codex（Codex CLI）は npm 配布で、install_if_missing に版の下限を渡して導入する。
#
# 版が要件になる。第二意見レビューの既定モデル gpt-6-sol は、ある版から CLI の
# 一覧に出るようになった綴りで、それより古い CLI は引けない。下限が無いと、
# 「PATH に codex が在れば飛ばす」ので、古い版が先に入っている環境は更新されず、
# レビューのたびに失敗する。だから在るときも版を見る（版の比較は共通の関数）。
#
# 認証は ChatGPT アカウントの OAuth（または API キー）で、導入だけでは使えない。
# 初回に対話で `codex login` を通す必要がある。資格情報は ~/.codex/auth.json に
# 置かれ、この devcontainer では ~/.codex が named volume（codex-storage）なので
# rebuild しても消えない。
CODEX_MIN_VERSION="0.156.0"

install_codex_if_missing() {
  if ! install_if_missing codex "@openai/codex" "$CODEX_MIN_VERSION"; then
    echo "                   第二意見の既定のモデル gpt-6-sol を引けません。" >&2
    return 1
  fi
  echo "[install-ai-tools] codex は認証が別です。初回は対話で 'codex login' を通してください。"
}
CODEXTMPL
}

# 永続 volume のマウント先の所有権修復行を生成する
# （fix-mount-owner.sh の __MOUNT_OWNER_LINES__）。空の named volume を root:root で
# 初回マウントした際の書き込み不能を復旧する。対象は AI ツールに限らない。
# gh / cloud も永続化するため、ここが漏れると 'gh auth login' が Permission denied で
# 落ち、永続化の意味が無くなる。
build_mount_owner_block() {
  local name dir out=""
  while read -r name dir; do
    [[ -n "$name" ]] || continue
    out+="fix_mount \"$dir\""$'\n'
  done < <(persisted_storages)
  printf '%s' "$out"
}

# compose の app.volumes に足す永続 volume のマウント行（__VOLUME_MOUNTS__）。
# gh は常時、cloud と AI ツールは選択に応じて並ぶ。
build_volume_mounts_block() {
  local name dir out=""
  while read -r name dir; do
    [[ -n "$name" ]] || continue
    out+="      - ${name}-storage:${dir}"$'\n'
  done < <(persisted_storages)
  printf '%s' "$out"
}

# compose のトップレベル volumes: セクション（__VOLUME_SECTION__）。
# gh-storage が常に入るため、このセクションが空になることはない。
build_volume_section_block() {
  local name defs=""
  # volume 名しか使わないので、2 列目（マウント先）は読み捨てる。
  while read -r name _; do
    [[ -n "$name" ]] || continue
    defs+="  ${name}-storage:"$'\n'
  done < <(persisted_storages)
  [[ -n "$defs" ]] || { printf ''; return; }
  printf 'volumes:\n%s' "$defs"
}

# devcontainer.json の securityOpt（__SECURITY_OPT__）。--with-codex のときだけ出す。
#
# codex のサンドボックスは bwrap で namespace を作り mount する。Docker の既定の seccomp が
# namespace の作成を止め（ネイティブ Linux の Docker Engine でも Docker Desktop でも）、
# ネイティブ Linux ではさらに AppArmor の docker-default が mount を止める（#392 で実測。
# 止める順は seccomp → AppArmor なので、AppArmor だけ外しても足りない）。Docker Desktop
# には AppArmor が無く、apparmor=unconfined は効き目が無いだけで害は無い。
# systempaths=unconfined は要らない（codex は /proc の mount の失敗を自分で避ける）。
# 第二意見（second-opinion-review.sh）の起動のしかた（env -i、ツールを --disable、
# --sandbox read-only）でも外せない: ツールのコマンドが走らなくても、codex は起動のたびに
# bwrap を能力の確認として起動する（bwrap --unshare-user --unshare-net --ro-bind / / /bin/true。
# codex 0.162.1 を strace で実測、#649）。緩和を外した環境での挙動は未実測。
# 隔離を弱めるので、サンドボックスを使う codex を選んだ構成に限る。
#
# 置き場所が compose.yaml の security_opt ではなく devcontainer.json の securityOpt なのは、
# go などの feature が自分の metadata で seccomp=unconfined を足すため。compose.yaml に
# 同じ値があると Compose が重複を拒否してコンテナが起動しない（#543）。devcontainer.json の
# securityOpt は、feature の値と重複が除かれて合成される。
# 説明のコメントは write_file の整形（jq）で消えるため、ここには値の行だけを置き、
# コメントは dcb_json_normalize が書き戻す（build_security_opt_comment）。
build_security_opt_block() {
  has_with codex || { printf ''; return; }
  printf '%s\n' '  "securityOpt": ["apparmor=unconfined", "seccomp=unconfined"],'
}

# build_security_opt_block の値の行の直前へ書き戻す、説明のコメント（JSONC）。
build_security_opt_comment() {
  cat <<'BLK'
  // codex のサンドボックス（bwrap）のために、AppArmor と seccomp の既定の制限を外す。
  // Docker の既定の seccomp が namespace の作成を止め（Docker Desktop でも同じ）、
  // ネイティブ Linux ではさらに AppArmor が mount を止める（片方だけ外しても動かない）。
  // コンテナの中から namespace の作成や mount ができるようになり、隔離が弱まる。
  // codex を使わなくなったら消してよい。
  // 第二意見のようにツールを無効にした起動でも、codex は起動のたびに bwrap を
  // 能力の確認として起動するので、codex を使う限りこの設定は残す。
  // compose.yaml の security_opt に置かないこと。go などの feature が同じ値を足すため、
  // Compose が重複を拒否してコンテナが起動しなくなる。
BLK
}

# 生成する JSON の整形（標準入力 → 標準出力）。引数 1: 出力先の相対パス（write_file の rel）。
# 条件行が残した末尾カンマを畳み、jq で整形する。devcontainer.json だけは、jq がコメントを
# 消す（コメント付きは読めもしない）ので、整形のあとで securityOpt の直前へ説明のコメントを
# 書き戻す。devcontainer.json は JSONC として読める（VS Code も devcontainers も許す）。
# DCB の doctor.sh と試験は、コメントを除いてから jq へ渡す。
dcb_json_normalize() {
  local rel="$1"
  case "$rel" in
    .devcontainer/devcontainer.json)
      perl -0777 -pe 's/,\s*([}\]])/$1/g' | jq . \
        | CMT="$(build_security_opt_comment)" awk '
            $0 == "  \"securityOpt\": [" { print ENVIRON["CMT"] }
            { print }
          '
      ;;
    *)
      perl -0777 -pe 's/,\s*([}\]])/$1/g' | jq .
      ;;
  esac
}

# post-rebuild-check.sh の __VOLUME_CHECK_LINES__。永続 volume が実際にマウント
# されているかを検査する。定義しただけでマウントされない（compose の編集ミス、
# devcontainer.json が別サービスを指している等）と、ログイン状態は毎回消えるのに
# CLI は入っているため、原因が分かりにくい形で表面化する。
build_volume_check_block() {
  local name dir out=""
  while read -r name dir; do
    [[ -n "$name" ]] || continue
    out+="check_mounted \"$dir\" \"${name}-storage\""$'\n'
  done < <(persisted_storages)
  printf '%s' "$out"
}

# post-rebuild-check.sh の __WITH_CHECK_LINES__。選択した cloud/AI の CLI を検査する。
build_with_check_block() {
  local out=""
  local checks="" name cmd
  # 表示順: cloud（aws gcp cloudflare terraform）→ AI（claude gemini copilot）
  with_feature_active aws       && checks+="aws "
  with_feature_active gcp       && checks+="gcloud "
  with_feature_active cloudflare && checks+="cloudflared wrangler "
  with_feature_active terraform && checks+="terraform "
  has_with claude  && checks+="claude "
  has_with gemini  && checks+="gemini "
  has_with copilot && checks+="copilot "
  has_with antigravity && checks+="agy "
  has_with codex && checks+="codex "
  for cmd in $checks; do
    out+="command -v $cmd >/dev/null 2>&1 && echo \"[check] $cmd OK\" || echo \"[check] $cmd missing\""$'\n'
  done
  printf '%s' "$out"
}

render_content() {
  local content="$1"
  local sed_args=()
  local escaped_base_image

  # 行単位プレースホルダを awk で差し替える。sed や bash のパターン置換は使わない:
  # 挿入内容が `&`（検査行の `2>&1` / `&&`）を含み、sed の置換記号や Bash 5.1+ の
  # `${//}` 置換で `&` が「マッチ全体」に化けるため（`\&` エスケープは bash 3.2 で
  # 効かず非互換）。ENVIRON 経由 + printf は `&` を素通しし bash 3.2 互換。
  #
  # ブロックは $(...) を通る過程で末尾改行が剥がれる。非空なら改行を 1 つ補って出力し、
  # 空なら行ごと消す。これをしないと、直後の行（別のプレースホルダや YAML の command:、
  # シェルの次コマンド）が同一行へ癒着する（隣接プレースホルダは 2 つ目が一致しなくなる）。
  subst_block() {
    local placeholder="$1" block="$2"
    content="$(PH="$placeholder" BLK="$block" awk '
      $0 == ENVIRON["PH"] { if (length(ENVIRON["BLK"]) > 0) printf "%s\n", ENVIRON["BLK"]; next }
      { print }
    ' <<<"$content")"
  }

  if has_with claude; then validate_claude_launcher_lines || exit 1; fi

  subst_block __RUNTIME_CHECK_LINES__ "$(build_runtime_check_block)"
  subst_block __ACCEPTANCE_CHECK_LINES__ "$(build_acceptance_check_block)"
  subst_block __LANGUAGE_EXTENSIONS__ "$(build_language_extensions_block)"
  subst_block __WITH_EXTENSIONS__ "$(build_with_extensions_block)"
  subst_block __MOUNT_OWNER_LINES__ "$(build_mount_owner_block)"
  local so_engine; so_engine="$(resolve_second_opinion_engine_default)"
  subst_block __GEMINI_API_KEY_LINES__ "$(build_gemini_api_key_block "$so_engine")"
  subst_block __SECOND_OPINION_ENGINE_LINES__ "$(build_second_opinion_engine_block "$so_engine")"
  subst_block __SESSION_HOST_LABEL_LINES__ "$(build_session_host_label_block)"
  subst_block __VSCODE_SETTINGS__ "$(build_vscode_settings_block)"
  subst_block __ON_CREATE_COMMAND__ "$(build_on_create_command_block)"
  subst_block __AGY_FUNCTION_LINES__ "$(build_agy_block)"
  subst_block __CODEX_FUNCTION_LINES__ "$(build_codex_block)"
  subst_block __CLAUDE_FUNCTION_LINES__ "$(build_claude_remote_control_block)"
  subst_block __AI_INSTALL_LINES__ "$(build_ai_install_block)"
  subst_block __VOLUME_MOUNTS__ "$(build_volume_mounts_block)"
  subst_block __VOLUME_SECTION__ "$(build_volume_section_block)"
  subst_block __SECURITY_OPT__ "$(build_security_opt_block)"
  subst_block __VOLUME_CHECK_LINES__ "$(build_volume_check_block)"
  subst_block __WITH_CHECK_LINES__ "$(build_with_check_block)"

  escaped_base_image="$BASE_IMAGE"
  escaped_base_image="${escaped_base_image//&/\\&}"

  sed_args+=(-e "s|__PROJECT_NAME__|$PROJECT_NAME|g")
  sed_args+=(-e "s|__BASE_IMAGE__|$escaped_base_image|g")
  for lang in node go python php rust ruby; do
    local lang_upper lang_options
    lang_upper=$(printf '%s' "$lang" | tr '[:lower:]' '[:upper:]')
    if runtime_feature_active "$lang"; then
      # 既定は素の feature（options 無し）。python だけは uv を同梱する。
      # python feature には uv 専用オプションが無いため、pipx 導入の toolsToInstall
      # に uv を追記する。toolsToInstall は上書き（既定リストを置換）なので、既定
      # ツール群を明記した上で uv を足し、既定ツールの回帰を避ける。
      lang_options='{}'
      if [ "$lang" = "python" ]; then
        lang_options='{ "installTools": true, "toolsToInstall": "flake8,autopep8,black,yapf,mypy,pydocstyle,pycodestyle,bandit,pipenv,virtualenv,pytest,pylint,uv" }'
      fi
      sed_args+=(-e "s|\"__IF_RUNTIME_${lang_upper}__\": \"ghcr.io/devcontainers/features/$lang:1\"|\"ghcr.io/devcontainers/features/$lang:1\": $lang_options|g")
    else
      sed_args+=(-e "/\"__IF_RUNTIME_${lang_upper}__\"/d")
    fi
  done
  # cloud feature（aws/gcp/cloudflare/terraform）を with-set に応じて配線する。言語と同型だが
  # feature path が名前と 1 対 1 でないため with_feature_path で解決する。terraform は
  # with_feature_active により「aws / gcp / cloudflare のいずれか」で有効化される。sed 区切りは path に
  # 含まれる / を避けて | を使う（path に | は無い）。
  local wf wf_upper wf_path
  for wf in aws gcp cloudflare terraform; do
    wf_upper=$(printf '%s' "$wf" | tr '[:lower:]' '[:upper:]')
    wf_path="$(with_feature_path "$wf")"
    if with_feature_active "$wf"; then
      sed_args+=(-e "s|\"__IF_WITH_${wf_upper}__\": \"$wf_path\"|\"$wf_path\": {}|g")
    else
      sed_args+=(-e "/\"__IF_WITH_${wf_upper}__\"/d")
    fi
  done
  # 中身は $(...) を通る過程で末尾の改行が剥がれている。POSIX のテキストファイルとして
  # 末尾を改行で終えるため、空でなければ 1 つ補う（#462）。補わないと、利用者が手で
  # 整えた版や .dcb-new との diff に「\ No newline at end of file」が出る。
  if [[ -n "$content" ]]; then
    printf '%s\n' "$content" | sed "${sed_args[@]}"
  fi
}

build_gitignore_block() {
  local remote_block="" static_block=""

  remote_block="$(build_remote_gitignore_block)"
  static_block="$(build_static_gitignore_block)"
  if [[ -n "$remote_block" ]]; then
    printf '%s\n' "$remote_block"
  fi
  if [[ -n "$static_block" ]]; then
    printf '%s\n' "$static_block"
  fi
}

# .gitignore に管理区画の行（開始行か終了行）が 1 行でもあるか。
gitignore_has_section() { # path
  command grep -qxF -e "$GITIGNORE_BEGIN" -e "$GITIGNORE_END" "$1"
}

# 管理区画が壊れているか（壊れていれば 0）。開始行と終了行が対で、毎回開始が先に来ていれば
# 正常（区画なしも正常）。
gitignore_section_is_broken() { # path
  [[ -f "$1" ]] || return 1
  awk -v start="$GITIGNORE_BEGIN" -v end="$GITIGNORE_END" '
    $0 == start { if (open) bad = 1; open = 1; next }
    $0 == end { if (!open) bad = 1; open = 0; next }
    END { exit (bad || open) ? 0 : 1 }
  ' "$1"
}

# 書き込みを始める前に、.gitignore の管理区画が壊れていないかを検査する。壊れた区画の
# どこまでが区画かは決められず、黙って消すと利用側の行を失うため、何も書かずに止める
# （--dry-run も同じ。#538。#507 と同じく、書いてから止まる形にしない）。
dcb_precheck_gitignore() {
  local path="$OUTPUT_DIR/.gitignore"
  [[ "$MANAGE_GITIGNORE" == "true" ]] || return 0
  [[ -f "$path" ]] || return 0
  # --upgrade 以外でシンボリックリンクは温存（--force なら置換）され、中身を読まない。
  if [[ "$UPGRADE" != "true" && -L "$path" ]]; then return 0; fi
  if gitignore_section_is_broken "$path"; then
    echo "error: $path の管理セクションが壊れています（開始行 '$GITIGNORE_BEGIN' と終了行 '$GITIGNORE_END' が対になっていません）。何も書かずに止めます。" >&2
    echo "  直し方: 壊れた行を消すか、足りない行を補ってください。管理セクションを触らないなら --no-gitignore を指定します。" >&2
    exit 1
  fi
}

upsert_gitignore() {
  local gitignore_path="$OUTPUT_DIR/.gitignore"
  local tmp block prev_mode=""

  block="$(build_gitignore_block)"
  tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-gitignore-block.XXXXXX")"

  dcb_guard_parent "$gitignore_path"
  # （--upgrade の経路は従来どおり: リンクは mv が置き換える）
  # シンボリックリンクの .gitignore は「既存のファイル」として扱い、たどらない。
  # 既定では温存する。--force のときはリンク自体を置き換える（中身は引き継がない）。
  if [[ "$UPGRADE" != "true" && -L "$gitignore_path" ]]; then
    if [[ "$FORCE" != "true" ]]; then
      rm -f "$tmp"
      echo "skip (exists): $gitignore_path"
      return 0
    fi
    rm -f "$gitignore_path"
  fi

  [[ -f "$gitignore_path" ]] && prev_mode="$(file_mode_octal "$gitignore_path")"

  local newsec
  newsec="$(mktemp "${TMPDIR:-/tmp}/dcb-gitignore-sec.XXXXXX")"
  {
    printf '%s\n' "$GITIGNORE_BEGIN"
    printf '%s\n' "$block"
    printf '%s\n' "$GITIGNORE_END"
  } > "$newsec"

  if [[ -f "$gitignore_path" ]] && gitignore_has_section "$gitignore_path"; then
    # 管理区画がある: その場所で中身だけを差し替える。区画の前後の行は位置も順序も保つ
    # （.gitignore は後勝ちで、利用側の否定パターンの効き方が位置で変わるため。#538）。
    # 区画の外の行は、空行も空白だけの行も含めて一切変えない。空行を足さないので累積もしない
    # （#460）。開始行〜終了行の対が複数あれば、最初の対だけを差し替え、2 つ目以降の対は取り除く。
    # 壊れた区画は dcb_precheck_gitignore が書き込み前に止めている。
    awk -v start="$GITIGNORE_BEGIN" -v end="$GITIGNORE_END" -v secfile="$newsec" '
      state == 0 && $0 == start {
        while ((getline line < secfile) > 0) print line
        close(secfile)
        state = 1; next
      }
      state == 2 && $0 == start { state = 3; next }
      state == 1 || state == 3 { if ($0 == end) state = 2; next }
      { print }
    ' "$gitignore_path" > "$tmp"
  else
    if [[ -f "$gitignore_path" ]]; then
      # 区画が無い: 末尾の空行を落として、区切りの空行 1 行を挟んで末尾へ足す。
      awk '
        /^[[:space:]]*$/ {pending = pending $0 "\n"; next}
        {printf "%s", pending; pending=""; print}
      ' "$gitignore_path" > "$tmp"
      if [[ -s "$tmp" ]]; then
        printf '\n' >> "$tmp"
      fi
    fi
    cat "$newsec" >> "$tmp"
  fi
  rm -f "$newsec"

  # mktemp は 0600 で作成し mv がそれを維持するため、既存 .gitignore のモードを
  # 潰してしまう。元のモードを復元し、644 は新規作成したファイルにのみ使う。
  dcb_place_file "$tmp" "$gitignore_path"
  chmod "${prev_mode:-644}" "$gitignore_path"
  echo "write: $gitignore_path (managed section)"
}

# ── 共通 AI ルール（ai-playbook）の配布 ───────────────────────────────────
# このスクリプトはルールの配布のみを担う。内容の正本は別リポジトリ ai-playbook が持つ。

# ファイルの 8 進パーミッションを返す。判定できない場合は空を返す。
# GNU coreutils は -c、BSD/macOS は -f を使う。GNU は -f も受け付けるが
# --file-system の意味になり無関係な出力を返すため、結果が 8 進数字で
# あることを検証してから採用する。
file_mode_octal() {
  local mode
  for mode in \
    "$(stat -c %a "$1" 2>/dev/null || true)" \
    "$(stat -f %Lp "$1" 2>/dev/null || true)"; do
    case "$mode" in
      '' | *[!0-7]* ) ;;
      * ) printf '%s' "$mode"; return 0 ;;
    esac
  done
  printf ''
}

should_install_playbook() {
  # --with-playbook は明示 opt-in。加えて、--playbook-from / --playbook-version で
  # ソースを指定した時点で配置意図は明確なため、--with-playbook 省略でも配置する
  # （--playbook-version は PLAYBOOK_FROM へ展開済み）。ただし --without-playbook は
  # 明示 opt-out として最優先で尊重する。
  [[ "$WITH_PLAYBOOK" == "false" ]] && return 1
  [[ "$WITH_PLAYBOOK" == "true" ]] && return 0
  [[ -n "$PLAYBOOK_FROM" ]]
}

# 規範ルートを、規範パッケージの内部ファイル名に依存せず構造だけで決める。
# アンカーは DCB 自身の設置規約である .ai-playbook ディレクトリ名のみ。
# base（アーカイブ展開先、または指定ディレクトリ）を見て:
#   1) .ai-playbook/ を含むなら、それをルート（入れ子アーカイブ・モノレポ併設・親指定）。
#   2) 直下がラッパー 1 ディレクトリのみ（通常ファイルなし）なら、それをルート
#      （GitHub archive 形式。ルート = .ai-playbook の中身が ai-playbook-<ver>/ 直下に並ぶ）。
#   3) それ以外（フラット展開、複数エントリ、直下にファイルあり）は base 自身をルート
#      （チェックアウト直下・手製フラット tarball）。
# いずれも規範の有無は判定しない。空ソースは呼び出し側の「規範 0 件」検査で弾く。
resolve_playbook_root() {
  # 末尾スラッシュを落とす。base を規範ルートとして返す経路で、後段の
  # rel="${src#"$common_dir"/}" が二重スラッシュになりプレフィックス除去に失敗する
  # （相対パスにフルパスが残り、配置先が壊れる）のを防ぐ。
  local base="${1%/}" nested dirs files
  [[ -n "$base" ]] || base="/"
  # `find ... | head -n 1` にはしない。head は 1 行目で終了してパイプを閉じるため、
  # まだ書き込み中の find が SIGPIPE で死に、pipefail 下でパイプライン全体が 141 に
  # なる。BSD find（macOS）はこの経路を通り、GNU find は EPIPE を握って 0 で終わる
  # ため、Linux では再現しない差になる。find 自身を -quit で止めればパイプが要らない。
  nested="$(find "$base" -type d -name '.ai-playbook' -print -quit 2>/dev/null)"
  if [[ -n "$nested" ]]; then
    printf '%s' "$nested"
    return
  fi
  dirs="$(find "$base" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
  files="$(find "$base" -mindepth 1 -maxdepth 1 ! -type d | wc -l | tr -d ' ')"
  if [[ "$dirs" -eq 1 && "$files" -eq 0 ]]; then
    find "$base" -mindepth 1 -maxdepth 1 -type d -print -quit
  else
    printf '%s' "$base"
  fi
}

# playbook ディレクトリを、パス・URL・同階層チェックアウトのいずれかから解決する。
# $2 は呼び出し側が所有する作業ディレクトリで、URL の場合にのみ使う。作成と後始末は
# 呼び出し側の責務とする: この関数はコマンド置換の中で実行されるため、ここで trap を
# 登録するとそのサブシェルで発火し、展開したファイルを即座に削除してしまう。
detect_playbook_dir() {
  local source_hint="$1"
  local tmp_root="${2:-}"
  local archive_file extract_dir found candidate

  if [[ -n "$source_hint" ]]; then
    if [[ "$source_hint" =~ ^https?:// ]]; then
      require_cmd curl
      require_cmd tar
      [[ -n "$tmp_root" ]] || {
        echo "error: internal: scratch dir not provided for URL source" >&2
        exit 1
      }
      archive_file="$tmp_root/playbook.tar.gz"
      # ダウンロードした tarball と展開結果を混ぜない。混ぜると展開直下の
      # ファイル数判定に playbook.tar.gz が混入し、ルート判定を誤る。
      extract_dir="$tmp_root/extract"
      mkdir -p "$extract_dir"
      # curl / tar の失敗は明示的に検査する。この関数は
      # PLAYBOOK_DIR="$(detect_playbook_dir ...)" の代入コマンド置換で呼ばれ、
      # 代入 RHS のコマンド置換では set -e が発火しない（bash の既知の挙動）。
      # 検査を省くと 404 等の取得失敗でも後続が進み、ファイルを書いてから遅れて
      # 失敗する（README のアトミック配置の約束が破れる）。
      if ! curl -fsSL "$source_hint" -o "$archive_file"; then
        echo "error: failed to download playbook archive: $source_hint" >&2
        if [[ -n "$PLAYBOOK_VERSION" ]]; then
          echo "       指定した --playbook-version '$PLAYBOOK_VERSION' のタグが存在するか確認してください（'v' 接頭辞が要る場合があります。例: v0.1.1）。" >&2
        fi
        exit 1
      fi
      if ! tar -xzf "$archive_file" -C "$extract_dir" 2>/dev/null; then
        echo "error: failed to extract playbook archive (not a valid .tar.gz?): $source_hint" >&2
        exit 1
      fi
      found="$(resolve_playbook_root "$extract_dir")"
      [[ -n "$found" ]] || {
        echo "error: no playbook directory found in archive: $source_hint" >&2
        exit 1
      }
      printf '%s' "$found"
      return
    fi

    if [[ -d "$source_hint" ]]; then
      printf '%s' "$(resolve_playbook_root "$source_hint")"
      return
    fi

    echo "error: --playbook-from not found: $source_hint" >&2
    exit 1
  fi

  for candidate in \
    "$SCRIPT_DIR/../../.ai-playbook" \
    "$SCRIPT_DIR/../../../.ai-playbook"; do
    if [[ -d "$candidate" ]]; then
      printf '%s' "$candidate"
      return
    fi
  done

  printf ''
}

apply_file_with_policy() {
  local src="$1" dest="$2" answer prev_mode

  if [[ "$UPGRADE" == "true" ]]; then
    upgrade_apply_file "$dest" "$src"
    return 0
  fi

  dcb_guard_parent "$dest"
  mkdir -p "$(dirname "$dest")"

  if [[ ! -e "$dest" && ! -L "$dest" ]]; then
    # 取得元は mktemp 由来（0600）。新規作成するファイルは他と同様に読めるようにする。
    dcb_install_file "$src" "$dest" 644
    echo "write: $dest"
    return 0
  fi

  # シンボリックリンク（切れたものを含む）は「既存のファイル」として扱い、たどらない。
  # 置き換えるときはリンク自体を消してから書く（リンク先は触らない）。モードはリンク先
  # のものを引き継がず、新規と同じ 644 にする。
  if [[ -L "$dest" ]]; then
    prev_mode=644
  else
    # 既存ファイルを上書きする場合は、そのモードを変えてはならない。
    prev_mode="$(file_mode_octal "$dest")"
    prev_mode="${prev_mode:-644}"
  fi

  case "$PLAYBOOK_CONFLICT_POLICY" in
    skip)
      echo "skip (exists): $dest"
      SKIPPED_DESTS="${SKIPPED_DESTS}${dest}"$'\n'
      ;;
    overwrite)
      dcb_install_file "$src" "$dest" "$prev_mode"
      echo "write: $dest (overwrite)"
      ;;
    prompt)
      read -r -p "File exists: $dest. Overwrite? [y/N]: " answer
      if [[ "$answer" == "y" || "$answer" == "Y" ]]; then
        dcb_install_file "$src" "$dest" "$prev_mode"
        echo "write: $dest (overwrite)"
      else
        echo "skip (declined): $dest"
        SKIPPED_DESTS="${SKIPPED_DESTS}${dest}"$'\n'
      fi
      ;;
  esac
}

# 入口ファイルとレビュースクリプトの雛形は、規範パッケージが持つ。
# DCB は配置するだけで内容を持たない。内容を持つと正本が 2 つになり、規範側の
# 変更に追随できずにずれる。
#
# 雛形の有無は、書き込みの前に resolve_playbook_source_or_die が required_playbook_templates
# の一覧で確かめ済みである。ここで呼ばれた名前が一覧に無いのは、一覧の写し漏れ（名前か
# 条件のずれ）なので、雛形の有無にかかわらず内部の誤りとして止める。黙って通すと、
# 雛形の欠けた古い規範で「書き込んでから止まる」中途半端な状態に戻るため。既存の試験は
# 構成ごとに生成を回すので、ずれはその構成の生成で必ず落ちる。
require_playbook_template() {
  local name="$1" path listed=0 n
  while IFS= read -r n; do
    [[ "$n" == "$name" ]] && { listed=1; break; }
  done < <(required_playbook_templates)
  if [[ "$listed" -ne 1 ]]; then
    echo "error: internal: templates/$name is not in required_playbook_templates for this configuration." >&2
    echo "       required_playbook_templates と require_playbook_template の呼び出しが食い違っています（DCB の不具合）。" >&2
    exit 1
  fi
  path="$PLAYBOOK_DIR/templates/$name"
  [[ -f "$path" ]] || {
    report_missing_playbook_templates "$name"
    exit 1
  }
  printf '%s' "$path"
}

# 規範パッケージに欠けている雛形を報告する（引数は templates/ からの名前）。
# 書き込み前の確認と require_playbook_template の両方が使い、文言を 1 か所に保つ。
report_missing_playbook_templates() {
  local name
  for name in "$@"; do
    echo "error: template not found in rules source: templates/$name" >&2
  done
  echo "       規範パッケージがこの版に必要な雛形を持っていません。新しい規範の版を指定してください（--playbook-version / --playbook-from）。" >&2
}

# この構成が規範パッケージから取り込む雛形の一覧（templates/ からの名前）。
# resolve_playbook_source_or_die が、どのファイルも書き込む前にすべての存在を確かめる。
#
# require_playbook_template は書き込みの途中（install_playbook_rules のあと）で呼ばれる
# ため、それだけに頼ると、雛形の無い古い規範を指定したときに DCB 自身のテンプレートと
# 規範を書いたあとで停止し、生成物と .devcontainer/ORIGIN が食い違った中途半端な状態が
# 残る（--upgrade に古い --playbook-version を渡したときに実測）。新しい版が必須の雛形を
# 足すたびに踏む経路なので、書き込みの前に一括で確かめる。--dry-run も同じ確認を
# 通るので、雛形の欠けた規範では計画を出す前に止まる（実行すれば必ず止まる計画を
# 出しても役に立たないため）。
#
# この一覧は、下の require_playbook_template の呼び出しの写しである。写し漏れは
# packages/devcontainer-bootstrap/tests/test-playbook-template-preflight.sh が呼び出しと照合して落とす（規範 12 章「一覧の複製は
# 機械照合で担保する」）。
required_playbook_templates() {
  printf '%s\n' \
    'project-ai-rules.md' \
    'entry.md' \
    'second-opinion-review.sh' \
    'second-opinion-schema.json' \
    'second-opinion-repro-schema.json' \
    'second-opinion-record.sh' \
    'second-opinion-gate-exempt.sh' \
    'second-opinion-gate.yml'
  if has_with copilot-review; then
    printf '%s\n' \
      'copilot-review.yml' \
      'review-gate.yml' \
      'review-usable.sh' \
      'check-review-usable.sh'
  fi
  if has_with claude; then
    printf '%s\n' \
      'claude-skill-intake.md' \
      'claude-skill-land.md' \
      'claude-skill-peers.md' \
      'claude-agent-explorer.md' \
      'claude-agent-implementer.md'
  fi
}

# どのファイルも書き込む前に一度だけ解決し、不正なソースは副作用なしで失敗させる。
# コマンド置換の中ではなく必ずメインシェルから呼ぶことで、後始末の trap が
# 展開ファイルをまだ必要とするプロセス自身に属するようにする。
resolve_playbook_source_or_die() {
  if [[ "$PLAYBOOK_FROM" =~ ^https?:// ]]; then
    PLAYBOOK_TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/dcb-playbook.XXXXXX")"
    trap 'rm -rf "$PLAYBOOK_TMP_ROOT"' EXIT
  fi

  # detect_playbook_dir の失敗（curl/tar 失敗・ソース不在）を、書き込み前に確実に
  # 捕捉する。`if ! var="$(...)"` は代入 RHS のコマンド置換の終了コードを見るため、
  # set -e が発火しない代入でも取りこぼさない。具体的な理由は detect 側が stderr へ出す。
  if ! PLAYBOOK_DIR="$(detect_playbook_dir "$PLAYBOOK_FROM" "$PLAYBOOK_TMP_ROOT")"; then
    exit 1
  fi
  if [[ -z "$PLAYBOOK_DIR" ]]; then
    echo "error: playbook source not found. specify --playbook-from <path|url> or --playbook-version <tag>." >&2
    exit 1
  fi
  # 取得できても規範（*.md）が 0 件なら、ファイルを書く前に失敗させる。
  # install_playbook_rules も同種の検査を持つが、そちらは書き込み後に走るため、
  # アトミック配置の約束（取得元が解決できなければ 1 つも書かない）をここで守る。
  # `| grep -q .` にはしない。grep -q は最初のマッチで終了してパイプを閉じ、まだ
  # 書き込み中の find が SIGPIPE で死ぬ。pipefail 下ではパイプライン全体が 141 に
  # なり、**grep が実際にはマッチしているのに** 0 件と判定される。macOS で
  # `--playbook-version` が必ず失敗する原因がこれだった（PIPESTATUS=141 0 を実測）。
  if [[ -z "$(find "$PLAYBOOK_DIR" -type f -name '*.md' -print -quit 2>/dev/null)" ]]; then
    echo "error: no rule files found in playbook source: ${PLAYBOOK_FROM:-<adjacent checkout>}" >&2
    exit 1
  fi
  # この構成に必要な雛形が揃っているかも、書き込みの前に確かめる（上の
  # required_playbook_templates の説明）。欠けているものはまとめて報告する。
  local name
  local -a missing=()
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    [[ -f "$PLAYBOOK_DIR/templates/$name" ]] || missing+=("$name")
  done < <(required_playbook_templates)
  if [[ "${#missing[@]}" -gt 0 ]]; then
    report_missing_playbook_templates "${missing[@]}"
    echo "       何も書き込んでいません。" >&2
    exit 1
  fi
  # 規則の生成に使う正本の印が正しいかと、規則を置けるかも、書き込みの前に確かめる
  # （印の誤りで、規範を書いたあとに生成だけ止まる状態を作らない）。
  claude_rules_load
}

# --with-claude のとき、共通規範（shared-ai-rules.md）を Claude Code 用の規則に分けて
# 生成し、CLAUDE.md からは全文の取り込みを外す構成にするか。規範が次の 2 つを持つときだけ
# 真にする（持たない古い規範では従来どおり、全文を CLAUDE.md から取り込む。この機能の
# ために、要求する規範の版を上げない）。
#   - 正本 shared-ai-rules.md
#   - 取り込みを project-ai-rules.md だけにした雛形 templates/claude-entry-imports-rules.md
# 生成を行う条件（規範を配置する構成の --with-claude）と、CLAUDE.md を組み立てる条件を
# 同じ判定にする。片方だけ真だと、全文の取り込みが外れたのに規則が無い（規範が載らない）、
# または規則があるのに全文も載る（二重）状態になる。
#
# さらに、DCB が作っていない既存のファイルが規則の置き先にあって規則を置けない
# （CLAUDE_RULES_CONFLICT が空でない）ときも偽にする。規則を置けないのに CLAUDE.md だけ
# 全文の取り込みを外すと、常時の部分が載らなくなるため、その場合は規則を置かず、CLAUDE.md も
# 従来の雛形のままにする（警告は claude_rules_load が出す）。
claude_rules_enabled() {
  should_install_playbook || return 1
  has_with claude || return 1
  [[ -z "$CLAUDE_RULES_CONFLICT" ]] || return 1
  [[ -f "$PLAYBOOK_DIR/$CLAUDE_RULES_SOURCE_NAME" && -f "$PLAYBOOK_DIR/templates/claude-entry-imports-rules.md" ]]
}

# 生成する規則のファイル名（改行区切り）と、置けない既存ファイルの相対パス（改行区切り）を、
# 書き込みの前に 1 回だけ求めて変数に持つ。claude_rules_rel_paths などが何度も呼ばれても、
# 正本を読み直さない。resolve_playbook_source_or_die が呼ぶ。印の誤りがあれば、何も書かずに止める。
#
# 置けない既存ファイル: 置き先に既にあり、DCB が生成した中身ではないもの。
#   - 新しく生成するとき: 中身が、これから生成する中身と違い、ORIGIN に hash: の記録も無い
#     （衝突の扱い skip / overwrite / prompt のどれでも同じ。同じ中身なら、再実行で何も変わらない
#     ので衝突としない）。
#   - --upgrade: ORIGIN に hash: の記録が無い（DCB が作っていない。置こうとしても .dcb-new になる）。
CLAUDE_RULES_NAMES=""
CLAUDE_RULES_CONFLICT=""
claude_rules_load() {
  local src="$PLAYBOOK_DIR/$CLAUDE_RULES_SOURCE_NAME" tmp name rel dest origin
  CLAUDE_RULES_NAMES=""
  CLAUDE_RULES_CONFLICT=""
  should_install_playbook || return 0
  has_with claude || return 0
  [[ -f "$src" && -f "$PLAYBOOK_DIR/templates/claude-entry-imports-rules.md" ]] || return 0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/dcb-claude-rules-check.XXXXXX")" || {
    echo "error: 一時ディレクトリを作れません（Claude Code 用の規則の検査）。" >&2
    exit 1
  }
  if ! CLAUDE_RULES_NAMES="$(dcb_render_claude_rules "$src" "$tmp")"; then
    rm -rf "$tmp"
    echo "       正本 $CLAUDE_RULES_SOURCE_NAME の claude-rules の印を直してください。何も書き込んでいません。" >&2
    exit 1
  fi
  origin="$OUTPUT_DIR/$ORIGIN_REL_PATH"
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    rel=".claude/rules/$name"
    dest="$OUTPUT_DIR/$rel"
    [[ -e "$dest" || -L "$dest" ]] || continue
    if [[ "$UPGRADE" == "true" ]]; then
      [[ -n "$(dcb_origin_get "$origin" "hash:$rel" 2>/dev/null || true)" ]] && continue
    else
      # 衝突の扱い（skip / overwrite / prompt）には依らない。overwrite でも prompt でも、DCB が
      # 作っていない規則を巻き込むと、規則だけ置かれない（断られる）ことが起きうるため、
      # 同じに扱う。DCB が作った記録があれば衝突としない。
      [[ -n "$(dcb_origin_get "$origin" "hash:$rel" 2>/dev/null || true)" ]] && continue
      [[ ! -L "$dest" ]] && diff -q "$tmp/$name" "$dest" >/dev/null 2>&1 && continue
    fi
    CLAUDE_RULES_CONFLICT="$CLAUDE_RULES_CONFLICT$rel"$'\n'
  done <<< "$CLAUDE_RULES_NAMES"
  rm -rf "$tmp"
  if [[ -n "$CLAUDE_RULES_CONFLICT" ]]; then
    echo "warning: DCB が作っていない既存のファイルがあるため、Claude Code 用の規則（.claude/rules/ai-playbook*.md）を置きません。CLAUDE.md も共通規範の全文を取り込む従来の形のままにします（規則だけ置かないと、常時の部分が載らなくなるため）。" >&2
    while IFS= read -r rel; do
      [[ -z "$rel" ]] || echo "  $rel" >&2
    done <<< "$CLAUDE_RULES_CONFLICT"
    echo "         規則を使うには、これらのファイルを移すか消してから、もう一度実行してください。" >&2
  fi
}

# 生成する規則の相対パス（出力先から）。正本の印で決まるため、規範の版で増減する。
# dry-run の計画表示・由来記録・--upgrade の突き合わせが、playbook_installed_rel_paths
# 経由でこの一覧を共通の抽出元として使う。
claude_rules_rel_paths() {
  local f
  claude_rules_enabled || return 0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    printf '.claude/rules/%s\n' "$f"
  done <<< "$CLAUDE_RULES_NAMES"
}

# install_playbook_rules が .ai-playbook/** 以外に配置する相対パスの一覧
# （規範を配置する構成でのみ意味を持つ）。dry-run の計画表示（下記メイン処理）と
# write_origin_record の由来記録が、この一覧を共通の抽出元として使う。
#
# 以前は由来記録がこの一覧を持たず、template_rel_paths /
# conditional_template_rel_paths（DCB 自身のテンプレート）しか記録していなかった。
# この票の動機だったファイル（利用プロジェクトで見つかった「review-gate.yml が
# 旧版」「second-opinion-review.sh に上流のバグ修正が未反映」）は、まさにこの
# 一覧が挙げる規範経由の出力であり、記録に無いため doctor.sh が診断できなかった
# （実測）。
#
# .ai-playbook/** 配下（規範ファイル本体・VERSION）はここに含めない。そちらは
# playbook_rules_rel_paths が挙げ、由来記録は両方を記録する。
playbook_installed_rel_paths() {
  if should_install_playbook; then
    printf '%s\n' \
      '.github/project-ai-rules.md' \
      'CLAUDE.md' \
      'AGENTS.md' \
      '.github/copilot-instructions.md' \
      'scripts/second-opinion-review.sh' \
      'scripts/second-opinion-schema.json' \
      'scripts/second-opinion-repro-schema.json' \
      'scripts/second-opinion-record.sh' \
      'scripts/second-opinion-gate-exempt.sh' \
      '.github/workflows/second-opinion-gate.yml'
    if has_with copilot-review; then
      printf '%s\n' \
        '.github/workflows/copilot-review.yml' \
        '.github/workflows/review-gate.yml' \
        'scripts/review-usable.sh' \
        'scripts/check-review-usable.sh'
    fi
    if has_with claude; then
      printf '%s\n' \
        '.claude/skills/intake/SKILL.md' \
        '.claude/skills/land/SKILL.md' \
        '.claude/skills/peers/SKILL.md' \
        '.claude/agents/explorer.md' \
        '.claude/agents/implementer.md'
      claude_rules_rel_paths
    fi
  fi
}

# クロスモデル二段ゲートの第二意見レビュアー。規範はルールパッケージ側
# （review-workflow.md）にあり、これはその実行側にあたる。
install_playbook_rules() {
  local common_dir="$PLAYBOOK_DIR" rel dest tmp count=0

  echo "[bootstrap] shared AI rules from: $common_dir"

  # 配布ルート直下の README.md / CHANGELOG.md はパッケージ自身の説明と変更履歴で
  # あり、利用者が取り込む規範ではない。フラット化で規範と同階層に並ぶため、
  # 明示的に除外する。
  while IFS= read -r src; do
    [[ -n "$src" ]] || continue
    rel="${src#"$common_dir"/}"
    [[ "$rel" == "README.md" || "$rel" == "CHANGELOG.md" ]] && continue
    dest="$OUTPUT_DIR/$PLAYBOOK_REL_ROOT/$rel"
    apply_file_with_policy "$src" "$dest"
    count=$((count + 1))
  done < <(find "$common_dir" -type f -name '*.md' | sort)

  # ルールを 1 件も配置していないのに成功を報告すると、入口ファイルが存在しない
  # ファイルを指したままになる。静かな no-op ではなく失敗として扱う。
  if [[ "$count" -eq 0 ]]; then
    echo "error: no rule files found under $common_dir" >&2
    exit 1
  fi
  echo "[bootstrap] shared AI rules: $count file(s)"

  # 雛形は規範パッケージから取る。DCB はどこへ置くかだけを決める。
  local tpl
  tpl="$(require_playbook_template project-ai-rules.md)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/.github/project-ai-rules.md"

  # 入口ファイルは実行環境ごとに 1 つ。雛形は 1 つ（entry.md）。
  #
  # **CLAUDE.md にだけ、規範を全文取り込む節を足す**（#441）。entry.md は規範を
  # パスで挙げるだけなので、エージェントが自分から読みにいかない限り規範は文脈に
  # 載らない（利用側で、ツールを使わせない問いに規範の中身を答えられなかった）。
  # 取り込みの節（Claude Code の `@パス`）も規範パッケージの雛形
  # claude-entry-imports.md が持ち、DCB は entry.md の後ろへつなげるだけにする
  # （取り込む先のファイル名を DCB が知らない。規範側の再編で黙って壊れない）。
  # AGENTS.md / copilot-instructions.md には取り込みの構文が無いので足さない。
  #
  # 雛形が無い古い規範（v0.8.0 より前）では、取り込みの節なしで従来どおり置き、
  # 案内だけを出す（この雛形のために要求する規範の版を上げない）。
  tpl="$(require_playbook_template entry.md)"
  local imports="$PLAYBOOK_DIR/templates/claude-entry-imports.md" claude_entry
  # --with-claude で規則へ分けるときは、共通規範の全文の取り込みを外した雛形に替える
  # （全文の取り込みを残すと、規則と二重に載る）。--with-claude なしは従来のまま。
  if claude_rules_enabled; then
    imports="$PLAYBOOK_DIR/templates/claude-entry-imports-rules.md"
  fi
  if [[ -f "$imports" ]]; then
    claude_entry="$(mktemp "${TMPDIR:-/tmp}/dcb-claude-entry.XXXXXX")" || {
      echo "error: 一時ファイルを作れません（CLAUDE.md の組み立て）。" >&2
      exit 1
    }
    cat "$tpl" "$imports" > "$claude_entry"
    apply_file_with_policy "$claude_entry" "$OUTPUT_DIR/CLAUDE.md"
    rm -f "$claude_entry"
  else
    echo "note: 規範に templates/claude-entry-imports.md が無いため、CLAUDE.md に規範の取り込みの節を足しません（ai-playbook v0.8.0 以降で足します）。" >&2
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/CLAUDE.md"
  fi
  # 規則を置くのに、CLAUDE.md が共通規範の全文を取り込んだままのとき（既存の CLAUDE.md を
  # 温存した、または --upgrade で手を入れた CLAUDE.md の隣に .dcb-new を置いた）は、全文と規則が
  # 二重に載る。知らせる。
  if claude_rules_enabled && [[ "$DRY_RUN" != "true" && -f "$OUTPUT_DIR/CLAUDE.md" ]] \
     && grep -x -F -- "@$PLAYBOOK_REL_ROOT/$CLAUDE_RULES_SOURCE_NAME" "$OUTPUT_DIR/CLAUDE.md" >/dev/null; then
    echo "warning: $OUTPUT_DIR/CLAUDE.md が共通規範の全文を取り込んだままです。Claude Code 用の規則（.claude/rules/ai-playbook*.md）と二重に載ります。CLAUDE.md の @$PLAYBOOK_REL_ROOT/$CLAUDE_RULES_SOURCE_NAME の行を外してください（新しい版は CLAUDE.md.dcb-new に置かれることがあります）。" >&2
  fi
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/AGENTS.md"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/.github/copilot-instructions.md"

  tpl="$(require_playbook_template second-opinion-review.sh)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/second-opinion-review.sh"
  if [[ -f "$OUTPUT_DIR/scripts/second-opinion-review.sh" ]]; then
    dcb_chmod_exec "$OUTPUT_DIR/scripts/second-opinion-review.sh"
  fi

  # JSON スキーマ方式で判定するエンジン（antigravity / codex）が読む回答の形。
  # second-opinion-review.sh と対で配置する——片方だけ置くと、スキーマを探して
  # 落ちる経路だけが残る。実行属性は不要（JSON であり実行対象ではない）。
  tpl="$(require_playbook_template second-opinion-schema.json)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/second-opinion-schema.json"

  # 再現の段階（codex のときだけ）が読む回答の形。second-opinion-review.sh と対で配置する。
  # 片方だけ置くと、再現の段階が「スキーマが見つかりません」で飛ばされる経路だけが残る。
  tpl="$(require_playbook_template second-opinion-repro-schema.json)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/second-opinion-repro-schema.json"

  # 第二意見を配置するときは、回したことの記録と、回し忘れを確認する側もあわせて
  # 配置する。片方だけ置くと「第二意見はあるが、回したか誰も確かめていない」状態が
  # 復活する（規範: review-workflow.md「要求されたことを別の契機で確認する」）。
  # --with-copilot-review のような選択制のフラグには掛けない。second-opinion-review.sh
  # 自体が常に配置される実行体であるのと同じ扱いにする。
  tpl="$(require_playbook_template second-opinion-record.sh)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/second-opinion-record.sh"
  if [[ -f "$OUTPUT_DIR/scripts/second-opinion-record.sh" ]]; then
    dcb_chmod_exec "$OUTPUT_DIR/scripts/second-opinion-record.sh"
  fi

  tpl="$(require_playbook_template second-opinion-gate-exempt.sh)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/second-opinion-gate-exempt.sh"
  if [[ -f "$OUTPUT_DIR/scripts/second-opinion-gate-exempt.sh" ]]; then
    dcb_chmod_exec "$OUTPUT_DIR/scripts/second-opinion-gate-exempt.sh"
  fi

  tpl="$(require_playbook_template second-opinion-gate.yml)"
  apply_file_with_policy "$tpl" "$OUTPUT_DIR/.github/workflows/second-opinion-gate.yml"

  # リモート最終ゲートの雛形は、その機構を明示選択した場合のみ配置する。
  # 規範（review-workflow.md）はベンダー中立で「1 回に限定される機構なら自動でよい」
  # とだけ述べ、具体機構は選択時に雛形として置く分離を守る。
  #
  # 判定は --with-copilot ではなく --with-copilot-review で行う。前者はローカルの
  # 開発ツール（CLI・拡張・永続 volume）を配線するフラグで、リモートのレビュー機構
  # とは効く場所が違う。1 つのフラグで両方を制御すると、リモートのゲートだけを
  # 使う構成が機構で表現できない（issue #230）。
  #
  # 雛形は 2 本で 1 組。copilot-review.yml が要求し、review-gate.yml が要求された
  # ことを別の契機（PR 更新・手動実行）から確認する。要求側の契機は届かないことが
  # あり、届かなければ最終ゲートが黙って抜けるため、確認側だけを落として配置する
  # 選択肢は持たせない（規範 review-workflow.md「要求されたことを別の契機で確認する」）。
  #
  # 確認側は「要求されたか」に加え「読まれたか」も見る。判定は review-gate.yml へ
  # 書き写さず、scripts/review-usable.sh に持たせてある。あわせて配置する
  # scripts/check-review-usable.sh は、その判定を手元と CI の両方で機械的に確かめる
  # ための表駆動の自己検査で、判定と同じ理由（GitHub 上でしか動かない .yml へ埋めると
  # 受け入れ条件を確かめる手段が無くなる）で分けて置く。
  if has_with copilot-review; then
    tpl="$(require_playbook_template copilot-review.yml)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.github/workflows/copilot-review.yml"
    tpl="$(require_playbook_template review-gate.yml)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.github/workflows/review-gate.yml"

    tpl="$(require_playbook_template review-usable.sh)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/review-usable.sh"
    if [[ -f "$OUTPUT_DIR/scripts/review-usable.sh" ]]; then
      dcb_chmod_exec "$OUTPUT_DIR/scripts/review-usable.sh"
    fi

    tpl="$(require_playbook_template check-review-usable.sh)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/scripts/check-review-usable.sh"
    if [[ -f "$OUTPUT_DIR/scripts/check-review-usable.sh" ]]; then
      dcb_chmod_exec "$OUTPUT_DIR/scripts/check-review-usable.sh"
    fi
  fi

  # Claude Code 向け intake 起点スキル。--with-claude を選んだときだけ配置する
  # （選ばなければ .claude/ を作らない）。雛形は規範パッケージが持ち、DCB は置き先
  # だけを決める。Claude Code の機構がスキル定義ファイル名を SKILL.md に固定するため、
  # lower-kebab-case の雛形名から改名して配置する（shared-ai-rules.md 8 章の例外）。
  if has_with claude; then
    tpl="$(require_playbook_template claude-skill-intake.md)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.claude/skills/intake/SKILL.md"

    # land（PR 確認・マージ）起点スキル。intake と同じ経路（require_playbook_template
    # → apply_file_with_policy）で配る。マージ直前の確認そのものは
    # scripts/confirm-merge-hook.sh（conditional_template_rel_paths 側で配線済み）が
    # 機構として保証し、このスキルは判定手順を持つだけである。
    tpl="$(require_playbook_template claude-skill-land.md)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.claude/skills/land/SKILL.md"

    # peers（ほかのセッションの一覧・宛先の解決・送信・一斉送信）の呼び出し口。
    # 一覧と解決そのものは scripts/session-peers.sh（conditional_template_rel_paths 側で
    # 配る）が担い、このスキルは手順と署名の付け方を持つだけである。
    tpl="$(require_playbook_template claude-skill-peers.md)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.claude/skills/peers/SKILL.md"

    # 委譲先の model / tools を frontmatter で固定するエージェント定義。同じく
    # --with-claude のときだけ置く。指示文で「haiku を使う」と書いても迂回できるが、
    # frontmatter は実行環境が読む機構なので迂回できない（規範 12 章）。
    #
    # 判定の導線は規範の共通層（shared-ai-rules.md 13 章「実装委譲パターン」）が持つ。
    # 定義だけを配ると、判定から到達できない役割が生成先へ残る。
    tpl="$(require_playbook_template claude-agent-explorer.md)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.claude/agents/explorer.md"
    tpl="$(require_playbook_template claude-agent-implementer.md)"
    apply_file_with_policy "$tpl" "$OUTPUT_DIR/.claude/agents/implementer.md"
  fi

  # 共通規範を、常に効かせる部分と要る場面で載る部分の規則に分けて置く。生成の仕方と
  # 行の扱いは dcb_claude_rules_awk の説明のとおり。置き方はほかの .claude/ の生成物と同じ
  # （apply_file_with_policy）なので、既存の同名ファイルは上書きせず、--upgrade では手を
  # 入れていなければ作り直し、入れていれば .dcb-new を置く。
  if claude_rules_enabled; then
    local rules_tmp rule_file
    rules_tmp="$(mktemp -d "${TMPDIR:-/tmp}/dcb-claude-rules.XXXXXX")" || {
      echo "error: 一時ディレクトリを作れません（Claude Code 用の規則の生成）。" >&2
      exit 1
    }
    if ! dcb_render_claude_rules "$PLAYBOOK_DIR/$CLAUDE_RULES_SOURCE_NAME" "$rules_tmp" >/dev/null; then
      rm -rf "$rules_tmp"
      echo "error: Claude Code 用の規則を生成できませんでした。" >&2
      exit 1
    fi
    for rule_file in "$rules_tmp"/*.md; do
      apply_file_with_policy "$rule_file" "$OUTPUT_DIR/.claude/rules/$(basename "$rule_file")"
    done
    rm -rf "$rules_tmp"
  fi

  # 導入した規範のソースを on-disk に記録する。これがないと、生成後の環境から
  # 「どのバージョンの playbook を取り込んだか」を証跡で照合できない
  # （自己診断の F-7）。--playbook-version 指定時はそのタグを、ローカル/URL を
  # 直接指定した場合は解決したソースを残す。
  write_playbook_version_file
}

# .ai-playbook/VERSION を生成する。version はタグが分かる場合のみ、source は
# 常に解決済みソースを記録する。機械可読な key=value 形式にする。
write_playbook_version_file() {
  local dest="$OUTPUT_DIR/$PLAYBOOK_REL_ROOT/VERSION" tmp
  local ver="${PLAYBOOK_VERSION:-(unspecified)}"
  if [[ "$UPGRADE" == "true" && "$DRY_RUN" == "true" ]]; then
    # 何も書かない: 一時ファイルを作らず、中身をパイプでハッシュへ流す。
    local h
    h="$( {
      echo "# devcontainer-bootstrap が記録した ai-playbook のソース情報。"
      echo "# version は --playbook-version 指定時のタグ。未指定なら (unspecified)。"
      echo "version=$ver"
      echo "source=${PLAYBOOK_FROM:-<adjacent checkout>}"
    } | dcb_file_sha256 /dev/stdin)"
    upgrade_apply_file "$dest" "" "$h"
    return 0
  fi
  tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-playbook-version.XXXXXX")"
  {
    echo "# devcontainer-bootstrap が記録した ai-playbook のソース情報。"
    echo "# version は --playbook-version 指定時のタグ。未指定なら (unspecified)。"
    echo "version=$ver"
    echo "source=${PLAYBOOK_FROM:-<adjacent checkout>}"
  } > "$tmp"
  # 規範ファイルと同じ衝突ポリシー（skip/overwrite/prompt）に従わせる。既存を skip
  # した規範を更新していないのに VERSION だけ無条件上書きすると、記録が実際の
  # on-disk 規範とずれて出所が嘘になる。専用分岐を持たず既存機構を再利用する。
  apply_file_with_policy "$tmp" "$dest"
  rm -f "$tmp"
}

# ── --upgrade の振り分け ────────────────────────────────────────────────────
#
# 新しい版の中身（ファイル）と現物と ORIGIN の記録を突き合わせ、ファイルごとに振り分ける。
# write_file（DCB 自身のテンプレート）と apply_file_with_policy（規範経由のファイル）の
# 両方から呼ぶ共通の入口。--dry-run のときは計画を出すだけで何も書かない。
#
#   現物が無い                                  -> 生成する（新しい版で増えた分・消えた分）
#   現物 = 新しい版                             -> 更新済み（手を入れていても、同じ内容なら）
#   現物 = 記録したハッシュ（手を入れていない） -> 新しい版で更新する（モードは変えない）
#   新しい版 = 記録 かつ 現物 = accepted（手を入れ、取り込み済みにした）
#                                               -> 雛形が変わっていないので、温存して報告するだけ
#                                               （.dcb-new は置かず、残っている古い .dcb-new も消さない）
#   上記以外（手を入れた。記録が無い現物も含む）-> 上書きせず <path>.dcb-new を置く
#
# 記録が無いのに現物がある場合は「手を入れた」扱いにする。由来が分からない現物を
# 上書きすると、利用側の改善を黙って消しうるため、安全側（温存 + .dcb-new）へ倒す。
# どの場合も、ORIGIN へ書くのは新しい版のハッシュ（UPGRADE_HASHES）。温存したファイルにも
# 新しい版のハッシュを記録するので、次の --upgrade でも「記録と現物が違う = 手を入れた」
# として温存され、doctor は「生成時から変わった」と報告する。.dcb-new が取り込み待ちの印。
# 書き込み先の親ディレクトリ（実体）が出力先（実体）の中にあるか。シンボリックリンクの
# ディレクトリ経由で出力先の外へ書かないための検査。親がまだ無いときは、存在する最も
# 近い祖先で判定する（mkdir -p はその先を作るだけで、祖先を越えない）。
upgrade_parent_inside_output() {
  local d root real
  # 出力先がまだ無ければ、その配下には書き込み先の親も存在せず、たどるリンクも無い
  # （mkdir -p が出力先ごと新規に作る）。
  [[ -d "$OUTPUT_DIR" ]] || return 0
  d="$(dirname "$1")"
  while [[ ! -d "$d" ]]; do d="$(dirname "$d")"; done
  real="$(cd -P "$d" 2>/dev/null && pwd -P)" || return 1
  root="$(cd -P "$OUTPUT_DIR" 2>/dev/null && pwd -P)" || return 1
  [[ "$real" == "$root" || "$real" == "$root"/* ]]
}

# 従来の経路（--upgrade を付けない再実行・--force・規範の配置）の書き込み先の検査。
# 親ディレクトリの実体が出力先の外なら、何も書かずに止める（--upgrade の経路と同じ判定）。
dcb_guard_parent() {
  if ! upgrade_parent_inside_output "$1"; then
    echo "error: $1 の親ディレクトリが出力先の外を指しています（シンボリックリンク）。書き込まずに止めます。" >&2
    exit 1
  fi
}

# 本物のディレクトリが書き込み先に居座っているときは、何も書かずに止める。
# ディレクトリを指すリンクは対象外（dcb_place_file がリンク自体を置き換える）。
dcb_refuse_dir_dest() {
  if [[ -d "$1" && ! -L "$1" ]]; then
    echo "error: $1 はディレクトリです。書き込まずに止めます。" >&2
    exit 1
  fi
}

# 一時ファイル tmp を dest へ mv で置く（生成先を書く経路の共通の出口）。
# dest がシンボリックリンクなら、指す先がファイルでもディレクトリでも、先にリンク自体を
# 消す。mv はディレクトリを指すリンクを置き換えず、その中へ移してしまうため。
# 消してから mv するまでのあいだにリンクを置き直された場合（同時に書き換える相手がいる
# ときだけ起きる）に備え、mv のあとで dest が通常ファイルであることを確かめる。そうで
# なければ、リンク先へ入った一時ファイルを消してエラーにする（リンク先の既存の中身は
# 触らない。mv -T は BSD に無いので使わない）。
dcb_place_file() { # tmp dest
  local tmp="$1" dest="$2"
  dcb_refuse_dir_dest "$dest"
  [[ -L "$dest" ]] && rm -f "$dest"
  mv -f "$tmp" "$dest"
  if [[ -L "$dest" || ! -f "$dest" ]]; then
    [[ -d "$dest" ]] && rm -f "$dest/$(basename "$tmp")"
    echo "error: $dest が書き込み中にリンクへ置き換えられました。止めます。" >&2
    exit 1
  fi
}

# src を dest へ書く。通常ファイルか存在しない生成先は、従来どおり cp でその場に書く
# （親に書き込み権限が無くても、ファイル自体が書ければ成功する。ハードリンクの先にも
# 反映される）。シンボリックリンクのときだけ、リンク自体を消してから書く。
dcb_install_file() { # src dest mode
  dcb_refuse_dir_dest "$2"
  [[ -L "$2" ]] && rm -f "$2"
  cp "$1" "$2"
  chmod "$3" "$2"
}

# 今回書く予定のすべての生成先について、親ディレクトリの実体が出力先の中かを、
# 書き込みを始める前に検査する（途中まで書いてから止まらないようにする）。
dcb_precheck_destinations() {
  local rel
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    dcb_guard_parent "$OUTPUT_DIR/$rel"
  done <<EOF2
$(printf '%s\n' "$sorted_rels"
  printf '%s\n' "$ORIGIN_REL_PATH"
  [[ "$MANAGE_GITIGNORE" == "true" ]] && printf '%s\n' ".gitignore"
  if should_install_playbook; then
    playbook_installed_rel_paths
    playbook_rules_rel_paths
  fi
  # --upgrade --without-<名前> の削除候補も、削除の段より前に検査する。
  [[ "$UPGRADE" == "true" ]] && upgrade_off_rels)
EOF2
}

# 新しい版を中身だけ書く。open 時に既存ファイルがあれば失敗させる（noclobber）ので、
# リンクを張られた先へは書かない。
upgrade_write_new() {
  ( set -C; cat "$1" > "$2" )
}

# --baseline-from <dir> の同じ相対パスが、通常ファイルとして存在し、$2（現物のハッシュ）と
# 一致するかを返す。<dir> 側のリンク（途中のディレクトリを含む）はたどらず、一致しない扱い。
# <dir> は読むだけで書き込まない。
upgrade_baseline_matches() {
  local rel="$1" curh="$2" cur="$BASELINE_FROM" part rest
  [[ -n "$BASELINE_FROM" ]] || return 1
  rest="$rel"
  while [[ -n "$rest" ]]; do
    part="${rest%%/*}"
    if [[ "$rest" == */* ]]; then rest="${rest#*/}"; else rest=""; fi
    cur="$cur/$part"
    [[ ! -L "$cur" ]] || return 1
  done
  [[ -f "$cur" ]] || return 1
  [[ "$(dcb_file_sha256 "$cur")" == "$curh" ]]
}

# 既存の通常ファイル $2 を $1 の中身で置き換える。呼び出し側がシンボリックリンクと通常ファイル
# 以外を先に除いている。
#
# *.sh（走っているかもしれないスクリプト。update-check.sh --upgrade が自分自身を置き換える）は、
# 同じディレクトリの一時ファイルへ書き、モードを元に揃えて mv（rename）で差し替える。その場で
# 上書きすると、走っている bash が開いている同じ inode の中身が変わり、古いオフセットで新しい
# 中身を読み続けて壊れる（上流の issue 696）。rename なら走っている bash は古い inode を
# 読み続ける。代わりに所有者・グループ・ACL・ハードリンクを保てない。
# 親に書けない等で rename できないときは警告して、従来の上書きへ戻す。
# 限界:
#   - 上書きへ戻ったときは、実行中の古い版のスクリプトで元の不具合が起こりうる（親ディレクトリ
#     に書けず、ファイルには書けるときだけ。末尾の exit が残る防御）。
#   - mv の直前に置き換え先がディレクトリへのリンクに差し替わる競合は、dcb_place_file と同じく
#     mv の後の確かめ直しでしか検出しない。
# 中断: trap は mktemp より前に設定する（作ってから設定するまでの隙間で中断されても残さない）。
# INT / TERM は一時ファイルを消し、元の trap を戻してから exit 130 / 143 で終わる。シグナルの
# 送り直しはしない（呼び出し元が何もせず戻る trap を持っていても、置き換えが続かないように）。
# exit なので呼び出し元の EXIT の片づけは走るが、呼び出し元の INT / TERM の trap は走らない。
# 中断の要求に従って止まることを優先した。EXIT は消すだけで終了コードを変えない。
#
# *.sh 以外は従来どおり cat で中身だけ同じ場所へ差し替える（mv / cp だとモード・所有者・
# ハードリンクが変わりうるため）。
# 中身だけ同じ場所へ上書きする。失敗したらエラーを出して止める（従来は set -e で止まっていた）。
upgrade_overwrite_in_place() {
  if ! cat "$1" > "$2"; then
    echo "error: $2 へ書けません。止めます。" >&2
    exit 1
  fi
}

upgrade_replace_file() {
  local src="$1" dest="$2" mode tmp="" old_trap
  if [[ "$dest" != *.sh ]]; then
    upgrade_overwrite_in_place "$src" "$dest"
    return 0
  fi
  mode="$(file_mode_octal "$dest")"
  : "${mode:=755}"
  old_trap="$(trap -p EXIT INT TERM)"
  # 単引用符: $tmp と $old_trap は、trap が走る時点（この関数の中）の値で読む。
  trap 'rm -f -- "${tmp:-}"' EXIT
  trap 'rm -f -- "${tmp:-}"; trap - EXIT INT TERM; eval "${old_trap:-}"; exit 130' INT
  trap 'rm -f -- "${tmp:-}"; trap - EXIT INT TERM; eval "${old_trap:-}"; exit 143' TERM
  if tmp="$(mktemp "$dest.dcb-tmp.XXXXXX" 2>/dev/null)" \
    && cat "$src" > "$tmp" && chmod "$mode" "$tmp" && mv -f "$tmp" "$dest" 2>/dev/null; then
    trap - EXIT INT TERM
    [[ -z "$old_trap" ]] || eval "$old_trap"
    # mv のあいだに dest がリンクへ置き換えられていないかを確かめ直す（dcb_place_file と同じ）。
    if [[ -L "$dest" || ! -f "$dest" ]]; then
      echo "error: $dest が書き込み中にリンクへ置き換えられました。止めます。" >&2
      exit 1
    fi
    return 0
  fi
  rm -f -- "$tmp"
  trap - EXIT INT TERM
  [[ -z "$old_trap" ]] || eval "$old_trap"
  echo "warn: $dest を rename で置き換えられないため、その場で上書きします（走っている間に置き換わる場合の防御は、スクリプト末尾の exit だけになります）。" >&2
  upgrade_overwrite_in_place "$src" "$dest"
}

upgrade_apply_file() {
  local dest="$1" src="$2" rel newh curh rec acc mode verb baseline_match="false"
  rel="${dest#"$OUTPUT_DIR"/}"
  if ! upgrade_parent_inside_output "$dest"; then
    echo "error: $dest の親ディレクトリが出力先の外を指しています（シンボリックリンク）。書き込まずに止めます。" >&2
    exit 1
  fi
  # 3 番目の引数は --dry-run 専用: 新しい版の中身をファイルにせず（一時ファイルも
  # 書かない）、ハッシュだけを渡す。このとき src は空で、差分の要約は出せない。
  if [[ $# -ge 3 ]]; then
    newh="$3"
  else
    newh="$(dcb_file_sha256 "$src")"
  fi
  # absent: の記録があり、現物が無い（記録どおり意図して置いていない）ファイルは作らず、記録を
  # 引き継ぐ。外せない一覧のパスの absent: は破損として無視し、通常どおり生成する。現物がある
  # ときは記録と食い違っているので、記録は引き継がず（UPGRADE_ABSENT_KEEP に入れない）通常どおり扱う。
  if [[ "$UPGRADE_ABSENT_RECORDED" == *$'\n'"$rel"$'\n'* ]] \
    && ! absent_forbidden_rel_paths | grep -Fx -- "$rel" >/dev/null; then
    if [[ ! -e "$dest" && ! -L "$dest" ]]; then
      UPGRADE_ABSENT_KEEP="${UPGRADE_ABSENT_KEEP}${rel}"$'\n'
      if [[ "$DRY_RUN" == "true" ]]; then
        echo "plan: absent (recorded as intentionally absent) $dest"
      else
        echo "absent (recorded as intentionally absent): $dest"
      fi
      return 0
    fi
    echo "note: $rel に absent: の記録がありますが現物があるため、記録を外して通常どおり扱います" >&2
  fi
  UPGRADE_HASHES="${UPGRADE_HASHES}${rel}"$'\t'"${newh}"$'\n'
  rec="$(dcb_origin_get "$OUTPUT_DIR/$ORIGIN_REL_PATH" "hash:$rel" 2>/dev/null || true)"

  # シンボリックリンク（切れたものを含む）と通常ファイル以外は、たどらず比較もせず、
  # 手を入れた扱いにして新しい版を .dcb-new として置く（リンク先を書き換えない）。
  if [[ -L "$dest" || ( -e "$dest" && ! -f "$dest" ) ]]; then
    UPGRADE_PENDING="${UPGRADE_PENDING}${rel}"$'\n'
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "plan: keep (symlink or not a regular file) $dest -> $dest.dcb-new"
    else
      upgrade_place_dcbnew "$dest" "$src"
      echo "keep (symlink or not a regular file): $dest -> $dest.dcb-new"
    fi
    return 0
  fi

  if [[ ! -e "$dest" ]]; then
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "plan: create $dest"
      return 0
    fi
    mkdir -p "$(dirname "$dest")"
    upgrade_write_new "$src" "$dest"
    chmod 644 "$dest"
    [[ "$dest" == *.sh ]] && chmod +x "$dest"
    echo "write: $dest (new)"
    return 0
  fi

  curh="$(dcb_file_sha256 "$dest")"
  if [[ "$curh" == "$newh" ]]; then
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "plan: up-to-date $dest"
    else
      rm -f "$dest.dcb-new"
      echo "up-to-date: $dest"
    fi
    return 0
  fi

  # 記録（hash:）が無いときだけ、--baseline-from の現物と照合する（記録があれば記録を優先）。
  # 一致したら「記録 = 現物」として扱い、手を入れていないものとして更新する。
  if [[ -z "$rec" ]] && upgrade_baseline_matches "$rel" "$curh"; then
    rec="$curh"
    baseline_match="true"
  fi

  if [[ -n "$rec" && "$curh" == "$rec" ]]; then
    local note=""
    [[ "$baseline_match" != "true" ]] || note=" (baseline match)"
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "plan: update$note $dest"
      return 0
    fi
    upgrade_replace_file "$src" "$dest"
    rm -f "$dest.dcb-new"
    if [[ "$baseline_match" == "true" ]]; then
      echo "write: $dest (upgraded, baseline match)"
    else
      echo "write: $dest (upgraded)"
    fi
    return 0
  fi

  # 雛形が変わっておらず（新しい版 = 記録）、現物が記録と違う（手を入れた）。
  # 取り込み待ち（pending:、または .dcb-new が現に残っている）なら、取り込む前に .dcb-new を
  # 失った場合に備えて .dcb-new を置き直す（hash: だけでは取り込み待ちか分からない）。
  # 取り込み待ちでなければ、取り込むべき差分が無いので .dcb-new を置かずに温存する。
  # 温存の表示は、取り込み済み（accepted:）・プロジェクト所有（owned:）・それ以外で分ける。
  # どれも .dcb-new を置かないので keep で始めない（keep は取り込み待ち・手を入れたため残した印）。
  if [[ -n "$rec" && "$newh" == "$rec" ]]; then
    # 記録に pending: が無くても .dcb-new が現に残っていれば取り込み待ちとして記録する
    # （pending: を導入する前の版が置いたもの）。残っている .dcb-new は置き直さない。
    if ! dcb_origin_get "$OUTPUT_DIR/$ORIGIN_REL_PATH" "pending:$rel" >/dev/null 2>&1 \
      && [[ -e "$dest.dcb-new" || -L "$dest.dcb-new" ]]; then
      UPGRADE_PENDING="${UPGRADE_PENDING}${rel}"$'\n'
      if [[ "$DRY_RUN" == "true" ]]; then
        echo "plan: keep (modified, .dcb-new left) $dest -> $dest.dcb-new"
      else
        echo "keep (modified, .dcb-new left): $dest -> $dest.dcb-new"
      fi
      return 0
    fi
    if ! dcb_origin_get "$OUTPUT_DIR/$ORIGIN_REL_PATH" "pending:$rel" >/dev/null 2>&1; then
      acc="$(dcb_origin_get "$OUTPUT_DIR/$ORIGIN_REL_PATH" "accepted:$rel" 2>/dev/null || true)"
      if [[ -n "$acc" && "$curh" == "$acc" ]]; then
        verb="accepted"
        UPGRADE_ACCEPT_KEEP="${UPGRADE_ACCEPT_KEEP}${rel}"$'\n'
      elif project_owned_rel_paths | grep -Fx -- "$rel" >/dev/null; then
        verb="owned"
      else
        verb="modified"
      fi
      if [[ "$DRY_RUN" == "true" ]]; then
        echo "plan: $verb (template unchanged) $dest"
      else
        echo "$verb (template unchanged): $dest"
      fi
      return 0
    fi
  fi

  UPGRADE_PENDING="${UPGRADE_PENDING}${rel}"$'\n'
  if [[ -n "$rec" ]]; then verb="modified"; else verb="no record"; fi
  if [[ "$DRY_RUN" == "true" ]]; then
    echo "plan: keep ($verb) $dest -> $dest.dcb-new"
  else
    upgrade_place_dcbnew "$dest" "$src"
    echo "keep ($verb): $dest -> $dest.dcb-new"
  fi
  if [[ -n "$src" && -f "$dest" && ! -L "$dest" ]]; then upgrade_diff_summary "$dest" "$src"; fi
  return 0
}

# <dest>.dcb-new を通常ファイルとして置く。既にあるもの（リンクや通常ファイル以外を含む）は
# 先に消す。モードは元のファイルに揃える（元がリンク等でモードが読めなければ 644）。
upgrade_place_dcbnew() {
  local dest="$1" src="$2" mode=""
  if [[ -e "$dest.dcb-new" || -L "$dest.dcb-new" ]]; then
    rm -f "$dest.dcb-new"
    if [[ -e "$dest.dcb-new" || -L "$dest.dcb-new" ]]; then
      echo "error: $dest.dcb-new を置き換えられません（通常のファイルではなく消せない）。" >&2
      exit 1
    fi
  fi
  if [[ -f "$dest" && ! -L "$dest" ]]; then mode="$(file_mode_octal "$dest")"; fi
  upgrade_write_new "$src" "$dest.dcb-new"
  chmod "${mode:-644}" "$dest.dcb-new"
}

# 差分の要約（変更行数と unified diff の先頭数行）を、字下げして出す。
upgrade_diff_summary() {
  local cur="$1" new="$2" n_del n_add
  command -v diff >/dev/null 2>&1 || { echo "    (diff コマンドが無いため差分の要約を省略)"; return 0; }
  n_del="$(diff "$cur" "$new" | grep -c '^<' || true)"
  n_add="$(diff "$cur" "$new" | grep -c '^>' || true)"
  echo "    diff: -${n_del} +${n_add} lines (現物 -> 新しい版)"
  diff -u "$cur" "$new" | sed -n '3,12p' | sed 's/^/    /' || true
}

# --without-<名前> で外したフラグでだけ生成していたファイルの一覧（外す前の集合で生成
# されていて、外した後の集合では生成されないもの）を標準出力へ出す。--without-<名前> が
# 無ければ空。削除の段（upgrade_report_removed）と書き込み前の事前検査が同じ一覧を使う。
upgrade_off_rels() {
  [[ ${#WITHOUT_SET[@]} -gt 0 ]] || return 0
  # フラグだけの差を取る。--without-playbook を併せて渡されても、規範経由の出力
  # （review-gate.yml など）が候補から落ちないよう、どちらの側も規範は配置する扱いで
  # 数える（規範の有無による差は、フラグの差ではないので打ち消し合う）。
  local prev_rels cur_rels saved_pb="$WITH_PLAYBOOK" cur_with=()
  cur_with=(${WITH_SET[@]+"${WITH_SET[@]}"})
  WITH_PLAYBOOK="true"
  WITH_SET=(${UPGRADE_PREV_WITH[@]+"${UPGRADE_PREV_WITH[@]}"})
  prev_rels="$( { template_rel_paths; conditional_template_rel_paths; playbook_installed_rel_paths; } | sort -u)"
  WITH_SET=(${cur_with[@]+"${cur_with[@]}"})
  cur_rels="$( { template_rel_paths; conditional_template_rel_paths; playbook_installed_rel_paths; } | sort -u)"
  WITH_PLAYBOOK="$saved_pb"
  comm -23 <(printf '%s\n' "$prev_rels") <(printf '%s\n' "$cur_rels")
}

# 記録にあって、新しい版では生成されなくなったファイルを報告する（原則として削除しない）。
# 例外: --without-<名前> で外したフラグでだけ生成していたファイル（外す前の集合で生成
# されていて、外した後の集合では生成されないもの）は、ORIGIN に記録したハッシュと現物が
# 一致する（手を入れていない）ときに限り削除する。手を入れたものは残して報告する。
# ほかの理由で生成されなくなったファイルは、従来どおり報告だけにする。
upgrade_report_removed() {
  local origin="$OUTPUT_DIR/$ORIGIN_REL_PATH" new_rels rel dest rec curh off_rels=""
  [[ -f "$origin" ]] || return 0
  new_rels="$( { printf '%s\n' "$sorted_rels"; playbook_installed_rel_paths; playbook_rules_rel_paths; } | sort -u)"
  off_rels="$(upgrade_off_rels)"
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    if printf '%s\n' "$new_rels" | grep -Fx -- "$rel" >/dev/null; then continue; fi
    dest="$OUTPUT_DIR/$rel"
    if [[ -n "$off_rels" ]] && printf '%s\n' "$off_rels" | grep -Fx -- "$rel" >/dev/null; then
      if [[ -L "$dest" || ( -e "$dest" && ! -f "$dest" ) ]]; then
        echo "keep (symlink or not a regular file, no longer generated): $dest"
      elif [[ ! -e "$dest" ]]; then
        continue
      else
        rec="$(dcb_origin_get "$origin" "hash:$rel" 2>/dev/null || true)"
        curh="$(dcb_file_sha256 "$dest")"
        if [[ -n "$rec" && "$curh" == "$rec" ]]; then
          if [[ "$DRY_RUN" == "true" ]]; then
            echo "plan: remove $dest"
          else
            upgrade_parent_inside_output "$dest" || { echo "error: $dest の親ディレクトリが出力先の外を指しています（シンボリックリンク）。" >&2; exit 1; }
            rm -f "$dest"
            echo "remove: $dest (flag removed, unmodified)"
          fi
        elif [[ "$DRY_RUN" == "true" ]]; then
          echo "plan: keep (modified, no longer generated) $dest"
        else
          echo "keep (modified, no longer generated): $dest"
        fi
      fi
      continue
    fi
    echo "no longer generated (not deleted): $dest"
  done < <(sed -n 's/^hash://p' "$origin" | sed 's/=[^=]*$//')
}

# 記録の対象（旧 ORIGIN と新しい版の両方）のうち、<path>.dcb-new が残っているものを
# UPGRADE_LEFTOVER へ集める。生成対象から外れたファイルの古い .dcb-new も数える。
# ORIGIN を書き直す前に呼ぶこと（旧 ORIGIN を読むため）。
upgrade_collect_leftover() {
  # 記録の一覧には頼らず、出力先の中を探す（ORIGIN を書き直すと、生成対象から外れた
  # ファイルは記録から消えるため、2 回目以降の --upgrade で見失う）。
  # リンクはたどらない。.git と node_modules は除く。
  UPGRADE_LEFTOVER=""
  [[ -d "$OUTPUT_DIR" ]] || return 0
  UPGRADE_LEFTOVER="$(find "$OUTPUT_DIR" \( -name .git -o -name node_modules \) -prune -o -name '*.dcb-new' -print | sort)"
  [[ -z "$UPGRADE_LEFTOVER" ]] || UPGRADE_LEFTOVER="${UPGRADE_LEFTOVER}"$'\n'
}

# upgrade 中は、新しい版を書いたあとの chmod +x を既存ファイルへ掛けない
# （既存ファイルのモードを変えない。新規は upgrade_apply_file が整える）。
dcb_chmod_exec() {
  [[ "$UPGRADE" == "true" ]] && return 0
  # 温存したシンボリックリンクは、たどってリンク先のモードを変えない。
  [[ -L "$1" ]] && return 0
  chmod +x "$1"
}

write_file() {
  local rel="$1" content="$2" out tmp tmp2
  out="$OUTPUT_DIR/$rel"
  if [[ "$UPGRADE" == "true" && "$DRY_RUN" == "true" ]]; then
    # 何も書かない: 一時ファイルを作らず、中身をパイプでハッシュへ流して判定する。
    local h
    if [[ "$out" == *.json ]]; then
      h="$(render_content "$content" | dcb_json_normalize "$rel" | dcb_file_sha256 /dev/stdin)"
    else
      h="$(render_content "$content" | dcb_file_sha256 /dev/stdin)"
    fi
    upgrade_apply_file "$out" "" "$h"
    return 0
  fi
  if [[ "$UPGRADE" == "true" ]]; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-render.XXXXXX")"
    render_content "$content" > "$tmp"
    if [[ "$out" == *.json ]]; then
      tmp2="$(mktemp "${TMPDIR:-/tmp}/dcb-render.XXXXXX")"
      dcb_json_normalize "$rel" < "$tmp" > "$tmp2"
      mv "$tmp2" "$tmp"
    fi
    upgrade_apply_file "$out" "$tmp"
    rm -f "$tmp"
    return 0
  fi
  dcb_guard_parent "$out"
  # 切れたシンボリックリンクも「既存のファイル」として扱う（-e だけでは無いと判定する）。
  if [[ ( -e "$out" || -L "$out" ) && "$FORCE" != "true" ]]; then
    echo "skip (exists): $out"
    SKIPPED_DESTS="${SKIPPED_DESTS}${out}"$'\n'
    return 0
  fi
  mkdir -p "$(dirname "$out")"
  dcb_refuse_dir_dest "$out"
  tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-render.XXXXXX")"
  render_content "$content" > "$tmp"
  if [[ "$out" == *.json ]]; then
    # 従来どおりその場に書く。シンボリックリンクのときだけ、リンク自体を消してから書く。
    [[ -L "$out" ]] && rm -f "$out"
    dcb_json_normalize "$rel" < "$tmp" > "$out"
    rm -f "$tmp"
  else
    dcb_place_file "$tmp" "$out"
  fi
  # mktemp は 0600 で作成し mv がそれを維持するため、生成ファイルが読めるよう正規化する。
  chmod 644 "$out"
  [[ "$out" == *.sh ]] && chmod +x "$out"
  echo "write: $out"
}

# ── 生成物の由来の記録 ──────────────────────────────────────────────────────

# 選択された --with-* フラグを、重複を除いた昇順カンマ区切りへ整形する。
# 順序を固定するのは、フラグの指定順が違っても同じ集合なら記録が一致するようにする
# ため（受け入れ条件「同じ版・同じフラグで生成し直すと記録が一致する」）。
with_flags_csv() {
  local sorted line out="" w
  sorted="$(for w in ${WITH_SET[@]+"${WITH_SET[@]}"}; do printf '%s\n' "$w"; done | sort -u)"
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    if [[ -z "$out" ]]; then out="$line"; else out="$out,$line"; fi
  done <<EOF
$sorted
EOF
  printf '%s' "$out"
}


# 規範経由で .ai-playbook/** へ置くファイル（規範本体の .md と VERSION）の相対パス。
# install_playbook_rules の配置対象と同じ規則（README.md / CHANGELOG.md は除く）で
# 数える。規範を配置しない構成では何も出さない。
playbook_rules_rel_paths() {
  local src rel
  should_install_playbook || return 0
  while IFS= read -r src; do
    [[ -n "$src" ]] || continue
    rel="${src#"$PLAYBOOK_DIR"/}"
    [[ "$rel" == "README.md" || "$rel" == "CHANGELOG.md" ]] && continue
    printf '%s\n' "$PLAYBOOK_REL_ROOT/$rel"
  done < <(find "$PLAYBOOK_DIR" -type f -name '*.md' | sort)
  printf '%s\n' "$PLAYBOOK_REL_ROOT/VERSION"
}

# 規範の取得元の記録（source と ref。2 行で出す）を決める。
#   tag      --playbook-version（ref = タグ）
#   url      URL 形式の --playbook-from（ref = URL。ただし @ ? # を含む URL は
#            資格情報や署名を含みうるので ref を記録しない）
#   local    ローカルのパス（ref を記録しない。絶対パスは利用側リポジトリへコミット
#            されると困るうえ、相対パスは実行した場所が変わると意味が変わる）
#   adjacent --with-playbook だけで、隣接チェックアウトを使った場合
origin_playbook_source() {
  if [[ -n "$PLAYBOOK_VERSION" ]]; then
    printf 'tag\n%s\n' "$PLAYBOOK_VERSION"
  elif [[ -z "$PLAYBOOK_FROM" ]]; then
    printf 'adjacent\n\n'
  elif [[ "$PLAYBOOK_FROM" =~ ^https?:// ]]; then
    if [[ "$PLAYBOOK_FROM" == *[@?#]* ]]; then
      printf 'url\n\n'
    else
      printf 'url\n%s\n' "$PLAYBOOK_FROM"
    fi
  else
    printf 'local\n\n'
  fi
}

# .devcontainer/ORIGIN を生成する。DCB の版・使った --with-* フラグ・各生成物の
# ハッシュを記録し、doctor.sh が生成後の乖離（生成時からの変更・上流の更新）を
# 診断するために使う。.ai-playbook/VERSION と同じ、機械可読な
# key=value 形式にする。
#
# ハッシュの対象は sorted_rels（DCB 自身のテンプレート）、
# playbook_installed_rel_paths（規範経由の非 .ai-playbook 出力）、
# playbook_rules_rel_paths（規範経由で置く .ai-playbook/** の本体と VERSION）の和集合。
# .ai-playbook/VERSION は取得元の記録でもあるが、現物のハッシュも記録する
# （--upgrade が「手を入れていないか」を判定するため。役割の分担は README で述べる）。
#
# ハッシュのほかに、生成結果を左右する入力（project-name / languages / with-* /
# base-image / gitignore / 規範の取得元）を input: 行で記録する。--upgrade が
# 同じ入力で生成し直すためで、読み戻しは dcb_origin_load_inputs が担う。
# --playbook-conflict-policy は「既存ファイルへの対処」であって生成結果を決める
# 入力ではない（--upgrade は自分の振り分けで決める）ので記録しない。--force /
# --output-dir / --dry-run も同様に記録しない（出力先の絶対パスを残さない）。
#
# 記録は「今回の実行で確実に生成された」ことが分かる場合にだけ作る。対象のうち
# 1 つでも skip（既存を温存）されていれば、その現物の由来を今回の実行は保証
# できない。それでも作ってしまうと、改造済み・古いファイルが「いま生成した」
# 記録として残り、README の「記録の無い生成先への遡及はできない」という契約を
# 実装が破る（実測: 記録だけ消して 1 ファイルを改造 → --force なしで再実行 →
# 改造後の内容が「変化なし」として記録された）。
#
# --force は DCB 自身のテンプレート（write_file）にしか効かない。規範経由の出力
# （install_playbook_rules）は独立した --playbook-conflict-policy に従うため、
# 「--force が付いていれば必ず記録する」という設計にはできない（--force を付けても
# 既定の --playbook-conflict-policy=skip のままなら、規範経由の出力はやはり
# skip されうる）。そのため「対象のどれか 1 つでも skip されていたら作らない」を
# 採用する（--force の有無を問わず一律に適用する）。作り直したい場合は、既存の
# 生成物を直したときと同じく --force（および必要なら
# --playbook-conflict-policy overwrite）で明示的に再生成すること。
write_origin_record() {
  local dest="$OUTPUT_DIR/$ORIGIN_REL_PATH" tmp rel h line flags_csv origin_rels skipped_rel="" languages_csv pb_src pb_ref prev_mode
  dcb_guard_parent "$dest"
  if [[ ( -e "$dest" || -L "$dest" ) && "$FORCE" != "true" && "$UPGRADE" != "true" ]]; then
    echo "skip (exists): $dest"
    return 0
  fi

  origin_rels="$( { printf '%s\n' "$sorted_rels"; playbook_installed_rel_paths; playbook_rules_rel_paths; } | sort -u)"

  # --upgrade は温存したファイルにも新しい版のハッシュを記録する（記録の規則が違う）ので、
  # 「温存が 1 つでもあれば作らない」を適用しない。
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    [[ "$UPGRADE" == "true" ]] && break
    if printf '%s' "$SKIPPED_DESTS" | grep -Fx -- "$OUTPUT_DIR/$rel" >/dev/null; then
      skipped_rel="$rel"
      break
    fi
  done <<EOF
$origin_rels
EOF
  if [[ -n "$skipped_rel" ]]; then
    echo "skip (origin not recorded): $dest — $skipped_rel already existed and was not (re)written this run; cannot vouch for its origin" >&2
    return 0
  fi

  mkdir -p "$(dirname "$dest")"
  tmp="$(mktemp "${TMPDIR:-/tmp}/dcb-origin.XXXXXX")"
  flags_csv="$(with_flags_csv)"
  {
    echo "# devcontainer-bootstrap が記録した生成物の由来。"
    echo "# doctor.sh はこの記録と現物を突き合わせて乖離を診断する。手で編集しないこと。"
    echo "version=$DCB_VERSION"
    echo "flags=$flags_csv"
    echo "inputs-format=1"
    dcb_origin_line input:project-name "$PROJECT_NAME"
    languages_csv=""
    for rel in "${LANGUAGES[@]}"; do
      if [[ -z "$languages_csv" ]]; then languages_csv="$rel"; else languages_csv="$languages_csv,$rel"; fi
    done
    dcb_origin_line input:languages "$languages_csv"
    if [[ -n "$BASE_IMAGE_OVERRIDE" ]]; then
      echo "input:base-image-mode=override"
    else
      echo "input:base-image-mode=auto"
    fi
    # auto のときの値は、生成時の環境（docker の有無・アーキテクチャ・レジストリの
    # 応答）で決まった選択結果。再現すべき入力ではなく、観測記録として残す。
    dcb_origin_line input:base-image "$BASE_IMAGE"
    echo "input:manage-gitignore=$MANAGE_GITIGNORE"
    dcb_origin_line input:gitignore-targets "$GITIGNORE_TARGETS"
    # 指定があったときだけ書く（未指定の ORIGIN を変えない）。
    if [[ -n "$SECOND_OPINION_ENGINE_OPT" ]]; then
      dcb_origin_line input:second-opinion-engine "$SECOND_OPINION_ENGINE_OPT"
    fi
    # 指定があったときだけ true を書く（未指定の ORIGIN を変えない）。
    if [[ "$CLAUDE_REMOTE_CONTROL" == "true" ]]; then
      echo "input:claude-remote-control=true"
    fi
    # off のときだけ書く（既定の有効は ORIGIN を変えない）。
    if [[ "$UPDATE_CHECK_OFF" == "true" ]]; then
      echo "input:update-check=off"
    fi
    if should_install_playbook; then
      echo "input:playbook=installed"
      pb_src="$(origin_playbook_source)"
      dcb_origin_line input:playbook-source "$(printf '%s\n' "$pb_src" | sed -n 1p)"
      pb_ref="$(printf '%s\n' "$pb_src" | sed -n 2p)"
      if [[ -n "$pb_ref" ]]; then
        dcb_origin_line input:playbook-ref "$pb_ref"
      fi
    else
      echo "input:playbook=none"
    fi
    while IFS= read -r rel; do
      [[ -n "$rel" ]] || continue
      h=""
      if [[ "$UPGRADE" == "true" ]]; then
        h="$(printf '%s' "$UPGRADE_HASHES" | awk -F'\t' -v r="$rel" '$1 == r { h = $2 } END { print h }')"
      fi
      # absent: のため作らなかったファイルは、現物が無いので、旧 ORIGIN の記録をそのまま引き継ぐ。
      if [[ -z "$h" && "$UPGRADE" == "true" ]]; then
        case $'\n'"$UPGRADE_ABSENT_KEEP" in
          *$'\n'"$rel"$'\n'*) h="$(dcb_origin_get "$dest" "hash:$rel" 2>/dev/null || true)"; [[ -n "$h" ]] || continue ;;
        esac
      fi
      [[ -n "$h" ]] || h="$(dcb_file_sha256 "$OUTPUT_DIR/$rel")"
      echo "hash:$rel=$h"
    done <<EOF
$origin_rels
EOF
    # プロジェクト所有のファイルの印（owned:）。毎回、一覧と今回の生成対象の積から作る
    # （生成対象から外れたパスの記録は残らない）。
    while IFS= read -r rel; do
      [[ -n "$rel" ]] || continue
      case $'\n'"$origin_rels"$'\n' in *$'\n'"$rel"$'\n'*) ;; *) continue ;; esac
      echo "owned:$rel=1"
    done < <(project_owned_rel_paths)
    # 取り込み待ち（.dcb-new を置いた）の印（pending:）。--upgrade が今回置いたパスだけを、
    # 今回の生成対象に残るものに限って書く。--accept か、現物 = 新しい版になれば外れる。
    if [[ "$UPGRADE" == "true" ]]; then
      while IFS= read -r rel; do
        [[ -n "$rel" ]] || continue
        case $'\n'"$origin_rels"$'\n' in *$'\n'"$rel"$'\n'*) ;; *) continue ;; esac
        echo "pending:$rel=1"
      done < <(printf '%s' "$UPGRADE_PENDING" | sort -u)
    fi
    # --upgrade は取り込み済みの記録（accepted:）のうち、今回「雛形が変わっておらず、現物 =
    # accepted:」として温存したパスの分だけを引き継ぐ（UPGRADE_ACCEPT_KEEP。それ以外は落とす）。
    if [[ "$UPGRADE" == "true" && -f "$dest" ]]; then
      while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        rel="${line#accepted:}"
        rel="${rel%=*}"
        case $'\n'"$origin_rels"$'\n' in *$'\n'"$rel"$'\n'*) ;; *) continue ;; esac
        case $'\n'"$UPGRADE_ACCEPT_KEEP" in *$'\n'"$rel"$'\n'*) ;; *) continue ;; esac
        echo "$line"
      done < <(grep '^accepted:' "$dest" || true)
      # absent: の記録は、今回「作らなかった」パスの分だけを引き継ぐ（UPGRADE_ABSENT_KEEP）。
      # 生成対象から外れたパスの記録は、origin_rels に無いので残らない。
      while IFS= read -r rel; do
        [[ -n "$rel" ]] || continue
        case $'\n'"$origin_rels"$'\n' in *$'\n'"$rel"$'\n'*) ;; *) continue ;; esac
        echo "absent:$rel=1"
      done < <(printf '%s' "$UPGRADE_ABSENT_KEEP" | sort -u)
    fi
  } > "$tmp"
  # --upgrade は既存 ORIGIN のモードを保つ（無ければ 644）。従来の経路は常に 644。
  prev_mode=""
  if [[ "$UPGRADE" == "true" && -f "$dest" && ! -L "$dest" ]]; then
    prev_mode="$(file_mode_octal "$dest")"
  fi
  dcb_place_file "$tmp" "$dest"
  chmod "${prev_mode:-644}" "$dest"
  echo "write: $dest"
}

# ── メイン処理 ──────────────────────────────────────────────────────────────────────

# --with-copilot-review が配置するのは規範パッケージの雛形だけなので、規範を配置
# しない構成では供給元そのものが無い。require_playbook_template に任せると、規範や
# 入口ファイルを書いたあとで停止し、中途半端な生成物が残る（実測済みの既存挙動）。
# 取得元が解決できなければ 1 つも書かない（v0.4.2）に揃え、書き込み前のここで落とす。
#
# 判定条件は should_install_playbook をそのまま使う。配置は --with-playbook だけで
# なく --playbook-from / --playbook-version でも成立するため、条件を書き写すと
# 「ソース指定だけで配置した構成」を誤って弾く形でずれる。
#
# 検査をここへ置くのは、引数解析の直後では has_with / should_install_playbook が
# まだ定義されていないため。ファイルを 1 つも書いていない点は同じで、アトミック
# 停止の約束は満たす（--dry-run も同じ経路を通り、計画を出す前に落ちる）。
if has_with copilot-review && ! should_install_playbook; then
  echo "error: --with-copilot-review は規範の配置を前提とします。" >&2
  echo "       配置するワークフローの雛形は規範パッケージが持つため、規範を配置しない構成では供給元がありません。" >&2
  echo "       --with-playbook / --playbook-version <tag> / --playbook-from <path|url> のいずれかを併せて指定してください。" >&2
  echo "       （--without-playbook を指定している場合は、両立しないためどちらかを外してください）" >&2
  exit 1
fi

echo "[bootstrap] languages=${LANGUAGES[*]} with=${WITH_SET[*]:-(none)}"
echo "[bootstrap] output=$OUTPUT_DIR"

# ルールソースが指定されたのに使用不能な場合は、何かを書き込む前に失敗させる。
if should_install_playbook; then
  resolve_playbook_source_or_die
fi

# 生成する相対パスを収集してソートする（bash 3 互換）。無条件ぶん（template_rel_paths）と
# --with-* 条件ぶん（conditional_template_rel_paths）を 1 つの一覧へまとめる。ここで
# 合流させるので、dry-run の計画と実際の書き込みは条件付きファイルでも一致する。
sorted_rels="$( { template_rel_paths; conditional_template_rel_paths; } | sort)"

# 書き込みを始める前に、すべての生成先の親ディレクトリを検査する（--dry-run と
# --upgrade も同じ。1 つでも出力先の外を指していれば、何も書かずに止まる）。
dcb_precheck_destinations
dcb_precheck_gitignore

if [[ "$DRY_RUN" == "true" && "$UPGRADE" != "true" ]]; then
  echo "[bootstrap] dry-run: no files will be written"
  while IFS= read -r rel; do
    [[ -n "$rel" ]] || continue
    echo "plan: $OUTPUT_DIR/$rel"
  done <<EOF
$sorted_rels
EOF

  # 由来の記録は装備の選択によらず常に生成する（--with-playbook の有無にも依らない）。
  echo "plan: $OUTPUT_DIR/$ORIGIN_REL_PATH"

  if [[ "$MANAGE_GITIGNORE" == "true" ]]; then
    echo "plan: $OUTPUT_DIR/.gitignore (managed section update)"
    if [[ -n "$GITIGNORE_TARGETS" ]]; then
      echo "plan: github/gitignore templates = implicit + $GITIGNORE_TARGETS"
    else
      echo "plan: github/gitignore templates = implicit (macOS + language-based)"
    fi
  fi

  if should_install_playbook; then
    echo "plan: shared AI rules from $PLAYBOOK_DIR"
    while IFS= read -r src; do
      [[ -n "$src" ]] || continue
      rel="${src#"$PLAYBOOK_DIR"/}"
      [[ "$rel" == "README.md" || "$rel" == "CHANGELOG.md" ]] && continue
      echo "plan: $OUTPUT_DIR/$PLAYBOOK_REL_ROOT/$rel"
    done < <(find "$PLAYBOOK_DIR" -type f -name '*.md' | sort)
    # install_playbook_rules が .ai-playbook/** 以外に配置する一覧は
    # playbook_installed_rel_paths が単一の抽出元（write_origin_record と共有）。
    while IFS= read -r rel; do
      [[ -n "$rel" ]] || continue
      echo "plan: $OUTPUT_DIR/$rel"
    done < <(playbook_installed_rel_paths)
    echo "plan: $OUTPUT_DIR/$PLAYBOOK_REL_ROOT/VERSION"
  fi
  exit 0
fi

while IFS= read -r rel; do
  [[ -n "$rel" ]] || continue
  write_file "$rel" "$(get_template_content "$rel")"
done <<EOF
$sorted_rels
EOF

if [[ "$MANAGE_GITIGNORE" == "true" ]]; then
  if [[ "$UPGRADE" == "true" && "$DRY_RUN" == "true" ]]; then
    echo "plan: $OUTPUT_DIR/.gitignore (managed section update)"
  else
    upsert_gitignore
  fi
fi

if should_install_playbook; then
  install_playbook_rules
fi

if [[ "$UPGRADE" == "true" ]]; then
  upgrade_report_removed
  upgrade_collect_leftover
  if [[ "$DRY_RUN" == "true" ]]; then
    echo "plan: $OUTPUT_DIR/$ORIGIN_REL_PATH (rewritten from the new version)"
    echo "[bootstrap] dry-run: no files were written"
    exit 0
  fi
fi

# 由来の記録は、DCB 自身のテンプレートと、規範経由で配置される非 .ai-playbook
# 出力（install_playbook_rules）の両方が揃ってから書く。install_playbook_rules
# より先に書くと、この票の動機だったファイル（review-gate.yml /
# second-opinion-review.sh 等）が記録に載らない（実測）。
write_origin_record

if [[ "$UPGRADE" == "true" ]]; then
  upgrade_report_unwired_checks
fi

if [[ "$UPGRADE" == "true" && -n "$UPGRADE_LEFTOVER" ]]; then
  echo "[bootstrap] upgrade: 取り込み待ちの .dcb-new が残っています（手を入れたファイルの隣の新しい版、または以前の実行の残り）:" >&2
  printf '  %s' "$UPGRADE_LEFTOVER" >&2
  echo "[bootstrap] completed (with .dcb-new)"
  exit 2
fi

echo "[bootstrap] completed"
