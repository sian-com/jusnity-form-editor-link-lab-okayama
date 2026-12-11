"""教材用の架空フォーム・ポータル（脆弱性のある構成：main ブランチ）。

実在のフォームサービスや団体のシステムを再現したものではありません。
公式発表で公表された構造（公開ページのリンク先に「編集者用URL」を設定した）を
教材として最小構成で置き換えたものです。
"""
import html
import os
import re
from urllib.parse import parse_qs

import psycopg
from fastapi import FastAPI, Request
from fastapi.responses import HTMLResponse, JSONResponse
from psycopg.rows import dict_row

SERVICE = "jusnity-form-link-lab"
VARIANT = "vulnerable-main"
DATABASE_URL = os.environ["DATABASE_URL"]

# 申込フォームの項目（すべて架空データ用）
FIELDS = [
    ("full_name", "氏名"),
    ("furigana", "ふりがな"),
    ("gender", "性別"),
    ("age", "年齢"),
    ("city", "お住まいの市町村"),
    ("occupation", "職業"),
    ("phone", "電話番号"),
    ("email", "メールアドレス"),
]
SLUG_RE = re.compile(r"^[a-z0-9-]{3,64}$")

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)


def connect():
    return psycopg.connect(DATABASE_URL, row_factory=dict_row, autocommit=True)


def esc(value) -> str:
    return html.escape("" if value is None else str(value), quote=True)


def render(title: str, body: str, status: int = 200, headers: dict | None = None) -> HTMLResponse:
    doc = (
        '<!doctype html><html lang="ja"><head><meta charset="utf-8">'
        f"<title>{esc(title)}</title></head><body>{body}"
        "<hr><p><small>教材用の架空ポータル（実在のサービスではありません）</small></p></body></html>"
    )
    return HTMLResponse(doc, status_code=status, headers=headers)


def error(status: int, detail: str) -> JSONResponse:
    return JSONResponse({"detail": detail}, status_code=status)


def current_staff(conn, request: Request):
    auth = request.headers.get("authorization", "")
    if not auth.lower().startswith("bearer "):
        return None
    value = auth[7:].strip()
    if not value:
        return None
    return conn.execute(
        "SELECT staff_id, login_name, display_name FROM lab_staff WHERE staff_key = %s", (value,)
    ).fetchone()


@app.get("/ready")
def ready():
    with connect() as conn:
        n = conn.execute("SELECT count(*) AS n FROM lab_forms").fetchone()["n"]
    return {"service": SERVICE, "variant": VARIANT, "forms_seeded": n}


@app.get("/", response_class=HTMLResponse)
def index():
    with connect() as conn:
        rows = conn.execute(
            "SELECT slug, title FROM lab_pages WHERE status = 'published' ORDER BY page_id"
        ).fetchall()
    items = "".join(f'<li><a href="/events/{esc(r["slug"])}">{esc(r["title"])}</a></li>' for r in rows)
    return render("デモ・ポータル", f"<h1>デモ・ポータル</h1><ul>{items}</ul>")


# ---- 公開ページ（イベント紹介） -------------------------------------------------

@app.get("/events/{slug}")
def event_page(slug: str):
    with connect() as conn:
        row = conn.execute(
            "SELECT title, form_link FROM lab_pages WHERE slug = %s AND status = 'published'", (slug,)
        ).fetchone()
    if not row:
        return error(404, "not_found")
    body = (
        f"<h1>{esc(row['title'])}</h1>"
        "<p>教材用の架空イベントの紹介ページです。日時・会場・定員はすべて架空です。</p>"
        f'<p><a id="apply-link" href="{esc(row["form_link"])}">申込フォームはこちら</a></p>'
    )
    return render(row["title"], body)


# ---- フォーム：応募者用URL ------------------------------------------------------

@app.get("/f/{key}/viewform")
def respondent_form(key: str):
    with connect() as conn:
        form = conn.execute("SELECT title FROM lab_forms WHERE respondent_key = %s", (key,)).fetchone()
    if not form:
        return error(404, "not_found")
    inputs = "".join(
        f'<p><label>{esc(label)} <input name="{name}" required></label></p>' for name, label in FIELDS
    )
    body = (
        f"<h1>{esc(form['title'])}</h1>"
        f'<form method="post" action="/f/{esc(key)}/viewform">{inputs}'
        '<p><button type="submit">申し込む</button></p></form>'
    )
    return render(form["title"], body)


@app.post("/f/{key}/viewform")
async def respondent_submit(key: str, request: Request):
    raw = (await request.body()).decode("utf-8", "replace")
    parsed = parse_qs(raw, keep_blank_values=True)
    values = {name: (parsed.get(name) or [""])[0].strip() for name, _ in FIELDS}
    if any(not v or len(v) > 200 for v in values.values()):
        return error(400, "invalid_input")
    try:
        age = int(values["age"])
    except ValueError:
        return error(400, "invalid_input")
    if not 18 <= age <= 120:
        return error(400, "invalid_input")
    with connect() as conn:
        form = conn.execute("SELECT form_id, title FROM lab_forms WHERE respondent_key = %s", (key,)).fetchone()
        if not form:
            return error(404, "not_found")
        conn.execute(
            "INSERT INTO lab_responses (form_id, full_name, furigana, gender, age, city, occupation, phone, email)"
            " VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)",
            (form["form_id"], values["full_name"], values["furigana"], values["gender"], age,
             values["city"], values["occupation"], values["phone"], values["email"]),
        )
    return render("受付完了", "<h1>受付完了</h1><p>お申込みを受け付けました。</p>")


