import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Operating mode for the optional companion workspace.
enum CompanionWorkspaceMode {
  /// No companion workspace is configured for this build.
  disabled,

  /// Loads a configured web workspace inside an embedded web view.
  live,

  /// Runs the built-in offline fixture workspace with no network access.
  fixture,

  /// Hosts a build-linked native platform workspace via a platform view bridge.
  native,
}

/// Default iOS platform view identifier for a linked native companion workspace.
const defaultNativeCompanionWorkspaceViewType =
    'buzz/native_companion_workspace';

/// Build-time configuration for an optional companion workspace hosted
/// alongside Buzz in the same Flutter app.
///
/// Configured with `--dart-define`:
/// - `BUZZ_COMPANION_WORKSPACE_MODE`: `live`, `fixture`, or `native` (optional;
///   defaults to `live` when `BUZZ_COMPANION_WORKSPACE_URL` is valid, else
///   `disabled`).
/// - `BUZZ_COMPANION_WORKSPACE_NAME`: visible label (defaults to `Workspace`).
/// - `BUZZ_COMPANION_WORKSPACE_URL`: HTTPS web workspace URL (or
///   `http://localhost` / `http://127.0.0.1` in debug builds).
/// - `BUZZ_COMPANION_WORKSPACE_ALLOWED_HOSTS`: optional comma-separated DNS
///   domains (for example SSO identity providers) allowed to load inside the
///   embedded web view alongside the workspace's own host.
/// - `BUZZ_COMPANION_WORKSPACE_NATIVE_VIEW_TYPE`: optional platform view type
///   identifier for `native` mode (defaults to
///   `buzz/native_companion_workspace`).
@immutable
class CompanionWorkspaceConfig {
  const CompanionWorkspaceConfig({
    required this.mode,
    required this.name,
    this.initialUri,
    this.allowedHosts = const [],
    this.nativeViewType = defaultNativeCompanionWorkspaceViewType,
  });

  /// A disabled configuration that adds no workspace UI or shake listener.
  static const disabled = CompanionWorkspaceConfig(
    mode: CompanionWorkspaceMode.disabled,
    name: '',
  );

  static const _rawMode = String.fromEnvironment(
    'BUZZ_COMPANION_WORKSPACE_MODE',
  );
  static const _rawName = String.fromEnvironment(
    'BUZZ_COMPANION_WORKSPACE_NAME',
  );
  static const _rawUrl = String.fromEnvironment('BUZZ_COMPANION_WORKSPACE_URL');
  static const _rawAllowedHosts = String.fromEnvironment(
    'BUZZ_COMPANION_WORKSPACE_ALLOWED_HOSTS',
  );
  static const _rawNativeViewType = String.fromEnvironment(
    'BUZZ_COMPANION_WORKSPACE_NATIVE_VIEW_TYPE',
  );

  /// Resolves the active build's compile-time configuration.
  factory CompanionWorkspaceConfig.fromEnvironment() =>
      CompanionWorkspaceConfig.fromValues(
        mode: _rawMode,
        name: _rawName,
        url: _rawUrl,
        allowedHosts: _rawAllowedHosts,
        nativeViewType: _rawNativeViewType,
        allowInsecureLocalhost: kDebugMode,
      );

  /// Parses raw configuration values into a validated config.
  factory CompanionWorkspaceConfig.fromValues({
    String mode = '',
    String name = '',
    String url = '',
    String allowedHosts = '',
    String nativeViewType = '',
    bool allowInsecureLocalhost = false,
  }) {
    final normalizedMode = mode.trim().toLowerCase();
    final trimmedName = name.trim();
    final label = trimmedName.isEmpty ? 'Workspace' : trimmedName;
    final parsedUri = parseWorkspaceUri(
      url,
      allowInsecureLocalhost: allowInsecureLocalhost,
    );
    final hosts = parseAllowedHosts(allowedHosts);
    final resolvedNativeViewType = parseNativeViewType(nativeViewType);

    if (normalizedMode == 'fixture') {
      return CompanionWorkspaceConfig(
        mode: CompanionWorkspaceMode.fixture,
        name: label,
        initialUri: parsedUri,
        allowedHosts: hosts,
        nativeViewType: resolvedNativeViewType,
      );
    }
    if (normalizedMode == 'native') {
      return CompanionWorkspaceConfig(
        mode: CompanionWorkspaceMode.native,
        name: label,
        initialUri: parsedUri,
        allowedHosts: hosts,
        nativeViewType: resolvedNativeViewType,
      );
    }
    if (normalizedMode == 'disabled' || normalizedMode == 'off') {
      return CompanionWorkspaceConfig.disabled;
    }
    if ((normalizedMode.isEmpty || normalizedMode == 'live') &&
        parsedUri != null) {
      return CompanionWorkspaceConfig(
        mode: CompanionWorkspaceMode.live,
        name: label,
        initialUri: parsedUri,
        allowedHosts: hosts,
        nativeViewType: resolvedNativeViewType,
      );
    }
    return CompanionWorkspaceConfig.disabled;
  }

