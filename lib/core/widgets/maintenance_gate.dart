import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/app_config_service.dart';
import '../theme/app_colors.dart';
import 'app_logo.dart';

/// Maintenance notice (app config: `maintenance.enabled`). Sits above every
/// screen next to [AppUpdateGate]: while the server says it is under
/// maintenance the app shows only [MaintenanceScreen].
///
/// Like the forced update, only an answer received since the app started
/// blocks: when the server cannot be reached at start the app opens normally,
/// so a student who is offline still reaches the downloaded lessons.
class MaintenanceGate extends StatefulWidget {
  const MaintenanceGate({super.key, required this.child, this.service});

  final Widget child;

  /// Defaults to the app's [AppConfigService]; tests supply their own.
  final AppConfigService? service;

  @override
  State<MaintenanceGate> createState() => _MaintenanceGateState();
}

class _MaintenanceGateState extends State<MaintenanceGate>
    with WidgetsBindingObserver {
  late final AppConfigService _service = widget.service ?? AppConfigService();

  @override
  void initState() {
    super.initState();
    _service.addListener(_onConfigChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.removeListener(_onConfigChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // While blocked, ask every time the student comes back.
    if (_service.maintenanceActive) {
      unawaited(_service.refresh());
    } else {
      _service.onResumed();
    }
  }

  void _onConfigChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_service.maintenanceActive) return widget.child;
    final language =
        Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    return MaintenanceScreen(
      message: _service.config.maintenanceMessage(language),
      onRetry: _service.refresh,
    );
  }
}

/// Full-screen, no way past it: the owner's message (or the app's own) and a
/// button that asks the server again.
class MaintenanceScreen extends StatefulWidget {
  const MaintenanceScreen({super.key, this.message, required this.onRetry});

  /// The owner's message in the student's language; null shows the app's.
  final String? message;

  final Future<bool> Function() onRetry;

  @override
  State<MaintenanceScreen> createState() => _MaintenanceScreenState();
}

class _MaintenanceScreenState extends State<MaintenanceScreen> {
  bool _retrying = false;

  Future<void> _retry() async {
    setState(() => _retrying = true);
    try {
      await widget.onRetry();
    } catch (error) {
      debugPrint('Maintenance retry failed: $error');
    }
    if (mounted) setState(() => _retrying = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // White status bar text on the blue background.
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.primaryBlue,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppLogo(size: 96),
                  const SizedBox(height: 32),
                  const Icon(
                    Icons.build_circle_outlined,
                    color: Colors.white,
                    size: 40,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'maintenance_title'.tr(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.message ?? 'maintenance_message'.tr(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 32),
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _retrying ? null : _retry,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: AppColors.primaryBlue,
                        disabledBackgroundColor: Colors.white70,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: _retrying
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                              ),
                            )
                          : Text('maintenance_retry'.tr()),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
