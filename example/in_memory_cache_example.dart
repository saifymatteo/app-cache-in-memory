import 'package:in_memory_cache/in_memory_cache.dart';

/// App-level cache exposing domain getters over the generic service — the
/// extension pattern.
class AppCache extends CacheService {
  Future<List<String>?> get companies => read<List<String>>('companies');
}

Future<void> main() async {
  final cache = AppCache();

  cache.register<List<String>>(
    'companies',
    fetch: () async {
      // Pretend network call.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return ['Acme', 'Globex'];
    },
    validFor: const Duration(minutes: 5),
  );

  print(await cache.companies); // Loader runs.
  print(await cache.companies); // Served from memory.

  cache.invalidate('companies');
  print(await cache.companies); // Refetches through the loader.

  cache.dispose();
}
