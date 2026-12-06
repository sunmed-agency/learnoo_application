import 'dart:ui';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';

/// Returns [bundled] with the texts of [overrides] (dotted key → text) put in
/// place of the bundled ones.
///
/// Only an existing text is ever replaced: a key the bundle does not have, a
/// key that names a group of texts, or an empty text is skipped. So a wrong
/// override can change the wording of one text and nothing else — it can
/// never remove a bundled key or a whole group.
Map<String, dynamic> applyTextOverrides(
  Map<String, dynamic> bundled,
  Map<String, String> overrides,
) {
  if (overrides.isEmpty) return bundled;
  final result = _copy(bundled);
  overrides.forEach((key, text) {
    if (key.isEmpty || text.trim().isEmpty) return;
    // A flat key that itself contains dots wins, as it does in the bundle.
    if (result[key] is String) {
      result[key] = text;
      return;
    }
    final parts = key.split('.');
    Map<String, dynamic> node = result;
    for (var i = 0; i < parts.length - 1; i++) {
      final next = node[parts[i]];
      if (next is! Map<String, dynamic>) return;
      node = next;
    }
    if (node[parts.last] is String) node[parts.last] = text;
  });
  return result;
}

Map<String, dynamic> _copy(Map<dynamic, dynamic> source) {
  final copy = <String, dynamic>{};
  source.forEach((key, value) {
    copy[key.toString()] = value is Map ? _copy(value) : value;
  });
  return copy;
}

/// Loads `assets/translations/<lang>.json` and lays the server's replacement
/// texts (`texts.ar` / `texts.en` of the app config) over it.
///
/// [overridesFor] is asked once per load, so texts that arrive while the app
/// is open apply the next time it starts. Any failure in the overrides leaves
/// the bundled texts exactly as they are.
class TextOverridesAssetLoader extends RootBundleAssetLoader {
  const TextOverridesAssetLoader(this.overridesFor);

  final Map<String, String> Function(String languageCode) overridesFor;

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    final bundled = await super.load(path, locale);
    if (bundled == null) return null;
    try {
      return applyTextOverrides(bundled, overridesFor(locale.languageCode));
    } catch (error) {
      debugPrint('Text overrides ignored: $error');
      return bundled;
    }
  }
}
