-- KAYTOS database tables (MySQL / MariaDB).
-- The KaytosCore plugin creates these automatically on first start;
-- this file is the same schema for reference and manual setup.
-- Times are Unix seconds. Text is utf8mb4 so any player name fits.

CREATE TABLE IF NOT EXISTS kt_players (
  steamid     VARCHAR(32)  NOT NULL PRIMARY KEY,
  name        VARCHAR(64)  NOT NULL DEFAULT '',
  first_seen  INT UNSIGNED NOT NULL DEFAULT 0,
  last_seen   INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_name (name)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_matches (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  file      VARCHAR(48)  NOT NULL,
  started   INT UNSIGNED NOT NULL DEFAULT 0,
  map       VARCHAR(64)  NOT NULL DEFAULT '',
  rules     TINYINT      NOT NULL DEFAULT 0,
  result    VARCHAR(16)  NOT NULL DEFAULT 'finished',
  winner    TINYINT      NOT NULL DEFAULT 0,
  score_a   FLOAT        NOT NULL DEFAULT 0,
  score_b   FLOAT        NOT NULL DEFAULT 0,
  rounds    SMALLINT     NOT NULL DEFAULT 0,
  UNIQUE KEY uq_file (file),
  KEY idx_started (started)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_match_players (
  match_id  INT UNSIGNED NOT NULL,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  team      TINYINT      NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_rounds (
  match_id  INT UNSIGNED NOT NULL,
  round_no  SMALLINT     NOT NULL,
  tt        TINYINT      NOT NULL DEFAULT 0,
  score_a   FLOAT        NOT NULL DEFAULT 0,
  score_b   FLOAT        NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, round_no)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_round_stats (
  match_id   INT UNSIGNED NOT NULL,
  round_no   SMALLINT     NOT NULL,
  steamid    VARCHAR(32)  NOT NULL,
  side       TINYINT      NOT NULL DEFAULT 0,
  surv       FLOAT        NOT NULL DEFAULT 0,
  kills      SMALLINT     NOT NULL DEFAULT 0,
  deaths     SMALLINT     NOT NULL DEFAULT 0,
  assists    SMALLINT     NOT NULL DEFAULT 0,
  stabs      SMALLINT     NOT NULL DEFAULT 0,
  dmg        SMALLINT     NOT NULL DEFAULT 0,
  fall       SMALLINT     NOT NULL DEFAULT 0,
  flashtime  FLOAT        NOT NULL DEFAULT 0,
  flashes    SMALLINT     NOT NULL DEFAULT 0,
  blinded    SMALLINT     NOT NULL DEFAULT 0,
  ownages    SMALLINT     NOT NULL DEFAULT 0,
  lasttt     FLOAT        NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, round_no, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

-- One row: what the server is doing right now.
CREATE TABLE IF NOT EXISTS kt_live (
  id           TINYINT      NOT NULL PRIMARY KEY,
  updated      INT UNSIGNED NOT NULL DEFAULT 0,
  hostname     VARCHAR(64)  NOT NULL DEFAULT '',
  map          VARCHAR(64)  NOT NULL DEFAULT '',
  players      TINYINT      NOT NULL DEFAULT 0,
  max_players  TINYINT      NOT NULL DEFAULT 0,
  mix_active   TINYINT      NOT NULL DEFAULT 0,
  mix_round    SMALLINT     NOT NULL DEFAULT 0,
  mix_rounds   SMALLINT     NOT NULL DEFAULT 0,
  rules        TINYINT      NOT NULL DEFAULT 0,
  score_a      FLOAT        NOT NULL DEFAULT 0,
  score_b      FLOAT        NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_live_players (
  steamid  VARCHAR(32)  NOT NULL PRIMARY KEY,
  userid   INT          NOT NULL DEFAULT 0,
  name     VARCHAR(64)  NOT NULL DEFAULT '',
  team     TINYINT      NOT NULL DEFAULT 0,
  updated  INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Live mix view (written by KaytosCore every 2 seconds while a mix is running).
-- One row per player in the mix: team 1=A 2=B, side 1=T 2=CT 0=spectator.
-- surv = this round's survival so far (seconds), total_surv = whole mix incl. this round.
CREATE TABLE IF NOT EXISTS kt_live_mix (
  steamid     VARCHAR(32)  NOT NULL PRIMARY KEY,
  name        VARCHAR(64)  NOT NULL DEFAULT '',
  team        TINYINT      NOT NULL DEFAULT 0,
  side        TINYINT      NOT NULL DEFAULT 0,
  alive       TINYINT      NOT NULL DEFAULT 0,
  kills       SMALLINT     NOT NULL DEFAULT 0,
  deaths      SMALLINT     NOT NULL DEFAULT 0,
  rkills      SMALLINT     NOT NULL DEFAULT 0,
  surv        FLOAT        NOT NULL DEFAULT 0,
  total_surv  FLOAT        NOT NULL DEFAULT 0,
  updated     INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Round clock of the running mix. phase: 0 none, 1 freeze time, 2 round running, 3 round over.
-- elapsed = seconds since freeze time ended, at the moment of 'updated'.
CREATE TABLE IF NOT EXISTS kt_live_round (
  id          TINYINT      NOT NULL PRIMARY KEY,
  round_no    SMALLINT     NOT NULL DEFAULT 0,
  phase       TINYINT      NOT NULL DEFAULT 0,
  elapsed     FLOAT        NOT NULL DEFAULT 0,
  round_time  FLOAT        NOT NULL DEFAULT 0,
  tt_team     TINYINT      NOT NULL DEFAULT 0,
  updated     INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Live feed: kills, falls and round start/end of the running mix.
-- kind: kill, fall, died, round_start, round_end, mix_start, mix_end. Teams: 1=A 2=B.
CREATE TABLE IF NOT EXISTS kt_live_events (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  at           INT UNSIGNED NOT NULL DEFAULT 0,
  round_no     SMALLINT     NOT NULL DEFAULT 0,
  elapsed      FLOAT        NOT NULL DEFAULT 0,
  kind         VARCHAR(12)  NOT NULL DEFAULT '',
  actor        VARCHAR(32)  NOT NULL DEFAULT '',
  actor_name   VARCHAR(64)  NOT NULL DEFAULT '',
  actor_team   TINYINT      NOT NULL DEFAULT 0,
  target       VARCHAR(32)  NOT NULL DEFAULT '',
  target_name  VARCHAR(64)  NOT NULL DEFAULT '',
  target_team  TINYINT      NOT NULL DEFAULT 0,
  detail       VARCHAR(64)  NOT NULL DEFAULT '',
  KEY idx_at (at)
) DEFAULT CHARSET=utf8mb4;

-- Maps the panel may switch to (synced from hns-maps.ini by the plugin).
CREATE TABLE IF NOT EXISTS kt_maps (
  name      VARCHAR(64) NOT NULL PRIMARY KEY,
  category  VARCHAR(32) NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_whitelist (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  note      VARCHAR(128) NOT NULL DEFAULT '',
  added_by  VARCHAR(64)  NOT NULL DEFAULT '',
  added_at  INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_bans (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  steamid      VARCHAR(32)  NOT NULL,
  name         VARCHAR(64)  NOT NULL DEFAULT '',
  reason       VARCHAR(128) NOT NULL DEFAULT '',
  admin        VARCHAR(64)  NOT NULL DEFAULT '',
  created      INT UNSIGNED NOT NULL DEFAULT 0,
  expires      INT UNSIGNED NOT NULL DEFAULT 0,  -- 0 = permanent
  active       TINYINT      NOT NULL DEFAULT 1,
  unbanned_by  VARCHAR(64)  NOT NULL DEFAULT '',
  unbanned_at  INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_steam (steamid),
  KEY idx_active (active)
) DEFAULT CHARSET=utf8mb4;

-- In-game admins (AMX Mod X flags), applied by the plugin on join.
CREATE TABLE IF NOT EXISTS kt_admins (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  flags     VARCHAR(32)  NOT NULL DEFAULT '',
  added_by  VARCHAR(64)  NOT NULL DEFAULT '',
  added_at  INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Panel -> server instructions. The plugin picks up 'pending' rows.
CREATE TABLE IF NOT EXISTS kt_commands (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  action    VARCHAR(16)  NOT NULL,
  steamid   VARCHAR(32)  NOT NULL DEFAULT '',
  arg       VARCHAR(128) NOT NULL DEFAULT '',
  admin     VARCHAR(64)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  status    VARCHAR(12)  NOT NULL DEFAULT 'pending',
  result    VARCHAR(255) NOT NULL DEFAULT '',
  done_at   INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_status (status)
) DEFAULT CHARSET=utf8mb4;

-- Everything admins did, from the panel or in-game.
CREATE TABLE IF NOT EXISTS kt_actions (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  at           INT UNSIGNED NOT NULL DEFAULT 0,
  source       VARCHAR(8)   NOT NULL DEFAULT 'panel',
  admin        VARCHAR(64)  NOT NULL DEFAULT '',
  action       VARCHAR(24)  NOT NULL,
  target_id    VARCHAR(32)  NOT NULL DEFAULT '',
  target_name  VARCHAR(64)  NOT NULL DEFAULT '',
  details      VARCHAR(255) NOT NULL DEFAULT '',
  KEY idx_at (at)
) DEFAULT CHARSET=utf8mb4;

-- Logins for the KAYTOS admin page (used only by the Cloudflare service).
CREATE TABLE IF NOT EXISTS kt_panel_users (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  username     VARCHAR(32)  NOT NULL,
  pass_hash    VARCHAR(255) NOT NULL,
  role         VARCHAR(16)  NOT NULL DEFAULT 'watcher',
  created      INT UNSIGNED NOT NULL DEFAULT 0,
  created_by   VARCHAR(32)  NOT NULL DEFAULT '',
  disabled     TINYINT      NOT NULL DEFAULT 0,
  failed       TINYINT      NOT NULL DEFAULT 0,
  locked_until INT UNSIGNED NOT NULL DEFAULT 0,
  last_login   INT UNSIGNED NOT NULL DEFAULT 0,
  UNIQUE KEY uq_username (username)
) DEFAULT CHARSET=utf8mb4;

-- Settings kept by the KAYTOS service (login token secret, setup code, server address).
CREATE TABLE IF NOT EXISTS kt_settings (
  name   VARCHAR(32)  NOT NULL PRIMARY KEY,
  value  VARCHAR(255) NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

-- Steam profile picture links (filled in by the KAYTOS service, not the game server).
CREATE TABLE IF NOT EXISTS kt_avatars (
  steamid  VARCHAR(32)  NOT NULL PRIMARY KEY,
  url      VARCHAR(255) NOT NULL DEFAULT '',
  checked  INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Ranked: T Elo and CT Elo per player (computed by the KAYTOS service from kt_round_stats).
CREATE TABLE IF NOT EXISTS kt_ratings (
  steamid     VARCHAR(32)  NOT NULL PRIMARY KEY,
  t_elo       INT          NOT NULL DEFAULT 1000,
  ct_elo      INT          NOT NULL DEFAULT 1000,
  t_matches   INT          NOT NULL DEFAULT 0,
  ct_matches  INT          NOT NULL DEFAULT 0,
  t_peak      INT          NOT NULL DEFAULT 1000,
  ct_peak     INT          NOT NULL DEFAULT 1000,
  updated     INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Rating change per player per mix. A side the player did not play has 0 rounds.
CREATE TABLE IF NOT EXISTS kt_rating_changes (
  match_id   INT UNSIGNED NOT NULL,
  steamid    VARCHAR(32)  NOT NULL,
  t_before   INT          NOT NULL DEFAULT 1000,
  t_after    INT          NOT NULL DEFAULT 1000,
  t_rounds   SMALLINT     NOT NULL DEFAULT 0,
  ct_before  INT          NOT NULL DEFAULT 1000,
  ct_after   INT          NOT NULL DEFAULT 1000,
  ct_rounds  SMALLINT     NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

-- Ranked progress per mix. A mix is rated once its uploaded rows have stopped
-- changing (seen_rows/seen_at); rated_at > 0 means it has been counted.
CREATE TABLE IF NOT EXISTS kt_rated_matches (
  match_id   INT UNSIGNED NOT NULL PRIMARY KEY,
  seen_rows  INT          NOT NULL DEFAULT 0,
  seen_at    INT UNSIGNED NOT NULL DEFAULT 0,
  rated_at   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Which kind of mix each rated mix was: '5v5', '1v1' or e.g. '4v4' (worked out
-- from the most common number of players per side). Only 5v5 counts for T/CT Elo,
-- only 1v1 counts for 1v1 rating.
CREATE TABLE IF NOT EXISTS kt_match_mode (
  match_id  INT UNSIGNED NOT NULL PRIMARY KEY,
  mode      VARCHAR(8)   NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

-- 1v1 rating: Elo from wins and losses, starts at 1000.
CREATE TABLE IF NOT EXISTS kt_duel_ratings (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  elo       INT          NOT NULL DEFAULT 1000,
  wins      INT          NOT NULL DEFAULT 0,
  losses    INT          NOT NULL DEFAULT 0,
  peak      INT          NOT NULL DEFAULT 1000,
  streak    INT          NOT NULL DEFAULT 0,
  updated   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- 1v1 rating change per player per 1v1 mix.
CREATE TABLE IF NOT EXISTS kt_duel_changes (
  match_id  INT UNSIGNED NOT NULL,
  steamid   VARCHAR(32)  NOT NULL,
  opponent  VARCHAR(32)  NOT NULL DEFAULT '',
  won       TINYINT      NOT NULL DEFAULT 0,
  before_elo INT         NOT NULL DEFAULT 1000,
  after_elo  INT         NOT NULL DEFAULT 1000,
  PRIMARY KEY (match_id, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

-- ---------------------------------------------------------------------------
-- Trick Jump server (trickjump.amxx). Created by that plugin as well.
-- A trick is a route of map triggers ("crate3 > roof4 > surf2"), in a tier 1-9.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS tj_tricks (
  id              INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  map             VARCHAR(64)  NOT NULL DEFAULT '',
  name            VARCHAR(64)  NOT NULL DEFAULT '',
  tier            TINYINT      NOT NULL DEFAULT 1,
  route           VARCHAR(255) NOT NULL DEFAULT '',
  route_names     VARCHAR(1024) NOT NULL DEFAULT '',
  start_x         FLOAT        NOT NULL DEFAULT 0,
  start_y         FLOAT        NOT NULL DEFAULT 0,
  start_z         FLOAT        NOT NULL DEFAULT 0,
  start_yaw       FLOAT        NOT NULL DEFAULT 0,
  creator_steamid VARCHAR(32)  NOT NULL DEFAULT '',
  creator_name    VARCHAR(64)  NOT NULL DEFAULT '',
  created_at      INT UNSIGNED NOT NULL DEFAULT 0,
  deleted         TINYINT      NOT NULL DEFAULT 0,
  KEY idx_map (map)
) DEFAULT CHARSET=utf8mb4;

-- Every finished run (all times are kept).
CREATE TABLE IF NOT EXISTS tj_times (
  id           INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  trick_id     INT UNSIGNED NOT NULL,
  map          VARCHAR(64)  NOT NULL DEFAULT '',
  steamid      VARCHAR(32)  NOT NULL,
  name         VARCHAR(64)  NOT NULL DEFAULT '',
  time_ms      INT UNSIGNED NOT NULL,
  finished_at  INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_trick (trick_id, time_ms),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS tj_players (
  steamid     VARCHAR(32)  NOT NULL PRIMARY KEY,
  name        VARCHAR(64)  NOT NULL DEFAULT '',
  first_seen  INT UNSIGNED NOT NULL DEFAULT 0,
  last_seen   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- One row: the Trick Jump server right now.
CREATE TABLE IF NOT EXISTS tj_live (
  id           TINYINT      NOT NULL PRIMARY KEY,
  updated      INT UNSIGNED NOT NULL DEFAULT 0,
  hostname     VARCHAR(64)  NOT NULL DEFAULT '',
  map          VARCHAR(64)  NOT NULL DEFAULT '',
  players      TINYINT      NOT NULL DEFAULT 0,
  max_players  TINYINT      NOT NULL DEFAULT 0,
  address      VARCHAR(64)  NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS tj_live_players (
  steamid  VARCHAR(32)  NOT NULL PRIMARY KEY,
  name     VARCHAR(64)  NOT NULL DEFAULT '',
  spot     VARCHAR(32)  NOT NULL DEFAULT '',
  updated  INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Maps on the Trick Jump server (reported by trickjump.amxx on every map start).
CREATE TABLE IF NOT EXISTS tj_maps (
  name      VARCHAR(64)  NOT NULL PRIMARY KEY,
  triggers  TINYINT      NOT NULL DEFAULT 0,
  updated   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Admin page -> Trick Jump server (map change). trickjump.amxx runs them.
CREATE TABLE IF NOT EXISTS tj_commands (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  action    VARCHAR(16)  NOT NULL,
  arg       VARCHAR(128) NOT NULL DEFAULT '',
  admin     VARCHAR(64)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  status    VARCHAR(12)  NOT NULL DEFAULT 'pending',
  result    VARCHAR(255) NOT NULL DEFAULT '',
  done_at   INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_status (status)
) DEFAULT CHARSET=utf8mb4;

-- Trick Jump server admins, managed on the KAYTOS admin page.
-- role 1 = TAdmin (creates and edits tricks, flag m), 2 = full in-game admin.
-- Replays the Trick Jump server has saved (the #1 run of a trick). The files
-- live on the game server; this table only says which tricks have one.
CREATE TABLE IF NOT EXISTS tj_replays (
  trick_id  INT UNSIGNED NOT NULL PRIMARY KEY,
  map       VARCHAR(64)  NOT NULL DEFAULT '',
  time_ms   INT UNSIGNED NOT NULL DEFAULT 0,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  saved_at  INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS tj_admins (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  role      TINYINT      NOT NULL DEFAULT 1,
  added_by  VARCHAR(64)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Trick Jump duels (/duel), written by trickjump.amxx 3.2+. winner: 0 = a, 1 = b, -1 = draw.
CREATE TABLE IF NOT EXISTS tj_duels (
  id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  map        VARCHAR(64)  NOT NULL DEFAULT '',
  mode       TINYINT      NOT NULL DEFAULT 1,
  a_steamid  VARCHAR(32)  NOT NULL DEFAULT '',
  a_name     VARCHAR(64)  NOT NULL DEFAULT '',
  b_steamid  VARCHAR(32)  NOT NULL DEFAULT '',
  b_name     VARCHAR(64)  NOT NULL DEFAULT '',
  winner     TINYINT      NOT NULL DEFAULT -1,
  time_ms    INT UNSIGNED NOT NULL DEFAULT 0,
  tricks     VARCHAR(255) NOT NULL DEFAULT '',
  reason     VARCHAR(32)  NOT NULL DEFAULT '',
  played_at  INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_a (a_steamid),
  KEY idx_b (b_steamid)
) DEFAULT CHARSET=utf8mb4;

-- Players signed in to the KAYTOS client through Steam.
CREATE TABLE IF NOT EXISTS kt_accounts (
  steam64     VARCHAR(20)  NOT NULL PRIMARY KEY,
  steamid     VARCHAR(32)  NOT NULL,
  name        VARCHAR(64)  NOT NULL DEFAULT '',
  avatar      VARCHAR(255) NOT NULL DEFAULT '',
  created     INT UNSIGNED NOT NULL DEFAULT 0,
  last_login  INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_steamid (steamid)
) DEFAULT CHARSET=utf8mb4;

-- Mix queue. 'seen' is refreshed while the player's client is open; stale rows drop out.
CREATE TABLE IF NOT EXISTS kt_queue (
  steamid  VARCHAR(32)  NOT NULL PRIMARY KEY,
  joined   INT UNSIGNED NOT NULL DEFAULT 0,
  seen     INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Queue mixes. state: draw, picking, banning, side, server, playing, done, canceled.
-- Teams: 1 = A, 2 = B. turn = the team whose captain acts now; deadline = when the
-- current step times out (auto pick / auto ban / cancel). t_team = team that starts as T.
CREATE TABLE IF NOT EXISTS kt_qmatch (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  state       VARCHAR(12)  NOT NULL DEFAULT 'draw',
  created     INT UNSIGNED NOT NULL DEFAULT 0,
  updated     INT UNSIGNED NOT NULL DEFAULT 0,
  deadline    INT UNSIGNED NOT NULL DEFAULT 0,
  cap_a       VARCHAR(32)  NOT NULL DEFAULT '',
  cap_b       VARCHAR(32)  NOT NULL DEFAULT '',
  first_pick  TINYINT      NOT NULL DEFAULT 1,
  turn        TINYINT      NOT NULL DEFAULT 1,
  pool        VARCHAR(1000) NOT NULL DEFAULT '',
  bans        VARCHAR(1000) NOT NULL DEFAULT '',
  map         VARCHAR(64)  NOT NULL DEFAULT '',
  t_team      TINYINT      NOT NULL DEFAULT 0,
  ready_a     TINYINT      NOT NULL DEFAULT 0,
  ready_b     TINYINT      NOT NULL DEFAULT 0,
  note        VARCHAR(128) NOT NULL DEFAULT '',
  KEY idx_state (state)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_qmatch_players (
  match_id  INT UNSIGNED NOT NULL,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  team      TINYINT      NOT NULL DEFAULT 0,
  pick_no   TINYINT      NOT NULL DEFAULT 0,
  captain   TINYINT      NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

-- Players who pressed Spectate in the client for a queue mix: they may join, spectator only.
CREATE TABLE IF NOT EXISTS kt_qmatch_spec (
  match_id  INT UNSIGNED NOT NULL,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (match_id, steamid)
) DEFAULT CHARSET=utf8mb4;

-- Lobby chat of a queue mix. channel 0: everyone in the mix, 1/2: that team only.
CREATE TABLE IF NOT EXISTS kt_qmatch_chat (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  match_id  INT UNSIGNED NOT NULL,
  at        INT UNSIGNED NOT NULL DEFAULT 0,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  team      TINYINT      NOT NULL DEFAULT 0,
  channel   TINYINT      NOT NULL DEFAULT 0,
  text      VARCHAR(200) NOT NULL DEFAULT '',
  KEY idx_match (match_id, id)
) DEFAULT CHARSET=utf8mb4;

-- Trick Jump party hats: given out from the client admin. color 'all' = every colour (the owner).
CREATE TABLE IF NOT EXISTS tj_hats (
  steamid   VARCHAR(32)  NOT NULL,
  color     VARCHAR(24)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  reason    VARCHAR(160) NOT NULL DEFAULT '',
  added_by  VARCHAR(64)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (steamid, color)
) DEFAULT CHARSET=utf8mb4;

-- capes need longer names (cape-green-jumper); widens a table made before capes existed
ALTER TABLE tj_hats MODIFY color VARCHAR(24) NOT NULL;

-- which hat a player has on (written by the plugin when they pick one with /hat)
CREATE TABLE IF NOT EXISTS tj_hat_worn (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  color     VARCHAR(16)  NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

-- which cape a player has on (written by the plugin when they pick one with /cape)
CREATE TABLE IF NOT EXISTS tj_cape_worn (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  cape      VARCHAR(24)  NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

-- Friends (KAYTOS site + client). One row per pair: a asked b; status 0 = pending, 1 = friends.
CREATE TABLE IF NOT EXISTS kt_friends (
  a        VARCHAR(32)  NOT NULL,
  b        VARCHAR(32)  NOT NULL,
  status   TINYINT      NOT NULL DEFAULT 0,
  created  INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (a, b),
  KEY idx_b (b)
) DEFAULT CHARSET=utf8mb4;

-- Private messages between friends.
CREATE TABLE IF NOT EXISTS kt_dm (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  sender    VARCHAR(32)  NOT NULL,
  recipient VARCHAR(32)  NOT NULL,
  at        INT UNSIGNED NOT NULL DEFAULT 0,
  text      VARCHAR(500) NOT NULL DEFAULT '',
  seen      TINYINT      NOT NULL DEFAULT 0,
  KEY idx_pair (sender, recipient, id),
  KEY idx_unread (recipient, seen)
) DEFAULT CHARSET=utf8mb4;

-- When a signed-in player last had the site or client open (for "online" in the friends list).
CREATE TABLE IF NOT EXISTS kt_presence (
  steamid  VARCHAR(32)  NOT NULL PRIMARY KEY,
  seen     INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Leaving queue mixes: strikes in a row (reset after 7 days without leaving), for doubling bans.
CREATE TABLE IF NOT EXISTS kt_leave_strikes (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  strikes   INT UNSIGNED NOT NULL DEFAULT 0,
  last_at   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- Inventory: every cosmetic is its own numbered item (Gold Party Hat #7) owned by one player.
CREATE TABLE IF NOT EXISTS kt_items (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  owner     VARCHAR(32)  NOT NULL,
  kind      VARCHAR(16)  NOT NULL,            -- hat | cape
  variant   VARCHAR(24)  NOT NULL,            -- gold, blue-knife, ...
  serial    INT UNSIGNED NOT NULL DEFAULT 0,  -- #1, #2 ... per item type
  equipped  TINYINT      NOT NULL DEFAULT 0,
  tradable  TINYINT      NOT NULL DEFAULT 1,
  source    VARCHAR(24)  NOT NULL DEFAULT '', -- grant | drop | achievement | migrated
  note      VARCHAR(160) NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  mig_key   VARCHAR(96)  NULL,                -- set on items moved in from tj_hats, so it happens once
  UNIQUE KEY uq_mig (mig_key),
  KEY idx_owner (owner),
  KEY idx_type (kind, variant)
) DEFAULT CHARSET=utf8mb4;

-- Trades between two players. Both put items in, both press Ready, then both Accept.
CREATE TABLE IF NOT EXISTS kt_trades (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  a         VARCHAR(32)  NOT NULL,            -- started the trade
  b         VARCHAR(32)  NOT NULL,
  status    VARCHAR(12)  NOT NULL DEFAULT 'open',   -- open | done | cancelled
  a_ready   TINYINT      NOT NULL DEFAULT 0,
  b_ready   TINYINT      NOT NULL DEFAULT 0,
  a_accept  TINYINT      NOT NULL DEFAULT 0,
  b_accept  TINYINT      NOT NULL DEFAULT 0,
  version   INT UNSIGNED NOT NULL DEFAULT 0,
  ended_by  VARCHAR(32)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  updated   INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_a (a, status),
  KEY idx_b (b, status),
  KEY idx_updated (updated)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_trade_items (
  trade_id  INT UNSIGNED NOT NULL,
  item_id   INT UNSIGNED NOT NULL,
  side      CHAR(1)      NOT NULL,            -- a | b
  PRIMARY KEY (trade_id, item_id),
  KEY idx_item (item_id)
) DEFAULT CHARSET=utf8mb4;

-- Every change of owner: grants, trades, removals, reverts.
CREATE TABLE IF NOT EXISTS kt_item_log (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  item_id   INT UNSIGNED NOT NULL,
  from_id   VARCHAR(32)  NOT NULL DEFAULT '',
  to_id     VARCHAR(32)  NOT NULL DEFAULT '',
  how       VARCHAR(48)  NOT NULL DEFAULT '',
  at        INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_item (item_id)
) DEFAULT CHARSET=utf8mb4;

-- One-time codes the game server makes for the in-game /inventory window.
CREATE TABLE IF NOT EXISTS kt_inv_codes (
  code      CHAR(32)     NOT NULL PRIMARY KEY,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  expires   INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

-- One-time rewards (100 tricks, every tier, 10 Tier 7 tricks) so they are only given once.
CREATE TABLE IF NOT EXISTS kt_rewards (
  steamid  VARCHAR(32)  NOT NULL,
  reward   VARCHAR(32)  NOT NULL,
  created  INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (steamid, reward)
) DEFAULT CHARSET=utf8mb4;

-- Teams (for cash matches). A player is in one team at a time.
CREATE TABLE IF NOT EXISTS kt_teams (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  name      VARCHAR(32)  NOT NULL,
  tag       VARCHAR(6)   NOT NULL DEFAULT '',
  owner     VARCHAR(32)  NOT NULL,
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  wins      INT UNSIGNED NOT NULL DEFAULT 0,
  losses    INT UNSIGNED NOT NULL DEFAULT 0,
  earned    INT UNSIGNED NOT NULL DEFAULT 0,
  UNIQUE KEY uq_name (name)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_team_members (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  team_id   INT UNSIGNED NOT NULL,
  joined    INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_team (team_id)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_team_invites (
  team_id   INT UNSIGNED NOT NULL,
  steamid   VARCHAR(32)  NOT NULL,
  by_steam  VARCHAR(32)  NOT NULL DEFAULT '',
  created   INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (team_id, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

-- Prize matches made by an admin: 'cash' (two teams sign up) or 'scramble' (10 players
-- sign up and are split fairly). They are played on the mix server through kt_qmatch.
CREATE TABLE IF NOT EXISTS kt_prize (
  id          INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  kind        VARCHAR(10)  NOT NULL DEFAULT 'cash',
  title       VARCHAR(64)  NOT NULL DEFAULT '',
  prize_cents INT UNSIGNED NOT NULL DEFAULT 0,
  currency    VARCHAR(3)   NOT NULL DEFAULT 'USD',
  state       VARCHAR(12)  NOT NULL DEFAULT 'open',
  created     INT UNSIGNED NOT NULL DEFAULT 0,
  updated     INT UNSIGNED NOT NULL DEFAULT 0,
  deadline    INT UNSIGNED NOT NULL DEFAULT 0,
  created_by  VARCHAR(32)  NOT NULL DEFAULT '',
  team_a      INT UNSIGNED NOT NULL DEFAULT 0,
  team_b      INT UNSIGNED NOT NULL DEFAULT 0,
  qmatch_id   INT UNSIGNED NOT NULL DEFAULT 0,
  map         VARCHAR(64)  NOT NULL DEFAULT '',
  maps        VARCHAR(400) NOT NULL DEFAULT '',
  t_team      TINYINT      NOT NULL DEFAULT 0,
  winner      TINYINT      NOT NULL DEFAULT 0,
  lobby_at    INT UNSIGNED NOT NULL DEFAULT 0,
  note        VARCHAR(160) NOT NULL DEFAULT '',
  KEY idx_state (state),
  KEY idx_qmatch (qmatch_id)
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_prize_players (
  prize_id  INT UNSIGNED NOT NULL,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  team      TINYINT      NOT NULL DEFAULT 0,
  team_id   INT UNSIGNED NOT NULL DEFAULT 0,
  slot      TINYINT      NOT NULL DEFAULT 0,
  joined    INT UNSIGNED NOT NULL DEFAULT 0,
  here      TINYINT      NOT NULL DEFAULT 0,
  lj        FLOAT        NOT NULL DEFAULT 0,
  left_game TINYINT      NOT NULL DEFAULT 0,
  PRIMARY KEY (prize_id, steamid),
  KEY idx_steam (steamid)
) DEFAULT CHARSET=utf8mb4;

-- Winners ask for their share: one row per winning player, with their PayPal.
CREATE TABLE IF NOT EXISTS kt_prize_claims (
  prize_id     INT UNSIGNED NOT NULL,
  steamid      VARCHAR(32)  NOT NULL,
  name         VARCHAR(64)  NOT NULL DEFAULT '',
  amount_cents INT UNSIGNED NOT NULL DEFAULT 0,
  paypal       VARCHAR(120) NOT NULL DEFAULT '',
  sent_at      INT UNSIGNED NOT NULL DEFAULT 0,
  paid_at      INT UNSIGNED NOT NULL DEFAULT 0,
  PRIMARY KEY (prize_id, steamid)
) DEFAULT CHARSET=utf8mb4;

-- Leaving a prize match (or not showing up): no prize matches for 24 h, doubling each time.
CREATE TABLE IF NOT EXISTS kt_prize_strikes (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  strikes   INT UNSIGNED NOT NULL DEFAULT 0,
  last_at   INT UNSIGNED NOT NULL DEFAULT 0,
  until_at  INT UNSIGNED NOT NULL DEFAULT 0,
  reason    VARCHAR(128) NOT NULL DEFAULT ''
) DEFAULT CHARSET=utf8mb4;

-- Long jumps on the mix server: every player's best, and the jumps that counted.
CREATE TABLE IF NOT EXISTS kt_lj (
  steamid   VARCHAR(32)  NOT NULL PRIMARY KEY,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  best      FLOAT        NOT NULL DEFAULT 0,
  best_pre  FLOAT        NOT NULL DEFAULT 0,
  best_at   INT UNSIGNED NOT NULL DEFAULT 0,
  jumps     INT UNSIGNED NOT NULL DEFAULT 0
) DEFAULT CHARSET=utf8mb4;

CREATE TABLE IF NOT EXISTS kt_lj_jumps (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  dist      FLOAT        NOT NULL DEFAULT 0,
  pre       FLOAT        NOT NULL DEFAULT 0,
  prize_id  INT UNSIGNED NOT NULL DEFAULT 0,
  at        INT UNSIGNED NOT NULL DEFAULT 0,
  KEY idx_steam (steamid),
  KEY idx_prize (prize_id)
) DEFAULT CHARSET=utf8mb4;

-- Home page chat on the website (the API also creates it if missing). Newest 500 kept.
CREATE TABLE IF NOT EXISTS kt_site_chat (
  id        INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
  at        INT UNSIGNED NOT NULL DEFAULT 0,
  steamid   VARCHAR(32)  NOT NULL,
  name      VARCHAR(64)  NOT NULL DEFAULT '',
  text      VARCHAR(240) NOT NULL DEFAULT '',
  KEY idx_at (at)
) DEFAULT CHARSET=utf8mb4;
