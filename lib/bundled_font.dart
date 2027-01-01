import 'dart:io' as io;

import 'package:flutter/services.dart';

import 'diagnostics.dart';

/// Returns the font's location in a Windows runner bundle. The executable is
/// next to `data/flutter_assets`, so this path also works when the runner is
/// launched from a different working directory.
String windowsBundledAssetPath(
  String executablePath,
  String assetPath, {
  String? separator,
}) {
  final backslash = String.fromCharCode(92);
  final sep = separator ??
      (executablePath.contains(backslash)
          ? backslash
          : io.Platform.pathSeparator);
  var normalizedExecutable = executablePath;
  while (normalizedExecutable.endsWith('/') ||
      normalizedExecutable.endsWith(backslash)) {
    normalizedExecutable = normalizedExecutable.substring(
      0,
      normalizedExecutable.length - 1,
    );
  }
  normalizedExecutable = normalizedExecutable
      .replaceAll('/', sep)
      .replaceAll(backslash, sep);
  final directoryEnd = normalizedExecutable.lastIndexOf(sep);
  final executableDirectory = directoryEnd < 0
      ? ''
      : normalizedExecutable.substring(0, directoryEnd);
  final relativePath = assetPath.replaceAll('/', sep);
  return <String>[
    if (executableDirectory.isNotEmpty) executableDirectory,
    'data',
    'flutter_assets',
    relativePath,
  ].join(sep);
}

/// Loads a bundled font through Flutter's asset bundle. Some Windows release
/// bundles omit an asset from the manifest even when the file was declared;
/// the runner also installs the source assets, so use that copy as a fallback.
Future<ByteData> loadBundledFont(String assetPath) async {
  try {
    return await rootBundle.load(assetPath);
  } catch (assetError) {
    logAppError('font.asset-load', assetError);
    if (!io.Platform.isWindows) rethrow;

    final fallbackPath = windowsBundledAssetPath(
      io.Platform.resolvedExecutable,
      assetPath,
    );
    try {
      final bytes = await io.File(fallbackPath).readAsBytes();
      return ByteData.sublistView(bytes);
    } catch (e) {
      logAppError('font.fallback-load', e);
      throw StateError(
        'تعذر تحميل الخط المضمّن: $assetPath. $assetError',
      );
    }
  }
}
