# In-Memory Cache

A pure-Dart, fetch-through in-memory cache package. It hides the fetch logic behind the read: callers ask for data by key, and the cache serves it from memory or transparently loads it via a registered loader. Nothing here knows about Flutter, state management, APIs, or models.

## Language

**Read-through**:
Reading by key where the cache itself triggers the async fetch when the value is missing or expired, and awaits the result. The caller never calls the loader directly.
_Avoid_: fetch-through, lazy load, auto-fetch

**Loader**:
The async function registered for a key that produces the value when the cache misses. One loader per key, registered at wiring time, not at call site.
_Avoid_: fetcher, provider, source

**Single-flight**:
Concurrent reads of the same key share one in-flight loader; the fetch runs once and every caller awaits the same Future.
_Avoid_: dedup, busy-lock, retry

**Invalidate**:
Drop a cached value so the next read refetches through the loader. Not a delete of data — only of the cached copy.
_Avoid_: clear (reserved for dropping everything), evict, purge

## Getting started

```yaml
dependencies:
  in_memory_cache: ^2.0.0
```

## Usage

Register a loader once per key at wiring time, then read from anywhere. The cache serves fresh values from memory and runs the loader exactly once (single-flight) on miss or expiry:

```dart
final cache = CacheService();

cache.register<List<String>>(
  'companies',
  fetch: () async => fetchCompaniesFromApi(),
  validFor: const Duration(minutes: 5),
);

// Fetches on first call, from memory afterwards, refetches after expiry.
final companies = await cache.read<List<String>>('companies');
if (companies == null) {
  // Loader failed — details were broadcast on cache.errorMessage.
}
```

Values you already have don't need a loader — `write` stores them immediately and refreshes the validity window from the registration:

```dart
cache.write<String>('theme', 'dark');
```

Invalidate drops only the cached copy; the next read refetches through the loader. `invalidateAll()` is one call for logout or global reset:

```dart
cache.invalidate('companies');
cache.invalidateAll();
```

Watch keys live — `watch` emits the current value on subscribe and again on every change, so `StreamBuilder` just works. `changes` broadcasts every mutation (write / invalidate / expired) cache-wide:

```dart
StreamBuilder<List<String>?>(
  stream: cache.watch<List<String>>('companies'),
  builder: (context, snapshot) => CompanyList(snapshot.data),
);

cache.changes.listen((event) => print('${event.kind}: ${event.key}'));
```

### Extension pattern

Expose domain getters by extending `CacheService`:

```dart
class AppCache extends CacheService {
  Future<List<String>?> get companies => read<List<String>>('companies');
}
```

Or compose it inside a repository — both are first-class. See `example/in_memory_cache_example.dart` for a runnable sample and `docs/async-design.md` for the design record.
