/// CI build number (the N in GitHub release apk-N), shown so parents can tell which
/// APK is installed. Empty for local builds.
const appBuild = String.fromEnvironment('APP_BUILD');

String get appBuildLabel => appBuild.isEmpty ? 'Development build' : 'Build $appBuild';
