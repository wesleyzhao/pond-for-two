# Fixtures

## phone-on-main

The files a phone holds after running the first TestFlight build of Pond (202612201829, made
from main at `30d0baa`). That build kept the photo feed's files directly in the phone's
folder, beside the space layer's `session.json` and `space.json`. Later builds keep them in
`apps/instaduck/`; `InstaDuckUpgradeTests` starts from these files to see that nothing is lost
on the way.

They were written by that commit's own code, not by hand: its `AppModel`, signed in as Juno
against its scripted test backend at 2026-12-19 10:30 UTC, after she

- switched the feed to "Latest" and opened Activity (`settings.json`),
- liked `demo_001`, which was sent (`social-juno.json`, with Miles's like of `demo_008` pulled),
- watched the first photo of the first story (`stories-seen.json`, `stories-deal.json`),
- scrolled past twelve posts (`impressions.json`),
- and then, without a connection, wrote the comment "from the tunnel" on `demo_002` and liked
  `demo_003`: the two writes still waiting in `social-juno.json`.

`manifest.json` is the photo list of the made-up couple with its tag. Its demo coordinates are
rounded to three decimals (the old build wrote them with more), so that `scripts/check_public.py`
does not take them for a real place; nothing reads them that closely.

Do not regenerate them from current code: the point is that they are what the old build wrote.
