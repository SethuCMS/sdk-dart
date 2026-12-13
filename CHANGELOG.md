## 0.2.0

- Counts: `collection.count()` and `query.count()` (capped, `exact` tells you if it stopped at the cap).
- Drafts: `collection.drafts` with `create`, `schedule`, `cancelSchedule` and `publish`.
- Files: `client.files(connectionId)` with `upload` (type, name, public or private) and `delete`.
- Changes: `client.changes()` follows changes made through the gateway as a `Stream`. It polls `/v1/changes`, starts from now unless you pass `since`, and can resume from the last `seq`.

## 0.1.1

- Fix the repository, homepage and issue tracker links in the package details.

## 0.1.0

- First release: `SethuClient`, collections, filters, ordering, cursor paging
  and `iterate()` over every matching record.
- Typed errors (`SethuApiError`), automatic retries and a request timeout.
- Refuses plain `http://` addresses unless `allowInsecureHttp` is set.
