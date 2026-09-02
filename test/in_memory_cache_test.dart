import 'dart:async';

import 'package:in_memory_cache/in_memory_cache.dart';
import 'package:test/test.dart';

/// App-level extension of [CacheService] (user story 22).
class _AppCache extends CacheService {
  Future<List<String>?> get companies => read<List<String>>('companies');
}

/// Composition-style repository holding a [CacheService] (user story 23).
class _CompanyRepository {
  _CompanyRepository(this._cache);

  final CacheService _cache;

  Future<List<String>?> get companies =>
      _cache.read<List<String>>('companies');
}

void main() {
  late CacheService cache;

  setUp(() {
    cache = CacheService();
    addTearDown(cache.dispose);
  });

  group('read-through', () {
    test('read on miss runs loader and caches the result', () async {
      var calls = 0;
      cache.register<String>(
        'greeting',
        fetch: () async {
          calls++;
          return 'hi';
        },
      );

      expect(await cache.read<String>('greeting'), 'hi');
      expect(await cache.read<String>('greeting'), 'hi');
      expect(calls, 1);
    });

    test('read with no loader registered resolves null', () async {
      expect(await cache.read<String>('missing'), isNull);
    });

    test('concurrent reads share one in-flight load', () async {
      var calls = 0;
      cache.register<int>(
        'n',
        fetch: () async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return 42;
        },
      );

      final results = await Future.wait([
        for (var i = 0; i < 5; i++) cache.read<int>('n'),
      ]);

      expect(results, everyElement(42));
      expect(calls, 1);
    });

    test('expired entry is silently refetched on next read', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
        validFor: const Duration(milliseconds: 20),
      );

      expect(await cache.read<String>('k'), 'v1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<String>('k'), 'v2');
      expect(calls, 2);
    });

    test('entry with null validFor never expires', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
      );

      expect(await cache.read<String>('k'), 'v1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<String>('k'), 'v1');
      expect(calls, 1);
    });
  });

  group('write', () {
    test('write makes value readable without triggering a loader', () async {
      cache.write<String>('k', 'manual');
      expect(await cache.read<String>('k'), 'manual');
    });

    test('write refreshes validity window from registration', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
        validFor: const Duration(milliseconds: 20),
      );

      cache.write<String>('k', 'manual');
      expect(await cache.read<String>('k'), 'manual');
      expect(calls, 0);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<String>('k'), 'v1');
      expect(calls, 1);
    });

    test('write with explicit validFor overrides registration', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
      );

      cache.write<String>(
        'k',
        'manual',
        validFor: const Duration(milliseconds: 20),
      );
      expect(await cache.read<String>('k'), 'manual');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<String>('k'), 'v1');
      expect(calls, 1);
    });
  });

  group('invalidate', () {
    test('invalidate drops cached copy and next read refetches', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
      );

      expect(await cache.read<String>('k'), 'v1');
      cache.invalidate('k');
      expect(await cache.read<String>('k'), 'v2');
      expect(calls, 2);
    });

    test('invalidateAll drops every entry', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
      );
      cache.write<String>('other', 'static');

      expect(await cache.read<String>('k'), 'v1');
      cache.invalidateAll();
      expect(await cache.read<String>('k'), 'v2');
      expect(await cache.read<String>('other'), isNull);
      expect(calls, 2);
    });

    test('write during in-flight load wins over the stale result', () async {
      final load = Completer<String>();
      cache.register<String>('k', fetch: () => load.future);

      final reader = cache.read<String>('k');
      cache.write<String>('k', 'manual');

      load.complete('loaded');
      // Original awaiter keeps its result, but it is not cached.
      expect(await reader, 'loaded');
      expect(await cache.read<String>('k'), 'manual');
    });

    test('invalidation during in-flight load forces refetch', () async {
      final first = Completer<String>();
      final second = Completer<String>();
      final completers = [first, second];
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () => completers[calls++].future,
      );

      final f1 = cache.read<String>('k');
      cache.invalidate('k');

      final f2 = cache.read<String>('k');
      expect(calls, 2);
      second.complete('two');
      expect(await f2, 'two');

      // The stale in-flight load resolves for its original awaiter but is
      // not written into the cache.
      first.complete('one');
      expect(await f1, 'one');
      expect(await cache.read<String>('k'), 'two');
      expect(calls, 2);
    });
  });

  group('errors', () {
    test('loader failure resolves null and broadcasts to all listeners',
        () async {
      final errors1 = <ErrorMessage>[];
      final errors2 = <ErrorMessage>[];
      cache.errorMessage.listen(errors1.add);
      cache.errorMessage.listen(errors2.add);

      cache.register<String>(
        'bad',
        fetch: () async => throw Exception('boom'),
      );

      expect(await cache.read<String>('bad'), isNull);
      await Future<void>.delayed(Duration.zero);

      expect(errors1, hasLength(1));
      expect(errors2, hasLength(1));
      expect(errors1.single.message, contains('boom'));
    });
  });

  group('watch', () {
    test('emits current value on subscribe and on later changes', () async {
      cache.write<String>('k', 'v1');

      final events = <String?>[];
      final sub = cache.watch<String>('k').listen(events.add);
      await Future<void>.delayed(Duration.zero);
      expect(events, ['v1']);

      cache.write<String>('k', 'v2');
      await Future<void>.delayed(Duration.zero);
      expect(events, ['v1', 'v2']);

      cache.invalidate('k');
      await Future<void>.delayed(Duration.zero);
      expect(events, ['v1', 'v2', null]);

      await sub.cancel();
    });

    test('emits through expiry refetch', () async {
      var calls = 0;
      cache.register<String>(
        'k',
        fetch: () async {
          calls++;
          return 'v$calls';
        },
        validFor: const Duration(milliseconds: 20),
      );
      cache.write<String>('k', 'seed');

      final events = <String?>[];
      final sub = cache.watch<String>('k').listen(events.add);
      await Future<void>.delayed(Duration.zero);
      expect(events, ['seed']);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<String>('k'), 'v1');
      await Future<void>.delayed(Duration.zero);
      expect(events, ['seed', null, 'v1']);

      await sub.cancel();
    });

    test('watcher misses no change between listen and first event', () async {
      final events = <String?>[];
      final sub = cache.watch<String>('k').listen(events.add);
      // Lands synchronously after listen, before the watcher is live.
      cache.write<String>('k', 'v1');

      await Future<void>.delayed(Duration.zero);
      expect(events, [null, 'v1']);

      await sub.cancel();
    });

    test('multiple watchers each see every change', () async {
      final events1 = <String?>[];
      final events2 = <String?>[];
      final sub1 = cache.watch<String>('k').listen(events1.add);
      final sub2 = cache.watch<String>('k').listen(events2.add);
      await Future<void>.delayed(Duration.zero);

      cache.write<String>('k', 'x');
      await Future<void>.delayed(Duration.zero);

      expect(events1, [null, 'x']);
      expect(events2, [null, 'x']);

      await sub1.cancel();
      await sub2.cancel();
    });
  });

  group('changes', () {
    test('distinguishes writes, invalidations and expiries', () async {
      final events = <CacheChangeEvent>[];
      cache.changes.listen(events.add);

      cache.write<int>('k', 1);
      cache.invalidate('k');
      cache.register<int>(
        'k',
        fetch: () async => 2,
        validFor: const Duration(milliseconds: 1),
      );
      await cache.read<int>('k');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await cache.read<int>('k');
      await Future<void>.delayed(Duration.zero);

      expect(
        events.map((e) => e.kind).toList(),
        [
          CacheChangeKind.write,
          CacheChangeKind.invalidate,
          CacheChangeKind.write,
          CacheChangeKind.expired,
          CacheChangeKind.write,
        ],
      );
    });
  });

  group('lifecycle', () {
    test('dispose closes streams and rejects further operations', () async {
      final done = Completer<void>();
      cache.changes.listen((_) {}, onDone: done.complete);

      cache.dispose();
      await done.future;

      expect(
        () => cache.register<int>('k', fetch: () async => 1),
        throwsStateError,
      );
      expect(() => cache.read<int>('k'), throwsStateError);
      expect(() => cache.write<int>('k', 1), throwsStateError);
      expect(() => cache.invalidate('k'), throwsStateError);
      expect(() => cache.invalidateAll(), throwsStateError);
      expect(() => cache.watch<int>('k').first, throwsStateError);
    });
  });

  group('registration', () {
    test('re-registering replaces loader and validity window', () async {
      var calls = 0;
      cache.register<int>(
        'k',
        fetch: () async {
          calls++;
          return 1;
        },
        validFor: const Duration(milliseconds: 20),
      );
      expect(await cache.read<int>('k'), 1);

      // Replacement loader with no window: never expires.
      cache.register<int>(
        'k',
        fetch: () async {
          calls++;
          return 2;
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<int>('k'), 2);
      expect(calls, 2);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await cache.read<int>('k'), 2);
      expect(calls, 2);
    });
  });

  group('usage patterns', () {
    test('extension pattern exposes domain getters', () async {
      final cache = _AppCache();
      addTearDown(cache.dispose);

      cache.register<List<String>>(
        'companies',
        fetch: () async => ['a', 'b'],
      );
      expect(await cache.companies, ['a', 'b']);
    });

    test('composition inside a repository works', () async {
      final cache = CacheService();
      addTearDown(cache.dispose);
      final repo = _CompanyRepository(cache);

      cache.register<List<String>>(
        'companies',
        fetch: () async => ['a', 'b'],
      );
      expect(await repo.companies, ['a', 'b']);
    });
  });
}
