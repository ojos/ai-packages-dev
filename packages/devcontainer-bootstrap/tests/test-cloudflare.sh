#!/usr/bin/env bash
# test-cloudflare.sh — --with-cloudflare（wrangler / cloudflared / Terraform）の条件配線を検証する。
#
# aws / gcp と同じ並びの cloud 装備だが、2 点で形が違い、その 2 点がこのテストの対象になる。
#
#   1. wrangler には devcontainer feature が無い。postCreate の install-ai-tools.sh で
#      npm から入れるため、導入行があることに加えて、そのスクリプトが postCreateCommand
#      から呼ばれることまで確かめる（本体があっても配線が無ければ利用者に届かない）。
#   2. npm を使うため node feature を随伴させる。随伴は feature だけで、--languages
#      には足さない。node を選んでいない構成で入ること、node を選んだ構成で二重に
#      ならないこと、言語の検証（acceptance.sh）や .gitignore の Node 雛形が増えない
#      ことを固定する。
#
# 認証の置き場は wrangler が ~/.config/.wrangler（XDG。wrangler 4.169.1 の配布物で
# getGlobalConfigPath を読んで確認）、cloudflared が ~/.cloudflared。

set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "test-cloudflare"

CF_FEATURE="ghcr.io/devcontainers-extra/features/cloudflared:1"
NODE_FEATURE="ghcr.io/devcontainers/features/node:1"
TF_FEATURE="ghcr.io/devcontainers/features/terraform:1"

# --languages を指定して生成する（run_bootstrap は node 固定のため）。
gen_lang() { # out languages [args...]
  local out="$1" langs="$2"; shift 2
  bash "$BOOTSTRAP" --project-name test --languages "$langs" \
    --base-image "$TEST_BASE_IMAGE" --output-dir "$out" "$@" >/dev/null 2>&1
}
dc_of() { printf '%s' "$1/.devcontainer/devcontainer.json"; }
compose_of() { printf '%s' "$1/.devcontainer/compose.yaml"; }
has_feature() { jqc -e --arg k "$2" '.features | has($k)' "$(dc_of "$1")" >/dev/null 2>&1; }

# ── フラグそのもの ────────────────────────────────────────────────────────────

it "--with-cloudflare / --without-cloudflare を実装が受理する"
if impl_flags | grep -x -- '--with-cloudflare' >/dev/null \
   && impl_flags | grep -x -- '--without-cloudflare' >/dev/null; then
  pass
else
  fail "引数解析が --with-cloudflare / --without-cloudflare を持たない"
fi

it "usage に --with-cloudflare が載る"
if bash "$BOOTSTRAP" --help 2>&1 | grep -- '--with-cloudflare' >/dev/null; then
  pass
else
  fail "--help の出力に載っていない"
fi

# ── 生成: node を選ばない構成 + --with-cloudflare ──────────────────────────────

OUT_GO="$(new_workdir)/p"
gen_lang "$OUT_GO" go --with-cloudflare

it "cloudflared の feature が入る"
if has_feature "$OUT_GO" "$CF_FEATURE"; then pass; else fail "$CF_FEATURE が features に無い"; fi

it "Terraform が随伴で入る"
if has_feature "$OUT_GO" "$TF_FEATURE"; then pass; else fail "$TF_FEATURE が features に無い"; fi

it "node を選んでいなくても node feature が随伴で入る"
if has_feature "$OUT_GO" "$NODE_FEATURE"; then pass; else fail "$NODE_FEATURE が features に無い"; fi

it "随伴の node は言語として扱わない（acceptance.sh の npm test・.gitignore の Node 雛形が増えない）"
# 随伴を LANGUAGES へ足すと、選んでいない言語の検証や雛形が生成物に増える。
ref_go="$(new_workdir)/p"
gen_lang "$ref_go" go
# 見出しの綴りが変わって grep が空振りしたまま通らないよう、node を選んだ構成で
# 見出しが出ることも併せて確かめる（対照群）。
OUT_NODE_REF="$(new_workdir)/p"
run_bootstrap "$OUT_NODE_REF" >/dev/null 2>&1
if cmp -s "$OUT_GO/scripts/acceptance.sh" "$ref_go/scripts/acceptance.sh" \
   && ! grep -qx '# template: Node' "$OUT_GO/.gitignore" 2>/dev/null \
   && grep -qx '# template: Node' "$OUT_NODE_REF/.gitignore" 2>/dev/null; then
  pass
else
  fail "随伴の node が言語の検証や .gitignore の Node 雛形に波及している"
fi

