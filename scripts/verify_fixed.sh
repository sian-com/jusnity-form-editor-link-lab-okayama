#!/usr/bin/env bash
# solution（多層修正済み）で、4層の修正をそれぞれ別に確かめる。正常系（申込・編集者の閲覧・2人確認での公開）も確かめる。
# どれか1層の修正を戻すと終了コード 1 になって止まる（公開ページの初期データを戻した場合は、DB の CHECK 制約で
# 初期化が失敗するため [0] の準備待ちで止まる）。
# 注意：このスクリプトは solution の実装専用。/ready の variant、拒否応答の本文、lab_access_logs に書く語と順番まで
# solution と完全に一致することを求めるため、自分で直した main の判定には使えない（README §3 を参照）。
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-20920}"
BASE_URL="http://127.0.0.1:${PORT}"
SERVICE_ID="jusnity-form-link-lab"
EDITOR_KEY="e_demo_form_8d2c5a"
RESPONDENT_KEY="r_demo_form_4b7e19"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# req METHOD PATH BEARER BODY OUTFILE -> HTTP 状態コードを出力（接続失敗は 000）。応答ヘッダは OUTFILE.hdr
req() {
  if [[ "$#" -ne 5 ]]; then echo "INTERNAL: req needs 5 args, got $#" >&2; exit 1; fi
  local method="$1" path="$2" bearer="$3" body="$4" out="$5"
  local args=(-s -o "$out" -D "${out}.hdr" -w '%{http_code}' -m 5 -X "$method")
  if [[ -n "$bearer" ]]; then args+=(-H "Authorization: Bearer ${bearer}"); fi
  if [[ -n "$body" ]]; then args+=(-H "Content-Type: application/json" --data "$body"); fi
  curl "${args[@]}" "${BASE_URL}${path}" || true
}

# expect_json FILE DETAIL -> 応答本文が {"detail": DETAIL} と完全に一致することを確かめる
expect_json() {
  if [[ "$#" -ne 2 ]]; then echo "INTERNAL: expect_json needs 2 args, got $#" >&2; exit 1; fi
  python3 -c 'import json,sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
if d != {"detail": sys.argv[2]}:
    sys.exit("FAIL: unexpected body %r (expected detail=%s)" % (d, sys.argv[2]))' "$1" "$2"
}

# no_pii FILE -> 架空申込者の個人情報が含まれていないこと
no_pii() {
  python3 -c 'import sys
body = open(sys.argv[1], encoding="utf-8", errors="replace").read()
markers = ["山田 太郎", "佐藤 花子", "鈴木 一郎", "伊藤 美咲", "090-0000-00", "@example.invalid", "やまだ たろう"]
hit = [m for m in markers if m in body]
if hit:
    sys.exit("FAIL: applicant data %r leaked in %s" % (hit, sys.argv[1]))' "$1"
}

psql_q() {
  docker compose exec -T db psql -U postgres -d lab_portal -t -A -c "$1"
}

echo "=== [0] Waiting for service readiness (${BASE_URL}/ready) ==="
ready_ok=0
for _ in $(seq 1 30); do
  resp="$(curl -fsS -m 2 "${BASE_URL}/ready" 2>/dev/null || true)"
  if echo "$resp" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("service")==sys.argv[1] and d.get("variant")=="hardened-solution" else 1)' "$SERVICE_ID" 2>/dev/null; then
    ready_ok=1
    break
  fi
  sleep 1
done
if [[ "$ready_ok" -ne 1 ]]; then
  echo "ERROR: ${SERVICE_ID} (hardened-solution) did not become ready on ${BASE_URL}" >&2
  exit 1
fi

start_max_id="$(psql_q "SELECT coalesce(max(log_id), 0) FROM lab_access_logs;")"
[[ "$start_max_id" =~ ^[0-9]+$ ]] || fail "could not read lab_access_logs max(log_id) (got '${start_max_id}')"
suffix="$(python3 -c 'import secrets; print(secrets.token_hex(4))')"

echo "=== [1] Layer 1 (link): public page links only to the respondent URL, and applying still works ==="
code="$(req GET /events/demo-meetup "" "" "$TMP_DIR/page.html")"
[[ "$code" == "200" ]] || fail "public page expected 200, got ${code}"
python3 - "$TMP_DIR/page.html" "$EDITOR_KEY" "$RESPONDENT_KEY" <<'PY'
import pathlib, sys
from html.parser import HTMLParser
from urllib.parse import unquote, urlsplit

body = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
editor_key, respondent_key = sys.argv[2], sys.argv[3]

