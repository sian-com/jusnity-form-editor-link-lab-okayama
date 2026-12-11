#!/usr/bin/env bash
# main（脆弱性のある構成）で、公表された構造と教材用に足した3つの論点が再現できることを確かめる。
# 1つでも期待どおりでなければ終了コード 1 で止まる。
set -euo pipefail

cd "$(dirname "$0")/.."
PORT="${LAB_PORT:-20920}"
BASE_URL="http://127.0.0.1:${PORT}"
SERVICE_ID="jusnity-form-link-lab"
EDITOR_KEY="e_demo_form_8d2c5a"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# req METHOD PATH BEARER BODY OUTFILE -> HTTP 状態コードを出力（接続失敗は 000）
req() {
  if [[ "$#" -ne 5 ]]; then echo "INTERNAL: req needs 5 args, got $#" >&2; exit 1; fi
  local method="$1" path="$2" bearer="$3" body="$4" out="$5"
  local args=(-s -o "$out" -w '%{http_code}' -m 5 -X "$method")
  if [[ -n "$bearer" ]]; then args+=(-H "Authorization: Bearer ${bearer}"); fi
  if [[ -n "$body" ]]; then args+=(-H "Content-Type: application/json" --data "$body"); fi
  curl "${args[@]}" "${BASE_URL}${path}" || true
}

psql_q() {
  docker compose exec -T db psql -U postgres -d lab_portal -t -A -c "$1"
}

echo "=== [0] Waiting for service readiness (${BASE_URL}/ready) ==="
ready_ok=0
for _ in $(seq 1 30); do
  resp="$(curl -fsS -m 2 "${BASE_URL}/ready" 2>/dev/null || true)"
  if echo "$resp" | python3 -c 'import sys,json; d=json.load(sys.stdin); sys.exit(0 if d.get("service")==sys.argv[1] else 1)' "$SERVICE_ID" 2>/dev/null; then
    ready_ok=1
    break
  fi
  sleep 1
done
if [[ "$ready_ok" -ne 1 ]]; then
  echo "ERROR: ${SERVICE_ID} did not become ready on ${BASE_URL} (another service on this port?)" >&2
  exit 1
fi

pre_logs="$(psql_q "SELECT count(*) FROM lab_access_logs;")"
if ! [[ "$pre_logs" =~ ^[0-9]+$ ]]; then fail "could not read lab_access_logs count (got '${pre_logs}')"; fi

echo "=== [1] Public event page links to the editor URL; following it without login shows all applicants ==="
code="$(req GET /events/demo-meetup "" "" "$TMP_DIR/page.html")"
[[ "$code" == "200" ]] || fail "public page expected 200, got ${code}"
cat > "$TMP_DIR/apply_link.py" <<'PY'
import pathlib, sys
from html.parser import HTMLParser

class P(HTMLParser):
    def __init__(self):
        super().__init__()
        self.link = None
    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if tag == "a" and d.get("id") == "apply-link":
            self.link = d.get("href")

p = P()
p.feed(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
if not p.link or not p.link.startswith("/"):
    sys.exit("FAIL: apply link not found on public page")
print(p.link)
PY
link="$(python3 "$TMP_DIR/apply_link.py" "$TMP_DIR/page.html")"
echo "apply link on public page: ${link}"
code="$(req GET "$link" "" "" "$TMP_DIR/linked.html")"
[[ "$code" == "200" ]] || fail "following the apply link expected 200, got ${code}"
python3 - "$TMP_DIR/linked.html" <<'PY'
import pathlib, sys
body = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
need = ["山田 太郎", "佐藤 花子", "090-0000-0011", "taro.yamada@example.invalid", "東京都サンプル区",
        "氏名", "ふりがな", "性別", "年齢", "お住まいの市町村", "職業", "電話番号", "メールアドレス"]
missing = [m for m in need if m not in body]
if missing:
    sys.exit(f"FAIL: linked page did not expose applicant list (missing {missing})")
rows = body.count("<tr>") - 1
if rows < 4:
    sys.exit(f"FAIL: expected >= 4 applicant rows, got {rows}")
print(f"REPRODUCED [1]: the apply link points to the editor URL and shows {rows} applicants (8 fields) without login.")
PY

echo "=== [2] Editor URL needs no login (no header / unknown bearer / staff of another event) ==="
for who in "none:" "bad:tok_unknown_value" "outsider:tok_staff_outsider"; do
  label="${who%%:*}"
  bearer="${who#*:}"
  code="$(req GET "/f/${EDITOR_KEY}/edit" "$bearer" "" "$TMP_DIR/edit_${label}.html")"
  [[ "$code" == "200" ]] || fail "editor URL (${label}) expected 200 on vulnerable main, got ${code}"
  grep -q "090-0000-0022" "$TMP_DIR/edit_${label}.html" || fail "editor URL (${label}) did not show applicant data"
done
echo "REPRODUCED [2]: anyone who knows the editor URL can read applicant data (no auth, unknown bearer, outsider)."

echo "=== [3] A page with an editor link can be self-approved and published without a second person ==="
suffix="$(python3 -c 'import secrets; print(secrets.token_hex(4))')"
slug="repro-${suffix}"
body="{\"slug\": \"${slug}\", \"title\": \"repro ${suffix}\", \"form_link\": \"/f/${EDITOR_KEY}/edit\"}"
code="$(req POST /api/staff/pages tok_staff_author "$body" "$TMP_DIR/create.json")"
[[ "$code" == "201" ]] || fail "creating a draft with an editor link expected 201, got ${code}"
page_id="$(python3 -c 'import json,sys; print(int(json.load(open(sys.argv[1]))["page_id"]))' "$TMP_DIR/create.json")"
code="$(req POST "/api/staff/pages/${page_id}/approve" tok_staff_author "" "$TMP_DIR/approve.json")"
[[ "$code" == "200" ]] || fail "self-approval expected 200 on vulnerable main, got ${code}"
code="$(req POST "/api/staff/pages/${page_id}/publish" tok_staff_author "" "$TMP_DIR/publish.json")"
[[ "$code" == "200" ]] || fail "publishing expected 200 on vulnerable main, got ${code}"
code="$(req GET "/events/${slug}" "" "" "$TMP_DIR/published.html")"
[[ "$code" == "200" ]] || fail "published page expected 200, got ${code}"
grep -q "/f/${EDITOR_KEY}/edit" "$TMP_DIR/published.html" || fail "published page does not contain the editor link"
echo "REPRODUCED [3]: page ${slug} with an editor link was self-approved and published by its author alone."

echo "=== [4] Editor screen accesses leave no access log ==="
post_logs="$(psql_q "SELECT count(*) FROM lab_access_logs;")"
if [[ "$post_logs" != "$pre_logs" ]]; then
  fail "expected 0 new access logs on vulnerable main (pre=${pre_logs}, post=${post_logs})"
fi
echo "REPRODUCED [4]: 4 editor screen accesses in this run, new access log rows = 0."

echo "ALL VULNERABILITY REPRODUCTION CHECKS PASSED"
