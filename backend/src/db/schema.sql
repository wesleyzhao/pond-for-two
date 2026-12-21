-- Idempotent: the production build runs this file on every deploy (scripts/migrate.ts), and so
-- does POST /admin/migrate.
-- Rules, checked by test/migrate.test.ts: only "create ... if not exists" and "alter table ... add
-- column if not exists"; no procedural blocks; a statement ends with a semicolon at the end of a
-- line and no other line ends with one (the migration splits there). New statements go at the end.
-- Times are milliseconds since the epoch.

create sequence if not exists social_seq;

create table if not exists spaces (
  id uuid primary key,
  name text not null,
  handle text not null,
  bio text not null default '',
  avatar_key text,
  anniversary text,
  secret_hash text not null,
  created_at bigint not null
);

create table if not exists members (
  id uuid primary key,
  space_id uuid not null references spaces (id) on delete cascade,
  name text not null,
  handle text not null,
  avatar_key text,
  position int not null,
  created_at bigint not null
);

create index if not exists members_by_space on members (space_id, position);

create table if not exists albums (
  space_id uuid not null references spaces (id) on delete cascade,
  id text not null,
  share_url text not null,
  auth_key text not null,
  title text not null,
  item_count int not null,
  last_synced bigint,
  last_error text,
  created_at bigint not null,
  primary key (space_id, id)
);

create table if not exists album_items (
  space_id uuid not null,
  album_id text not null,
  item_id text not null,
  dedup_key text not null,
  url text not null,
  w int not null,
  h int not null,
  taken bigint not null,
  tz int not null,
  added bigint not null,
  motion_ms int,
  position int not null,
  filename text,
  lat double precision,
  lng double precision,
  raw_place text,
  details_fetched boolean not null default false,
  primary key (space_id, album_id, item_id),
  foreign key (space_id, album_id) references albums (space_id, id) on delete cascade
);

create table if not exists manifests (
  space_id uuid primary key references spaces (id) on delete cascade,
  version text not null,
  generated_at bigint not null,
  body text not null,
  refreshing_since bigint
);

create table if not exists reactions (
  space_id uuid not null references spaces (id) on delete cascade,
  member_id uuid not null references members (id) on delete cascade,
  target text not null,
  kind text not null check (kind in ('like', 'save', 'comment_like')),
  active boolean not null,
  seq bigint not null,
  updated_at bigint not null,
  primary key (space_id, member_id, target, kind)
);

create index if not exists reactions_by_seq on reactions (space_id, seq);

create table if not exists comments (
  space_id uuid not null references spaces (id) on delete cascade,
  id uuid not null,
  member_id uuid not null references members (id) on delete cascade,
  photo_key text not null,
  body text not null,
  created_at bigint not null,
  deleted boolean not null default false,
  seq bigint not null,
  primary key (space_id, id)
);

create index if not exists comments_by_seq on comments (space_id, seq);

create table if not exists captions (
  space_id uuid not null references spaces (id) on delete cascade,
  photo_key text not null,
  body text not null,
  member_id uuid not null references members (id) on delete cascade,
  seq bigint not null,
  updated_at bigint not null,
  primary key (space_id, photo_key)
);

create index if not exists captions_by_seq on captions (space_id, seq);

create table if not exists rate_limits (
  bucket text not null,
  window_start bigint not null,
  count int not null,
  primary key (bucket, window_start)
);

-- Records (docs/RECORDS.md). A space's counter hands out seq, so a cursor never skips a row.
alter table spaces add column if not exists seq bigint not null default 0;

create table if not exists devices (
  id uuid primary key,
  space_id uuid not null references spaces (id) on delete cascade,
  member_id uuid not null references members (id) on delete cascade,
  secret_hash text not null,
  name text not null,
  platform text not null,
  build bigint not null default 0,
  push_token text,
  created_at bigint not null,
  seen_at bigint not null
);

create index if not exists devices_by_space on devices (space_id, created_at);

-- owner is '' for the space's record, else a member id. The "C" collation makes order by
-- compare bytes, which is the order the contract promises.
create table if not exists records (
  space_id uuid not null references spaces (id) on delete cascade,
  collection text collate "C" not null,
  owner text collate "C" not null default '',
  key text collate "C" not null,
  gate text collate "C",
  once boolean not null default false,
  value jsonb not null,
  notify jsonb,
  deleted boolean not null default false,
  edited_at bigint not null,
  edited_by text not null,
  edited_device text not null default '',
  seq bigint not null,
  primary key (space_id, collection, owner, key)
);

create index if not exists records_by_seq on records (space_id, seq);

create index if not exists records_by_gate on records (space_id, collection, gate, owner) where gate is not null;

-- collection, key and gate are the address of the record a media object was uploaded for.
create table if not exists media (
  space_id uuid not null references spaces (id) on delete cascade,
  id uuid not null,
  owner uuid not null references members (id) on delete cascade,
  collection text collate "C" not null,
  key text collate "C" not null,
  gate text collate "C",
  content_type text not null,
  size int not null,
  sha256 text not null,
  body bytea not null,
  created_at bigint not null,
  primary key (space_id, id)
);

create index if not exists media_by_record on media (space_id, collection, key);

-- A read of an album that has not reached its end: the items and details read so far, and the
-- token that fetched the last page of them (null when that was the album page). The next refresh
-- goes on from here. revision counts the saves, so of two refreshes that went on from the same
-- save only the first adds to it.
create table if not exists album_checkpoints (
  space_id uuid not null,
  album_id text not null,
  started_at bigint not null,
  revision int not null default 1,
  last_page_token text,
  items jsonb not null,
  details jsonb not null,
  primary key (space_id, album_id),
  foreign key (space_id, album_id) references albums (space_id, id) on delete cascade
);

-- True while an album of the space is in the middle of a read: the next request for the manifest
-- then has the read go on, without waiting for the manifest to grow old.
alter table manifests add column if not exists unfinished boolean not null default false;

-- Who made a space through POST /v1/spaces: a keyed hash of the network of their address (see
-- addressKey in src/routes/spaces.ts), so the route can count what one network made in a day and
-- in all. Null for a space the operator made, and for every space from before this column.
alter table spaces add column if not exists created_from text;

-- The bytes of the live values and notifies of a space's records, as their JSON text is long,
-- kept by every put and delete that is applied. Records from before this column were never added,
-- so it starts at 0 and does not go below it. What the quotas of record bytes are checked against.
alter table spaces add column if not exists record_bytes bigint not null default 0;

-- 'trusted' or 'public'. Public unless something says otherwise: POST /v1/spaces leaves it,
-- code from before this column cannot set it, /admin/spaces makes 'trusted', and the spaces that
-- exist when this column comes are made 'trusted' once, in the same transaction (the step
-- 'spaces-before-kinds-are-trusted' of src/db/migrate.ts). Public spaces have smaller storage
-- quotas and may not fill the reserves (backend/README.md, Limits). POST /admin/spaces/:id/kind
-- changes it.
alter table spaces add column if not exists kind text not null default 'public' check (kind in ('trusted', 'public'));

-- Where a space came from, for the operator's list: 'app' (POST /v1/spaces), 'operator'
-- (/admin/spaces), 'before_kinds' (it existed when kinds came), 'older_code' (made since by code
-- that does not know kinds, during a deploy or after a rollback).
alter table spaces add column if not exists origin text not null default 'older_code';

-- The one-time steps of src/db/migrate.ts that have run: a step whose name is here never runs again.
create table if not exists schema_steps (
  name text primary key,
  done_at bigint not null
);
