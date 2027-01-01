/// A safe, user-facing failure from the account-manager Edge Function.
///
/// Upstream Auth/REST errors can contain email addresses, request bodies, or
/// other account data. This exception deliberately contains only a fixed
/// message, allow-listed recovery codes, and an optional operation id.
class AccountManagerException implements Exception {
  const AccountManagerException(this.message);

  final String message;

  @override
  String toString() => message;
}

const Set<String> _accountManagerRecoveryCodes = <String>{
  'manual_reconciliation_required',
  'retry_same_request',
  'retry_or_reconcile',
  'auth_email_update_failed',
  'auth_email_update_unexpected_state',
  'auth_email_reread_failed',
  'auth_email_restored',
  'auth_email_restore_failed',
  'auth_email_already_restored',
  'auth_profile_mismatch',
  'profile_update_retry',
  'profile_update_reread_failed',
  'profile_update_compensation_failed',
  'profile_update_auth_mismatch',
  'profile_update_auth_repair_failed',
  'profile_update_unexpected_state',
  'password_update_email_verification_failed',
  'auth_password_update',
  'auth_user_deleted',
  'auth_user_delete_failed',
  'email_state_mismatch',
  'email_state_mismatch_before_profile',
  'final_email_verification_failed',
  'final_profile_verification_failed',
};

final RegExp _operationIdPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Builds a response/error message without serializing upstream details.
String accountManagerFailureMessage(dynamic details, {int? status}) {
  final Map<String, dynamic>? result = details is Map
      ? Map<String, dynamic>.from(details)
      : null;
  final codes = <String>[];

  void addCode(dynamic value) {
    if (value is String &&
        _accountManagerRecoveryCodes.contains(value) &&
        !codes.contains(value)) {
      codes.add(value);
    } else if (value is Map) {
      for (final key in const <String>['stage', 'authEmail', 'retry']) {
        addCode(value[key]);
      }
    }
  }

  addCode(result?['recovery']);
  addCode(result?['retry']);
  final rawOperationId = result?['operationId'];
  final operationId = rawOperationId is String &&
          _operationIdPattern.hasMatch(rawOperationId)
      ? rawOperationId
      : null;

  final message = StringBuffer('تعذّر إتمام عملية الحساب');
  if (codes.isNotEmpty) message.write(' — ${codes.join(' / ')}');
  if (operationId != null) message.write(' — operationId: $operationId');
  if (status != null) message.write(' — HTTP $status');
  return message.toString();
}

/// Accepts only an explicit success envelope. In particular, a non-empty map
/// containing an error is never mistaken for a committed account mutation.
Map<String, dynamic> requireAccountManagerSuccess(
  dynamic data, {
  int? status,
  String? expectedOperationId,
}) {
  if (data is! Map) {
    throw AccountManagerException(
      accountManagerFailureMessage(data, status: status),
    );
  }
  final result = Map<String, dynamic>.from(data);
  final responseOperationId = result['operationId'];
  final validResponseOperationId = responseOperationId is String &&
      _operationIdPattern.hasMatch(responseOperationId);
  if ((status != null && (status < 200 || status >= 300)) ||
      result['ok'] != true ||
      result['error'] != null ||
      result['verified'] != true ||
      !validResponseOperationId ||
      (expectedOperationId != null &&
          responseOperationId != expectedOperationId)) {
    throw AccountManagerException(
      accountManagerFailureMessage(result, status: status),
    );
  }
  return result;
}