# ---- フォーム：編集者用URL -----------------------------------------------------

@app.get("/f/{key}/edit")
def editor_view(key: str):
    # 脆弱性のある構成：URL（editor_key）を知っていれば、ログインなしで誰でも回答一覧を閲覧できる
    with connect() as conn:
        form = conn.execute(
            "SELECT form_id, title, respondent_key FROM lab_forms WHERE editor_key = %s", (key,)
        ).fetchone()
        if not form:
            return error(404, "not_found")
        rows = conn.execute(
            "SELECT full_name, furigana, gender, age, city, occupation, phone, email"
            " FROM lab_responses WHERE form_id = %s ORDER BY response_id",
            (form["form_id"],),
        ).fetchall()
    head = "".join(f"<th>{esc(label)}</th>" for _, label in FIELDS)
    trs = "".join("<tr>" + "".join(f"<td>{esc(r[name])}</td>" for name, _ in FIELDS) + "</tr>" for r in rows)
    body = (
        f"<h1>編集画面：{esc(form['title'])}</h1>"
        f"<p>応募者用URL（公開ページに貼るのはこちら）：/f/{esc(form['respondent_key'])}/viewform</p>"
        f"<p>回答 {len(rows)} 件</p><table><tr>{head}</tr>{trs}</table>"
    )
    return render("編集画面", body)


# ---- 担当者API（ページ作成・確認・公開） -------------------------------------------

@app.get("/api/staff/forms")
def staff_forms(request: Request):
    with connect() as conn:
        staff = current_staff(conn, request)
        if not staff:
            return error(401, "authentication_required")
        rows = conn.execute(
            "SELECT f.form_id, f.title, f.respondent_key, f.editor_key FROM lab_forms f"
            " JOIN lab_form_editors e ON e.form_id = f.form_id WHERE e.staff_id = %s ORDER BY f.form_id",
            (staff["staff_id"],),
        ).fetchall()
    return {
        "forms": [
            {
                "form_id": r["form_id"],
                "title": r["title"],
                "respondent_url": f"/f/{r['respondent_key']}/viewform",
                "editor_url": f"/f/{r['editor_key']}/edit",
            }
            for r in rows
        ]
    }


@app.post("/api/staff/pages")
async def create_page(request: Request):
    with connect() as conn:
        staff = current_staff(conn, request)
        if not staff:
            return error(401, "authentication_required")
        try:
            data = await request.json()
        except Exception:
            return error(400, "invalid_json")
        if not isinstance(data, dict):
            return error(400, "invalid_input")
        slug, title, form_link = (str(data.get(k) or "").strip() for k in ("slug", "title", "form_link"))
        if not SLUG_RE.match(slug) or not title or not form_link or len(title) > 200 or len(form_link) > 500:
            return error(400, "invalid_input")
        # 脆弱性のある構成：リンク先の種類（応募者用か編集者用か）を確かめない
        try:
            row = conn.execute(
                "INSERT INTO lab_pages (slug, title, form_link, author_staff_id) VALUES (%s, %s, %s, %s)"
                " RETURNING page_id",
                (slug, title, form_link, staff["staff_id"]),
            ).fetchone()
        except psycopg.errors.UniqueViolation:
            return error(409, "slug_taken")
    return JSONResponse({"page_id": row["page_id"], "slug": slug, "status": "draft"}, status_code=201)


@app.post("/api/staff/pages/{page_id}/approve")
def approve_page(page_id: int, request: Request):
    with connect() as conn:
        staff = current_staff(conn, request)
        if not staff:
            return error(401, "authentication_required")
        # 脆弱性のある構成：作成者本人の「確認」も受け付ける（2人目の確認になっていない）
        row = conn.execute(
            "UPDATE lab_pages SET approved_by = %s, approved_at = now() WHERE page_id = %s RETURNING page_id",
            (staff["staff_id"], page_id),
        ).fetchone()
    if not row:
        return error(404, "not_found")
    return {"page_id": page_id, "status": "approved", "approved_by": staff["staff_id"]}


@app.post("/api/staff/pages/{page_id}/publish")
def publish_page(page_id: int, request: Request):
    with connect() as conn:
        staff = current_staff(conn, request)
        if not staff:
            return error(401, "authentication_required")
        # 脆弱性のある構成：確認の有無を見ずに公開する
        row = conn.execute(
            "UPDATE lab_pages SET status = 'published', published_at = now() WHERE page_id = %s RETURNING slug",
            (page_id,),
        ).fetchone()
    if not row:
        return error(404, "not_found")
    return {"page_id": page_id, "slug": row["slug"], "status": "published"}
