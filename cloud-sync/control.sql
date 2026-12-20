CREATE TABLE IF NOT EXISTS release_control (
  name TEXT PRIMARY KEY,
  revision INTEGER NOT NULL,
  payload TEXT NOT NULL
);
