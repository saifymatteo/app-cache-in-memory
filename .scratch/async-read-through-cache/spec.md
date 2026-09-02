# Spec: Async read-through cache layer

Status: ready-for-agent

## Problem Statement

Users of the package currently get only a synchronous key-value store: they must check for a value, decide themselves whether to fetch it, guard against concurrent duplicate fetches, and handle expiry manually. The original library this package ports (a set of per-domain cache mixins in a Flutter monorepo) achieved fetch-on-miss, but only through heavy per-domain boilerplate: busy flags, 100ms retry polling loops, `ChangeNotifier` wiring, and one hand-written refresh method per key. Users could never write the natural thing — `final data = await cache.read(key)` and have the fetch happen transparently — and the enum-based invalidation design made the coupling worse.

## Solution

A pure-Dart, read-through async layer on the existing `CacheService`. Users declare once per key how its value is produced (a loader plus validity window), then read the key from anywhere and the cache resolves the data — from memory if fresh, or by running the loader exactly once (single-flight) if missing or expired. Values the user already has can be stored directly. Errors resolve to `null` on the read and are broadcast for observers. UIs consume the same service via `FutureBuilder` (reads) and `StreamBuilder` (watches), with no state-management coupling.

## User Stories

1. As a package user, I want to register a loader for a key once, so that every reader of that key gets fetch-on-miss behavior without repeating fetch logic.
2. As a package user, I want `read(key)` to return my data transparently whether it was cached, expired, or never fetched, so that callers never inspect cache state themselves.
3. As a package user, I want concurrent reads of the same key to share one in-flight loader, so that I never fetch the same data twice or see stale-then-fresh flicker.
4. As a package user, I want a read that races against an in-flight loader to await that same load, so that I get correct data without polling delays.
5. As a package user, I want an expired entry to be silently refetched on next read, so that expiry is invisible to callers.
6. As a package user, I want `validFor` to be nullable so that a registered value never expires when I don't give a window.
7. As a package user, I want to store a value I already have with `write`, so that static or precomputed data doesn't need a loader.
8. As a package user, I want `write` to make the value immediately readable, so that a write followed by a read never triggers a loader.
9. As a package user, I want `write` to refresh the validity window, so that a manually updated value stays fresh as long as the original registration allowed.
10. As a package user, I want `invalidate(key)` to drop only the cached copy, so that the next read refetches through the loader without touching my data sources.
11. As a package user, I want `invalidateAll()` to drop every entry, so that logout or global reset is one call.
12. As a package user, I want invalidation to be safe on keys with in-flight loads, so that a cancel-then-refetch sequence is predictable.
13. As a package user, I want a loader failure to resolve my read as `null` rather than throw, so that a simple `if` guard handles the miss in UI code.
14. As a package user, I want loader failures broadcast on an `errorMessage` stream, so that observers (dialogs, banners, logs) can surface errors anywhere in the widget tree.
15. As a package user, I want the error stream to be broadcast, so that multiple listeners each see every error.
16. As a package user, I want `watch(key)` to emit the current value on subscribe, so that a `StreamBuilder` shows data immediately without a separate read.
17. As a package user, I want `watch(key)` to emit again on every change to that key (write, invalidate, expiry-refetch), so that UI stays live.
18. As a package user, I want a broadcast `changes` stream of key events, so that I can react to cache-wide activity (analytics, debug overlays) without touching reads.
19. As a package user, I want change events to distinguish writes from invalidations from expiries, so that reactions can be selective.
20. As a package user, I want `dispose()` to stop the service cleanly, so that late reads or events after disposal can't crash or leak.
21. As a package user, I want a disposed service to reject `register`/`read`/`write` with a clear error, so that misuse is obvious instead of silently misbehaving.
22. As a package user, I want the extension pattern (`class AppCache extends CacheService`) to keep working, so that I can expose domain getters like `cache.companies` as one-liners.
23. As a package user, I want composition (`CacheService` held inside a repository) to work equally well, so that I'm not forced into inheritance.
24. As a package user, I want the internal map store kept out of my hands, so that cache policy lives in one place and I can't bypass it.
25. As a package user, I want pure Dart — no Flutter, no state-management imports — so that the package works in CLIs, tests, and any framework.
26. As a package user, I want to watch and read the same key from different parts of my app, so that `FutureBuilder` and `StreamBuilder` compose without coordination.
27. As a package user, I want re-registering a key to replace its loader and validity window, so that configuration changes don't require rebuilding the cache.

