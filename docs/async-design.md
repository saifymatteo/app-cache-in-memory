# Async read-through cache design

Records the design of the async read-through layer on `CacheService`. Terms follow the glossary in `CONTEXT.md` (read-through, loader, single-flight, invalidate).

## Public seam

One class, `CacheService`. The internal map store (`CacheManager`, `CacheItem`) is private and not exported — cache policy (expiry, refetch, storage) lives in one place and callers can't bypass it.

Public surface, deliberately minimal:

- `register<T>(key, {required fetch, validFor})` — declare the producer once.
- `read<T>(key) -> Future<T?>` — read-through read.
- `write<T>(key, value, {validFor})` — store a value already in hand.
- `invalidate(key)` / `invalidateAll()` — drop cached copies only.
- `watch<T>(key) -> Stream<T?>` — per-key value stream.
- `changes` — broadcast `CacheChangeEvent` stream (key + kind + value).
- `errorMessage` — broadcast loader-failure stream.
- `dispose()` — clean shutdown.

No `remove`, `contains`, `keys` — they invite caller-side policy.

## Key decisions

- **Read is always async.** `read` returns `Future<T?>` — one contract. `FutureOr` would break `FutureBuilder` and reintroduce the sync/async ambiguity this layer removes.
- **Read-through.** `read` serves a fresh cached value; on miss or expiry it runs the registered loader, stores the result under the key's validity window, and resolves with it. Miss with no loader resolves `null`.
- **Single-flight via Future sharing.** Concurrent reads of a key with no fresh value all await one in-flight loader Future. No busy flags, no retry polling (the original monorepo's `Future.delayed(kCacheRetryDuration)` recursion is gone).
- **Invalidation generation.** `invalidate` bumps a per-key generation counter and drops the in-flight entry. A load that completes after being invalidated still resolves for its original awaiters, but its result is *not* written to the cache — cancel-then-refetch is predictable: the next read always starts a fresh load.
- **Register vs write.** `register` declares a producer (nothing enters the cache); `write` puts a value (nothing gets fetched). `write` without `validFor` refreshes the window from the key's registration, so manual updates stay fresh as long as the original registration allowed.
- **Errors resolve, never throw.** A loader failure resolves the read as `null` and broadcasts an `ErrorMessage` on `errorMessage`. UI miss-handling is a simple `if`.
- **Streams are broadcast.** Multiple `errorMessage` / `changes` / `watch` listeners each see every event. `watch(key)` derives from `changes`: emits the current value on subscribe, then again per matching change event (the event carries the post-mutation value, so watchers can't lag the map).
- **Lifecycle.** `dispose()` closes the streams; later `register`/`read`/`write`/`invalidate`/`invalidateAll`/`watch` reject with a `StateError`.
- **Pure Dart.** No Flutter, no state-management imports. `FutureBuilder`/`StreamBuilder` consume `read`/`watch` directly; framework adapters are user-side.

## Usage patterns

- **Inheritance** (`class AppCache extends CacheService`): expose domain getters like `cache.companies` as one-liners over `read`.
- **Composition**: hold a `CacheService` inside a repository; both are first-class.
- Key strings are the identity. Per-domain wiring (the old enum's job) stays app-side.
