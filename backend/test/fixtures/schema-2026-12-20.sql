-- Idempotent: POST /admin/migrate runs this file on every deploy.
-- Times are milliseconds since the epoch. Statements end with a semicolon at the end of a line.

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
