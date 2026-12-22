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
    this.note = 'App and website',
  });

  final String name;
  final List<String> packages;
  final List<String> domains;

  /// Shown under the name (and searched) in the parent's app list.
  final String note;

  /// The site's own domain (first in [domains]); blocking it on the Block tab blocks
  /// the whole app. Null for presets without a website, like browsers.
  String? get mainDomain => domains.isEmpty ? null : domains.first;
}

/// In a limit's package list, stands for every browser on the child phone; the phone
/// expands it, so browsers installed later are covered too.
const allBrowsersMarker = '@browsers';

/// The preset that [domain] (a Block-tab entry) blocks outright, e.g. 'tiktok.com'.
LimitPreset? presetBlockedBy(String domain) {
  final d = domain.toLowerCase();
  for (final p in limitPresets.values) {
    // The site itself or one of its subdomains (m.youtube.com), never a parent like 'com'.
    final main = p.mainDomain;
    if (main == null) continue;
    if (d == main || d.endsWith('.$main')) return p;
  }
  return null;
}

final _domainPattern =
    RegExp(r'^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$');

/// Turns what a parent types or pastes ('https://www.Roblox.com/home', 'roblox.com.')
/// into the bare domain the DNS filter matches ('roblox.com'), or null if it isn't one.
String? normalizeDomain(String input) {
  var d = input.trim().toLowerCase();
  d = d.replaceFirst(RegExp(r'^[a-z][a-z0-9+.-]*://'), '');
  d = d.split(RegExp(r'[/?#]')).first;
  if (d.contains('@')) d = d.substring(d.lastIndexOf('@') + 1);
  d = d.replaceFirst(RegExp(r':\d+$'), '');
  while (d.endsWith('.')) {
    d = d.substring(0, d.length - 1);
  }
  if (d.startsWith('www.')) d = d.substring(4);
  return _domainPattern.hasMatch(d) ? d : null;
}

/// Block-tab entries plus, for a known app's site (e.g. tiktok.com), all of that app's
/// domains: the app itself mostly talks to others (tiktokv.com, tiktokcdn.com, ...).
List<String> expandBlocklist(List<String> blocked) => {
      for (final d in blocked) ...[d, ...?presetBlockedBy(d)?.domains],
    }.toList();

/// Whether [preset] is blocked all day by the Block tab (filter on and its site listed).
bool presetBlockedAllDay(LimitPreset preset, {
  required bool filterEnabled,
  required List<String> blockedDomains,
}) =>
    filterEnabled && blockedDomains.any((d) => presetBlockedBy(d) == preset);

/// The preset id for an app package, e.g. 'youtube' for com.google.android.youtube.
String? presetIdForPackage(String package) => limitPresets.entries
    .where((e) => e.value.packages.contains(package))
    .firstOrNull
    ?.key;

/// Keyed by the id stored in `config/rules.dailyLimits`.
const limitPresets = <String, LimitPreset>{
  'browsers': LimitPreset(
    name: 'Web browsers (all)',
    note: 'Chrome, Samsung Internet, Whale, Firefox… one shared time',
    packages: [
      allBrowsersMarker,
      // Known ones, so they show this rule in the usage list; the phone finds the rest.
      'com.android.chrome',
      'com.sec.android.app.sbrowser',
      'com.naver.whale',
      'org.mozilla.firefox',
      'org.mozilla.focus',
      'com.microsoft.emmx',
      'com.opera.browser',
      'com.opera.mini.native',
      'com.brave.browser',
      'com.duckduckgo.mobile.android',
      'com.vivaldi.browser',
      'com.kiwibrowser.browser',
    ],
    domains: [],
  ),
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

/// An app rule of 0 minutes blocks the app all day.
const blockedAllDayMinutes = 0;

/// Label for an app rule: null = allowed, 0 = blocked, otherwise a daily limit.
String ruleLabel(int? minutes) => switch (minutes) {
      null => 'Allowed',
      blockedAllDayMinutes => 'Blocked',
      final m => '${formatMinutes(m)} / day',
    };

/// An app on the child's home screen, reported so the parent can pick it.
class InstalledApp {
  const InstalledApp({required this.package, required this.name});

  final String package;
  final String name;

  factory InstalledApp.fromMap(Map<String, dynamic> m) => InstalledApp(
        package: m['package'] as String,
        name: m['name'] as String? ?? m['package'] as String,
      );
}

String formatMinutes(int m) =>
    m >= 60 ? (m % 60 == 0 ? '${m ~/ 60}h' : '${m ~/ 60}h ${m % 60}m') : '${m}m';

/// Where one rule stands today on the child phone (from the same math the blocker uses).
class LimitStatus {
  const LimitStatus({required this.name, required this.minutes, this.used});

  factory LimitStatus.fromMap(Map m) => LimitStatus(
        name: m['name'] as String? ?? '',
        minutes: m['minutes'] as int? ?? 0,
        used: switch (m['used']) { final int u when u >= 0 => u, _ => null },
      );

  final String name;

  /// Daily allowance; [blockedAllDayMinutes] means blocked all day.
  final int minutes;

  /// Minutes used today; null when screen time tracking isn't allowed.
  final int? used;

  bool get blocked => minutes <= blockedAllDayMinutes;
  bool get timeUp => !blocked && used != null && used! >= minutes;

  /// Minutes left today, or null when there's no allowance to count down.
  int? get left => blocked || used == null ? null : (minutes - used!).clamp(0, minutes);

  /// Short status for the child's card, e.g. "35m left".
  String get label {
    if (blocked) return 'Blocked today';
    if (used == null) return '${formatMinutes(minutes)} a day';
    if (timeUp) return "Time's up. Opens again tomorrow";
    return '${formatMinutes(left!)} left';
  }
}
