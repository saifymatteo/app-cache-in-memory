/// {@template cache_service_internals_cache_item}
///
/// Cache item model. Any [value] can be stored with optional [createdAt] and [expiresAt].
///
/// Use [CacheItem.create] factory for handy creation.
///
/// {@endtemplate}
class CacheItem<T> {
  /// {@macro cache_service_internals_cache_item}
  const CacheItem({required this.createdAt, this.expiresAt, this.value});

  /// {@macro cache_service_internals_cache_item}
  factory CacheItem.create(T? value, {DateTime? expiresAt}) =>
      CacheItem(createdAt: DateTime.now(), expiresAt: expiresAt, value: value);

  /// Cache value, can be anything.
  final T? value;
  /// Cache item creation time. Auto created with [CacheItem.create]
  final DateTime createdAt;
  /// Optional expiration time. By default it's never expired
  final DateTime? expiresAt;

  CacheItem<T> copyWith({T? value, DateTime? createdAt, DateTime? expiresAt}) {
    return CacheItem<T>(
      value: value ?? this.value,
      createdAt: createdAt ?? this.createdAt,
      expiresAt: expiresAt ?? this.expiresAt,
    );
  }
}
