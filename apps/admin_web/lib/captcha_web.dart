import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

const _script =
    'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';

Future<void>? _loading;

/// Adds Cloudflare's script the first time a token is needed, so the console
/// carries it only on pages that sign someone in. It cannot be pinned by hash
/// the way the other third-party scripts are: Cloudflare changes it in place.
Future<void> _load() => _loading ??= () {
  final done = Completer<void>();
  final tag = web.HTMLScriptElement()
    ..src = _script
    ..async = true;
  tag.addEventListener('load', ((web.Event _) => done.complete()).toJS);
  tag.addEventListener(
    'error',
    ((web.Event _) {
      _loading = null; // let the next attempt try again
      done.completeError(StateError('Turnstile did not load'));
    }).toJS,
  );
  web.document.head!.append(tag);
  return done.future;
}();

typedef _Host = ({
  web.HTMLElement element,
  bool dark,
  void Function(bool open)? onOpen,
});

// In the order the slots appeared, so the last is the form in front: a dialog
// opens over the page that was already there.
final _hosts = <Object, _Host>{};

/// Names the place where the check should appear if a tap is wanted (see
/// `CaptchaSlot`), or withdraws it with a null element. The newest slot on
/// the page is the one used.
void setCaptchaHost(
  Object slot,
  Object? element, {
  bool dark = false,
  void Function(bool open)? onOpen,
}) {
  if (element == null) {
    _hosts.remove(slot);
    if (_ahead?.slot == slot) _ahead = null;
  } else {
    // Assigning to a slot already in the map keeps its place in the order.
    _hosts[slot] = (
      element: element as web.HTMLElement,
      dark: dark,
      onOpen: onOpen,
    );
  }
}

// A check started ahead of time, and the slot whose form it was started for.
({Object slot, DateTime startedAt, Future<String?> token})? _ahead;

// Cloudflare's tokens last five minutes from the moment they are given, which
// is later than the moment the check started.
const _aheadLife = Duration(minutes: 4, seconds: 30);

/// Starts the check for the form in front, once, so [turnstileToken] finds the
/// answer waiting. Does nothing where the page has no slot for it.
void prepareTurnstile(String siteKey) {
  final slot = _hosts.keys.lastOrNull;
  if (siteKey.isEmpty || slot == null || _ahead?.slot == slot) return;
  _ahead = (slot: slot, startedAt: DateTime.now(), token: _runCheck(siteKey));
}

/// The token for one request: the one [prepareTurnstile] started for this
/// form, or a fresh one. Each token is handed out once.
Future<String?> turnstileToken(String siteKey) async {
  final ahead = _ahead;
  // A dialog over the form has its own slot. Leave the form's check for it.
  if (ahead != null && ahead.slot == _hosts.keys.lastOrNull) {
    _ahead = null;
    if (DateTime.now().difference(ahead.startedAt) < _aheadLife) {
      final token = await ahead.token;
      if (token != null) return token;
    }
  }
  return _runCheck(siteKey);
}

/// Runs the check and answers with its token. Nothing is shown while
/// Cloudflare can decide by itself. When it wants a tap, its box appears in
/// the form's own slot, or at the foot of the page where a form has none.
Future<String?> _runCheck(String siteKey) async {
  if (siteKey.isEmpty) return null;
  try {
    await _load().timeout(const Duration(seconds: 15));
  } catch (_) {
    return null;
  }
  final turnstile = globalContext['turnstile'] as JSObject?;
  if (turnstile == null) return null;

  final named = _hosts.values.lastOrNull;
  final host = named?.element;
  final open = named?.onOpen;
  final box = web.HTMLDivElement();
  if (host == null) {
    box.style.cssText =
        'position:fixed;left:50%;bottom:24px;transform:translateX(-50%);'
        'z-index:2147483647';
    web.document.body!.append(box);
  } else {
    host.append(box);
  }
  final token = Completer<String?>();
  void finish(String? value) {
    if (!token.isCompleted) token.complete(value);
  }

  final options = JSObject()
    ..['sitekey'] = siteKey.toJS
    ..['appearance'] = 'interaction-only'.toJS
    ..['size'] = (host == null ? 'normal' : 'flexible').toJS
    ..['theme'] =
        (named == null ? 'auto' : (named.dark ? 'dark' : 'light')).toJS
    ..['callback'] = ((JSString value) => finish(value.toDart)).toJS
    ..['error-callback'] = ((JSAny? _) {
      finish(null);
      return true.toJS; // handled; keeps Turnstile from logging it as well
    }).toJS
    ..['before-interactive-callback'] = (() => open?.call(true)).toJS
    ..['after-interactive-callback'] = (() => open?.call(false)).toJS;
  final widget = turnstile.callMethod<JSAny?>('render'.toJS, box, options);
  try {
    return await token.future.timeout(
      const Duration(minutes: 2),
      onTimeout: () => null,
    );
  } finally {
    open?.call(false);
    if (widget != null) turnstile.callMethod<JSAny?>('remove'.toJS, widget);
    box.remove();
  }
}
