PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS weeks (
  id           INTEGER PRIMARY KEY,
  number       INTEGER NOT NULL UNIQUE,
  start_date   TEXT NOT NULL,
  end_date     TEXT NOT NULL,
  planned_km   REAL NOT NULL,          -- seeded weekly total from the plan
  notes        TEXT                     -- "Complementary running work" column
);

CREATE TABLE IF NOT EXISTS sessions (
  id                     INTEGER PRIMARY KEY,
  week_id                INTEGER NOT NULL REFERENCES weeks(id),
  label                  TEXT NOT NULL,      -- A | B | C | L
  planned_date           TEXT NOT NULL,
  seeded_km              REAL NOT NULL,      -- original value from the plan, never changed
  override_km            REAL,               -- optional user edit
  seeded_duration_min    REAL,               -- NULL: plan has no duration target
  override_duration_min  REAL,
  notes                  TEXT,               -- the plan's text for the session, never edited
  override_date          TEXT,               -- moved to another day of the same week
  status                 TEXT NOT NULL DEFAULT 'planned',  -- planned | skipped | added (not in the plan)
  user_note              TEXT,               -- your own note on the session, apart from the plan's
  UNIQUE (week_id, label)
);

CREATE TABLE IF NOT EXISTS activities (
  id                  INTEGER PRIMARY KEY,
  file_hash           TEXT NOT NULL UNIQUE,     -- sha256 of the original .fit bytes
  original_filename   TEXT NOT NULL,
  stored_path         TEXT NOT NULL,
  start_time          TEXT NOT NULL,            -- recorded date/time, never modified
  distance_m          REAL,
  timer_time_s        REAL,
  elapsed_time_s      REAL,
  duration_source     TEXT NOT NULL,            -- 'timer' | 'fallback_samples' | 'fallback_elapsed'
  avg_hr              INTEGER,
  max_hr              INTEGER,
  has_hr              INTEGER NOT NULL DEFAULT 0,
  sport               TEXT,
  ascent_m            REAL,                     -- NULL: no altitude in the file
  descent_m           REAL,
  elevation_source    TEXT,                     -- 'device' (watch totals) | 'samples' (computed)
  parser_version      INTEGER NOT NULL DEFAULT 1,
  auto_assigned       INTEGER NOT NULL DEFAULT 0,  -- 1: placed by the folder import, not by you
  is_demo             INTEGER NOT NULL DEFAULT 0,
  source              TEXT NOT NULL DEFAULT 'file',  -- 'file' (a .FIT) | 'manual' (entered by hand, no file)
  -- assignment
  week_id             INTEGER REFERENCES weeks(id),
  session_id          INTEGER REFERENCES sessions(id),
  is_extra            INTEGER NOT NULL DEFAULT 0,
  extra_type          TEXT,
  -- user annotations
  rpe                 INTEGER,
  note                TEXT,
  created_at          TEXT NOT NULL
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_one_activity_per_session
  ON activities(session_id) WHERE session_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS samples (
  activity_id INTEGER NOT NULL REFERENCES activities(id) ON DELETE CASCADE,
  ts          INTEGER NOT NULL,     -- epoch seconds, as recorded
  hr          INTEGER,              -- NULL = unknown, never 0
  distance_m  REAL,
  speed_mps   REAL,
  altitude_m  REAL                  -- NULL = not recorded
);
CREATE INDEX IF NOT EXISTS idx_samples_activity ON samples(activity_id, ts);

CREATE TABLE IF NOT EXISTS laps (
  activity_id    INTEGER NOT NULL REFERENCES activities(id) ON DELETE CASCADE,
  idx            INTEGER NOT NULL,
  start_time     TEXT,
  distance_m     REAL,
  timer_time_s   REAL,
  elapsed_time_s REAL,
  avg_hr         INTEGER,
  max_hr         INTEGER
);
CREATE INDEX IF NOT EXISTS idx_laps_activity ON laps(activity_id, idx);

CREATE TABLE IF NOT EXISTS timer_events (
  activity_id INTEGER NOT NULL REFERENCES activities(id) ON DELETE CASCADE,
  ts          INTEGER NOT NULL,
  event       TEXT,
  event_type  TEXT
);
CREATE INDEX IF NOT EXISTS idx_events_activity ON timer_events(activity_id, ts);

-- Derived values, kept separate from recorded values.
CREATE TABLE IF NOT EXISTS zone_results (
  activity_id   INTEGER NOT NULL REFERENCES activities(id) ON DELETE CASCADE,
  zone_name     TEXT NOT NULL,
  seconds       REAL NOT NULL,
  PRIMARY KEY (activity_id, zone_name)
);

CREATE TABLE IF NOT EXISTS zone_runs (
  activity_id       INTEGER PRIMARY KEY REFERENCES activities(id) ON DELETE CASCADE,
  zones_json        TEXT NOT NULL,   -- the exact zone definitions used
  computed_at       TEXT NOT NULL,
  measured_active_s REAL NOT NULL,
  unknown_hr_s      REAL NOT NULL,
  paused_s          REAL NOT NULL,
  gap_s             REAL NOT NULL
);

-- Every file the watched folder has offered, so each is handled once. The files
-- themselves are never moved or deleted; (path, size, mtime) identifies a version.
CREATE TABLE IF NOT EXISTS inbox_files (
  id          INTEGER PRIMARY KEY,
  path        TEXT NOT NULL,
  filename    TEXT NOT NULL,
  size        INTEGER NOT NULL,
  mtime       INTEGER NOT NULL,
  status      TEXT NOT NULL,      -- imported | duplicate | skipped | failed
  message     TEXT,
  activity_id INTEGER REFERENCES activities(id) ON DELETE SET NULL,
  seen_at     TEXT NOT NULL,
  UNIQUE (path, size, mtime)
);

-- Your own notes on a week (why it went the way it did). Kept apart from
-- weeks.notes, which is the plan's text and never edited.
CREATE TABLE IF NOT EXISTS week_notes (
  week_id     INTEGER PRIMARY KEY REFERENCES weeks(id),
  note        TEXT,
  reasons     TEXT NOT NULL DEFAULT '[]',   -- JSON list of short tags, e.g. ["Illness"]
  updated_at  TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

-- Every change made to the plan from a chat with Claude: proposed, then applied
-- once you say yes, and revertible. Values are JSON. session_id is not a foreign
-- key: reverting an added session removes it, and its log entry stays.
CREATE TABLE IF NOT EXISTS plan_changes (
  id           INTEGER PRIMARY KEY,
  kind         TEXT NOT NULL,      -- set_km | set_duration | move | skip | add | note
  session_id   INTEGER,            -- NULL for an add until it is applied
  field        TEXT,               -- the sessions column written; NULL for an add
  from_value   TEXT,
  to_value     TEXT,
  reason       TEXT,
  status       TEXT NOT NULL DEFAULT 'pending',  -- pending | applied | rejected | reverted
  warnings     TEXT NOT NULL DEFAULT '[]',       -- [{"level": "warn"|"block", "rule", "message"}]
  created_at   TEXT NOT NULL,
  applied_at   TEXT,
  reverted_at  TEXT
);
