-- ============================================================
-- IT補助金CRM MVP — Supabase 初期セットアップ
-- 実行方法: Supabase Dashboard > SQL Editor に貼り付けて実行
-- ============================================================

-- -------------------------------------------------------
-- 1. ENUM 型定義
-- -------------------------------------------------------
CREATE TYPE case_status AS ENUM (
  '初回対応',
  '書類待ち',
  '提出済',
  '差戻し',
  '申請中',
  '採択',
  '効果報告待ち',
  '効果報告中',
  '完了'
);

CREATE TYPE adoption_status AS ENUM (
  '審査中',
  '採択',
  '不採択',
  '未申請'
);

CREATE TYPE effect_status AS ENUM (
  '未着手',
  '書類収集中',
  '提出済',
  '完了'
);

CREATE TYPE document_category AS ENUM (
  '決算書',
  '賃金台帳',
  '履歴事項全部証明書',
  '見積書',
  '契約書',
  '納品書',
  '請求書',
  'スクリーンショット',
  'その他'
);

CREATE TYPE document_status AS ENUM (
  '未提出',
  '提出済',
  '差戻し',
  '承認済'
);

CREATE TYPE subsidy_type AS ENUM (
  'IT導入補助金 通常枠',
  'IT導入補助金 インボイス枠',
  'IT導入補助金 セキュリティ枠',
  'ものづくり補助金',
  '事業再構築補助金',
  '小規模事業者持続化補助金',
  'その他'
);

-- -------------------------------------------------------
-- 2. テーブル作成
-- -------------------------------------------------------

-- 顧客テーブル
CREATE TABLE customers (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name          TEXT NOT NULL,                   -- 顧客担当者名
  company       TEXT NOT NULL,                   -- 会社名
  phone         TEXT,
  email         TEXT,
  line_user_id  TEXT,                            -- LINE連携用
  notes         TEXT,
  created_at    TIMESTAMPTZ DEFAULT NOW(),
  updated_at    TIMESTAMPTZ DEFAULT NOW()
);

-- 案件テーブル
CREATE TABLE cases (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id     UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  subsidy_type    subsidy_type NOT NULL DEFAULT 'IT導入補助金 通常枠',
  apply_round     TEXT,                          -- 申請回（例: 2024年度 第2回）
  assignee        TEXT,                          -- 自社担当者名
  deadline        DATE,                          -- 提出期限
  status          case_status NOT NULL DEFAULT '初回対応',
  adoption        adoption_status NOT NULL DEFAULT '未申請',
  effect_status   effect_status NOT NULL DEFAULT '未着手',
  effect_deadline DATE,                          -- 効果報告期限
  notes           TEXT,
  created_at      TIMESTAMPTZ DEFAULT NOW(),
  updated_at      TIMESTAMPTZ DEFAULT NOW()
);

-- 必要書類テーブル（案件ごとのチェックリスト）
CREATE TABLE required_documents (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  case_id      UUID NOT NULL REFERENCES cases(id) ON DELETE CASCADE,
  category     document_category NOT NULL,
  label        TEXT NOT NULL,                    -- 例: "直近2期分の決算書"
  status       document_status NOT NULL DEFAULT '未提出',
  is_required  BOOLEAN DEFAULT TRUE,
  notes        TEXT,
  sort_order   INT DEFAULT 0,
  created_at   TIMESTAMPTZ DEFAULT NOW(),
  updated_at   TIMESTAMPTZ DEFAULT NOW()
);

-- アップロード済みファイルテーブル
CREATE TABLE uploaded_files (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  required_document_id UUID REFERENCES required_documents(id) ON DELETE SET NULL,
  case_id              UUID NOT NULL REFERENCES cases(id) ON DELETE CASCADE,
  customer_id          UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  file_name            TEXT NOT NULL,
  file_url             TEXT NOT NULL,            -- Supabase Storage URL
  file_size            BIGINT,                   -- bytes
  mime_type            TEXT,
  category             document_category,
  source               TEXT DEFAULT 'web',       -- 'web' | 'line'
  uploaded_at          TIMESTAMPTZ DEFAULT NOW()
);