it "VS Code 拡張（Cloudflare Workers と Terraform）が入る"
exts="$(jqc -r '.customizations.vscode.extensions[]' "$(dc_of "$OUT_GO")" 2>/dev/null)"
if printf '%s\n' "$exts" | grep -x 'cloudflare.cloudflare-workers-bindings-extension' >/dev/null \
   && printf '%s\n' "$exts" | grep -x 'hashicorp.terraform' >/dev/null; then
  pass
else
  fail "拡張が足りない: $(printf '%s' "$exts" | tr '\n' ' ')"
fi

it "wrangler の導入行が install-ai-tools.sh に入る"
if grep -qx 'install_if_missing wrangler "wrangler"' "$OUT_GO/scripts/install-ai-tools.sh" 2>/dev/null; then
  pass
else
  fail "install-ai-tools.sh に wrangler の導入行が無い"
fi

it "導入行を持つ install-ai-tools.sh が postCreateCommand から呼ばれる"
pcc="$(jqc -r '.postCreateCommand' "$(dc_of "$OUT_GO")" 2>/dev/null)"
if printf '%s' "$pcc" | grep -F 'bash scripts/install-ai-tools.sh' >/dev/null; then
  pass
else
  fail "postCreateCommand が install-ai-tools.sh を呼ばない: $pcc"
fi

it "wrangler と cloudflared の認証ディレクトリが named volume で永続化される"
cmp_go="$(compose_of "$OUT_GO")"
if grep -qE '^      - wrangler-storage:/home/vscode/\.config/\.wrangler$' "$cmp_go" \
   && grep -qE '^      - cloudflared-storage:/home/vscode/\.cloudflared$' "$cmp_go" \
   && grep -qE '^  wrangler-storage:' "$cmp_go" \
   && grep -qE '^  cloudflared-storage:' "$cmp_go"; then
  pass
else
  fail "compose.yaml に volume の定義かマウントが無い"
fi

it "所有権修復と実マウント検査の対象に入る"
if grep -qx 'fix_mount "/home/vscode/.config/.wrangler"' "$OUT_GO/scripts/fix-mount-owner.sh" \
   && grep -qx 'fix_mount "/home/vscode/.cloudflared"' "$OUT_GO/scripts/fix-mount-owner.sh" \
   && grep -q 'check_mounted "/home/vscode/.config/.wrangler" "wrangler-storage"' "$OUT_GO/scripts/post-rebuild-check.sh" \
   && grep -q 'check_mounted "/home/vscode/.cloudflared" "cloudflared-storage"' "$OUT_GO/scripts/post-rebuild-check.sh"; then
  pass
else
  fail "fix-mount-owner.sh か post-rebuild-check.sh に載っていない"
fi

it "post-rebuild-check.sh が cloudflared と wrangler の CLI を検査する"
if grep -q 'command -v cloudflared ' "$OUT_GO/scripts/post-rebuild-check.sh" \
   && grep -q 'command -v wrangler ' "$OUT_GO/scripts/post-rebuild-check.sh"; then
  pass
else
  fail "CLI の検査行が無い"
fi

it "acceptance-remote.sh が配られる"
assert_file_exists "$OUT_GO/scripts/acceptance-remote.sh"

it ".gitignore が wrangler の手元の secret とローカル状態・依存を外す（node を選ばない構成）"
missing=""
for pat in '.dev.vars' '.dev.vars.*' '!.dev.vars.example' '.env' '.env.*' '!.env.example' '.wrangler/' 'node_modules/'; do
  grep -qxF -- "$pat" "$OUT_GO/.gitignore" 2>/dev/null || missing="$missing $pat"
done
if [[ -z "$missing" ]]; then pass; else fail ".gitignore に無い:$missing"; fi

it "git の判定で .dev.vars・.env・node_modules が外れ、雛形は外れない"
gi_repo="$(new_workdir)/gi"
mkdir -p "$gi_repo/node_modules/x" "$gi_repo/.wrangler"
cp "$OUT_GO/.gitignore" "$gi_repo/.gitignore"
( cd "$gi_repo" && git init -q . \
  && touch .dev.vars .dev.vars.staging .dev.vars.example .env .env.example node_modules/x/a .wrangler/s )
ignored="$(cd "$gi_repo" && git status --porcelain --ignored | sed -n 's/^!! //p' | sort | tr '\n' ' ')"
untracked="$(cd "$gi_repo" && git status --porcelain -uall | sed -n 's/^?? //p' | sort | tr '\n' ' ')"
if [[ "$ignored" == *".dev.vars "* && "$ignored" == *".dev.vars.staging"* && "$ignored" == *".env "* \
      && "$ignored" == *"node_modules/"* && "$ignored" == *".wrangler/"* \
      && "$untracked" == *".dev.vars.example"* && "$untracked" == *".env.example"* ]]; then
  pass
