import 'dart:async';
import 'package:in_memory_cache/in_memory_cache.dart';

Future<void> main() async {
  // Scenario: write during in-flight load gets clobbered?
  final c = CacheService();
  final gate = Completer<String>();
  c.register<String>('k', fetch: () => gate.future);

  final readF = c.read<String>('k'); // starts in-flight loader
  c.write<String>('k', 'manual');    // manual write while load in flight
  gate.complete('loaded');           // stale load resolves

  print('read returned: ${await readF}');
  print('cache now reads: ${await c.read<String>('k')}');
  c.dispose();
}
