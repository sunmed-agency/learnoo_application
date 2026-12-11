import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:learnoo/features/community/data/models/post_model.dart';
import 'package:learnoo/features/community/data/models/social_link_model.dart';
import 'package:learnoo/features/community/presentation/widgets/subject_links_sheet.dart';

Map<String, dynamic> _link(String id, String url, {bool active = true, String title = ''}) => {
  'id': id,
  'type': 'social-links',
  'attributes': {'link': url, 'title': title, 'subtitle': '', 'icon': '', 'status': active ? 1 : 0},
};

PostCourse _course(String id, List<Map<String, dynamic>> links) => PostCourse.fromJson({
  'id': id,
  'type': 'courses',
  'attributes': {'title': 'Course $id', 'social-links': links},
});

void main() {
  test('groups active links by subject, without repeats, and drops empty subjects', () {
    final groups = subjectLinkGroups([
      _course('1', [
        _link('a', 'https://chat.whatsapp.com/x'),
        _link('b', 'https://chat.whatsapp.com/x'),
        _link('c', 'https://t.me/y', active: false),
      ]),
      _course('2', [_link('d', 'https://t.me/y', active: false)]),
      _course('3', [_link('e', 'https://youtube.com/@z')]),
    ]);
    expect(groups.map((g) => g.$1.id), ['1', '3']);
    expect(groups.first.$2.map((l) => l.id), ['a']);
  });

  test('picks the icon from the link', () {
    SocialLink link(String url) => SocialLink.fromJson(_link('x', url));
    expect(subjectLinkIcon(link('https://wa.me/2010')), FontAwesomeIcons.whatsapp);
    expect(subjectLinkIcon(link('https://t.me/abc')), FontAwesomeIcons.telegram);
    expect(subjectLinkIcon(link('https://youtu.be/abc')), FontAwesomeIcons.youtube);
    expect(subjectLinkIcon(link('https://example.com')), FontAwesomeIcons.link);
  });
}