-- LINE通知ログテーブル
CREATE TABLE notification_logs (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  case_id     UUID REFERENCES cases(id) ON DELETE CASCADE,
  customer_id UUID REFERENCES customers(id) ON DELETE CASCADE,
  type        TEXT NOT NULL,                     -- 'deadline_reminder' | 'document_request' | 'status_update' | 'manual'
  message     TEXT NOT NULL,
  channel     TEXT DEFAULT 'line',
  status      TEXT DEFAULT 'sent',               -- 'sent' | 'failed' | 'pending'
  sent_at     TIMESTAMPTZ DEFAULT NOW()
);

-- -------------------------------------------------------
-- 3. updated_at 自動更新トリガー
-- -------------------------------------------------------
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_customers_updated_at
  BEFORE UPDATE ON customers
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

CREATE TRIGGER trg_cases_updated_at
  BEFORE UPDATE ON cases
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

CREATE TRIGGER trg_required_documents_updated_at
  BEFORE UPDATE ON required_documents
  FOR EACH ROW EXECUTE FUNCTION update_updated_at();

-- -------------------------------------------------------
-- 4. Storage バケット設定（Supabase Storage）
-- -------------------------------------------------------
-- ※ Dashboard > Storage > New Bucket で以下を作成
-- バケット名: case-documents
-- Public: OFF（非公開）
-- File size limit: 20MB
-- Allowed MIME types: application/pdf, application/vnd.openxmlformats-officedocument.spreadsheetml.sheet,
--   application/vnd.openxmlformats-officedocument.wordprocessingml.document,
--   image/jpeg, image/png

-- -------------------------------------------------------
-- 5. Row Level Security (RLS) 設定
-- -------------------------------------------------------
ALTER TABLE customers          ENABLE ROW LEVEL SECURITY;
ALTER TABLE cases              ENABLE ROW LEVEL SECURITY;
ALTER TABLE required_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE uploaded_files     ENABLE ROW LEVEL SECURITY;
ALTER TABLE notification_logs  ENABLE ROW LEVEL SECURITY;

-- 【管理者ポリシー】
-- Supabase Auth の JWT に role='admin' が含まれる場合に全操作を許可
-- ※ 実装方法: Dashboard > Authentication > Hooks で custom claims を付与するか、
--   users テーブルで role を管理する。MVP段階では anon key を使わず
--   service_role key をサーバーサイドのみで使う形でも可。

CREATE POLICY "管理者は全操作可" ON customers
  FOR ALL USING (auth.jwt() ->> 'role' = 'admin');

CREATE POLICY "管理者は全操作可" ON cases
  FOR ALL USING (auth.jwt() ->> 'role' = 'admin');

CREATE POLICY "管理者は全操作可" ON required_documents
  FOR ALL USING (auth.jwt() ->> 'role' = 'admin');

CREATE POLICY "管理者は全操作可" ON uploaded_files
  FOR ALL USING (auth.jwt() ->> 'role' = 'admin');

CREATE POLICY "管理者は全操作可" ON notification_logs
  FOR ALL USING (auth.jwt() ->> 'role' = 'admin');

-- 【顧客ポリシー】自分の案件データのみ閲覧・書類アップロード可
-- ※ customers.email と auth.email() を照合する簡易実装
CREATE POLICY "顧客は自分のデータを参照可" ON customers
  FOR SELECT USING (email = auth.jwt() ->> 'email');

CREATE POLICY "顧客は自分の案件を参照可" ON cases
  FOR SELECT USING (
    customer_id IN (
      SELECT id FROM customers WHERE email = auth.jwt() ->> 'email'
    )
  );

CREATE POLICY "顧客は自分の書類リストを参照可" ON required_documents
  FOR SELECT USING (
    case_id IN (
      SELECT c.id FROM cases c
      JOIN customers cu ON cu.id = c.customer_id
      WHERE cu.email = auth.jwt() ->> 'email'
    )
  );

