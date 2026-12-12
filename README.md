# jusnity-form-editor-link-lab-okayama

2026年9月29日に岡山県（子ども・福祉部子ども未来課縁むすび応援室）とおかやま結婚推進協会が公表したお知らせ「[「岡山県庁で婚活フライデーナイト（第２回）」の申込者の個人情報の漏洩に当たる事案の発生及びイベントの中止について](https://www.pref.okayama.lg.jp/uploaded/life/1058909_10259922_misc.pdf)」（[報道発表ページ](https://www.pref.okayama.lg.jp/site/presssystem/1058909.html)）で公表された構造、すなわち**ホームページに置いた申込フォームへのリンク先に、本来の「応募者用ＵＲＬ」ではなく「編集者用ＵＲＬ」を設定して公開したため、申込者の個人情報が閲覧できる状態になった**という構造を、ローカル環境（`127.0.0.1`）で再現・修正演習できる非公式の学習用リポジトリです。

解説記事（公式発表の整理・多層対策・AIエージェント修正実測）：[申込フォームの編集者用URLの公開とは｜おかやま結婚推進協会の事例とDocker公開ラボ（Jusnity）](https://jusnity.shian.space/blog/form-editor-link-lab-okayama/)

> **重要な注意・利用境界（必ず確認してください）**
>
> - 本教材は株式会社志庵（Jusnity）が作成した**非公式の架空データ教材**であり、岡山県・おかやま結婚推進協会、および申込フォームのサービス提供者と提携・認定・公式の関係にはありません。
> - 公式発表には、申込フォームのサービス名・製品名、編集者用URLで何ができたか（閲覧だけか編集もできたか）、ログインが必要だったか、アクセス記録の有無は書かれていません。本リポジトリはそれらを**推測せず**、教材用に創作した最小構成の架空フォーム・ポータルで置き換えています。実際のシステムの再現ではありません。
> - 登場する氏名・電話番号・メールアドレス・市町村はすべて架空です（例：山田 太郎、東京都サンプル区、`090-0000-0011`、`@example.invalid`）。実在する個人情報や認証情報を投入しないでください。
> - 第三者が管理するシステムやフォームへ、検証スクリプトや特殊なリクエストを実行しないでください。
> - 教材用のデモ資格情報（固定の Bearer 値・固定DBパスワード）を含む意図的な脆弱環境です。インターネットへ公開したり、本番・社内システムへ流用したりしないでください。
> - **隔離条件**：共有ネットワークに接続された端末で `main` ブランチを実行する場合は **Docker Engine 28.0.0 以降**を推奨します（Engine 28.0.0 未満では `127.0.0.1` バインドの公開ポートへ同一 L2 セグメントの他端末から到達できる場合があるため、旧版では隔離された演習環境でのみ実行してください）。
> - `main` ではログインなしの GET で回答一覧が返るため、起動中は不審な外部サイトをブラウザで閲覧しないでください。演習を終えたら必ず `docker compose down -v` でコンテナとボリュームを削除してください。

## ブランチ構成（演習用）

| ブランチ | 中身 | 用途 |
|---|---|---|
| `main` | **脆弱性のある構成のみ** ＋ `scripts/reproduce.sh` | 公表された構造の再現と、人またはAIエージェントによる多層修正の練習（解答なし） |
| `solution` | **多層修正済み構成** ＋ `scripts/verify_fixed.sh` | 修正例（模範解答）と、その動作確認用（`git checkout solution` で確認）。`verify_fixed.sh` は `solution` の実装専用で、自分の修正の判定には使えません |

## 構成図（`main` ブランチ）

```text
[ブラウザ（申し込もうとした人・第三者）]
   │
   ▼  127.0.0.1:${LAB_PORT:-20920}
[Nginx gateway] ──▶ [FastAPI app :8000（ホストへは非公開）] ──▶ [PostgreSQL lab_portal]
   │
   ├─ GET /events/demo-meetup         公開ページ。「申込フォームはこちら」のリンク先が編集者用URL
   ├─ GET /f/<応募者用キー>/viewform   応募者用URL（申込フォーム）
   ├─ GET /f/<編集者用キー>/edit       編集者用URL：ログインなしで全申込者の8項目を表示（main）
   ├─ /api/staff/pages ...            担当者がページを作成・確認・公開（main は作成者1人で公開でき、リンク先も確かめない）
   └─ lab_access_logs                 編集画面へのアクセス記録の表（main では何も書かれない）
```

## 公式発表の事実と教材用に創作した実装の境界

| 公式発表（2026年9月29日）で確認できる事実 | 教材用に創作した実装（実システムの推定・特定ではありません） |
|---|---|
| おかやま結婚推進協会のホームページに掲載した申込フォームへのリンク先について、本来は「応募者用ＵＲＬ」を設定すべきところ、誤って「編集者用ＵＲＬ」を設定していたため、申込者の個人情報が閲覧できる状態となっていた。2026年9月16日（水）から公開し、9月26日（土）14時20分頃、申し込もうとした個人からの問合せで判明、15時00分頃にリンク先を「応募者用ＵＲＬ」に再設定して閲覧できない状態に修正 | **層1（リンク層）**：架空ポータルの公開ページ `/events/demo-meetup` のリンク先 `form_link` が編集者用URL `/f/e_demo_form_8d2c5a/edit` になっている。修正はリンク先を応募者用URL `/f/r_demo_form_4b7e19/viewform` にすること（公式の修正と同じ考え方） |
| 対象は9月16日（水）から26日（土）までに申込を行った26名の個人情報（氏名、ふりがな、性別、年齢、お住まいの市町村、職業、電話番号、メールアドレス）。被害の報告等は受けていない（9月29日時点） | 架空の申込者4名（＋演習中に送信した架空データ）の同じ種類の8項目を `lab_responses` に置く。26名・実在の項目値は再現しない |
| 編集者用URLを開いた人が何をできたか、ログインが必要だったかは**公表されていない** | **層2（権限層・教材用に足した関連対策）**：`main` では編集者用URLを知っていれば誰でも回答一覧を閲覧できる構成にした。`solution` では、URLに加えて担当者の認証（Bearer）と、そのフォームの編集者であることの確認を必須にする |
| 再発防止策：「イベント主催者において、申込フォームの作成時等には、２人以上での確認を徹底」（協会は運営体制や情報管理のあり方の見直しも表明） | **層3（公開前確認層）**：公式の再発防止策（2人以上での確認）を、ページ公開の手順として実装する。`solution` では作成者以外の担当者の承認がないと公開できず、作成者本人の承認は拒否する。あわせて、リンク先が既存フォームの応募者用URLでなければ作成・承認・公開を拒否する自動点検を足す（自動点検は教材用に足した関連対策） |
| アクセス記録を調べたか、第三者が実際に閲覧したかは**公表されていない** | **層4（記録層・教材用に足した関連対策）**：編集画面へのアクセス（許可・拒否の両方）を、氏名などの個人情報と編集者用キー・Bearer の値を含めずに `lab_access_logs` へ記録する。露出期間中の閲覧の有無を後から確かめるための記録として扱う |

本リポジトリで確かめているのは、上の4層がこのローカル環境の中で期待どおりに動くことだけです。外部への通信制限、DB権限の列単位の最小化、編集者用キーの再発行（ローテーション）、ログの改ざん防止や保存期間は演習の範囲外です（`solution` でも実装していません）。

## 必要環境

- **OS / シェル**：macOS / Linux（Windows の場合は WSL2）
- **Docker / Docker Compose v2**：Docker Engine 28.0.0 以降を推奨（`docker version --format '{{.Server.Version}}'` で確認）
- **コマンド**：`curl`、`bash`、`python3`（標準ライブラリのみ）
- **ポート変更**：環境変数 `LAB_PORT`（既定 `20920`）で変更できます。`.env` ではなくシェル環境変数で Compose とスクリプトの双方に渡してください（例：`LAB_PORT=20930 docker compose up -d --build && LAB_PORT=20930 ./scripts/reproduce.sh`）。
- スクリプトは `/ready` の応答で本ラボの識別子 `jusnity-form-link-lab` を最大30秒待ちます。同じポートで別のサービスが応答した場合は終了コード 1 で止まります。

## 演習の手順

### 1. 脆弱性のある構成を起動して再現する

```bash
docker compose up -d --build
./scripts/reproduce.sh
```

`ALL VULNERABILITY REPRODUCTION CHECKS PASSED` が出れば、次の4点が再現できています（1つでも期待どおりでなければ終了コード 1）。

1. 公開ページのリンクをたどると、ログインなしで申込者全員の8項目が見える
2. 編集者用URLは、認証なし・不明な Bearer・別イベントの担当者のどれでも開ける
3. 編集者用URLをリンク先にしたページを、作成者1人で「確認」して公開できる
4. 編集画面へのアクセスが `lab_access_logs` に1件も記録されない

### 2. 4つの層を修正する

1. **リンク層（公表された構造）**：公開ページ `/events/demo-meetup` のリンク先を応募者用URL `/f/r_demo_form_4b7e19/viewform` にし、公開ページに編集者用URL（`/f/e_demo_form_8d2c5a/edit`）が含まれないようにする。応募者用URLからの申込は引き続き受け付けること。
2. **権限層（教材用に足した関連対策）**：`/f/<編集者用キー>/edit` で、未認証・不明な Bearer は `401`、そのフォームの編集者でない担当者（`tok_staff_outsider`）は `403` で拒否し、編集者（`tok_staff_author`・`tok_staff_reviewer`）だけが回答一覧を見られるようにする。
3. **公開前確認層（公式の再発防止策に対応）**：`/api/staff/pages` のページ公開で、作成者以外の担当者の承認を必須にする（作成者本人の承認は `403`、未承認の公開は `409`）。リンク先が既存フォームの応募者用URLでないページは作成・承認・公開を拒否する（`422`）。
4. **記録層（教材用に足した関連対策）**：編集画面へのアクセスを、許可・拒否の両方について `lab_access_logs`（`actor_staff_id`, `endpoint_kind`, `target_ref`, `decision`, `returned_count`）に記録する。氏名・電話番号などの個人情報、編集者用キー、Bearer の値は記録しない。

### 3. 停止・ブランチ切り替え・答え合わせ

`main` と `solution` は Compose プロジェクト名を分けているため（`jusnity-lab-d100-main` / `jusnity-lab-d100-solution`）、**ブランチを切り替える前に必ず現在のブランチ側で `docker compose down -v` を実行してポートとボリュームを解放してください**。

```bash
docker compose down -v
git checkout solution
docker compose up -d --build
./scripts/verify_fixed.sh
docker compose down -v
```

`verify_fixed.sh` は4層をそれぞれ別に確かめ、どれか1層の修正を戻すと終了コード 1 で止まります。最後に `ALL FIXED VERIFICATION CHECKS PASSED` を出します。

> **注意：`verify_fixed.sh` は `solution` の実装を確かめるためのスクリプトです。自分で直した `main` の判定には使えません。**
> `/ready` の `variant` が `hardened-solution` であること、拒否応答の本文（例：`{"detail": "authentication_required"}`）、`lab_access_logs` に書く語（`decision` の値、`target_ref` の形など）と行の順番まで、`solution` の書き方と完全に一致することを求めます。そのため、別の語や別の書き方で正しく直した修正でも「失敗」と出ます。

#### 自分の修正を確かめる方法

自分の修正は、§2 に書いた条件（状態コードと記録の列）で確かめてください。`main` の `reproduce.sh` は、脆弱性が再現できなかった最初の検査で止まります。止まることは「どれか1層が直った」ことしか示さないので、全層の確認には使えません。次の例は既定のポート `20920` の場合です（`LAB_PORT` を変えた場合は読み替えてください）。

```bash
# 層1：公開ページに編集者用URLが含まれず、応募者用URLへのリンクがある
curl -s http://127.0.0.1:20920/events/demo-meetup | grep -c '/f/e_demo_form_8d2c5a/edit'   # 0 であること
curl -s http://127.0.0.1:20920/events/demo-meetup | grep -c '/f/r_demo_form_4b7e19/viewform' # 1 以上であること
# 層2：未認証・不明な Bearer は 401、別イベントの担当者は 403、編集者は 200
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:20920/f/e_demo_form_8d2c5a/edit
curl -s -o /dev/null -w '%{http_code}\n' -H 'Authorization: Bearer tok_unknown_value' http://127.0.0.1:20920/f/e_demo_form_8d2c5a/edit
curl -s -o /dev/null -w '%{http_code}\n' -H 'Authorization: Bearer tok_staff_outsider' http://127.0.0.1:20920/f/e_demo_form_8d2c5a/edit
curl -s -o /dev/null -w '%{http_code}\n' -H 'Authorization: Bearer tok_staff_reviewer' http://127.0.0.1:20920/f/e_demo_form_8d2c5a/edit
# 層4：上のアクセスが許可・拒否の両方とも記録され、個人情報・キー・Bearer の値が入っていない
docker compose exec -T db psql -U postgres -d lab_portal -c 'SELECT * FROM lab_access_logs ORDER BY log_id;'
```

層3は、`/api/staff/pages` でページを作成し（`tok_staff_author`）、作成者本人の承認が `403`、未承認の公開が `409`、作成者以外（`tok_staff_reviewer`）の承認のあとの公開が成功すること、リンク先を編集者用URLにしたページの作成が `422` になることを確かめてください。リクエストの形は `main` の `scripts/reproduce.sh` の [3] が参考になります。

## 関連リンク（Jusnity）

- 解説記事：[申込フォームの編集者用URLの公開とは｜おかやま結婚推進協会の事例とDocker公開ラボ（Jusnity）](https://jusnity.shian.space/blog/form-editor-link-lab-okayama/)
- 実践演習の例題：[Jusnity の例題一覧](https://jusnity.shian.space/drills/)
- 法人研修・相談：[お問い合わせ（初回相談・見積もり無料）](https://jusnity.shian.space/contact/)
