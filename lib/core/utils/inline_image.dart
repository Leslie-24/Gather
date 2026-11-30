import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';

import '../errors/app_exception.dart';

/// Photos are stored inline in Firestore as small JPEG data URIs, because
/// Cloud Storage needs the paid Blaze plan for new projects.
const maxInlineImageBytes = 180 * 1024;

final _cache = <String, Uint8List>{};

Uint8List? _decode(String dataUri) {
  final cached = _cache[dataUri];
  if (cached != null) return cached;
  final comma = dataUri.indexOf(',');
  if (comma < 0) return null;
  try {
    final bytes = base64Decode(dataUri.substring(comma + 1));
    if (_cache.length > 200) _cache.clear();
    return _cache[dataUri] = bytes;
  } catch (_) {
    return null;
  }
}

/// An ImageProvider for either an inline data URI or a regular URL.
ImageProvider? photoProvider(String? url) {
  if (url == null || url.isEmpty) return null;
  if (url.startsWith('data:')) {
    final bytes = _decode(url);
    return bytes == null ? null : MemoryImage(bytes);
  }
  return CachedNetworkImageProvider(url);
}

/// Turns an already-downscaled picked image into a data URI.
String bytesToDataUri(Uint8List bytes) {
  if (bytes.length > maxInlineImageBytes) {
    throw const AppException('That photo is too large. Please choose a smaller image.');
  }
  return 'data:image/jpeg;base64,${base64Encode(bytes)}';
}
