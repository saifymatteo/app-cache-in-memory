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
