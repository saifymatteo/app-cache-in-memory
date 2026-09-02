## 2.0.0

- Async read-through cache layer on `CacheService`: `register`, `read` (async, fetch-on-miss), `write`, `invalidate`, `invalidateAll`, `watch`, `changes`, `errorMessage`, `dispose`.
- Single-flight loads: concurrent reads of a key share one in-flight loader.
- `validFor` validity windows (`null` = never expires); expired entries silently refetch on next read.
- Loader failures resolve reads as `null` and broadcast on the `errorMessage` stream.
- **Breaking**: the internal map store is no longer exposed — `CacheService.manager` is private; public surface is the minimal API above (former `addErrorMessage` removed, errors now broadcast internally).

## 1.0.0

- Initial version.
