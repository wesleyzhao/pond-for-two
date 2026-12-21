export type ScrapeFailure =
  | 'invalid_share_url'
  | 'sign_in_required'
  | 'consent_required'
  | 'album_not_found'
  | 'unexpected_redirect'
  | 'http_error'
  | 'server_error'
  | 'network_error'
  | 'malformed_response'
  /** A short link Google neither redirected nor called unknown. Says nothing against the link. */
  | 'short_link_not_followed'
  /** The time given to the work ran out. Not Google's failure: what was read is kept and the read goes on later. */
  | 'out_of_time'

export class GoogleScrapeError extends Error {
  constructor(
    readonly kind: ScrapeFailure,
    message: string,
    /** The HTTP status Google answered with, for an `http_error`. */
    readonly status?: number,
  ) {
    super(message)
    this.name = 'GoogleScrapeError'
  }
}
