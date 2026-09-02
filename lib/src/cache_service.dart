import 'dart:async';

import 'package:meta/meta.dart';

import 'error_model.dart';
import 'internals/internals.dart';

/// Signature of the async function registered for a key that produces its
/// value when the cache misses.
typedef CacheLoader<T> = Future<T> Function();

/// The kind of mutation that produced a [CacheChangeEvent].
enum CacheChangeKind {
  /// A value entered the cache (manual [CacheService.write] or a load).
  write,

  /// A cached value was dropped ([CacheService.invalidate] /
  /// [CacheService.invalidateAll]).
  invalidate,

  /// A cached value was found expired and is being refetched.
  expired,
}

/// A single cache mutation event, broadcast on [CacheService.changes].
class CacheChangeEvent {
  /// {@template cache_service_change_event}
  ///
  /// [key] identifies the entry; [kind] tells writes, invalidations and
  /// expiries apart; [value] is the value after the mutation (`null` on
  /// invalidate and expiry).
  ///
  /// {@endtemplate}
  const CacheChangeEvent(this.key, this.kind, this.value);

  /// Key the event refers to.
  final String key;

  /// Kind of mutation.
  final CacheChangeKind kind;

  /// Value after the mutation, `null` when the entry was dropped.
  final Object? value;

  @override
  String toString() => 'CacheChangeEvent($key, $kind, $value)';
}

/// Registration state for a key: its producer and validity window.
class _Registration {
  const _Registration(this.fetch, this.validFor);

  final Future<Object?> Function() fetch;
  final Duration? validFor;
}

/// Read-through async in-memory cache.
///
/// Users register a loader once per key ([register]) and then read the key
/// from anywhere ([read]) — the cache serves it from memory if fresh, or runs
/// the loader exactly once (single-flight) if missing or expired. Values
/// already in hand can be stored directly ([write]). Loader errors resolve
/// the read as `null` and are broadcast on [errorMessage]. UIs consume the
/// same service via `FutureBuilder` (reads) and [watch] / [changes]
/// (`StreamBuilder`), with no state-management coupling.
class CacheService {
  // ---------------------------------- FIELDS ---------------------------------

  /// Internal map store. Kept private so cache policy lives in one place.
  final CacheManager _manager = CacheManager();

  /// Per-key loader registrations.
  final Map<String, _Registration> _registrations = {};

  /// In-flight loader futures, shared by all readers of a key.
  final Map<String, Future<Object?>> _inFlight = {};

  /// Per-key generation counters; [invalidate] bumps the generation so a
  /// mid-flight load result is dropped instead of repopulating the cache.
  final Map<String, int> _generations = {};

  /// Last known value per key, backing [watch] snapshots.
  final Map<String, Object?> _lastValues = {};

  final StreamController<CacheChangeEvent> _changes =
      StreamController.broadcast();

  /// {@template cache_service_errormessage}
  ///
  /// Broadcast stream of cache errors.
  ///
  /// Can be listened multiple times; each listener receives only the errors
  /// reported after it subscribed.
  ///
  /// {@endtemplate}
  final StreamController<ErrorMessage> _errorMessage =
      StreamController.broadcast();

  /// Broadcast stream of cache mutations (write / invalidate / expired).
  @nonVirtual
  Stream<CacheChangeEvent> get changes => _changes.stream;

  /// {@macro cache_service_errormessage}
  @nonVirtual
  Stream<ErrorMessage> get errorMessage => _errorMessage.stream;

  bool _disposed = false;

  // ---------------------------------- METHODS --------------------------------

  /// Declare once how [key]'s value is produced.
  ///
  /// [fetch] is the loader run on miss; [validFor] is how long a loaded value
  /// stays fresh (`null` = never expires). Re-registering a key replaces its
  /// loader and window. Nothing enters the cache until the first read.
  @nonVirtual
  void register<T>(
    String key, {
    required CacheLoader<T> fetch,
    Duration? validFor,
  }) {
    _ensureOpen();
    _registrations[key] = _Registration(
      () => fetch().then((v) => v as Object?),
      validFor,
    );
  }

