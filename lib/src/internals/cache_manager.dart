import 'internals.dart';

/// Simple fast in-memory cache manager for internal use.
class CacheManager {
  // ---------------------------------- FIELDS ---------------------------------

  /// Map store for the cache
  final Map<String, CacheItem> _cache = {};

  // ---------------------------------- METHODS --------------------------------

  /// Return the raw item for [key], or `null` if absent. Never removes
  /// anything — expiry handling stays with the caller.
  CacheItem? peek(String key) => _cache[key];

  /// Whether [item] has passed its expiry time.
  bool isExpired(CacheItem item) =>
      item.expiresAt?.isBefore(DateTime.now()) ?? false;

  /// Write [value] to the cache with given [key], replace existing value.
  ///
  /// `null` [valid] means the value never expires.
  void createOrUpdate<T>(
    String key,
    T value, {
    Duration? valid,
  }) {
    _cache[key] = CacheItem<T>.create(
      value,
      expiresAt: valid == null ? null : DateTime.now().add(valid),
    );
  }

  /// Remove value from cache
  void remove(String key) {
    _cache.remove(key);
  }

  /// Clear all stored values
  void clear() {
    _cache.clear();
  }
}
