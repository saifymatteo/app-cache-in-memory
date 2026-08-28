import 'dart:async';

import 'package:meta/meta.dart';

import 'error_model.dart';
import 'internals/internals.dart';

/// Base cache service. Extends from actual service manager to manage
class CacheService {
  // ---------------------------------- FIELDS ---------------------------------

  /// [CacheManager] instance. Use this to add/update/remove cache values.
  ///
  /// Available operations:
  /// - `isEmpty` and `isNotEmpty` - Both have auto remove expired values.
  /// - `createOrUpdate` - Add or update existing value.
  /// - `read` - Read existing value, return `null` if not found.
  /// - `remove` - Remove value with the given `key`
  /// - `clear` - Clear all stored values.
  @nonVirtual
  final manager = CacheManager();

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

  /// {@macro cache_service_errormessage}
  @nonVirtual
  Stream<ErrorMessage> get errorMessage => _errorMessage.stream;

  // ---------------------------------- METHODS --------------------------------

  /// Report a cache error to all [errorMessage] listeners.
  @nonVirtual
  void addErrorMessage(ErrorMessage error) {
    if (!_errorMessage.isClosed) {
      _errorMessage.add(error);
    }
  }

  /// Safely dispose the [CacheService.errorMessage].
  void dispose() {
    unawaited(_errorMessage.close());
  }
}