## Implementation Decisions

- **One public seam**: all user interaction goes through `CacheService`. The internal map store (`CacheManager`, `CacheItem`) stays private and is not exported for user policy decisions.
- **Read is always async**: `read<T>(key)` returns `Future<T?>` — one contract, resolves with data. No `FutureOr`, no sync/async dual path. (Decision from grilling: the original's getters were already `Future`-returning; `FutureOr` breaks `FutureBuilder` and reintroduces the ambiguity being removed.)
- **Read-through**: `read` checks the store; on miss or expiry it runs the registered loader, stores the result with the key's validity window, and resolves with the value. On miss with no loader registered, resolves `null`.
- **Single-flight**: concurrent reads of a key with no cached value share one in-flight loader Future. No busy flags, no retry polling — the original's `Future.delayed(kCacheRetryDuration)` recursion is replaced by Future sharing.
- **Loader registration**: `register<T>(key, {required fetch, validFor})` declares the producer once at wiring time. Re-registration replaces loader and window. `write<T>(key, value, {validFor})` stores an existing value; null `validFor` = never expires.
- **Register vs write**: deliberately different names for different acts — `register` declares a producer (nothing enters the cache yet), `write` puts a value (nothing gets fetched). No `registerAsync`/`writeAsync` split; one loader shape.
- **Errors**: loader failure → `read` resolves `null`; the error is added to a broadcast `errorMessage` stream. No rethrow; `ErrorMessage` model retained.
- **Listening**: broadcast `changes` stream of cache events (key + kind: write/invalidate/expired), plus `watch<T>(key)` — a derived per-key value stream that emits the current value on subscribe and on every change. State-management agnostic: FutureBuilder/StreamBuilder consume these directly; framework adapters are user-side.
- **Invalidation**: `invalidate(key)` drops the entry (next read refetches); `invalidateAll()` clears. No enum-based invalidation registry — key strings are the identity, per-domain wiring (the old enum's job) stays app-side.
- **Lifecycle**: `dispose()` closes streams and rejects subsequent operations with a clear `StateError`.
- **Naming**: `validFor` (not `ttl`) for consistency with the original package.
- **Public surface (minimal)**: `register`, `read`, `write`, `invalidate`, `invalidateAll`, `watch`, `changes`, `errorMessage`, `dispose`. No `remove`, `contains`, `keys` — they invite caller-side policy.
- **Docs**: `docs/async-design.md` records the design; README gains a real usage example; the `example/` app shows the extension pattern with a domain getter.

## Testing Decisions

- **Good tests** assert external behavior through the public `CacheService` API only — no poking the internal store, no clock mocking where a tiny `validFor` (e.g. milliseconds) achieves expiry naturally.
- **Single seam**: `CacheService` public API. All tests are against it; the internal manager is covered incidentally, not directly.
- **Behaviors to cover**: single-flight dedup (loader called once under N concurrent reads), expired refetch, write-then-read no-fetch, invalidate-then-read refetch, loader error → null + `errorMessage` broadcast, `watch` emits current value on subscribe and on subsequent changes, `changes` event kinds, dispose guards, re-register override, null-`validFor` permanence.
- **Prior art**: existing `test/` suite for the current sync `CacheService`/`ErrorMessage` — same framework (`package:test`), same style, extended in place.

## Out of Scope

- Flutter-specific adapters (ChangeNotifier/Listenable bridges) — trivial user-side additions later.
- State-management integrations (Riverpod/Bloc providers).
- Persistence, disk caching, or cross-isolate sharing.
- Eviction policies (LRU/LFU, size limits) — entries live until expiry or explicit invalidation.
- Migration of the original monorepo — that project is dead; this package is a standalone port and enhancement.
- Shrink/serialize-per-key diagnostics, metrics, or logging configuration beyond the existing `errorMessage` stream.

## Further Notes

- Domain glossary lives in `CONTEXT.md` (Read-through, Loader, Single-flight, Invalidate); the implementation and docs should use these terms as defined.
- This spec was produced from a grilling session; the original implementation the package ports lives in a separate (closed) Flutter monorepo and was used only as behavioral reference: fetch-on-miss getters, per-domain mixin refresh logic, and surgical post-mutation updates.
