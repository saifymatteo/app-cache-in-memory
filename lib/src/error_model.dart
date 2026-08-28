/// {@template cache_service_error_model}
///
/// Error message wrapper for any use:
/// - `message` - for error message (optional)
/// - `code` - for error code (optional)
///
/// {@endtemplate}
class ErrorMessage {
  /// {@macro cache_service_error_model}
  const ErrorMessage({
    this.message,
    this.code,
  });

  /// Optional body message
  final String? message;
  /// Optional error code
  final int? code;
}
