import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnostics.dart';

final RegExp _accountOperationUuid = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

bool isValidAccountOperationId(String? value) =>
    value != null && _accountOperationUuid.hasMatch(value);

/// Generates a UUID v4 without storing or logging any account data.
String newAccountOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

dynamic _canonical(value) {
  if (value is Map) {
    final entries = value.entries.toList()
      ..sort((left, right) =>
          left.key.toString().compareTo(right.key.toString()));
    return <String, dynamic>{
      for (final entry in entries)
        entry.key.toString(): _canonical(entry.value),
    };
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

/// A non-cryptographic local lookup fingerprint. It is never used as the
/// server's idempotency proof: the Edge Function independently computes a
/// SHA-256 digest of the complete logical request, including the password.
/// Only hashes are persisted; emails, names, and passwords are not stored.
String _fingerprint(String value) {
  int fnv(String input, int seed) {
    var hash = seed;
    for (final byte in utf8.encode(input)) {
      hash = (hash ^ byte) & 0xffffffff;
      hash = (hash * 16777619) & 0xffffffff;
    }
    return hash;
  }

  final first = fnv(value, 0x811c9dc5).toRadixString(16).padLeft(8, '0');
  final second = fnv(value, 0x9e3779b9).toRadixString(16).padLeft(8, '0');
  return '$first$second';
}

String _operationFingerprint(Map<String, dynamic> body) {
  final action = body['action']?.toString() ?? '';
  final normalized = <String, dynamic>{
    'action': action,
    'id': action == 'create' ? null : body['id']?.toString(),
    'name': action == 'delete' ? null : body['name']?.toString().trim(),
    'email': action == 'delete' || body['email'] == null
        ? null
        : body['email'].toString().trim().toLowerCase(),
    // The password itself is never persisted. A changed password deliberately
    // keeps the same local key; the server's full-request hash then rejects the
    // mismatch instead of risking a second logical create.
    'password_present': body['password'] is String &&
        (body['password'] as String).isNotEmpty,
    'is_active': body['is_active'],
    'permissions': _canonical(body['permissions']),
  };
  return _fingerprint(jsonEncode(_canonical(normalized)));
}

String _storageKey(String fingerprint) =>
    'account_operation_pending_v1_${_fingerprint(fingerprint)}';

/// Persists only the pending operation id and lookup hashes. A successful
/// mutation clears the pending entry; a lost response leaves it for retry.
class AccountOperationStore {
  static final Map<String, String> _memory = <String, String>{};

  static Future<String> idFor(Map<String, dynamic> body) async {
    final fingerprint = _operationFingerprint(body);
    final key = _storageKey(fingerprint);
    final supplied = body['operationId'];
    final suppliedId = supplied is String ? supplied : null;
    if (supplied != null && !isValidAccountOperationId(suppliedId)) {
      throw StateError('Invalid account operation id');
    }

    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(key);
    String? persistedId;
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map &&
            decoded['fingerprint'] == fingerprint &&
            isValidAccountOperationId(decoded['id'] as String?)) {
          persistedId = decoded['id'] as String;
        }
      } catch (_) {
        // A corrupt entry is not a fresh operation. Fail closed because the
        // previous request may already have been sent with its original id.
      }
      if (persistedId == null) {
        throw StateError('Could not verify pending account operation id');
      }
    }

    final memory = _memory[key];
    if (memory != null && persistedId != null && memory != persistedId) {
      throw StateError('Conflicting pending account operation ids');
    }
    final existing = memory ?? persistedId;
    if (suppliedId != null && isValidAccountOperationId(suppliedId)) {
      final validOperationId = suppliedId;
      if (existing != null && existing != validOperationId) {
        throw StateError('Supplied operation id does not match pending retry');
      }
      final saved = await preferences.setString(
        key,
        jsonEncode(<String, dynamic>{
          'id': validOperationId,
          'fingerprint': fingerprint,
        }),
      );
      if (!saved) {
        throw StateError('Could not persist account operation id');
      }
      _memory[key] = validOperationId;
      return validOperationId;
    }
    if (existing != null) {
      _memory[key] = existing;
      return existing;
    }

    final id = newAccountOperationId();
    final saved = await preferences.setString(
      key,
      jsonEncode(<String, dynamic>{'id': id, 'fingerprint': fingerprint}),
    );
    if (!saved) {
      throw StateError('Could not persist account operation id');
    }
    _memory[key] = id;
    return id;
  }

  static Future<void> clear(Map<String, dynamic> body) async {
    final key = _storageKey(_operationFingerprint(body));
    _memory.remove(key);
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove(key);
    } catch (e) {
      // Leaving the persistent entry is safe: an identical retry reuses the
      // same operation id and the server verifies the completed operation.
      logAppError('account.operation-clear', e);
    }
  }

  @visibleForTesting
  static void debugResetMemory() => _memory.clear();
}
