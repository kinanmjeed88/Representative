import 'package:flutter/foundation.dart';

/// Receives a fixed operation name and the error's runtime type. Error
/// messages, stacks, request bodies, IDs, emails, and credentials are never
/// passed to this sink because upstream exceptions can contain them.
typedef DiagnosticSink = void Function(String operation, String errorType);

void _defaultDiagnosticSink(String operation, String errorType) {
  debugPrint('app-error operation=$operation errorType=$errorType');
}

DiagnosticSink _sink = _defaultDiagnosticSink;

/// Logs a failure without serializing the error object or its message.
void logAppError(String operation, Object error) {
  try {
    // Keep the operation as a fixed internal label. In particular, do not
    // stringify `error`: Supabase and network exceptions may contain request
    // bodies, account details, tokens, or other personal data.
    _sink(operation, error.runtimeType.toString());
  } catch (_) {
    // Observability must never turn a contained failure into an app crash.
  }
}

@visibleForTesting
void debugSetDiagnosticSink(DiagnosticSink? sink) {
  _sink = sink ?? _defaultDiagnosticSink;
}

@visibleForTesting
void debugResetDiagnostics() {
  _sink = _defaultDiagnosticSink;
}
