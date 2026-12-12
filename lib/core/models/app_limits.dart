/// A daily limit on any app, picked from the child's usage list. Once used up, every
/// lookup from that app fails, so the app loses internet until midnight.
class AppLimit {
  const AppLimit({required this.package, required this.name, required this.minutes});

  final String package;
  final String name;
  final int minutes;

  factory AppLimit.fromMap(Map<String, dynamic> m) => AppLimit(
        package: m['package'] as String,
        name: m['name'] as String? ?? m['package'] as String,
        minutes: m['minutes'] as int,
      );

  Map<String, dynamic> toMap() => {'package': package, 'name': name, 'minutes': minutes};
}

/// Popular apps with a preset limit. Usage is measured by [packages] on the child
/// phone; once the limit is used up, [domains] are blocked by the DNS filter until
/// midnight, which stops the app and its website in the browser.
class LimitPreset {
  const LimitPreset({
    required this.name,
    required this.packages,
    required this.domains,
  });

  final String name;
  final List<String> packages;
  final List<String> domains;
}

/// Keyed by the id stored in `config/rules.dailyLimits`.
const limitPresets = <String, LimitPreset>{
  'youtube': LimitPreset(
    name: 'YouTube',
    packages: [
      'com.google.android.youtube',
      'com.google.android.apps.youtube.kids',
    ],
    domains: [
      'youtube.com',
      'youtu.be',
      'youtube-nocookie.com',
      'youtubekids.com',
      'googlevideo.com',
      'ytimg.com',
      'youtubei.googleapis.com',
      'youtube.googleapis.com',
    ],
  ),
  'tiktok': LimitPreset(
    name: 'TikTok',
    packages: ['com.zhiliaoapp.musically', 'com.ss.android.ugc.trill'],
    domains: [
      'tiktok.com',
      'tiktokv.com',
      'tiktokcdn.com',
      'tiktokcdn-us.com',
      'ttwstatic.com',
      'byteoversea.com',
      'ibyteimg.com',
    ],
  ),
  'instagram': LimitPreset(
    name: 'Instagram',
    packages: ['com.instagram.android'],
    domains: ['instagram.com', 'cdninstagram.com'],
  ),
};

/// Limit choices offered to the parent, in minutes.
const limitChoices = [15, 30, 45, 60, 90, 120, 180];

String formatMinutes(int m) =>
    m >= 60 ? (m % 60 == 0 ? '${m ~/ 60}h' : '${m ~/ 60}h ${m % 60}m') : '${m}m';