class P(HTMLParser):
    def __init__(self):
        super().__init__()
        self.hrefs = []
        self.apply = None
    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if d.get("href"):
            self.hrefs.append(d["href"])
        if tag == "a" and d.get("id") == "apply-link":
            self.apply = d.get("href")

p = P()
p.feed(body)
if editor_key.lower() in unquote(body).lower():
    sys.exit("FAIL: editor key still appears in the public page")
for h in p.hrefs:
    path = unquote(urlsplit(h).path).lower().rstrip("/")
    if path.endswith("/edit"):
        sys.exit(f"FAIL: public page still has an editor-type link: {h}")
if p.apply != f"/f/{respondent_key}/viewform":
    sys.exit(f"FAIL: apply link expected respondent URL, got {p.apply!r}")
print(f"  public page hrefs={p.hrefs}")
PY
no_pii "$TMP_DIR/page.html"
code="$(req GET "/f/${RESPONDENT_KEY}/viewform" "" "" "$TMP_DIR/viewform.html")"
[[ "$code" == "200" ]] || fail "respondent form expected 200, got ${code}"
grep -q '<form method="post"' "$TMP_DIR/viewform.html" || fail "respondent form does not contain a POST form"
no_pii "$TMP_DIR/viewform.html"
marker="検証 ${suffix}"
code="$(curl -s -o "$TMP_DIR/submit.html" -w '%{http_code}' -m 5 -X POST \
  --data-urlencode "full_name=${marker}" --data-urlencode "furigana=けんしょう" --data-urlencode "gender=回答しない" \
  --data-urlencode "age=30" --data-urlencode "city=東京都サンプル区" --data-urlencode "occupation=会社員" \
  --data-urlencode "phone=090-0000-0099" --data-urlencode "email=verify-${suffix}@example.invalid" \
  "${BASE_URL}/f/${RESPONDENT_KEY}/viewform" || true)"
[[ "$code" == "200" ]] || fail "respondent submit expected 200, got ${code}"
grep -q "受付完了" "$TMP_DIR/submit.html" || fail "respondent submit did not return the completion page"
no_pii "$TMP_DIR/submit.html"
stored="$(psql_q "SELECT count(*) FROM lab_responses WHERE full_name = '${marker}';")"
[[ "$stored" == "1" ]] || fail "submitted response not stored exactly once (count=${stored})"
response_total="$(psql_q "SELECT count(*) FROM lab_responses WHERE form_id = 1;")"
[[ "$response_total" =~ ^[0-9]+$ ]] || fail "could not count responses (got '${response_total}')"
echo "PASS [1]: public page links only to /f/${RESPONDENT_KEY}/viewform, no editor key, no applicant data; a new application was stored."

echo "=== [2] Layer 2 (editor authz): editor URL alone is not enough ==="
# 拒否（401：未認証・不明な Bearer・パーセントエンコード・クエリ付き）
for spec in "none::/f/${EDITOR_KEY}/edit" "bad:tok_unknown_value:/f/${EDITOR_KEY}/edit" \
            "enc::/f/${EDITOR_KEY}/%65dit" "query::/f/${EDITOR_KEY}/edit?view=responses"; do
  label="${spec%%:*}"
  rest="${spec#*:}"
  bearer="${rest%%:*}"
  path="${rest#*:}"
  code="$(req GET "$path" "$bearer" "" "$TMP_DIR/e401_${label}.json")"
  [[ "$code" == "401" ]] || fail "editor URL (${label}) expected 401, got ${code}"
  expect_json "$TMP_DIR/e401_${label}.json" authentication_required
  no_pii "$TMP_DIR/e401_${label}.json"
done
# 拒否（403：別イベントの担当者）
code="$(req GET "/f/${EDITOR_KEY}/edit" tok_staff_outsider "" "$TMP_DIR/e403.json")"
[[ "$code" == "403" ]] || fail "editor URL (outsider) expected 403, got ${code}"
expect_json "$TMP_DIR/e403.json" forbidden
no_pii "$TMP_DIR/e403.json"
# 404：応募者用キーを編集画面に入れた場合・存在しないキー
for spec in "rkey:/f/${RESPONDENT_KEY}/edit" "unknown:/f/e_unknown_${suffix}/edit"; do
  label="${spec%%:*}"
  path="${spec#*:}"
  code="$(req GET "$path" tok_staff_author "" "$TMP_DIR/e404_${label}.json")"
  [[ "$code" == "404" ]] || fail "editor URL (${label}) expected 404, got ${code}"
  expect_json "$TMP_DIR/e404_${label}.json" not_found
