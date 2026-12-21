import { z } from 'zod'
import type { Deps } from '../deps.js'
import { dbInt } from '../http.js'
import { limits } from './rules.js'

/**
 * One row per space, also one that holds nothing, oldest first. `record_bytes` is the size of
 * values and notifies as Postgres prints them: a fair measure of what is stored.
 */
export const STATS_SQL = `
select s.id, s.name, s.seq,
       coalesce(r.records, 0) as records,
       coalesce(r.live, 0) as live_records,
       coalesce(r.bytes, 0) as record_bytes,
       coalesce(m.media, 0) as media,
       coalesce(m.bytes, 0) as media_bytes,
       coalesce(d.devices, 0) as devices
from spaces s
left join (
  select space_id, count(*) as records, count(*) filter (where not deleted) as live,
         sum(octet_length(value::text) + coalesce(octet_length(notify::text), 0)) as bytes
  from records group by space_id) r on r.space_id = s.id
left join (
  select space_id, count(*) as media, sum(size) as bytes from media group by space_id
) m on m.space_id = s.id
left join (
  select space_id, count(*) as devices from devices group by space_id
) d on d.space_id = s.id
order by s.created_at, s.id`

const statsRow = z.object({
  id: z.string(),
  name: z.string(),
  seq: dbInt,
  records: dbInt,
  live_records: dbInt,
  record_bytes: dbInt,
  media: dbInt,
  media_bytes: dbInt,
  devices: dbInt,
})

/**
 * How full the database is, per space and in total, so that the moment to move photos out of
 * Postgres is a number someone can read.
 */
export async function readStats(deps: Deps) {
  const spaces = (await deps.db.query(STATS_SQL)).map((row) => {
    const space = statsRow.parse(row)
    return {
      id: space.id,
      name: space.name,
      seq: space.seq,
      records: space.records,
      liveRecords: space.live_records,
      recordBytes: space.record_bytes,
      media: space.media,
      mediaBytes: space.media_bytes,
      devices: space.devices,
    }
  })
  const sum = (field: 'records' | 'liveRecords' | 'recordBytes' | 'media' | 'mediaBytes' | 'devices') =>
    spaces.reduce((total, space) => total + space[field], 0)
  return {
    now: deps.now(),
    limits: {
      liveRecords: limits.liveRecords,
      mediaBytesPerSpace: limits.mediaBytesPerSpace,
      mediaBytesTotal: limits.mediaBytesTotal,
      publicMediaBytesPerSpace: limits.publicMediaBytesPerSpace,
      mediaBytesReserved: limits.mediaBytesReserved,
      recordBytesPerSpace: limits.recordBytesPerSpace,
      publicRecordBytesPerSpace: limits.publicRecordBytesPerSpace,
      recordBytesTotal: limits.recordBytesTotal,
      recordBytesReserved: limits.recordBytesReserved,
    },
    total: {
      spaces: spaces.length,
      records: sum('records'),
      liveRecords: sum('liveRecords'),
      recordBytes: sum('recordBytes'),
      media: sum('media'),
      mediaBytes: sum('mediaBytes'),
      devices: sum('devices'),
    },
    spaces,
  }
}
