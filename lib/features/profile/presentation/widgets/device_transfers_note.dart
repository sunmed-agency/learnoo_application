import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../domain/device_transfers.dart';

/// "Device changes remaining: X of Y" under the approved device, as on the
/// website profile, plus the "contact support" line once none are left.
class DeviceTransfersNote extends StatelessWidget {
  const DeviceTransfersNote({
    super.key,
    required this.allowance,
    required this.isDark,
  });

  final DeviceTransferAllowance allowance;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'profile.device_transfers_remaining'.tr(
            args: [allowance.remaining.toString(), allowance.limit.toString()],
          ),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF374151),
          ),
        ),
        if (allowance.exhausted) ...[
          const SizedBox(height: 6),
          Text(
            'profile.device_transfers_support'.tr(),
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF6B7280),
            ),
          ),
        ],
      ],
    );
  }
}
