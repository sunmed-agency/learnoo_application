import '../../../core/utils/coerce.dart';

/// How many times the student may still move the account to another device.
///
/// Read from `device_transfers` in `GET /v1/auth/me`
/// (`{enabled, used, limit, remaining, requests_sent}`), the same object the
/// website profile shows as "Device changes remaining: X of Y".
class DeviceTransferAllowance {
  const DeviceTransferAllowance({required this.remaining, required this.limit});

  final int remaining;
  final int limit;

  /// The student has used every change; only staff can move the account now.
  bool get exhausted => remaining == 0;

  /// `null` — and so nothing on screen — when the server sends no object, turns
  /// the device lock off (`enabled: false`), or sends no usable numbers.
  static DeviceTransferAllowance? fromAttributes(dynamic attributes) {
    if (attributes is! Map) return null;
    final raw = attributes['device_transfers'];
    if (raw is! Map) return null;
    if (coerceFlagOrNull(raw['enabled']) == false) return null;
    final remaining = coerceNonNegativeInt(raw['remaining']);
    final limit = coerceNonNegativeInt(raw['limit']);
    if (remaining == null || limit == null) return null;
    return DeviceTransferAllowance(remaining: remaining, limit: limit);
  }
}
