CREATE TABLE IF NOT EXISTS analytics_meta (
  name TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

INSERT OR IGNORE INTO analytics_meta (name, value)
VALUES ('tracking_since', date('now', '+8 hours'));

CREATE TABLE IF NOT EXISTS analytics_users (
  account_id TEXT PRIMARY KEY,
  first_seen_day TEXT
);

-- 已有云同步账号只进入累计用户基数，历史新增日期无法准确回算。
INSERT OR IGNORE INTO analytics_users (account_id, first_seen_day)
SELECT account_id, NULL FROM account_sync WHERE account_id <> '';

INSERT OR IGNORE INTO analytics_users (account_id, first_seen_day)
SELECT DISTINCT account_id, NULL FROM download_history WHERE account_id <> '';

CREATE TABLE IF NOT EXISTS analytics_daily_active (
  day TEXT NOT NULL,
  account_id TEXT NOT NULL,
  PRIMARY KEY (day, account_id)
);

CREATE TABLE IF NOT EXISTS analytics_parse_events (
  event_id TEXT PRIMARY KEY,
  day TEXT NOT NULL,
  account_id TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_analytics_parse_day
ON analytics_parse_events (day);
