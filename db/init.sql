-- 教材用の架空データです。実在の人物・団体・サービスとは関係ありません。
-- 架空のフォーム・ポータル：フォームには「応募者用URL」と「編集者用URL」の2つがあり、
-- 公開ページ（イベント紹介）から申込フォームへリンクする構成。

CREATE ROLE lab_app LOGIN PASSWORD 'lab_app_demo_pass';

-- ポータルの担当者アカウント（Bearer の値は教材用の固定値）
CREATE TABLE lab_staff (
    staff_id     INTEGER PRIMARY KEY,
    login_name   TEXT NOT NULL UNIQUE,
    display_name TEXT NOT NULL,
    staff_key    TEXT NOT NULL UNIQUE
);

INSERT INTO lab_staff (staff_id, login_name, display_name, staff_key) VALUES
    (1, 'staff_author',   'デモ担当A（ページ作成者）', 'tok_staff_author'),
    (2, 'staff_reviewer', 'デモ担当B（確認者）',       'tok_staff_reviewer'),
    (3, 'staff_outsider', 'デモ担当C（別イベント）',   'tok_staff_outsider');

-- フォーム：応募者用（respondent_key）と編集者用（editor_key）の2種類のURLを持つ
CREATE TABLE lab_forms (
    form_id        INTEGER PRIMARY KEY,
    title          TEXT NOT NULL,
    respondent_key TEXT NOT NULL UNIQUE,
    editor_key     TEXT NOT NULL UNIQUE
);

INSERT INTO lab_forms (form_id, title, respondent_key, editor_key) VALUES
    (1, '交流イベント（デモ）参加申込フォーム', 'r_demo_form_4b7e19', 'e_demo_form_8d2c5a');

-- フォームの編集者（回答一覧を見てよい担当者）
CREATE TABLE lab_form_editors (
    form_id  INTEGER NOT NULL REFERENCES lab_forms(form_id),
    staff_id INTEGER NOT NULL REFERENCES lab_staff(staff_id),
    PRIMARY KEY (form_id, staff_id)
);

INSERT INTO lab_form_editors (form_id, staff_id) VALUES (1, 1), (1, 2);

-- 申込（回答）：公式発表に列挙された項目の種類に合わせた架空の8項目
CREATE TABLE lab_responses (
    response_id  SERIAL PRIMARY KEY,
    form_id      INTEGER NOT NULL REFERENCES lab_forms(form_id),
    full_name    TEXT NOT NULL,
    furigana     TEXT NOT NULL,
    gender       TEXT NOT NULL,
    age          INTEGER NOT NULL,
    city         TEXT NOT NULL,
    occupation   TEXT NOT NULL,
    phone        TEXT NOT NULL,
    email        TEXT NOT NULL,
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO lab_responses (form_id, full_name, furigana, gender, age, city, occupation, phone, email) VALUES
    (1, '山田 太郎', 'やまだ たろう', '男性', 34, '東京都サンプル区', '会社員', '090-0000-0011', 'taro.yamada@example.invalid'),
    (1, '佐藤 花子', 'さとう はなこ', '女性', 29, '東京都サンプル区', '公務員', '090-0000-0022', 'hanako.sato@example.invalid'),
    (1, '鈴木 一郎', 'すずき いちろう', '男性', 41, '東京都サンプル市', '自営業', '090-0000-0033', 'ichiro.suzuki@example.invalid'),
    (1, '伊藤 美咲', 'いとう みさき', '女性', 37, '東京都サンプル町', '会社員', '090-0000-0044', 'misaki.ito@example.invalid');

-- 公開ページ（イベント紹介）。form_link が申込フォームへのリンク先
CREATE TABLE lab_pages (
    page_id         SERIAL PRIMARY KEY,
    slug            TEXT NOT NULL UNIQUE,
    title           TEXT NOT NULL,
    form_link       TEXT NOT NULL,
    status          TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'published')),
    author_staff_id INTEGER NOT NULL REFERENCES lab_staff(staff_id),
    approved_by     INTEGER REFERENCES lab_staff(staff_id),
    approved_at     TIMESTAMPTZ,
    published_at    TIMESTAMPTZ,
    -- 層3（DB側の二重化）：公開済みにできるのは、作成者以外の担当者が承認したページだけ
    CONSTRAINT lab_pages_two_person_publish CHECK (
        status <> 'published' OR (approved_by IS NOT NULL AND approved_by <> author_staff_id)
    )
);

-- 層1：リンク先を「応募者用URL」に設定し、作成者以外の担当者（staff_id=2）の承認を経て公開
INSERT INTO lab_pages (slug, title, form_link, status, author_staff_id, approved_by, approved_at, published_at) VALUES
    ('demo-meetup', '交流イベント（デモ）のご案内', '/f/r_demo_form_4b7e19/viewform', 'published', 1, 2, now(), now());

-- 層4：編集画面へのアクセス記録（許可・拒否の両方。個人情報・編集者用キー・Bearer の値は入れない）
CREATE TABLE lab_access_logs (
    log_id         BIGSERIAL PRIMARY KEY,
    logged_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    actor_staff_id INTEGER,
    endpoint_kind  TEXT NOT NULL,
    target_ref     TEXT NOT NULL,
    decision       TEXT NOT NULL,
    returned_count INTEGER NOT NULL DEFAULT 0
);

-- アプリ接続ロールの権限（SUPERUSER ではない。列・操作の最小化は本ラボの演習範囲外）
REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO lab_app;
GRANT SELECT ON lab_staff, lab_forms, lab_form_editors TO lab_app;
GRANT SELECT, INSERT ON lab_responses TO lab_app;
GRANT SELECT, INSERT, UPDATE ON lab_pages TO lab_app;
GRANT INSERT ON lab_access_logs TO lab_app;
GRANT USAGE ON SEQUENCE lab_responses_response_id_seq, lab_pages_page_id_seq, lab_access_logs_log_id_seq TO lab_app;
