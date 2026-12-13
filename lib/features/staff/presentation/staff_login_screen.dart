import 'package:easy_localization/easy_localization.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/country_code_field.dart';
import '../../../core/widgets/primary_button.dart';
import '../../auth/data/auth_repository.dart';
import '../domain/staff_access.dart';
import 'staff_home_screen.dart';

/// Sign-in for teachers, the platform owner and supervisors: email or phone
/// plus password, like the website's `/login` for staff. Students keep the
/// code sign-in; a student account here is turned back with a hint.
class StaffLoginScreen extends StatefulWidget {
  const StaffLoginScreen({super.key});

  @override
  State<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends State<StaffLoginScreen> {
  final _idController = TextEditingController();
  final _passwordController = TextEditingController();
  final _auth = AuthRepository();
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _idController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final id = _idController.text.trim();
    final password = _passwordController.text;
    if (id.isEmpty || password.isEmpty) {
      setState(() => _error = 'auth.fill_all_fields'.tr());
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });

    // An email goes as it is; a phone number gets the country code like everywhere else.
    final identifier = id.contains('@') ? id : CountryCodeField.fullNumber(kDefaultCountryCode, id);
    final result = await _auth.login(phone: identifier, password: password);
    if (!mounted) return;
    if (result['success'] != true) {
      setState(() {
        _loading = false;
        _error = result['message']?.toString() ?? 'auth.login_failed'.tr();
      });
      return;
    }

    final access = StaffAccess.fromAttributes(_auth.pendingUserAttributes);
    if (!access.isStaff) {
      setState(() {
        _loading = false;
        _error = 'staff.not_staff_account'.tr();
      });
      return;
    }

    final activated = await _auth.activateSession();
    if (!mounted) return;
    if (!activated) {
      setState(() {
        _loading = false;
        _error = 'auth.login_failed'.tr();
      });
      return;
    }
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const StaffHomeScreen()),
      (route) => false,
    );
  }

  InputDecoration _decoration(String hint, {Widget? suffix}) => InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: AppColors.inputFill,
        suffixIcon: suffix,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.inputBorder)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.inputBorder)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.primaryBlue, width: 2),
        ),
      );

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF374151));
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0, foregroundColor: Colors.black87),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            // Tablets and iPads: a readable column, not a full-width form.
            constraints: const BoxConstraints(maxWidth: 480),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('staff.login_title'.tr(),
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Color(0xFF1F2937))),
                  const SizedBox(height: 8),
                  Text('staff.login_subtitle'.tr(), style: const TextStyle(fontSize: 14, color: Color(0xFF6B7280), height: 1.5)),
                  const SizedBox(height: 32),
                  Text('staff.login_id'.tr(), style: label),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _idController,
                    keyboardType: TextInputType.emailAddress,
                    autocorrect: false,
                    textDirection: ui.TextDirection.ltr,
                    decoration: _decoration('staff.login_id_hint'.tr()),
                  ),
                  const SizedBox(height: 20),
                  Text('auth.password'.tr(), style: label),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscure,
                    onSubmitted: (_) => _login(),
                    decoration: _decoration(
                      'auth.password_hint'.tr(),
                      suffix: IconButton(
                        icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: const Color(0xFF9CA3AF)),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13, height: 1.5)),
                    ),
                  ],
                  const SizedBox(height: 32),
                  PrimaryButton(text: 'auth.sign_in'.tr(), isLoading: _loading, onPressed: _loading ? null : _login),
                  const SizedBox(height: 16),
                  Center(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text('auth.student_login_link'.tr()),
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