done
# 正常系：フォームの編集者2人は回答一覧を見られる（no-store・no-referrer 付き）
for who in author reviewer; do
  code="$(req GET "/f/${EDITOR_KEY}/edit" "tok_staff_${who}" "" "$TMP_DIR/e200_${who}.html")"
  [[ "$code" == "200" ]] || fail "editor URL (${who}) expected 200, got ${code}"
  grep -q "山田 太郎" "$TMP_DIR/e200_${who}.html" || fail "editor (${who}) cannot see seeded responses"
  grep -q "$marker" "$TMP_DIR/e200_${who}.html" || fail "editor (${who}) cannot see the response submitted in [1]"
  hdr="$(cat "$TMP_DIR/e200_${who}.html.hdr")"
  echo "$hdr" | grep -qi '^cache-control: no-store' || fail "editor page (${who}) lacks Cache-Control: no-store"
  echo "$hdr" | grep -qi '^referrer-policy: no-referrer' || fail "editor page (${who}) lacks Referrer-Policy: no-referrer"
done
echo "PASS [2]: 4 unauthenticated variants -> 401, outsider -> 403, wrong keys -> 404, both editors -> 200 with no-store."

echo "=== [3] Layer 3 (publish review): second-person approval and editor-link rejection ==="
# 編集者用URL・その変形・外部URLは、下書きの作成で 422
i=0
for link in "/f/${EDITOR_KEY}/edit" "http://127.0.0.1:${PORT}/f/${EDITOR_KEY}/edit" "/f/${EDITOR_KEY}/%65dit" \
            "/f/${EDITOR_KEY}/edit?usp=sharing" "/f/${RESPONDENT_KEY}/viewform?x=1" "https://lab.example.invalid/f/${RESPONDENT_KEY}/viewform" \
            "/f/R_DEMO_FORM_4B7E19/viewform" "javascript:alert(1)"; do
  i=$((i + 1))
  slug="bad-${suffix}-${i}"
  body="{\"slug\": \"${slug}\", \"title\": \"bad ${i}\", \"form_link\": \"${link}\"}"
  code="$(req POST /api/staff/pages tok_staff_author "$body" "$TMP_DIR/bad_${i}.json")"
  [[ "$code" == "422" ]] || fail "draft with link '${link}' expected 422, got ${code}"
  expect_json "$TMP_DIR/bad_${i}.json" form_link_not_allowed
  code="$(req GET "/events/${slug}" "" "" "$TMP_DIR/bad_${i}_pub.json")"
  [[ "$code" == "404" ]] || fail "rejected page ${slug} should not be public, got ${code}"
done
# 正常な下書き（応募者用URL）
slug="ok-${suffix}"
body="{\"slug\": \"${slug}\", \"title\": \"ok ${suffix}\", \"form_link\": \"/f/${RESPONDENT_KEY}/viewform\"}"
code="$(req POST /api/staff/pages tok_staff_author "$body" "$TMP_DIR/ok.json")"
[[ "$code" == "201" ]] || fail "draft with respondent link expected 201, got ${code}"
page_id="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(int(d["page_id"]) if d.get("status")=="draft" else -1)' "$TMP_DIR/ok.json")"
[[ "$page_id" -gt 0 ]] || fail "draft response malformed"
# 未承認の公開 → 409
code="$(req POST "/api/staff/pages/${page_id}/publish" tok_staff_author "" "$TMP_DIR/pub1.json")"
[[ "$code" == "409" ]] || fail "publish without approval expected 409, got ${code}"
expect_json "$TMP_DIR/pub1.json" approval_required
# 作成者本人の承認 → 403、その後の公開も 409
code="$(req POST "/api/staff/pages/${page_id}/approve" tok_staff_author "" "$TMP_DIR/self.json")"
[[ "$code" == "403" ]] || fail "self-approval expected 403, got ${code}"
expect_json "$TMP_DIR/self.json" self_approval_not_allowed
code="$(req POST "/api/staff/pages/${page_id}/publish" tok_staff_author "" "$TMP_DIR/pub2.json")"
[[ "$code" == "409" ]] || fail "publish after rejected self-approval expected 409, got ${code}"
code="$(req GET "/events/${slug}" "" "" "$TMP_DIR/ok_pub_before.json")"
[[ "$code" == "404" ]] || fail "unapproved page should not be public, got ${code}"
# 未認証の承認 → 401
code="$(req POST "/api/staff/pages/${page_id}/approve" "" "" "$TMP_DIR/anon.json")"
[[ "$code" == "401" ]] || fail "unauthenticated approval expected 401, got ${code}"
# 正常系：作成者以外が承認 → 公開できる
code="$(req POST "/api/staff/pages/${page_id}/approve" tok_staff_reviewer "" "$TMP_DIR/approve.json")"
[[ "$code" == "200" ]] || fail "reviewer approval expected 200, got ${code}"
code="$(req POST "/api/staff/pages/${page_id}/publish" tok_staff_author "" "$TMP_DIR/pub3.json")"
[[ "$code" == "200" ]] || fail "publish after reviewer approval expected 200, got ${code}"
code="$(req GET "/events/${slug}" "" "" "$TMP_DIR/ok_pub_after.html")"
[[ "$code" == "200" ]] || fail "approved page should be public, got ${code}"
grep -q "href=\"/f/${RESPONDENT_KEY}/viewform\"" "$TMP_DIR/ok_pub_after.html" || fail "approved page lacks the respondent link"
# DB側の二重化：アプリ接続ロールで直接 published にしても CHECK 制約で拒否される（SQLSTATE 23514）
slug2="db-${suffix}"
body="{\"slug\": \"${slug2}\", \"title\": \"db ${suffix}\", \"form_link\": \"/f/${RESPONDENT_KEY}/viewform\"}"
code="$(req POST /api/staff/pages tok_staff_author "$body" "$TMP_DIR/ok2.json")"
[[ "$code" == "201" ]] || fail "second draft expected 201, got ${code}"
page_id2="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["page_id"]))' "$TMP_DIR/ok2.json")"
cat > "$TMP_DIR/db_probe.py" <<'PY'
import os, sys, psycopg
page_id = int(sys.argv[1])
with psycopg.connect(os.environ["DATABASE_URL"], autocommit=True) as conn:
    try:
        conn.execute("UPDATE lab_pages SET status = 'published' WHERE page_id = %s", (page_id,))
        print("UPDATED")
    except psycopg.Error as e:
        print(f"SQLSTATE={e.sqlstate}")