  /// Read [key], transparently loading it if missing or expired.
  ///
  /// Returns the cached value if fresh; otherwise runs the registered loader
  /// (once, even under concurrent reads) and resolves with its result. A miss
  /// with no loader registered, or a loader failure, resolves `null` —
  /// loader failures are also broadcast on [errorMessage].
  @nonVirtual
  Future<T?> read<T>(String key) async {
    _ensureOpen();

    final item = _manager.peek(key);
    if (item != null) {
      if (_manager.isExpired(item)) {
        _dropEntry(key, CacheChangeKind.expired);
      } else {
        return item.value as T?;
      }
    }

    final registration = _registrations[key];
    if (registration == null) return null;

    // Single-flight: readers racing an in-flight load await the same future.
    final inFlight = _inFlight[key];
    if (inFlight != null) return await inFlight as T?;

    final generation = _generation(key);
    final future = _runLoader(key, registration, generation);
    _inFlight[key] = future;
    try {
      return await future as T?;
    } finally {
      if (identical(_inFlight[key], future)) _inFlight.remove(key);
    }
  }

  /// Store a [value] already in hand under [key]; no loader is run.
  ///
  /// [validFor] defaults to the key's registered window, refreshing validity;
  /// a `null` window (own or registered) means the value never expires. Like
  /// [invalidate], an explicit write supersedes any in-flight load: its stale
  /// result is dropped and the next read starts fresh.
  @nonVirtual
  void write<T>(String key, T value, {Duration? validFor}) {
    _ensureOpen();
    _generations[key] = _generation(key) + 1;
    _inFlight.remove(key);
    _store(key, value, validFor ?? _registrations[key]?.validFor);
  }

  /// Drop only the cached copy of [key]; the next read refetches through the
  /// loader without touching data sources.
  ///
  /// Safe on keys with in-flight loads: their results are dropped and the
  /// next read starts fresh.
  @nonVirtual
  void invalidate(String key) {
    _ensureOpen();
    _generations[key] = _generation(key) + 1;
    _inFlight.remove(key);
    _dropEntry(key, CacheChangeKind.invalidate);
  }

  /// Drop every entry. One call for logout or global reset.
  @nonVirtual
  void invalidateAll() {
    _ensureOpen();
    for (final key in _lastValues.keys.toList()) {
      invalidate(key);
    }
    _manager.clear();
  }

  /// Per-key value stream: emits the current value on subscribe, then again
  /// on every change to [key] (write, invalidate, expiry-refetch).
  ///
  /// Broadcast — multiple watchers each see every event. Consumed directly by
  /// `StreamBuilder`.
  @nonVirtual
  Stream<T?> watch<T>(String key) {
    _ensureOpen();
    return Stream<T?>.multi((controller) async {
      // Subscribe before snapshotting: a change landing between the current
      // value and the live event stream is never lost.
      final changes = _changes.stream
          .where((e) => e.key == key)
          .map((e) => e.value as T?)
          .listen(controller.add, onDone: controller.close);
      controller.onCancel = changes.cancel;
      controller.add(_lastValues[key] as T?);
      await controller.done;
    });
  }

  /// Stop the service cleanly: closes streams; later operations reject with
  /// a [StateError].
  @nonVirtual
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_errorMessage.close());
    unawaited(_changes.close());
  }

  // ---------------------------------- INTERNALS ------------------------------

  void _ensureOpen() {
    if (_disposed) throw StateError('CacheService has been disposed.');
  }

  int _generation(String key) =>
      _generations.putIfAbsent(key, () => 0);

  /// Run the loader for [key]; never throws. Resolves `null` on failure and
  /// broadcasts the error. The result is only stored when the key's
  /// generation still matches [generation] (i.e. it was not invalidated
  /// mid-flight).
  Future<Object?> _runLoader(
    String key,
    _Registration registration,
    int generation,
  ) async {
    try {
      final value = await registration.fetch();
      if (!_disposed && _generation(key) == generation) {
        _store(key, value, registration.validFor);
      }
      return value;
    } catch (error) {
      if (!_errorMessage.isClosed) {
        _errorMessage.add(ErrorMessage(message: error.toString()));
      }
      return null;
    }
  }

  void _store(String key, Object? value, Duration? validFor) {
    _manager.createOrUpdate(key, value, valid: validFor);
    _lastValues[key] = value;
    _emit(CacheChangeEvent(key, CacheChangeKind.write, value));
  }

  void _dropEntry(String key, CacheChangeKind kind) {
    _manager.remove(key);
    _lastValues[key] = null;
    _emit(CacheChangeEvent(key, kind, null));
  }

  void _emit(CacheChangeEvent event) {
    if (!_changes.isClosed) _changes.add(event);
  }
}
