import 'dart:math';
import 'dart:typed_data';

import 'config.dart';

/// Pure helpers for product images: supported formats, size limits, content
/// types, and the Storage object paths used by `AppState.saveProduct`.
/// Kept free of Flutter widgets so the rules are unit-testable on any host.

/// Extensions (without dot, lowercase) accepted for product images.
const Set<String> kSupportedProductImageExtensions = <String>{
  'jpg',
  'jpeg',
  'png',
  'webp',
};

/// Upper bound for an uploaded product image. The picker is asked for a
/// resized image, and anything larger is rejected before upload.
const int kMaxProductImageBytes = 5 * 1024 * 1024;

/// Returns the lowercase extension (no dot) of [pathOrName], or '' when the
/// name has no usable extension.
String productImageExtension(String pathOrName) {
  final name = pathOrName.trim().toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '';
  var extension = name.substring(dot + 1);
  // Strip any query/fragment suffix a picker or URL may carry.
  for (final separator in <String>['?', '#']) {
    final cut = extension.indexOf(separator);
    if (cut >= 0) extension = extension.substring(0, cut);
  }
  return extension;
}

bool isSupportedProductImageExtension(String extension) =>
    kSupportedProductImageExtensions.contains(extension.toLowerCase());

/// MIME content type for a supported extension, or null when unsupported.
String? productImageContentType(String extension) {
  switch (extension.toLowerCase()) {
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'png':
      return 'image/png';
    case 'webp':
      return 'image/webp';
    default:
      return null;
  }
}

/// Canonical extension stored in the object name (`jpeg` becomes `jpg`).
String canonicalProductImageExtension(String extension) =>
    extension.toLowerCase() == 'jpeg' ? 'jpg' : extension.toLowerCase();

/// A 128-bit random hex token used as the unguessable part of an object name.
/// Uses the platform secure random source; collisions are negligible.
String randomProductImageToken([Random? random]) {
  final source = random ?? Random.secure();
  final buffer = StringBuffer();
  final bytes = Uint8List.fromList(
    List<int>.generate(16, (_) => source.nextInt(256)),
  );
  for (final byte in bytes) {
    buffer.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Storage object path for a new product image inside the store's folder.
String productImageStoragePath({
  required String storeId,
  required String extension,
  String? token,
}) {
  final cleanExtension = canonicalProductImageExtension(extension);
  final name = token ?? randomProductImageToken();
  return '$storeId/$name.$cleanExtension';
}

/// Extracts the Storage object path from a public bucket URL produced by
/// `getPublicUrl`, or null when [url] does not belong to our bucket. Used to
/// delete a replaced/removed image; foreign URLs are never touched.
String? productImageStoragePathFromUrl(String? url) {
  if (url == null) return null;
  final trimmed = url.trim();
  const marker = '/object/public/$kProductImagesBucket/';
  final index = trimmed.indexOf(marker);
  if (index < 0) return null;
  var path = trimmed.substring(index + marker.length);
  for (final separator in <String>['?', '#']) {
    final cut = path.indexOf(separator);
    if (cut >= 0) path = path.substring(0, cut);
  }
  if (path.isEmpty) return null;
  return Uri.decodeComponent(path);
}
