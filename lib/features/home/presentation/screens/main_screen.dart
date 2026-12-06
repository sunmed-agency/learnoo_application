import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:learnoo/features/exams/presentation/screens/exams_list_screen.dart';
import 'package:learnoo/features/home/presentation/screens/home_screen.dart';
import 'package:learnoo/features/home/presentation/screens/my_courses_screen.dart';
import 'package:learnoo/features/community/presentation/screens/community_screen.dart';
import 'package:learnoo/features/course_content/presentation/screens/live_sessions_screen.dart';
import 'package:learnoo/core/services/feature_service.dart';
import 'package:learnoo/core/services/video_settings_service.dart';
import 'package:learnoo/core/services/notification_service.dart';
import 'package:learnoo/core/services/push_service.dart';
import 'package:learnoo/core/services/share_link_service.dart';
import 'package:learnoo/features/home/data/notification_sync_service.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;

  final List<Widget> _screens = [
    const HomeScreen(),
    const MyCoursesScreen(),
    const CommunityScreen(),
    const LiveSessionsScreen(),
    const ExamsListScreen(),
  ];

  @override
  void initState() {
    super.initState();
    // Fetch features after user is authenticated and navigating to MainScreen.
    // Both endpoints need the student's token, so the attempt made at app
    // start — before sign-in — comes back 401; this is the first one that can
    // actually return the lecture screen-awake window.
    // A student who was already signed in got both at app start a moment ago;
    // asking again here only repeated the same two requests.
    final featureService = FeatureService();
    if (featureService.needsRefresh(maxAge: const Duration(minutes: 1))) {
      featureService.fetchFeatures().whenComplete(() {
        VideoSettingsService().refresh();
      });
    } else {
      VideoSettingsService().refreshIfStale();
    }
    // Signed in now: baseline/sync the student's notifications, and open the
    // notifications screen if the app was launched from one in the tray.
    NotificationSyncService().resume();
    // Ask for notification permission now that it means something, and
    // register this phone for pushes while the app is closed.
    PushService().start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      NotificationService().openPendingNotificationsScreen();
      // An exam / live session link that opened the app (or arrived while
      // the student was signing in) opens now; later ones open straight away.
      ShareLinkService().attachHome(context);
    });
  }

  @override
  void dispose() {
    ShareLinkService().detachHome(context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _screens[_selectedIndex],
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 20,
              offset: const Offset(0, -5),
            ),
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: (index) => setState(() => _selectedIndex = index),
          type: BottomNavigationBarType.fixed,
          backgroundColor: Colors.white,
          selectedItemColor: const Color(0xFF5A75FF),
          unselectedItemColor: const Color(0xFF9CA3AF),
          selectedFontSize: 11,
          unselectedFontSize: 11,
          selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
          unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w400),
          elevation: 0,
          items: [
            _buildNavItem(FontAwesomeIcons.house, FontAwesomeIcons.house, 'home.nav_home'.tr(context: context), 0),
            _buildNavItem(FontAwesomeIcons.bookOpen, FontAwesomeIcons.bookOpen, 'home.nav_courses'.tr(context: context), 1),
            _buildNavItem(FontAwesomeIcons.users, FontAwesomeIcons.users, 'home.nav_community'.tr(context: context), 2),
            _buildNavItem(FontAwesomeIcons.video, FontAwesomeIcons.video, 'home.nav_live'.tr(context: context), 3),
            _buildNavItem(FontAwesomeIcons.fileSignature, FontAwesomeIcons.fileSignature, 'home.nav_exams'.tr(context: context), 4),
          ],
        ),
      ),
    );
  }

  BottomNavigationBarItem _buildNavItem(
    FaIconData icon,
    FaIconData activeIcon,
    String label,
    int index,
  ) {
    final isSelected = _selectedIndex == index;
    return BottomNavigationBarItem(
      icon: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: FaIcon(isSelected ? activeIcon : icon, size: 20),
      ),
      activeIcon: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FaIcon(activeIcon, color: const Color(0xFF5A75FF), size: 20),
            const SizedBox(height: 4),
            Container(
              width: 4,
              height: 4,
              decoration: const BoxDecoration(
                color: Color(0xFF5A75FF),
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
      label: label,
    );
  }
}