  final CompanionWorkspaceMode mode;
  final String name;
  final Uri? initialUri;
  final List<String> allowedHosts;
  final String nativeViewType;

  bool get isEnabled => mode != CompanionWorkspaceMode.disabled;
  bool get isFixture => mode == CompanionWorkspaceMode.fixture;
  bool get isLive => mode == CompanionWorkspaceMode.live && initialUri != null;
  bool get isNative => mode == CompanionWorkspaceMode.native;

  /// Human-readable subtitle for Settings and workspace info panels.
  String get summaryLabel => switch (mode) {
    CompanionWorkspaceMode.disabled => 'Disabled',
    CompanionWorkspaceMode.fixture => 'Offline fixture',
    CompanionWorkspaceMode.live => initialUri?.host ?? 'Configured web app',
    CompanionWorkspaceMode.native => 'Native workspace',
  };

  /// Whether [uri] may navigate inside the embedded companion web view.
  ///
  /// Non-HTTP(S) schemes are never allowed in-app. Release builds require HTTPS
  /// for every in-app navigation; debug builds also permit localhost HTTP.
  bool isAllowedInAppUri(Uri uri, {bool allowInsecureLocalhost = kDebugMode}) {
    if (!isLive) return false;
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (scheme == 'http') {
      if (!allowInsecureLocalhost || !_isLoopbackHost(host)) return false;
    } else if (scheme != 'https') {
      return false;
    }
    final primaryHost = initialUri!.host.toLowerCase();
    if (host == primaryHost) return true;
    return matchesAllowedHost(host, allowedHosts);
  }

  /// Validates a workspace URL string. Rejects credentials and unsupported
  /// schemes.
  static Uri? parseWorkspaceUri(
    String raw, {
    bool allowInsecureLocalhost = false,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if (scheme == 'https') return uri;
    if (scheme == 'http' && allowInsecureLocalhost && _isLoopbackHost(host)) {
      return uri;
    }
    return null;
  }

  /// Parses comma-separated DNS hostnames (no schemes, paths, or wildcards).
  static List<String> parseAllowedHosts(String raw) {
    final out = <String>[];
    final seen = <String>{};
    for (final part in raw.split(',')) {
      final host = part.trim().toLowerCase();
      if (host.isEmpty) continue;
      if (!_validDnsHost.hasMatch(host)) continue;
      if (seen.add(host)) out.add(host);
    }
    return List.unmodifiable(out);
  }

  /// Matches an exact host or subdomain of any entry in [allowedHosts].
  static bool matchesAllowedHost(String host, List<String> allowedHosts) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    for (final entry in allowedHosts) {
      if (normalized == entry || normalized.endsWith('.$entry')) {
        return true;
      }
    }
    return false;
  }

  /// Validates a platform view type identifier, falling back to the default
  /// generic view type when blank or invalid.
  static String parseNativeViewType(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || !_validNativeViewType.hasMatch(trimmed)) {
      return defaultNativeCompanionWorkspaceViewType;
    }
    return trimmed;
  }

  static bool _isLoopbackHost(String host) =>
      host == 'localhost' || host == '127.0.0.1' || host == '::1';

  static final _validDnsHost = RegExp(
    r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*$',
  );

  static final _validNativeViewType = RegExp(
    r'^[a-zA-Z0-9][a-zA-Z0-9._/-]{0,127}$',
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CompanionWorkspaceConfig &&
          other.mode == mode &&
          other.name == name &&
          other.initialUri == initialUri &&
          other.nativeViewType == nativeViewType &&
          listEquals(other.allowedHosts, allowedHosts);

  @override
  int get hashCode => Object.hash(
    mode,
    name,
    initialUri,
    nativeViewType,
    Object.hashAll(allowedHosts),
  );
}

/// Active build's companion workspace configuration. Tests may override this.
final companionWorkspaceConfigProvider = Provider<CompanionWorkspaceConfig>(
  (ref) => CompanionWorkspaceConfig.fromEnvironment(),
);