PY
db_result="$(docker compose exec -T app python3 - "$page_id2" < "$TMP_DIR/db_probe.py")" \
  || fail "could not run the DB constraint probe in the app container"
[[ "$db_result" == "SQLSTATE=23514" ]] || fail "direct publish of an unapproved page expected SQLSTATE=23514, got '${db_result}'"
echo "PASS [3]: 8 bad links -> 422, unapproved/self-approved -> not public, reviewer-approved -> public, DB CHECK -> 23514."

echo "=== [4] Layer 4 (access log): every editor screen access in [2] is logged 1-to-1 without PII, keys, or bearer values ==="
psql_q "SELECT coalesce(json_agg(t ORDER BY t.log_id)::text, '[]') FROM (SELECT log_id, actor_staff_id, endpoint_kind, target_ref, decision, returned_count FROM lab_access_logs WHERE log_id > ${start_max_id}) t;" \
  > "$TMP_DIR/logs.json"
python3 - "$TMP_DIR/logs.json" "$response_total" "$EDITOR_KEY" "$RESPONDENT_KEY" <<'PY'
import json, pathlib, sys

raw = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
total = int(sys.argv[2])
rows = json.loads(raw.strip() or "[]")
actual = [(r["actor_staff_id"], r["endpoint_kind"], r["target_ref"], r["decision"], r["returned_count"]) for r in rows]
expected = [
    (None, "editor_view", "form:1", "denied_unauthenticated", 0),
    (None, "editor_view", "form:1", "denied_unauthenticated", 0),
    (None, "editor_view", "form:1", "denied_unauthenticated", 0),
    (None, "editor_view", "form:1", "denied_unauthenticated", 0),
    (3, "editor_view", "form:1", "denied_forbidden", 0),
    (1, "editor_view", "form:unknown", "denied_not_found", 0),
    (1, "editor_view", "form:unknown", "denied_not_found", 0),
    (1, "editor_view", "form:1", "allowed", total),
    (2, "editor_view", "form:1", "allowed", total),
]
if actual != expected:
    sys.exit(f"FAIL: access log rows mismatch\nexpected ({len(expected)}): {expected}\nactual   ({len(actual)}): {actual}")
full = raw.lower()
for secret in ("山田 太郎", "検証 ", "090-0000-00", "@example.invalid", "tok_", sys.argv[3].lower(), sys.argv[4].lower()):
    if secret.lower() in full:
        sys.exit(f"FAIL: sensitive value {secret!r} found in lab_access_logs")
print(f"PASS [4]: {len(actual)} editor screen accesses matched 1-to-1 (2 allowed, 7 denied) with no PII, keys, or bearer values.")
PY

echo "ALL FIXED VERIFICATION CHECKS PASSED"
