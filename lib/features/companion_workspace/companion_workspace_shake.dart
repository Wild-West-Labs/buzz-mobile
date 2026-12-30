import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Snapshot of runtime conditions evaluated before a shake gesture may swap
/// workspaces.
@immutable
class WorkspaceShakeContext {
  const WorkspaceShakeContext({
    required this.workspaceConfigured,
    required this.shakeToSwapEnabled,
    required this.authenticated,
    required this.ageRestricted,
    required this.lifecycleState,
    required this.isInCall,
    required this.isEditingText,
    required this.keyboardVisible,
    required this.holdsVoiceRecording,
    required this.hasBlockingPopup,
  });

  final bool workspaceConfigured;
  final bool shakeToSwapEnabled;
  final bool authenticated;
  final bool ageRestricted;
  final AppLifecycleState? lifecycleState;
  final bool isInCall;
  final bool isEditingText;
  final bool keyboardVisible;
  final bool holdsVoiceRecording;
  final bool hasBlockingPopup;
}

/// Pure guard deciding whether a device shake may swap workspaces right now.
///
/// Suppresses shake-to-swap during text editing, when a soft keyboard is
/// visible (including web inputs and iOS Shake-to-Undo contexts), during active
/// calls/huddles, during voice recordings, over modal dialogs/sheets, or when
/// the app is not foreground-resumed.
bool canTriggerWorkspaceShake(WorkspaceShakeContext context) {
  if (!context.workspaceConfigured || !context.shakeToSwapEnabled) {
    return false;
  }
  if (!context.authenticated || context.ageRestricted) return false;
  if (context.lifecycleState != null &&
      context.lifecycleState != AppLifecycleState.resumed) {
    return false;
  }
  if (context.isInCall) return false;
  if (context.isEditingText || context.keyboardVisible) return false;
  if (context.holdsVoiceRecording) return false;
  if (context.hasBlockingPopup) return false;
  return true;
}

/// Returns whether Flutter's current primary focus belongs to an editable text
/// field. Checked alongside native first-responder and keyboard-inset guards
/// so shake-to-swap never interferes with typing or OS Shake-to-Undo.
bool isEditableTextFocused() {
  final focus = FocusManager.instance.primaryFocus;
  final focusContext = focus?.context;
  if (focusContext == null) return false;
  if (focusContext.widget is EditableText) return true;
  if (focusContext.findAncestorWidgetOfExactType<EditableText>() != null) {
    return true;
  }
  var foundEditable = false;
  if (focusContext is Element) {
    var depth = 0;
    void boundedVisit(Element element) {
      if (foundEditable || depth > 8) return;
      if (element.widget is EditableText) {
        foundEditable = true;
        return;
      }
      depth++;
      element.visitChildren(boundedVisit);
      depth--;
    }

    boundedVisit(focusContext);
  }
  return foundEditable;
}

/// Platform source of device shake events for workspace switching.
abstract interface class WorkspaceShakeSource {
  Stream<void> get shakes;
  Future<void> setEnabled(bool enabled);
  void dispose();
}

/// Bridges native shake notifications (`buzz/workspace_shake`) on iOS and
/// Android. Silently degrades to a no-op when no native handler is installed
/// (for example in widget tests or desktop builds).
class PlatformWorkspaceShakeSource implements WorkspaceShakeSource {
  PlatformWorkspaceShakeSource({
    MethodChannel channel = const MethodChannel('buzz/workspace_shake'),
  }) : _channel = channel {
    _channel.setMethodCallHandler(_handleCall);
  }

  final MethodChannel _channel;
  final _shakes = StreamController<void>.broadcast();
  bool _disposed = false;

  @override
  Stream<void> get shakes => _shakes.stream;

  Future<dynamic> _handleCall(MethodCall call) async {
    if (call.method == 'onShake' && !_disposed) {
      _shakes.add(null);
    }
    return null;
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    if (_disposed) return;
    if (defaultTargetPlatform != TargetPlatform.iOS &&
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setEnabled', enabled);
    } on MissingPluginException {
      // Widget tests and embeddings without the native bridge stay silent.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    unawaited(_shakes.close());
  }
}

/// Tracks whether any modal [PopupRoute] (dialog, bottom sheet, or popup menu)
/// is currently open on an observed [Navigator], without triggering widget
/// rebuilds.
class PopupRouteCountObserver extends NavigatorObserver {
  int _popupCount = 0;

  bool get hasOpenPopup => _popupCount > 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute<dynamic>) _popupCount++;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute<dynamic> && _popupCount > 0) _popupCount--;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute<dynamic> && _popupCount > 0) _popupCount--;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute is PopupRoute<dynamic> && _popupCount > 0) _popupCount--;
    if (newRoute is PopupRoute<dynamic>) _popupCount++;
  }
}

final companionWorkspaceShakeSourceProvider = Provider<WorkspaceShakeSource>((
  ref,
) {
  final source = PlatformWorkspaceShakeSource();
  ref.onDispose(source.dispose);
  return source;
});