CREATE POLICY "顧客はファイルをアップロード可" ON uploaded_files
  FOR INSERT WITH CHECK (
    customer_id IN (
      SELECT id FROM customers WHERE email = auth.jwt() ->> 'email'
    )
  );

CREATE POLICY "顧客は自分のファイルを参照可" ON uploaded_files
  FOR SELECT USING (
    customer_id IN (
      SELECT id FROM customers WHERE email = auth.jwt() ->> 'email'
    )
  );

-- -------------------------------------------------------
-- 6. インデックス
-- -------------------------------------------------------
CREATE INDEX idx_cases_customer_id     ON cases(customer_id);
CREATE INDEX idx_cases_status          ON cases(status);
CREATE INDEX idx_cases_deadline        ON cases(deadline);
CREATE INDEX idx_req_docs_case_id      ON required_documents(case_id);
CREATE INDEX idx_uploaded_files_case   ON uploaded_files(case_id);

-- -------------------------------------------------------
-- 7. サンプルデータ（動作確認用）
-- -------------------------------------------------------
INSERT INTO customers (id, name, company, phone, email, notes) VALUES
  ('11111111-0000-0000-0000-000000000001', '山田 太郎', '株式会社サンプル商事', '03-1234-5678', 'yamada@sample.co.jp', '担当: 田中'),
  ('11111111-0000-0000-0000-000000000002', '佐藤 花子', '有限会社テスト工業', '06-9876-5432', 'sato@test-kogyo.jp', ''),
  ('11111111-0000-0000-0000-000000000003', '鈴木 次郎', '鈴木建設株式会社', '045-333-4444', 'suzuki@suzuki-const.co.jp', '');

INSERT INTO cases (id, customer_id, subsidy_type, apply_round, assignee, deadline, status, adoption, effect_status) VALUES
  ('22222222-0000-0000-0000-000000000001', '11111111-0000-0000-0000-000000000001',
   'IT導入補助金 通常枠', '2024年度 第3回', '田中 一郎', '2024-08-31', '書類待ち', '未申請', '未着手'),
  ('22222222-0000-0000-0000-000000000002', '11111111-0000-0000-0000-000000000002',
   'IT導入補助金 インボイス枠', '2024年度 第2回', '田中 一郎', '2024-07-15', '申請中', '審査中', '未着手'),
  ('22222222-0000-0000-0000-000000000003', '11111111-0000-0000-0000-000000000003',
   'ものづくり補助金', '第17次', '佐藤 美咲', '2024-09-30', '採択', '採択', '書類収集中');

INSERT INTO required_documents (case_id, category, label, status, sort_order) VALUES
  ('22222222-0000-0000-0000-000000000001', '決算書',              '直近2期分の決算書',           '未提出', 1),
  ('22222222-0000-0000-0000-000000000001', '賃金台帳',            '直近1年分の賃金台帳',         '提出済', 2),
  ('22222222-0000-0000-0000-000000000001', '履歴事項全部証明書',  '履歴事項全部証明書（3ヶ月以内）', '未提出', 3),
  ('22222222-0000-0000-0000-000000000001', '見積書',              'ITツール導入見積書',           '未提出', 4),
  ('22222222-0000-0000-0000-000000000002', '決算書',              '直近2期分の決算書',           '提出済', 1),
  ('22222222-0000-0000-0000-000000000002', '賃金台帳',            '直近1年分の賃金台帳',         '提出済', 2),
  ('22222222-0000-0000-0000-000000000002', '見積書',              'ITツール導入見積書',           '差戻し', 3),
  ('22222222-0000-0000-0000-000000000003', '決算書',              '直近2期分の決算書',           '承認済', 1),
  ('22222222-0000-0000-0000-000000000003', '契約書',              'ITツール導入契約書',           '承認済', 2),
  ('22222222-0000-0000-0000-000000000003', 'スクリーンショット',  '利用実績スクリーンショット',  '未提出', 3);

-- -------------------------------------------------------
-- 完了メッセージ
-- -------------------------------------------------------
SELECT 'セットアップ完了。サンプルデータ: 顧客3件, 案件3件, 書類10件' AS result;
