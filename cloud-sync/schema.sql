CREATE TABLE IF NOT EXISTS download_history (
  account_id TEXT NOT NULL,
  id TEXT NOT NULL,
  batch_id TEXT NOT NULL DEFAULT '',
  provider TEXT NOT NULL DEFAULT 'direct',
  relative_path TEXT NOT NULL,
  size INTEGER NOT NULL DEFAULT -1,
  status TEXT NOT NULL DEFAULT 'completed',
  finished_at INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (account_id, id)
);

CREATE INDEX IF NOT EXISTS idx_history_account_finished
  ON download_history (account_id, finished_at DESC);

CREATE TABLE IF NOT EXISTS account_sync (
  account_id TEXT PRIMARY KEY,
  updated_at INTEGER NOT NULL DEFAULT 0,
  payload TEXT NOT NULL
);
