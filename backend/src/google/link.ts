import { GoogleScrapeError } from './errors.js'

export const PHOTOS_HOST = 'photos.google.com'
export const SHORT_LINK_HOST = 'photos.app.goo.gl'

/** What a pasted album link comes down to: the one address the server may ask Google for. */
export type AlbumLink =
  /** The album itself: `https://photos.google.com/share/<album>?key=<key>`. */
  | { shareUrl: string }
  /** `https://photos.app.goo.gl/<id>`: Google has to be asked where it leads. */
  | { shortUrl: string }

const ID = '[A-Za-z0-9_-]+'
// `/u/1/` is there when the address was copied from a browser signed in to a second account, and
// `/photo/<id>` when a photo of the album was open: both still name the album and carry its key.
const SHARE_PATH = new RegExp(`^(?:/u/\\d+)?/share/(${ID})(?:/photo/${ID})?/?$`)
const SHORT_PATH = new RegExp(`^/(${ID})/?$`)
const WANTED = 'an album link is https://photos.app.goo.gl/<id> or https://photos.google.com/share/<album>?key=<key>'

const refused = (message: string) => new GoogleScrapeError('invalid_share_url', message)

/**
 * The canonical address of the shared album that an address on `photos.google.com` names, or a
 * refusal that says what is missing. Only the album id and the key are taken over, into an
 * address that is otherwise written here, so nothing else the address carried is ever asked for.
 */
export function shareUrlOf(url: URL): string {
  const albumId = SHARE_PATH.exec(url.pathname)?.[1]
  if (!albumId) {
    throw refused(`a Google Photos address, but not the link of a shared album (${url.pathname.slice(0, 40)}): ${WANTED}`)
  }
  const key = url.searchParams.get('key')
  if (!key) {
    throw refused(`the album address has no key, so only its owner can open it: use Share > Create link in Google Photos; ${WANTED}`)
  }
  return `https://${PHOTOS_HOST}/share/${albumId}?key=${encodeURIComponent(key)}`
}

/**
 * Finds the album link in what a person pasted. That is rarely the bare link: a share sheet puts
 * words around it, a link copied out of a message brings the full stop or bracket behind it, and
 * some apps write `http://`. A link to any other host is refused, and so is everything on the two
 * Google hosts that is not a shared album. What comes back is built from the two host names above
 * and the ids found, never from the pasted text itself: that is what keeps a pasted text from
 * making the server ask a host of its choosing.
 */
export function parseAlbumLink(pasted: string): AlbumLink {
  const links = (pasted.match(/https?:\/\/[^\s<>"]+/gi) ?? [])
    .map((link) => link.replace(/[.,;:!?)\]}'>]+$/, ''))
    .filter((link) => URL.canParse(link))
    .map((link) => new URL(link))
  const link = links.find((url) => url.hostname === PHOTOS_HOST || url.hostname === SHORT_LINK_HOST)
  if (!link) {
    const elsewhere = links[0]?.hostname.slice(0, 80)
    throw refused(elsewhere ? `a link to ${elsewhere}, not to Google Photos: ${WANTED}` : `no link in the text: ${WANTED}`)
  }
  if (link.hostname === PHOTOS_HOST) return { shareUrl: shareUrlOf(link) }
  const id = SHORT_PATH.exec(link.pathname)?.[1]
  if (!id) throw refused(`a ${SHORT_LINK_HOST} address without the id of a link: ${WANTED}`)
  return { shortUrl: `https://${SHORT_LINK_HOST}/${id}` }
}
