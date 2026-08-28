import 'internals.dart';

/// Simple fast in-memory cache manager for internal use.
class CacheManager {
  // ---------------------------------- FIELDS ---------------------------------

  /// Map store for the cache
  final Map<String, CacheItem> _cache = {};

  /// Check if cache is empty. Auto remove expired values.
  bool get isEmpty {
    // Remove expired values if exist
    _cache.removeWhere((key, value) => _isExpired(value));
    return _cache.isEmpty;
  }

  /// Check if cache is NOT empty. Auto remove expired values.
  bool get isNotEmpty => !isEmpty;

  // ---------------------------------- METHODS --------------------------------

  /// Return the value for the given [key]. Otherwise, return `null`.
  T? read<T>(String key) {
    final item = _cache[key];
    if (item == null) {
      return null;
    }
    if (_isExpired(item)) {
      remove(key);
      return null;
    }
    return item.value;
  }

  /// Write [value] to the cache with given [key], replace existing value.
  ///
  /// Valid duration will be updated regardless of `null` [valid].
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

  /// Check if [item] is expired
  bool _isExpired(CacheItem item) =>
      item.expiresAt?.isBefore(DateTime.now()) ?? false;
}
