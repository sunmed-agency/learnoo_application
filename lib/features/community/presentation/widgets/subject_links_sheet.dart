import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/cover_image.dart';
import '../../data/models/post_model.dart';
import '../../data/models/social_link_model.dart';
import '../../data/repositories/community_repository.dart';

/// Opens the links (WhatsApp group, Telegram, YouTube…) of every subject the
/// student is enrolled in, grouped by subject. The teacher adds them on the
/// platform, in the course's community settings.
Future<void> showSubjectLinksSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => const _SubjectLinksSheet(),
  );
}

/// The active links of one subject; subjects with none are left out.
List<(PostCourse, List<SocialLink>)> subjectLinkGroups(
  List<PostCourse> courses,
) {
  final groups = <(PostCourse, List<SocialLink>)>[];
  for (final course in courses) {
    final seen = <String>{};
    final links = <SocialLink>[];
    for (final link in course.attributes.socialLinks) {
      final url = link.link.trim();
      if (!link.attributes.status || url.isEmpty || !seen.add(url)) continue;
      links.add(link);
    }
    if (links.isNotEmpty) groups.add((course, links));
  }
  return groups;
}

FaIconData subjectLinkIcon(SocialLink link) {
  final target =
      '${link.link} ${link.attributes.title} ${link.attributes.subtitle}'
          .toLowerCase();
  if (target.contains('youtu')) return FontAwesomeIcons.youtube;
  if (target.contains('telegram') || target.contains('t.me')) {
    return FontAwesomeIcons.telegram;
  }
  if (target.contains('whatsapp') || target.contains('wa.me')) {
    return FontAwesomeIcons.whatsapp;
  }
  if (target.contains('facebook') || target.contains('fb.com')) {
    return FontAwesomeIcons.facebook;
  }
  if (target.contains('instagram')) return FontAwesomeIcons.instagram;
  if (target.contains('tiktok')) return FontAwesomeIcons.tiktok;
  return FontAwesomeIcons.link;
}

Color subjectLinkColor(SocialLink link) {
  final custom = link.attributes.color?.trim() ?? '';
  if (custom.isNotEmpty) {
    final hex = custom.startsWith('#') ? custom.substring(1) : custom;
    final value = int.tryParse(hex.length == 6 ? 'FF$hex' : hex, radix: 16);
    if (value != null) return Color(value);
  }
  final icon = subjectLinkIcon(link);
  if (icon == FontAwesomeIcons.youtube) return const Color(0xFFE11D2A);
  if (icon == FontAwesomeIcons.telegram) return const Color(0xFF0088CC);
  if (icon == FontAwesomeIcons.whatsapp) return const Color(0xFF1EBE5D);
  if (icon == FontAwesomeIcons.facebook) return const Color(0xFF1877F2);
  if (icon == FontAwesomeIcons.instagram) return const Color(0xFFD62976);
  return AppColors.primaryBlue;
}

class _SubjectLinksSheet extends StatefulWidget {
  const _SubjectLinksSheet();

  @override
  State<_SubjectLinksSheet> createState() => _SubjectLinksSheetState();
}

class _SubjectLinksSheetState extends State<_SubjectLinksSheet> {
  final _repository = CommunityRepository();
  late Future<List<(PostCourse, List<SocialLink>)>> _groups = _load();

  Future<List<(PostCourse, List<SocialLink>)>> _load() async {
    final result = await _repository.getCourses(activated: true);
    if (result['success'] != true) {
      throw Exception(result['message']?.toString() ?? '');
    }
    final data = result['data'];
    final courses = <PostCourse>[
      if (data is List)
        for (final item in data)
          if (item is Map) PostCourse.fromJson(Map<String, dynamic>.from(item)),
    ];
    return subjectLinkGroups(courses);
  }

  Future<void> _open(String raw) async {
    var text = raw.trim();
    if (!text.startsWith('http://') && !text.startsWith('https://')) {
      text = 'https://$text';
    }
    final uri = Uri.tryParse(text);
    var opened = false;
    if (uri != null) {
      try {
        opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {}
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('community.could_not_open_link'.tr())),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.75;
    return SafeArea(
      top: false,
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFE5E7EB),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Row(
                children: [
                  const FaIcon(
                    FontAwesomeIcons.users,
                    size: 18,
                    color: AppColors.primaryBlue,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'home.subject_links_title'.tr(),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1F2937),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'home.subject_links_hint'.tr(),
                style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF6B7280),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder<List<(PostCourse, List<SocialLink>)>>(
                future: _groups,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return _Message(
                      text: 'home.subject_links_failed'.tr(),
                      action: 'common.retry'.tr(),
                      onAction: () => setState(() => _groups = _load()),
                    );
                  }
                  final groups = snapshot.data ?? const [];
                  if (groups.isEmpty) {
                    return _Message(text: 'home.subject_links_empty'.tr());
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: groups.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (context, index) {
                      final (course, links) = groups[index];
                      return _SubjectCard(
                        course: course,
                        links: links,
                        onOpen: _open,
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({
    required this.course,
    required this.links,
    required this.onOpen,
  });

  final PostCourse course;
  final List<SocialLink> links;
  final void Function(String link) onOpen;

  @override
  Widget build(BuildContext context) {
    final title = course.attributes.title.trim();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE8ECFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CoverImage(
                url: course.attributes.thumbnail,
                title: title,
                width: 44,
                height: 44,
                showTitle: false,
                cacheWidth: 88,
                borderRadius: BorderRadius.circular(10),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: Color(0xFF1F2937),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final link in links)
                _LinkChip(link: link, onTap: () => onOpen(link.link)),
            ],
          ),
        ],
      ),
    );
  }
}

class _LinkChip extends StatelessWidget {
  const _LinkChip({required this.link, required this.onTap});

  final SocialLink link;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = subjectLinkColor(link);
    final label = link.attributes.title.trim().isNotEmpty
        ? link.attributes.title.trim()
        : link.attributes.subtitle.trim().isNotEmpty
        ? link.attributes.subtitle.trim()
        : 'home.subject_link_open'.tr();
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FaIcon(subjectLinkIcon(link), size: 15, color: Colors.white),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 200),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF6B7280), fontSize: 14),
            ),
            if (action != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    );
  }
}