else
  fail "ignored=[$ignored] untracked=[$untracked]"
fi

it "生成された compose が妥当な YAML として読める"
if python3 -c 'import yaml' >/dev/null 2>&1; then
  if python3 -c 'import sys,yaml; yaml.safe_load(open(sys.argv[1]))' "$cmp_go" >/dev/null 2>&1; then
    pass
  else
    fail "compose.yaml を YAML として解釈できない"
  fi
else
  pass
fi

it "doctor.sh が cloudflared の feature を印に cloudflared と wrangler を検査する"
if grep -F '"devcontainers-extra/features/cloudflared:cloudflared"' "$PKG_DIR/doctor.sh" >/dev/null \
   && grep -F '"devcontainers-extra/features/cloudflared:wrangler"' "$PKG_DIR/doctor.sh" >/dev/null; then
  pass
else
  fail "doctor.sh の対応表に cloudflared / wrangler が無い"
fi

# ── node を選んだ構成との併用 ────────────────────────────────────────────────

OUT_NODE="$(new_workdir)/p"
run_bootstrap "$OUT_NODE" --with-cloudflare >/dev/null 2>&1

it "--languages node との併用で node feature が 1 つだけ入る"
n="$(jsonc_strip "$(dc_of "$OUT_NODE")" | grep -cF "\"$NODE_FEATURE\"" || true)"
assert_eq "$n" "1" "node feature の出現数"

it "aws / gcp との併用でも Terraform は 1 つだけ入る"
OUT_ALL="$(new_workdir)/p"
run_bootstrap "$OUT_ALL" --with-aws --with-gcp --with-cloudflare >/dev/null 2>&1
n="$(jsonc_strip "$(dc_of "$OUT_ALL")" | grep -cF "\"$TF_FEATURE\"" || true)"
assert_eq "$n" "1" "terraform feature の出現数"

# ── 未指定 ────────────────────────────────────────────────────────────────────

it "フラグを指定しなければ cloudflare 関連が 1 行も入らない"
OUT_NONE="$(new_workdir)/p"
run_bootstrap "$OUT_NONE" >/dev/null 2>&1
hits="$(grep -rniE 'cloudflare|wrangler|\.dev\.vars' "$OUT_NONE" 2>/dev/null | head -n 5)"
if [[ -z "$hits" ]]; then pass; else fail "cloudflare 関連が残っている: $hits"; fi

it "--with-aws 単独でも cloudflare 関連が 1 行も入らない"
OUT_AWS="$(new_workdir)/p"
run_bootstrap "$OUT_AWS" --with-aws >/dev/null 2>&1
hits="$(grep -rniE 'cloudflare|wrangler|\.dev\.vars' "$OUT_AWS" 2>/dev/null | head -n 5)"
if [[ -z "$hits" ]]; then pass; else fail "cloudflare 関連が残っている: $hits"; fi

it "node も --with-cloudflare も選ばなければ node feature は入らない（随伴の対照群）"
OUT_GO_NONE="$(new_workdir)/p"
gen_lang "$OUT_GO_NONE" go
if ! has_feature "$OUT_GO_NONE" "$NODE_FEATURE"; then pass; else fail "選んでいない node feature が入っている"; fi

# ── --upgrade --without-cloudflare ──────────────────────────────────────────

it "--upgrade --without-cloudflare で配線が外れ、記録の flags からも消える"
OUT_UP="$(new_workdir)/p"
gen_lang "$OUT_UP" go --with-cloudflare
up_out="$(bash "$BOOTSTRAP" --upgrade --output-dir "$OUT_UP" --without-cloudflare 2>&1)"
up_rc=$?
hits="$(grep -rniE 'cloudflare|wrangler|\.dev\.vars' "$OUT_UP" --exclude=ORIGIN 2>/dev/null | head -n 5)"
flags="$(sed -n 's/^flags=//p' "$OUT_UP/.devcontainer/ORIGIN")"
if [[ "$up_rc" == "0" && -z "$hits" && ",$flags," != *",cloudflare,"* ]] \
   && ! has_feature "$OUT_UP" "$NODE_FEATURE" && ! has_feature "$OUT_UP" "$TF_FEATURE" \
   && [[ ! -e "$OUT_UP/scripts/acceptance-remote.sh" ]]; then
  pass
else
  fail "rc=$up_rc flags=$flags 残り: $hits / $(printf '%s' "$up_out" | tail -n 3)"
fi

exit_with_result
